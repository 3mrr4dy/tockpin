import Foundation

/// Posts due timers to Notification Center and remembers what became of each.
@MainActor final class RegularAlerts {
    private let s: TimerState
    private let service: NotificationService
    private var log: DeliveryLog
    private var deliveries: [UUID: Task<Void, Never>] = [:]
    private var reportedFailure: String?
    private static let postedKey = "postedAlerts"
    var onPosted: (UUID) -> Void = { _ in }

    init(state: TimerState, service: NotificationService) {
        s = state
        self.service = service
        let posted = (state.prefs.stringArray(forKey: Self.postedKey) ?? []).compactMap(UUID.init(uuidString:))
        // With full-screen alerts, a relaunch shows again whatever still waits.
        log = DeliveryLog(posted: state.fullScreen ? [] : Set(posted))
        rememberPosted()
    }

    /// Whether this due timer has to be shown full screen.
    func needsFullScreen(_ id: UUID) -> Bool { s.fullScreen ? !log.covers(id) : log.failed(id) }

    private func rememberPosted() { s.prefs.set(log.posted.map(\.uuidString), forKey: Self.postedKey) }

    /// `seen` timers already had their full-screen alert and are not announced again.
    func refresh(_ pending: [Entry], seen: Set<UUID> = []) {
        // Prune only timers that ended or were rescheduled. Previously posted alerts can
        // remain in Notification Center when the presentation mode changes.
        let ended = log.prune(keeping: pending)
        for id in ended {
            deliveries.removeValue(forKey: id)?.cancel()
            service.remove(id)
        }
        if !ended.isEmpty { rememberPosted() }
        guard !s.fullScreen else { return }
        for row in pending where !seen.contains(row.id) && log.begin(row.id) {
            deliveries[row.id] = Task { @MainActor [weak self] in await self?.deliver(row) }
        }
    }

    private func deliver(_ row: Entry) async {
        do {
            try await service.deliver(id: row.id, title: row.title, kind: row.kind,
                                      sound: s.alertSound(for: row.kind), interactive: true)
            guard !Task.isCancelled else {
                // The timer ended or was rescheduled while the request was pending.
                if !s.timeline.pending.contains(where: { $0.id == row.id }) { service.remove(row.id) }
                return
            }
            log.finish(row.id, posted: true)
            rememberPosted()
            onPosted(row.id)
            if reportedFailure != nil && s.error == reportedFailure { s.error = nil }
            reportedFailure = nil
        } catch {
            guard !Task.isCancelled else { return }
            log.finish(row.id, posted: false)
            reportedFailure = error.localizedDescription
            s.error = reportedFailure
            s.onChange?()
        }
        deliveries[row.id] = nil
    }

    /// Switches from full-screen alerts once macOS allows notifications. Returns whether it switched.
    func enable() async -> Bool {
        do {
            try await service.authorize()
            s.error = nil
            log.forgetFailures()
            s.fullScreen = false
            return true
        } catch {
            s.error = error.localizedDescription
            return false
        }
    }

    func checkStatus() async { s.notificationStatus = await service.statusLabel() }

    func requestPermission() async {
        do { try await service.authorize(); s.notificationNote = "Notification permission granted." }
        catch { s.notificationNote = error.localizedDescription }
        await checkStatus()
    }

    func sendTest() async {
        do {
            try await service.deliver(id: UUID(), title: "This is a test notification from Tockpin", kind: .reminder,
                                      sound: s.alertSound(for: .reminder), interactive: false)
            s.notificationNote = "Test notification sent successfully."
        } catch { s.notificationNote = error.localizedDescription }
    }
}

extension TimerState {
    func alertSound(for kind: Kind) -> AlertSoundChoice {
        AlertSoundChoice(kind: kind, enabled: sound, alternate: alternateAlertSound, taskEnabled: taskAlertSound)
    }
}
