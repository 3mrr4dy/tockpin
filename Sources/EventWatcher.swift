import AppKit
import Security

/// Watches for the Mac events a reminder can start from. None of this needs a macOS permission.
@MainActor final class EventWatcher: NSObject {
    var onEvent: (MacEvent) -> Void = { _ in }
    /// What `expects` answers may have changed.
    var onChange: () -> Void = {}
    /// The Mac's real state. In-app checks put their own in its place.
    var read = { State.current }
    struct State {
        var locked = false, onScreen = true, displaysAsleep = false
    }
    /// How long an app gets to come forward before it counts as opened.
    private let appSettling = 1.0
    /// How long macOS takes to open the apps that open at login.
    private static let loginTime = 30.0
    /// What was launched this recently when Tockpin opens at login was opened by the login too.
    private static let sameLogin = 180.0
    private var loginEnds = -Double.infinity
    private var opening = Set<String>()
    private var timeAsleep = EventWatcher.asleep
    /// The last sleep was noticed before macOS said that the Mac woke.
    private var wakeNoticed = false
    private(set) var tracker = ReturnTracker(locked: false)
    private var openApps = OpenApps(ids: [])
    private var observers: [Any] = []

    /// `startedUp`: this is the first launch since the Mac was turned on. `loggedIn`: since this person logged in.
    func start(startedUp: Bool, loggedIn: Bool) {
        let state = read()
        tracker = ReturnTracker(locked: state.locked, switchedAway: !state.onScreen)
        timeAsleep = Self.asleep

        let workspace = NSWorkspace.shared
        // The app itself passes on that the Mac woke, before it looks at which timers are due.
        for (name, change) in [(NSWorkspace.screensDidSleepNotification, ReturnTracker.Change.displaysSlept),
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
        let running = NSWorkspace.shared.runningApplications
        openApps = OpenApps(ids: Set((loggedIn ? running.filter { !Self.openedByLogin($0.launchDate) } : running).compactMap(\.bundleIdentifier)))
        observers.append(workspace.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.appsChanged(Self.runningApps) } }
        })
        if loggedIn {
            loginEnds = Self.clock + Self.loginTime
            after(Self.loginTime) { $0.onChange() }
            appsChanged(Self.runningApps)
        }
        if startedUp { note(.startedUp) }
    }
    func stop() {
        for observer in observers where !(observer is NSKeyValueObservation) { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        DistributedNotificationCenter.default().removeObserver(self)
        tracker = ReturnTracker(locked: false)
        loginEnds = -Double.infinity
    }
    static func openedByLogin(_ launch: Date?, now: Date = Date()) -> Bool {
        launch.map { now.timeIntervalSince($0) < sameLogin } ?? true
    }

    @objc private func screenLocked() { note(.locked) }
    @objc private func screenUnlocked() { note(.unlocked) }

    func note(_ change: ReturnTracker.Change) {
        guard change == .woke else {
            noticeSleep()
            return report(tracker.note(change, at: Self.clock))
        }
        let counted = wakeNoticed && Self.asleep - timeAsleep <= 1
        wakeNoticed = false; timeAsleep = Self.asleep
        if !counted { report(tracker.note(.woke, at: Self.clock)) }
    }
    /// A clock of ours, or another notification, can come before macOS says that the Mac woke.
    func noticeSleep() {
        guard Self.asleep - timeAsleep > 1 else { return }
        wakeNoticed = true; timeAsleep = Self.asleep
        report(tracker.note(.woke, at: Self.clock))
    }

    func appsChanged(_ running: Set<String>) {
        let opened = openApps.update(running, at: Self.clock)
        guard !opened.isEmpty else { return }
        opening.formUnion(opened)
        // The list changes before the app comes forward.
        after(appSettling) {
            $0.opening.subtract(opened)
            $0.report(opened.map { .openedApp(id: $0) })
        }
        onChange()
    }

    /// Whether this event is on its way: it will come when the person is back, or within seconds.
    func expects(_ event: MacEvent) -> Bool {
        if case .openedApp(let id) = event { return opening.contains(id) || (Self.clock < loginEnds && !openApps.ids.contains(id)) }
        return tracker.expects(event, at: Self.clock)
    }
    /// Reads the Mac's state soon, in case a notification never came.
    func recheck(then: @escaping @MainActor (State) -> Void = { _ in }) {
        after(ReturnTracker.settling) {
            if $0.tracker.settlesAt == nil { $0.settle() }
            then($0.read())
        }
    }

    private func report(_ events: [MacEvent]) {
        if let time = tracker.settlesAt {
            after(time - Self.clock) { watcher in
                // Something else may have settled it, or asked for more time.
                if let time = watcher.tracker.settlesAt, Self.clock >= time - 0.01 { watcher.settle() }
            }
        }
        events.forEach(onEvent)
        onChange()
    }

    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor (EventWatcher) -> Void) {
        // Without a visible window macOS may hold the clock back for much longer than this.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Something happened on this Mac")
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds)) { [weak self] in
            ProcessInfo.processInfo.endActivity(activity)
            MainActor.assumeIsolated {
                guard let self else { return }
                self.noticeSleep()
                body(self)
            }
        }
    }

    private func settle() {
        let state = read()
        report(tracker.settle(locked: state.locked, displaysAsleep: state.displaysAsleep, at: Self.clock))
    }

    // MARK: Reading the Mac

    private static var runningApps: Set<String> { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }

    /// Keeps counting while the Mac sleeps, and doesn't move when the time is set.
    private static var clock: TimeInterval { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }

    /// How long the Mac slept since it was turned on.
    private static var asleep: TimeInterval { clock - Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }

    private static var bootSession: String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
    /// Whether the Mac was turned on, and whether this person logged in, since the last time this was asked.
    /// The first time, nobody can tell.
    static func firstLaunch(_ prefs: UserDefaults) -> (startedUp: Bool, loggedIn: Bool) {
        guard let boot = bootSession else { return (false, false) }
        var login = SecuritySessionId(), attributes = SessionAttributeBits()
        let known = SessionGetInfo(callerSecuritySession, &login, &attributes) == errSecSuccess
        return (isNew(boot, "bootSession", prefs), known && isNew("\(boot) \(login)", "loginSession", prefs))
    }
    static func isNew(_ session: String, _ key: String, _ prefs: UserDefaults) -> Bool {
        let last = prefs.string(forKey: key)
        if last != session { prefs.set(session, forKey: key) }
        return last != nil && last != session
    }
}

extension EventWatcher.State {
    static var current: Self {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        // The lock key is only there while the screen is locked.
        return Self(locked: session["CGSSessionScreenIsLocked"] as? Bool ?? false,
                    onScreen: session["kCGSSessionOnConsoleKey"] as? Bool ?? true,
                    displaysAsleep: CGDisplayIsAsleep(CGMainDisplayID()) != 0)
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
        let takesLink = link.map(isOpenInReminders) == true
        var item: Entry?
        change(notify: false, keep: true) {
            item = $0.startAutomatic(reminder.title, reminder.kind, due: due, replacing: last, takesSyncID: takesLink, now: startedAt)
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
