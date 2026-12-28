import AppKit
import IOKit.ps
import IOKit.pwr_mgt

/// Watches for the Mac events a reminder can start from. None of this needs a macOS permission.
/// `ReturnTracker`, `OpenApps` and `Connections` decide; this only reads the Mac and keeps the time.
@MainActor final class EventWatcher: NSObject {
    /// The event, and how long the person had been away if it ended an absence.
    var onEvent: (MacEvent, TimeInterval?) -> Void = { _, _ in }
    /// Replaced in the in-app checks.
    var mac = MacReadings()
    /// How long an app gets to come forward before it counts as opened, and new screens and chargers to settle.
    private let appSettling = 1.0, deviceSettling = 2.0
    private(set) var tracker = ReturnTracker(locked: false)
    private var openApps = OpenApps(ids: [])
    private var displays = Connections(known: [])
    private var charger = Connections(known: [])
    private var someoneWasHere = true
    private var watching = false
    /// The Mac is shutting down or logging out until then, so apps don't quit because of the person.
    private var closingUntil = -Double.infinity
    private var lookTimer: Timer?
    private var activity: NSObjectProtocol?
    private var observers: [Any] = []

    /// `startedUp`: this is the first launch since the Mac was turned on.
    func start(startedUp: Bool) {
        begin()
        let workspace = NSWorkspace.shared
        for (name, change) in [(NSWorkspace.willSleepNotification, ReturnTracker.Change.goingToSleep),
                               (NSWorkspace.didWakeNotification, .woke),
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
        observers.append(workspace.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { self.closingUntil = self.mac.clock() + 60 } }
        })
        // didLaunchApplicationNotification leaves out menu-bar apps, so Apple points to this list instead.
        observers.append(workspace.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.appsChanged() } }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.devicesChanged() }
        })
        // Tells only when the Mac changes between charger and battery, not at every percent.
        if let source = IOPSCreateLimitedPowerNotification({ context in
            guard let context else { return }
            let watcher = Unmanaged<EventWatcher>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.devicesChanged() }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            powerSource = source
        }
        if startedUp { note(.startedUp) }
    }
    private var powerSource: CFRunLoopSource?
    deinit { if let powerSource { CFRunLoopSourceInvalidate(powerSource) } }

    /// Takes the Mac as it is, so nothing that is already so counts as an event.
    func begin() {
        watching = true
        let session = mac.session(), now = mac.clock()
        let (listening, shortestBreak) = (tracker.listening, tracker.shortestBreak)
        tracker = ReturnTracker(locked: session.locked, switchedAway: !session.onScreen, displaysAsleep: mac.displaysAsleep(), at: now)
        tracker.listening = listening; tracker.shortestBreak = shortestBreak
        openApps = OpenApps(ids: mac.apps())
        displays = Connections(known: mac.displays())
        charger = Connections(known: mac.charger())
        someoneWasHere = tracker.someoneIsHere
        scheduleLook()
    }

    /// For the in-app checks, which begin without `start`.
    func end() { watching = false; mac = MacReadings(); scheduleLook() }

    /// Nothing is looked for that no reminder waits for.
    func listen(for reminders: [EventReminder]) {
        let rows = reminders.filter(\.isOn)
        let shortestBreak = rows.filter { $0.trigger == .comesBack }.map { Double($0.minAway ?? EventReminder.usualBreak) * 60 }.min()
        guard tracker.listening == rows.isEmpty || tracker.shortestBreak != shortestBreak else { return }
        tracker.listening = !rows.isEmpty; tracker.shortestBreak = shortestBreak
        if watching { look() }
    }

    @objc private func screenLocked() { note(.locked) }
    @objc private func screenUnlocked() { note(.unlocked) }

    func note(_ change: ReturnTracker.Change) { report(tracker.note(change, mac.presence(), at: mac.clock())) }

    /// Reads what no notification tells.
    func look() {
        report(tracker.look(locked: mac.session().locked, displaysAsleep: mac.displaysAsleep(), mac.presence(), at: mac.clock()))
    }

    /// The list changes before the app comes forward, and the alert would lose the keyboard to it.
    func appsChanged() { after(appSettling) { $0.compareApps() } }
    func devicesChanged() { after(deviceSettling) { $0.compareDevices() } }

    // While nobody can see it, changes wait. What was undone by the time somebody is back never happened.
    private func compareApps() {
        guard tracker.someoneIsHere else { return }
        let now = mac.clock(), change = openApps.update(mac.apps(), at: now)
        if let time = openApps.settlesAt { after(time - now) { $0.compareApps() } }
        guard now >= closingUntil else { return }
        change.quit.sorted().forEach { onEvent(.quitApp(id: $0), nil) }
        change.opened.sorted().forEach { onEvent(.openedApp(id: $0), nil) }
    }
    private func compareDevices() {
        guard tracker.someoneIsHere else { return }
        if !displays.update(mac.displays(), at: mac.clock()).isEmpty { onEvent(.connectedDisplay, nil) }
        if !charger.update(mac.charger(), at: mac.clock()).isEmpty { onEvent(.pluggedIn, nil) }
    }

    private func report(_ events: [NoticedEvent]) {
        scheduleLook()
        events.forEach { onEvent($0.event, $0.away) }
        let someoneIsHere = tracker.someoneIsHere
        if someoneIsHere && !someoneWasHere { compareApps(); compareDevices() }
        someoneWasHere = someoneIsHere
    }

    var isLooking: Bool { lookTimer != nil }
    private func scheduleLook() {
        lookTimer?.invalidate(); lookTimer = nil
        let now = mac.clock(), delay = watching ? tracker.nextLook(after: now).map { max(0, $0 - now) } : nil
        // Without a visible window macOS may hold a short timer back for much longer than this.
        if let delay, delay < ReturnTracker.breakLooks {
            if activity == nil { activity = Self.beginActivity() }
        } else if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity = nil }
        guard let delay else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = delay > ReturnTracker.settling ? delay / 4 : 0
        RunLoop.main.add(timer, forMode: .common)
        lookTimer = timer
    }

    private static func beginActivity() -> NSObjectProtocol {
        ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Something happened on this Mac")
    }
    private func after(_ seconds: TimeInterval, _ body: @escaping @MainActor (EventWatcher) -> Void) {
        let activity = Self.beginActivity()
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds)) { [weak self] in
            ProcessInfo.processInfo.endActivity(activity)
            MainActor.assumeIsolated { if let self { body(self) } }
        }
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

