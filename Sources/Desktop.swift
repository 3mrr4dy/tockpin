import AppKit
import SwiftUI

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Starts the app and keeps every surface in step with the timers. The widget panel lives in
/// WidgetPanel.swift, the quick-entry editor in Composer.swift, the right-click menu in StatusMenu.swift.
@MainActor final class Desktop: NSObject, NSApplicationDelegate {
    typealias ShortcutBinding = GlobalShortcut

    let remoteConnection = RemoteConnection()
    let hostedMac = HostedMac()
    let updates = UpdateCheck()
    var eventReminders: EventReminders!
    let eventWatcher = EventWatcher()
    private var postponedRemoteURLs: [URL] = []

    private let hostedSetupProbe = CommandLine.arguments.contains("--hosted-setup-smoke")
    private let visualProbe = CommandLine.arguments.contains("--visual-fixture")
    private let motionProbe = CommandLine.arguments.contains("--motion-smoke")
    var testing: Bool { visualProbe || motionProbe || hostedSetupProbe || CommandLine.arguments.contains("--ui-smoke") }
    var smokeFailed = false

    var s: TimerState!
    var bar: NSStatusItem!
    var widget: KeyPanel!
    let cues = CuePlayer()
    private let trayLabel = TrayLabel()
    lazy var position = WidgetPosition(state: s, panel: widget, remembers: !testing)
    lazy var alerts = AlertOverlays(state: s, testing: testing)
    var regularAlerts: RegularAlerts? {
        didSet { regularAlerts?.onPosted = { [weak self] id in self?.eventReminders.noteShown(id) } }
    }
    lazy var appWindows = AppWindows(app: self, state: s, remembersFrames: !testing)
    private lazy var shortcuts = ShortcutCenter(state: s) { [weak self] id in self?.shortcutPressed(id) }
    private var observers: [Any] = []
    private var tickClock: Timer?
    private var activity: NSObjectProtocol?
    private var knownDueDates: [UUID: Date] = [:]
    private var trayHadEntries = false
    var missed = MissedReminders() {
        didSet {
            guard missed != oldValue else { return }
            if !testing { s.prefs.set(missed.saved, forKey: Self.missedKey) }
            showStatus()
        }
    }
    private static let missedKey = "missedReminders"
    let missedPopover = MissedPopover()
    /// Task alerts that closed by themselves, with the deadline they were for.
    private var dismissedAlerts: [UUID: Date] = [:]
    /// Alerts whose sound was played, so showing one again on new displays stays quiet.
    private var soundedAlerts: [UUID: Date] = [:]
    private var heldAlerts = Set<UUID>()

    // Widget panel
    var hideWidgetTimer: Timer?
    var idleHideTimer: Timer?
    var savedPreviewTimer: Timer?
    var pointerInsideWidget = false
    var timerMenuOwner: UUID?
    var hoverExit: Task<Void, Never>?
    var widgetWidthTarget: CGFloat?
    var widgetOpacityTarget: CGFloat?
    var bounceJob: Task<Void, Never>?
    var bounceAfterAlert = false

    // Quick-entry editor
    var statusOpening: Timer?
    var statusOpeningFrames: Timer?
    var statusDismissal: Timer?
    var composerReveal: Timer?
    var composerClosing = false
    var composerRelease: (id: UUID, width: CGFloat)?
    var discardComposerAfterHide = false
    var pendingStretchFocus: UUID?
    var pendingPresetFocus: UUID?

