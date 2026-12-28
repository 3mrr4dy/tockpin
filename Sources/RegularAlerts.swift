import Foundation

/// Posts due timers to Notification Center and remembers which ones were posted.
@MainActor final class RegularAlerts {
    private let s: TimerState
    private let service: SystemNotifications
    private var deliveries: [UUID: Task<Void, Never>] = [:]
    private var attempted = Set<UUID>()
    private var posted = Set<UUID>()

    init(state: TimerState, service: SystemNotifications) {
        s = state
        self.service = service
    }

    /// Whether a notification for this timer was posted, or is on its way.
    func covers(_ id: UUID) -> Bool {
        attempted.contains(id) && (posted.contains(id) || deliveries[id] != nil)
    }

    func refresh(_ pending: [Entry]) {
        // Prune only timers that ended or were rescheduled. Previously posted alerts can
        // remain in Notification Center when the presentation mode changes.
        for id in attempted.subtracting(pending.map(\.id)) {
            deliveries.removeValue(forKey: id)?.cancel()
            attempted.remove(id)
            posted.remove(id)
            service.remove(id)
        }
        guard !s.fullScreen else { return }
        for row in pending where attempted.insert(row.id).inserted {
            deliveries[row.id] = Task { @MainActor [weak self] in await self?.deliver(row) }
        }
    }

    private func deliver(_ row: Entry) async {
        defer { deliveries[row.id] = nil }
        do {
            try await service.deliver(id: row.id, title: row.title, kind: row.kind, sound: s.alertSound(for: row.kind))
            if !s.timeline.pending.contains(where: { $0.id == row.id }) {
                service.remove(row.id)
            } else if !Task.isCancelled {
                posted.insert(row.id)
            }
        } catch is CancellationError {
            // Timer state changed while the request was pending.
        } catch {
            s.error = error.localizedDescription
        }
    }

    /// Switches from full-screen alerts once macOS allows notifications. Returns whether it switched.
    func enable() async -> Bool {
        do {
            try await service.authorize()
            s.error = nil
            attempted.formIntersection(posted.union(deliveries.keys))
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