/// Reads the Mac's state, without any permission.
struct MacReadings {
    /// Keeps counting while the Mac sleeps, and doesn't move when the time is set.
    var clock: () -> TimeInterval = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9 }
    var apps: () -> Set<String> = { Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)) }
    var displaysAsleep: () -> Bool = { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    /// The lock key is only there while the screen is locked.
    var session: () -> (locked: Bool, onScreen: Bool) = {
        let state = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        return (state["CGSSessionScreenIsLocked"] as? Bool ?? false, state["kCGSSessionOnConsoleKey"] as? Bool ?? true)
    }
    var presence: () -> Presence = {
        // This tells how long ago an event was, not what it was, so macOS asks nobody's leave.
        func idle(_ type: CGEventType) -> TimeInterval { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type) }
        var time = idle(CGEventType(rawValue: ~0)!)
        // Any event also counts the ones macOS makes up when something lights the display.
        if time < 60 { time = MacReadings.touches.map(idle).min() ?? time }
        return Presence(idle: time, watching: time > 30 && MacReadings.displayKeptAwake)
    }
    private static let touches: [CGEventType] = [.mouseMoved, .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown,
                                                 .leftMouseDragged, .scrollWheel, .tabletPointer]
    /// The external displays. The built-in one also comes and goes with the lid, and macOS makes one up while there is none.
    var displays: () -> Set<String> = {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return [] }
        let unknownVendor: UInt32 = 0x756e_6b6e
        return Set(ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayVendorNumber($0) != unknownVendor }.compactMap {
            CGDisplayCreateUUIDFromDisplayID($0).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        })
    }
    /// Empty on battery, and always on a Mac without one: a power cut that ends isn't somebody plugging it in.
    var charger: () -> Set<String> = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        let hasBattery = list.contains {
            (IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any])?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
        return hasBattery && IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPSACPowerValue ? ["charger"] : []
    }

    /// Whether an app keeps the display awake. `caffeinate`, which other keep-awake apps also use, does it for nobody in particular.
    static var displayKeptAwake: Bool {
        var found: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&found) == kIOReturnSuccess,
              let processes = found?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return processes.values.joined().contains {
            [kIOPMAssertPreventUserIdleDisplaySleep, kIOPMAssertionTypeNoDisplaySleep].contains($0[kIOPMAssertionTypeKey] as? String) &&
            $0[kIOPMAssertionLevelKey] as? Int != kIOPMAssertionLevelOff && $0["Process Name"] as? String != "caffeinate"
        }
    }
}

extension TimerState {
    /// Starts a timer for a reminder whose event just came, and nothing else: what is being typed stays.
    /// One that is due already goes straight to its alert, so the widget never shows it as running.
    func startAutomatic(_ reminder: EventReminder, due: Date) -> UUID? {
        let startedAt = Date()
        var item: Entry?
        change(notify: false) {
            item = $0.add(reminder.title, reminder.kind, due: due, now: startedAt)
            if due <= startedAt { $0.reconcile(at: startedAt) }
        }
        guard let id = item?.id, timeline.running.contains(where: { $0.id == id }) else {
            error = "The timer was not started. \(error ?? "")"
            return nil
        }
        now = startedAt
        if sync { syncEntry(id, mayCreate: true) }
        onChange?()
        return id
    }
}
