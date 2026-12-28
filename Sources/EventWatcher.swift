import AppKit

/// Watches for the Mac events a reminder can start from. None of this needs a macOS permission.
@MainActor final class EventWatcher: NSObject {
    var onEvent: (MacEvent) -> Void = { _ in }
    /// How long an app gets to come forward before it counts as opened.
    private let appSettling = 1.0
    private(set) var tracker = ReturnTracker(locked: false)
    private var openApps = OpenApps(ids: [])
    private var observers: [Any] = []

    /// `startedUp`: this is the first launch since the Mac was turned on.
    func start(startedUp: Bool) {
        let session = Self.session
        tracker = ReturnTracker(locked: session.locked, switchedAway: !session.onScreen)

        let workspace = NSWorkspace.shared
        for (name, change) in [(NSWorkspace.didWakeNotification, ReturnTracker.Change.woke),
                               (NSWorkspace.screensDidSleepNotification, .displaysSlept),
                               (NSWorkspace.screensDidWakeNotification, .displaysWoke),
                               (NSWorkspace.sessionDidResignActiveNotification, .switchedAway),
                               (NSWorkspace.sessionDidBecomeActiveNotification, .switchedBack)] {
            observers.append(workspace.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.note(change) }
            })
        }
        for (name, action) in [("com.apple.screenIsLocked", #selector(screenLocked)), ("com.apple.screenIsUnlocked", #selector(screenUnlocked))] {
            DistributedNotificationCenter.default().addObserver(self, selector: action, name: Notification.Name(name),
                                                                object: nil, suspensionBehavior: .deliverImmediately)
        }
        // didLaunchApplicationNotification leaves out menu-bar apps, so Apple points to this list instead.
        openApps = OpenApps(ids: Self.runningApps)
        observers.append(workspace.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.appsChanged(Self.runningApps) } }
        })
        if startedUp { note(.startedUp) }
    }

    @objc private func screenLocked() { note(.locked) }
    @objc private func screenUnlocked() { note(.unlocked) }

    func note(_ change: ReturnTracker.Change) { report(tracker.note(change, at: Self.clock)) }

    func appsChanged(_ running: Set<String>) {
        let opened = openApps.update(running)
        guard !opened.isEmpty else { return }
        // The list changes before the app comes forward, and the alert would lose the keyboard to it.
        after(appSettling) { $0.report(opened.map { .openedApp(id: $0) }) }
    }

    private func report(_ events: [MacEvent]) {
        if let time = tracker.settlesAt {
            after(time - Self.clock) { watcher in
                // Something else may have settled it, or asked for more time.
                if let time = watcher.tracker.settlesAt, Self.clock >= time - 0.01 { watcher.settle() }
            }
        }
        events.forEach(onEvent)
    }

    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor (EventWatcher) -> Void) {
        // Without a visible window macOS may hold the clock back for much longer than this.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Something happened on this Mac")
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds)) { [weak self] in
            ProcessInfo.processInfo.endActivity(activity)
            MainActor.assumeIsolated { if let self { body(self) } }
        }
    }

    private func settle() {
        report(tracker.settle(locked: Self.session.locked, displaysAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0, at: Self.clock))
    }

    // MARK: Reading the Mac

    private static var runningApps: Set<String> { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }

    /// Keeps counting while the Mac sleeps, and doesn't move when the time is set.
    private static var clock: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    /// The lock key is only there while the screen is locked.
    private static var session: (locked: Bool, onScreen: Bool) {
        let state = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return (state["CGSSessionScreenIsLocked"] as? Bool ?? false, state["kCGSSessionOnConsoleKey"] as? Bool ?? true)
    }

    /// Whether the Mac was turned on since the last time this was asked. The first time, nobody can tell.
    static func startedUp(_ prefs: UserDefaults) -> Bool {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return false }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return false }
        return startedUp(String(cString: bytes), prefs)
    }
    static func startedUp(_ session: String, _ prefs: UserDefaults) -> Bool {
        let last = prefs.string(forKey: "bootSession")
        if last != session { prefs.set(session, forKey: "bootSession") }
        return last != nil && last != session
    }
}

extension TimerState {
    /// Starts a timer for a reminder whose event just came, and nothing else: what is being typed stays.
    /// One that is due already is marked so at once, and the widget never shows it as running. Its alert comes
    /// with the next refresh. A full disk doesn't stop it: the next save includes it.
    func startAutomatic(_ reminder: EventReminder, due: Date) -> UUID? {
        let startedAt = Date(), last = reminder.lastTimer
        // An Apple reminder that nobody has ticked off moves to the new timer, or each start would leave one more.
        let link = sync ? last.flatMap { timeline.entry($0)?.reminderID } : nil
        let handsOver = link.map(isOpenInReminders) == true
        var item: Entry?
        change(notify: false, keep: true) {
            let new = $0.startAutomatic(reminder.title, reminder.kind, due: due, replacing: last, now: startedAt)
            if handsOver, let last { $0.moveSyncID(from: last, to: new.id) }
            item = new
        }
        guard let id = item?.id, timeline.running.contains(where: { $0.id == id }) else {
            error = "The timer was not started. \(error ?? "")"
            return nil
        }
        now = startedAt
        if sync { syncEntry(id, mayCreate: true) }
        return id
    }
}