    var motionEnabled: Bool {
        (!testing || motionProbe || visualProbe) && s.animateWidget && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    var windows: [String: NSWindow] { appWindows.all }
    var overlays: [KeyPanel] { alerts.panels }
    var displayed: UUID? { alerts.displayed }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppWindows.installMainMenu()
        guard testing || OtherCopies().makeWay() else { NSApp.terminate(nil); return }
        let url = testing ? FileManager.default.temporaryDirectory.appendingPathComponent("Tockpin-QA-\(UUID())/ledger.json") :
            URL.applicationSupportDirectory.appendingPathComponent("Tockpin/ledger.json")
        s = TimerState(url: url, prefs: testing ? UserDefaults(suiteName: "com.amrrady.tockpin.qa")! : .standard)
        s.onChange = { [weak self] in self?.refresh() }
        eventReminders = EventReminders(url: testing ? nil : url.deletingLastPathComponent().appendingPathComponent("event-reminders.json"))
        connectEventReminders()
        makeStatusItem()
        makeWidget()
        widget.alphaValue = 0
        widget.ignoresMouseEvents = true
        if !testing { missed = MissedReminders(saved: s.prefs.data(forKey: Self.missedKey)) }
        connectMissedPopover()
        alerts.onTimeout = { [weak self] row in self?.timeoutOverlay(row) }
        alerts.onPreviewDismissed = { [weak self] in self?.dismissAlertPreview() }
        alerts.onWithdrawn = { [weak self] in
            guard let self, self.bounceAfterAlert else { return }
            self.bounceAfterAlert = false
            self.bounceWidgetIfVisible()
        }
        observeSystem()
        if !testing {
            cues.load(CuePlayer.bundledSounds)
            observeWidget()
            observeAway()
            shortcuts.register()
            let service = SystemNotifications()
            service.onAction = { [weak self] id, action in self?.handleNotification(id, action: action) }
            service.register()
            regularAlerts = RegularAlerts(state: s, service: service)
            if Features.assistants { startConnections() }
            updates.startDaily()
        }
        if testing {
            s.tick()
            startProbe()
            return
        }
        // Asked at every launch, or the next one would mistake an old start for a new one.
        let first = EventWatcher.firstLaunch(s.prefs)
        if FileManager.default.fileExists(atPath: s.url.path) { s.prefs.set(true, forKey: "hasCompletedOnboarding") }
        // Nothing should cover the first-run guide.
        let welcomed = s.prefs.bool(forKey: "hasCompletedOnboarding")
        beginAlerts(startedUp: first.startedUp && welcomed, loggedIn: first.loggedIn && welcomed)
        if !welcomed { showWelcome() }
    }

    /// The watcher first: what came due while the Mac was off may have to make way for the event that is coming.
    func beginAlerts(startedUp: Bool, loggedIn: Bool) {
        let locked = eventWatcher.read().locked
        alerts.setAway(.locked, locked)
        eventWatcher.start(startedUp: startedUp, loggedIn: loggedIn)
        // Opened in the middle of an unlock, it may have read an old state and missed the notification.
        if locked { eventWatcher.recheck { [weak self] in if !$0.locked { self?.alerts.setAway(.locked, false) } } }
        s.tick()
    }

    private func connectEventReminders() {
        eventReminders.start = { [weak self] reminder, due in self?.s.startAutomatic(reminder, due: due) }
        eventReminders.timer = { [weak self] id in self?.s.timeline.running.first { $0.id == id } }
        eventReminders.cancel = { [weak self] id in
            guard let self, let row = self.s.timeline.running.first(where: { $0.id == id }) else { return }
            self.s.finish(row, cancel: true)
        }
        eventReminders.rename = { [weak self] id, title in self?.s.rename(id, title) }
        eventWatcher.onEvent = { [weak self] event in
            self?.eventReminders.handle(event)
            self?.refresh()
        }
        eventWatcher.onChange = { [weak self] in self?.refresh() }
        alerts.onSeen = { [weak self] id in self?.eventReminders.noteShown(id) }
    }

    private func makeStatusItem() {
        bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        bar.autosaveName = "com.amrrady.tockpin.status"
        guard let button = bar.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
        button.image = TrayDisplay.image("")
        button.setAccessibilityLabel("Tockpin")
    }

