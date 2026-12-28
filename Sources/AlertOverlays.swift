import AppKit

/// The full-screen alert: one panel per display, its auto-close countdown, and the Settings preview.
@MainActor final class AlertOverlays {
    private let s: TimerState
    private let testing: Bool
    private(set) var panels: [KeyPanel] = []
    private(set) var displayed: UUID?
    private(set) var previewing = false
    private var closing: Task<Void, Never>?
    private var previewClock: Timer?
    /// The countdown ended with no answer.
    var onTimeout: (Entry) -> Void = { _ in }
    var onPreviewDismissed: () -> Void = {}
    /// The last panel faded out and no other alert took its place.
    var onWithdrawn: () -> Void = {}

    init(state: TimerState, testing: Bool) {
        s = state
        self.testing = testing
    }

    var isShowing: Bool { displayed != nil || previewing }

    func show(_ row: Entry, animated: Bool) {
        displayed = row.id
        startCountdown()
        scheduleClose(row)
        present(row, animated: animated)
    }

    func menuChanged(_ open: Bool, for row: Entry) {
        guard displayed == row.id else { return }
        if open { s.alertClock.pause(at: Date()) }
        else { s.alertClock.resume(at: Date()) }
        scheduleClose(row)
    }

    private func startCountdown() {
        s.alertClock = AlertCountdown(deadline: s.autoClose ? Date().addingTimeInterval(AlertCountdown.duration) : nil)
    }

    private func scheduleClose(_ row: Entry) {
        closing?.cancel()
        closing = nil
        guard !testing, let deadline = s.alertClock.deadline else { return }
        closing = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
            guard let self, self.displayed == row.id, self.s.alertClock.deadline == deadline else { return }
            self.onTimeout(row)
        }
    }

    func beginPreview(animated: Bool) {
        previewing = true
        startCountdown()
        present(Entry(title: "This is a test notification from Tockpin", kind: .reminder, dueAt: Date(), alerted: true),
                animated: animated)
        let clock = Timer(timeInterval: s.autoClose ? AlertCountdown.duration : 12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.onPreviewDismissed() }
        }
        previewClock = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    /// Ends the preview but leaves its panels for the alert that replaces it.
    func cancelPreview() {
        previewing = false
        previewClock?.invalidate()
        previewClock = nil
    }

    func setDimming(_ value: Double) {
        panels.forEach { ($0.contentView as? AlertSurface)?.setDimming(value) }
    }

    func clear(animated: Bool = false) {
        closing?.cancel(); closing = nil
        let retiring = panels
        retiring.forEach { ($0.contentView as? AlertSurface)?.cancelReveal() }
        panels.removeAll()
        displayed = nil
        s.alertClock = AlertCountdown()
        guard animated else {
            retiring.forEach { $0.orderOut(nil); $0.close() }
            return
        }
        retiring.forEach { $0.ignoresMouseEvents = true; $0.resignKey() }
        for panel in retiring {
            let finish: @MainActor () -> Void = { [weak self] in
                panel.orderOut(nil); panel.close()
                if let self, self.displayed == nil { self.onWithdrawn() }
            }
            if let surface = panel.contentView as? AlertSurface { surface.withdraw(completion: finish) }
            else { finish() }
        }
    }

    private func present(_ row: Entry, animated: Bool) {
        let dismiss: (() -> Void)? = previewing ? { [weak self] in self?.onPreviewDismissed() } : nil
        func makeContent(for surface: AlertSurface) -> AlarmView {
            AlarmView(s: s, row: row, dismissPreview: dismiss,
                      menuChanged: { [weak self] open in self?.menuChanged(open, for: row) },
                      presentation: surface.presentation)
        }
        let surfaces = panels.compactMap { $0.contentView as? AlertSurface }
        if !surfaces.isEmpty {
            surfaces.forEach { $0.setAlert(makeContent(for: $0)) }
            return
        }
        for screen in NSScreen.screens {
            let rect = screen.frame
            let p = KeyPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false, screen: nil)
            p.isReleasedWhenClosed = false
            p.title = "Tockpin Alert"
            p.setFrame(rect, display: false); p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.hidesOnDeactivate = false
            p.isOpaque = false; p.backgroundColor = .clear
            p.hasShadow = false
            let surface = AlertSurface(frame: NSRect(origin: .zero, size: rect.size))
            surface.setDimming(s.alertDim)
            surface.setAlert(makeContent(for: surface))
            surface.prepare(animated: animated)
            p.contentView = surface
            p.orderFrontRegardless(); panels.append(p)
            surface.begin(animated: animated)
        }
        if !testing { panels.first?.makeKey() }
    }
}
