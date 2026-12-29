import AppKit

/// The full-screen alert: one panel per display, its auto-close countdown, and the Settings preview.
@MainActor final class AlertOverlays {
    private let s: TimerState
    private let testing: Bool
    private(set) var panels: [KeyPanel] = []
    private(set) var displayed: UUID?
    private(set) var previewing = false
    private var closing: Task<Void, Never>?
    enum Away { case locked, displaysAsleep, otherUser }
    /// Why nobody can see an alert now. It then waits instead of closing by itself.
    private var away = Set<Away>()
    private var menuOpen = false
    private var shown: Entry?
    private var previewClock: Timer?
    /// Waits for a pause in the typing before an alert that interrupts takes the keyboard.
    private var pause: Timer?
    private var waitsForPause = false
    private static let quiet = 2.0
    var takesKeyboard: Bool
    /// Seconds since the last key was pressed in any app. Needs no permission.
    var sinceKeyPress: () -> TimeInterval = { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) }
    /// The alert of this timer is in front of somebody.
    var onSeen: (UUID) -> Void = { _ in }
    /// The countdown ended with no answer.
    var onTimeout: (Entry) -> Void = { _ in }
    var onPreviewDismissed: () -> Void = {}
    /// The last panel faded out and no other alert took its place.
    var onWithdrawn: () -> Void = {}

    init(state: TimerState, testing: Bool) {
        s = state
        self.testing = testing
        takesKeyboard = !testing
    }

    var isShowing: Bool { displayed != nil || previewing }

    func show(_ row: Entry, animated: Bool) {
        displayed = row.id
        shown = row
        menuOpen = false
        let isNew = panels.isEmpty
        present(row, animated: animated)
        if isNew || waitsForPause { takeKeyboard(afterPause: row.interrupts) }
        startCountdown()
        scheduleClose(row)
    }

    func setAway(_ reason: Away, _ on: Bool) {
        let before = away.isEmpty
        if on { away.insert(reason) } else { away.remove(reason) }
        guard away.isEmpty != before, let row = shown, displayed == row.id else { return }
        if before { s.alertClock.pause(at: Date()) }
        else if !menuOpen { startCountdown() }
        // What was typed before somebody is back says nothing about what they do now.
        if waitsForPause { takeKeyboard(afterPause: true) }
        scheduleClose(row)
    }

    func menuChanged(_ open: Bool, for row: Entry) {
        guard displayed == row.id else { return }
        menuOpen = open
        if open { s.alertClock.pause(at: Date()) }
        else if away.isEmpty { s.alertClock.resume(at: Date()) }
        scheduleClose(row)
    }

    /// An alert that comes the moment an app opens must not swallow what is being typed there, or be closed by a
    /// Return meant for it. It takes the keyboard once nobody has typed for a while, so it can still be answered from there.
    private func takeKeyboard(afterPause: Bool) {
        pause?.invalidate(); pause = nil
        waitsForPause = afterPause && takesKeyboard
        guard takesKeyboard else { return }
        guard afterPause else { panels.first?.makeKey(); return }
        // The wait begins once somebody can see the alert.
        guard away.isEmpty else { return }
        let shownAt = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.menuOpen, ProcessInfo.processInfo.systemUptime - shownAt >= Self.quiet,
                      self.sinceKeyPress() >= Self.quiet else { return }
                self.takeKeyboard(afterPause: false)
            }
        }
        pause = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func startCountdown() {
        if away.isEmpty && !panels.isEmpty, let displayed { onSeen(displayed) }
        // Without a panel (no display connected) or a viewer there is nothing to count down.
        let counts = s.autoClose && away.isEmpty && !panels.isEmpty
        s.alertClock = AlertCountdown(deadline: counts ? Date().addingTimeInterval(AlertCountdown.duration) : nil)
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
        present(Entry(title: "This is a test notification from Tockpin", kind: .reminder, dueAt: Date(), alerted: true),
                animated: animated)
        takeKeyboard(afterPause: false)
        startCountdown()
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
        pause?.invalidate(); pause = nil; waitsForPause = false
        let retiring = panels
        retiring.forEach { ($0.contentView as? AlertSurface)?.cancelReveal() }
        panels.removeAll()
        displayed = nil; shown = nil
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
    }
}