    private func observeSystem() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.alerts.cancelPreview()
                self.alerts.clear()
                self.widgetWidthTarget = nil
                self.position.fit()
                self.refresh()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The scheduled tick did not count the time asleep.
                self?.eventWatcher.note(.woke)
                self?.catchUp()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The scheduled tick was aligned to the old clock.
                self?.catchUp()
            }
        })
    }

    private func catchUp() {
        tickClock?.invalidate()
        eventWatcher.noticeSleep()
        s.tick()
    }

    private func observeAway() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, reason, on) in [(NSWorkspace.screensDidSleepNotification, AlertOverlays.Away.displaysAsleep, true),
                                   (NSWorkspace.screensDidWakeNotification, .displaysAsleep, false),
                                   (NSWorkspace.sessionDidResignActiveNotification, .otherUser, true),
                                   (NSWorkspace.sessionDidBecomeActiveNotification, .otherUser, false)] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.alerts.setAway(reason, on) }
            })
        }
        // Without deliverImmediately these wait until the app is active, which a menu-bar app rarely is.
        for (name, action) in [("com.apple.screenIsLocked", #selector(screenLocked)), ("com.apple.screenIsUnlocked", #selector(screenUnlocked))] {
            DistributedNotificationCenter.default().addObserver(self, selector: action, name: Notification.Name(name),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
    }
    @objc private func screenLocked() { alerts.setAway(.locked, true) }
    @objc private func screenUnlocked() { alerts.setAway(.locked, false) }

    private func observeWidget() {
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: widget, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.widgetLostFocus() }
        })
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.position.track(event) }
            return event
        }) { observers.append(monitor) }
    }

    private func startConnections() {
        remoteConnection.start { [weak self] command in
            self?.s.acceptRemoteReminder(command) ?? .rejecting(command.id)
        }
        hostedMac.onConsent = { [weak self] in
            guard let self else { return }
            self.s.settingsTab = 4
            self.settings()
        }
        hostedMac.start { [weak self] command in
            self?.s.acceptRemoteReminder(command) ?? .rejecting(command.id)
        }
        let pending = postponedRemoteURLs
        postponedRemoteURLs.removeAll()
        if !pending.isEmpty { DispatchQueue.main.async { self.application(NSApp, open: pending) } }
    }

    private func startProbe() {
        if visualProbe { DispatchQueue.main.async { self.showVisualFixture() } }
        else if motionProbe { DispatchQueue.main.async { self.runMotionSmoke() } }
        else if hostedSetupProbe {
            Task { @MainActor in
                var handedOff = false
                await hostedMac.begin { url in
                    handedOff = url.scheme == "https" && url.path == "/pair" && url.fragment?.split(separator: ".").count == 2
                    return false // Verify the handoff without opening a real sign-in.
                }
                print(handedOff ? "PASS hosted setup reaches the browser without reading a previous approval key" :
                                  "FAIL hosted setup did not reach the browser")
                exit(handedOff ? 0 : 1)
            }
        }
        else { runSmoke() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard Features.assistants, !testing else { return }
        guard s != nil else { postponedRemoteURLs = Array(urls.prefix(1)); return }
        guard let first = urls.first else { return }
        remoteConnection.accept(first)
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard s != nil else { return } // Another copy keeps running instead of this one.
        s.retrySave()
        eventReminders.retrySave()
        remoteConnection.stop()
        shortcuts.unregister()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard widget != nil else { return false }
        if !appWindows.reopen() && displayed == nil && s.showWidget { widget.orderFrontRegardless() }
        return false
    }

    // MARK: Entry points

    @objc private func statusItemClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showStatusMenu() }
        else if !showMissedReminders() { toggleFromStatusItem() }
    }

    private func shortcutPressed(_ id: Int) {
        switch id {
        case 0: toggleFromWidgetShortcut()
        case 1...4: quick(s.fastReminderMinutes[id - 1])
        case 5: history()
        case 6: settings()
        case 7: cancelLastReminder()
        default: break
        }
    }

    func quick(_ minutes: Int) {
        let due = Date().addingTimeInterval(Double(minutes) * 60)
        // A global preset is a reminder, not a save of the current editor.
        // Do not reveal a hidden panel, interrupt a drag, or consume a draft.
        let preview = TransientSavePreview.mayPreviewShortcut(
            visible: s.showWidget, pinned: s.pinWidget, editorOpen: s.composerOpen,
            menuOpen: timerMenuOwner != nil, transitionInProgress: statusOpening != nil || statusDismissal != nil
        )
        guard s.create("", due: due, kind: .reminder, keepComposer: true) else { return }
        if preview {
            s.showingSavedPreview = true
            scheduleSavedPreviewHide()
        }
    }

    // MARK: Windows

    func history() {
        missed.clear()
        s.showHistory = true
        appWindows.showHistory()
    }
    func settings() {
        appWindows.showSettings()
        checkNotificationStatus()
    }
    func fitSettingsPage(_ tab: Int) { appWindows.fitSettingsPage(tab) }
    func showWelcome() { appWindows.showWelcome() }
    func finishWelcome() {
        s.prefs.set(true, forKey: "hasCompletedOnboarding")
        appWindows.closeWelcome()
    }
    func openSystemSettings(reminders: Bool) {
        let path = reminders ? "com.apple.preference.security?Privacy_Reminders" : "com.apple.Notifications-Settings.extension"
        if let url = URL(string: "x-apple.systempreferences:" + path) { NSWorkspace.shared.open(url) }
    }

    // MARK: Settings actions

    func shortcut(_ id: Int) -> ShortcutBinding { shortcuts.binding(id) }
    func recordShortcut(_ id: Int) { shortcuts.record(id, in: appWindows.settings) }
    func resetShortcut(_ id: Int) { shortcuts.reset(id) }
    func stopShortcutRecording() { shortcuts.stopRecording() }

    var displays: [WidgetPosition.Display] { WidgetPosition.displays }
    var preferredScreenID: UInt32 { position.preferredDisplay }
    func positionPreview() -> CGPoint { position.fraction }
    func applyPlacement(_ placement: String) { position.apply(placement) }
    func selectWidgetDisplay(_ screen: UInt32) { position.select(display: screen) }
    func savePlacement(screen: UInt32, point: CGPoint) { position.save(display: screen, point: point) }
    func timerMenuEdge() -> Edge { position.menuEdge }

    func checkNotificationStatus() {
        Task { @MainActor in await regularAlerts?.checkStatus() }
    }
    func requestNotifications() {
        Task { @MainActor in await regularAlerts?.requestPermission() }
    }
    func previewSelectedNotification() {
        if s.fullScreen { previewFullscreenAlert(); return }
        Task { @MainActor in await regularAlerts?.sendTest() }
    }
    func setFullScreenAlert(_ fullScreen: Bool) {
        if fullScreen {
            s.fullScreen = true
            refresh()
            return
        }
        Task { @MainActor in
            if await regularAlerts?.enable() == true { refresh() }
        }
    }
    func setAlertDimming(_ value: Double) {
        s.alertDim = value
        alerts.setDimming(value)
    }
    func setFocusPreview(_ playing: Bool) {
        guard s.focusSoundPreview != playing else { return }
        s.focusSoundPreview = playing
        refresh()
    }
    func previewCue(_ cue: CuePlayer.Cue) {
        if cue == .dragTick { cues.previewDrag(); return }
        cues.selectAlternateAlert(s.alternateAlertSound)
        cues.play(cue)
    }

    // MARK: Alerts

    func previewFullscreenAlert() {
        guard !alerts.isShowing else { return }
        alerts.beginPreview(animated: motionEnabled)
        updateWidgetOpacity(occluded: true)
        updateIdleHide()
        if !testing && s.alertSound(for: .reminder) != .silent { previewCue(.reminder) }
    }

    func dismissAlertPreview() {
        guard alerts.previewing else { return }
        alerts.cancelPreview()
        alerts.clear(animated: motionEnabled)
        refresh()
    }

    func clearOverlays(animated: Bool = false) { alerts.clear(animated: animated) }
    func alarmMenuChanged(_ open: Bool, for row: Entry) { alerts.menuChanged(open, for: row) }

    func timeoutOverlay(_ row: Entry) {
        switch row.kind {
        case .reminder:
            // Retire the local alert without marking a linked Apple reminder
            // complete when the user never acknowledged it.
            missed.add(row)
            s.finish(row, mirrorToReminders: false)
        case .task:
            // Hiding the alert is not an explicit user confirmation of work done.
            dismissedAlerts[row.id] = row.dueAt
            refresh()
        }
    }

    private func handleNotification(_ id: UUID, action: SystemNotifications.Action) {
        if case .open = action { showComposer(editing: false); return }
        guard let row = s.timeline.pending.first(where: { $0.id == id }) else { return }
        switch action {
        case .open: break
        case .complete: s.finish(row)
        case .snooze(let minutes): s.extend(row, by: minutes)
        }
    }

    // MARK: Refresh

    func scheduleTick() {
        let now = Date()
        let next: (delay: TimeInterval, atDeadline: Bool)
        if let entry = s.timeline.statusEntry, !entry.alerted {
            next = StatusCountdown.next(now: now, dueAt: entry.dueAt)
        } else if s.composerOpen && s.showWidget {
            next = (10, false) // The editor shows the time a new timer would end.
        } else {
            tickClock?.invalidate()
            tickClock = nil
            return
        }
        let target = now.addingTimeInterval(next.delay)
        // Keep any already scheduled earlier refresh that cannot cross a new deadline.
        if let tickClock, tickClock.isValid,
           tickClock.fireDate.addingTimeInterval(next.atDeadline ? tickClock.tolerance : 0) <= target { return }
        tickClock?.invalidate()
        let clock = Timer(fire: target, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tickClock = nil
                self.eventWatcher.noticeSleep()
                self.s.tick()
                self.eventReminders.retrySave()
                // A persistence error can bypass TimerState's onChange callback.
                self.scheduleTick()
            }
        }
        clock.tolerance = next.atDeadline ? 0 : min(0.1, next.delay * 0.1)
        tickClock = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    /// The app has no visible window, so macOS would slow its clocks down and alerts would come late.
    private func keepClocksRunning(_ needed: Bool) {
        if needed && activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "A timer is running")
        } else if !needed, let held = activity {
            ProcessInfo.processInfo.endActivity(held)
            activity = nil
        }
    }

    func refresh() {
        scheduleTick()
        // Each read of the timeline walks and sorts every stored row, history included, so take one per refresh.
        let active = s.timeline.active
        let running = active.filter { !$0.alerted }
        let due = active.filter(\.alerted), held = heldBack(due)
        let pending = due.filter { !held.contains($0.id) }
        keepClocksRunning(!running.isEmpty)
        if !testing {
            cues.selectAlternateAlert(s.alternateAlertSound)
            let timedTask = running.contains { $0.kind == .task }
            cues.updateFocus(s.focusSoundPreview || (s.focusMode && s.focusSoundsEnabled && timedTask) ? s.focusTrack : .off)
        }
        let dueDates = Dictionary(pending.map { ($0.id, $0.dueAt) }, uniquingKeysWith: { _, newest in newest })
        let newlyDue = dueDates.contains { knownDueDates[$0.key] != $0.value }
        knownDueDates = dueDates
        if newlyDue {
            if s.fullScreen { bounceAfterAlert = true }
            else { bounceWidgetIfVisible() }
        }
        let hasEntries = !s.activeWidgetRings.isEmpty
        let becameEmpty = trayHadEntries && !hasEntries
        trayHadEntries = hasEntries
        if becameEmpty && s.showWidget && !s.composerOpen && entryVisibility.mayHideEmptyTray {
            dismissTransientWidget()
        }
        showStatus()
        layoutWidget()
        func stillDue(_ alert: (key: UUID, value: Date)) -> Bool { due.contains { $0.id == alert.key && $0.dueAt == alert.value } }
        dismissedAlerts = dismissedAlerts.filter(stillDue)
        soundedAlerts = soundedAlerts.filter(stillDue)
        regularAlerts?.refresh(due, seen: held.union(dismissedAlerts.keys))
        showNextAlert(pending)
    }

    /// Timers left from an earlier event, whose next one is on its way and starts them again.
    /// They stay quiet until it has come.
    private func heldBack(_ due: [Entry]) -> Set<UUID> {
        let now = Date()
        let held = Set(due.map(\.id).filter { id in
            guard let row = eventReminders.reminder(startedBy: id) else { return false }
            return eventWatcher.expects(row.trigger.event) && eventReminders.starts(row, at: now)
        })
        if !held.isSubset(of: heldAlerts) { eventWatcher.recheck() }
        heldAlerts = held
        return held
    }

    private func showStatus() {
        guard let button = bar?.button else { return }
        let row = s.timeline.statusEntry
        let stamp = row.map { $0.alerted ? "Due" : StatusCountdown.label(now: s.now, dueAt: $0.dueAt) } ?? ""
        trayLabel.show(stamp, entryID: row?.id, missed: missed.rows.count, on: button, animated: motionEnabled)
        button.toolTip = missed.rows.first.map { "Missed: \($0.title)" } ?? row?.title ?? "Tockpin"
    }

    // MARK: Missed reminders

    private func connectMissedPopover() {
        missedPopover.onSnooze = { [weak self] row, minutes in self?.snoozeMissed(row, minutes: minutes) }
        missedPopover.onDone = { [weak self] row in self?.completeMissed(row) }
        missedPopover.onHistory = { [weak self] in self?.history() }
        missedPopover.onSeen = { [weak self] rows in self?.missed.remove(Set(rows.map(\.id))) }
    }

    /// Returns whether a click on the menu-bar icon was about missed reminders.
    func showMissedReminders() -> Bool {
        guard !missedPopover.isShown else { missedPopover.close(); return true }
        guard !missedPopover.justClosed else { return true }
        guard !missed.rows.isEmpty, !alerts.isShowing, let button = bar.button else { return false }
        // Ones deleted from History since then are gone here too.
        missed.remove(Set(missed.rows.map(\.id).filter { s.timeline.entry($0) == nil }))
        guard !missed.rows.isEmpty else { return false }
        if s.showWidget && !s.pinWidget { dismissTransientWidget() }
        missedPopover.show(missed.rows, under: button, animated: motionEnabled)
        return true
    }
    func snoozeMissed(_ row: Entry, minutes: Int) {
        if s.remindAgain(row, in: minutes) { missed.remove([row.id]) }
    }
    func completeMissed(_ row: Entry) {
        missed.remove([row.id])
        // It already ended here. A linked Apple reminder was left open because nobody had answered.
        if s.sync { s.syncEntry(row.id, mayCreate: false) }
    }

    private func showNextAlert(_ pending: [Entry]) {
        let candidate = pending.first {
            dismissedAlerts[$0.id] != $0.dueAt && (regularAlerts?.needsFullScreen($0.id) ?? s.fullScreen)
        }
        if alerts.previewing {
            guard candidate != nil else { updateIdleHide(); return }
            alerts.cancelPreview()
        }
        updateWidgetOpacity(occluded: candidate != nil)
        updateIdleHide()
        guard candidate?.id != displayed else { return }
        guard let row = candidate else { alerts.clear(animated: motionEnabled); return }
        if s.sound && !testing && (row.kind == .reminder || s.taskAlertSound) && soundedAlerts[row.id] != row.dueAt {
            cues.play(row.kind == .reminder ? .reminder : .task)
        }
        soundedAlerts[row.id] = row.dueAt
        alerts.show(row, animated: motionEnabled)
    }
}
