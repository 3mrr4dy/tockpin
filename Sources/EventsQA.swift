import AppKit
import IOKit.ps
import IOKit.pwr_mgt

extension Desktop {
    /// Run by runSmoke, with no timers active.
    func runEventSmoke(_ check: (Bool, String) -> Void) {
        if ProcessInfo.processInfo.environment["CI"] != nil { liveProbe(); exit(0) }
        let app = "com.example.qa"
        let now = EventReminder(title: "QA right away", trigger: .opensApp(id: app, name: "QA"))
        let later = EventReminder(title: "QA later", trigger: .startsUp, delay: 30, kind: .task)
        eventReminders.save(now)
        eventReminders.save(later)
        func active(_ title: String) -> [Entry] { s.timeline.active.filter { $0.title == title } }

        let mac = PretendMac()
        eventWatcher.mac = mac.readings
        eventWatcher.begin()
        defer { eventWatcher.end() }
        /// Waits as long as the watcher does, and tells which events came.
        func events(within seconds: Double = 6, until wanted: MacEvent? = nil, _ change: () -> Void) -> [MacEvent] {
            var seen: [MacEvent] = []
            let forward = eventWatcher.onEvent, asked = Date()
            eventWatcher.onEvent = { seen.append($0); forward($0, $1) }
            change()
            while Date().timeIntervalSince(asked) < seconds && !(wanted.map(seen.contains) ?? false) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            eventWatcher.onEvent = forward
            return seen
        }
        func openApp() {
            check(events(until: .openedApp(id: app)) { mac.apps = [app]; eventWatcher.appsChanged() } == [.openedApp(id: app)],
                  "an app that opens is noticed")
        }
        func quitApp() {
            check(events(until: .quitApp(id: app)) { mac.apps = []; eventWatcher.appsChanged() } == [.quitApp(id: app)],
                  "an app that quits is noticed")
        }

        let key = NSApp.keyWindow
        openApp()
        let first = active("QA right away")
        check(first.count == 1 && first.first?.alerted == true && displayed == first.first?.id && !overlays.isEmpty,
              "a right-away reminder alerts without waiting for the next tick")
        check(!widget.isVisible && !s.showWidget && NSApp.keyWindow === key, "an automatic reminder leaves the widget and the keyboard alone")
        quitApp()
        openApp()
        check(active("QA right away").count == 1, "the event does nothing while its alert waits")
        first.forEach { s.finish($0) }
        check(overlays.isEmpty, "answering an automatic reminder closes its alert")
        eventReminders.delete(now.id)

        showComposer(editing: false)
        s.draftTitle = "Half typed"; s.draftTime = "42"
        eventReminders.save(EventReminder(title: "QA over a draft", trigger: .wakes))
        let frame = widget.frame
        eventWatcher.onEvent(.woke, nil)
        let interrupting = active("QA over a draft")
        check(displayed != nil && displayed == interrupting.first?.id && widget.frame == frame,
              "an automatic alert doesn't move the open widget")
        interrupting.forEach { s.finish($0) }
        let start = Date()
        eventWatcher.onEvent(.startedUp, nil)
        let running = active("QA later")
        check(running.count == 1 && running.first.map { !$0.alerted && $0.kind == .task && abs($0.dueAt.timeIntervalSince(start) - 1800) < 1 } == true &&
              overlays.isEmpty, "a delayed reminder starts a timer for its time")
        check(s.composerOpen && s.draftTitle == "Half typed" && s.draftTime == "42" && widget.isVisible,
              "automatic reminders keep what is being typed")
        eventWatcher.onEvent(.startedUp, nil)
        check(active("QA later").map(\.id) == running.map(\.id), "a second event while the timer runs starts nothing")
        running.forEach { s.finish($0, cancel: true) }
        setComposer(false)
        setWidget(false, animated: false)
        for row in eventReminders.rows { eventReminders.delete(row.id) }

        eventReminders.save(EventReminder(title: "QA while open", trigger: .opensApp(id: app, name: "QA"), delay: 30, cancelsOnQuit: true))
        eventReminders.save(EventReminder(title: "QA after quitting", trigger: .quitsApp(id: app, name: "QA")))
        quitApp()
        active("QA after quitting").forEach { s.finish($0) }
        openApp()
        let whileOpen = active("QA while open")
        quitApp()
        check(whileOpen.count == 1 && active("QA while open").isEmpty &&
              s.timeline.history.first { $0.id == whileOpen.first?.id }?.cancelled == true && active("QA after quitting").count == 1,
              "quitting an app cancels the timer it started and starts its own reminder")
        for row in s.timeline.active { s.finish(row, cancel: true) }
        for row in eventReminders.rows { eventReminders.delete(row.id) }
        check(!eventWatcher.isLooking, "nothing is looked for without reminders")

        eventReminders.save(EventReminder(title: "QA back", trigger: .comesBack, minAway: 15))
        eventReminders.save(EventReminder(title: "QA woke", trigger: .wakes, minAway: 60))
        check(eventWatcher.isLooking, "a reminder for coming back has the watcher look for breaks")
        mac.pass(18 * 60, watching: true); eventWatcher.look()
        mac.pass(60); eventWatcher.look()
        mac.touch(); eventWatcher.look()
        check(active("QA back").isEmpty, "watching something without touching the Mac isn't a break")
        mac.pass(20 * 60); eventWatcher.look()
        check(active("QA back").isEmpty, "a break starts nothing while it lasts")
        mac.touch(); eventWatcher.look()
        check(active("QA back").count == 1 && overlays.count > 0, "coming back after a break shows its reminder")
        active("QA back").forEach { s.finish($0) }

        mac.locked = true; eventWatcher.note(.locked); eventWatcher.note(.goingToSleep)
        mac.pass(8 * 3600)
        eventWatcher.note(.woke); mac.pass(3); eventWatcher.look()
        mac.displays = ["qa"]; mac.charger = ["charger"]
        eventReminders.save(EventReminder(title: "QA display", trigger: .connectsDisplay))
        eventReminders.save(EventReminder(title: "QA charger", trigger: .plugsIn))
        check(events(within: 3) { eventWatcher.devicesChanged() }.isEmpty && s.timeline.active.isEmpty, "nothing starts behind the lock screen")
        mac.locked = false; mac.touch()
        check(events(within: 0) { eventWatcher.note(.unlocked) } == [.woke, .unlocked, .cameBack, .connectedDisplay, .pluggedIn] &&
              Set(s.timeline.active.map(\.title)) == ["QA back", "QA woke", "QA display", "QA charger"] && s.timeline.active.count == 4,
              "one return starts each reminder once, in order")
        for row in s.timeline.active { s.finish(row, cancel: true) }
        mac.pass(60)
        check(events(within: 3) { mac.displays = []; mac.charger = []; eventWatcher.devicesChanged() }.isEmpty &&
              events(within: 3) { mac.displays = ["qa"]; mac.charger = ["charger"]; eventWatcher.devicesChanged() }.isEmpty,
              "a display or charger that drops out for a moment isn't connected again")
        for row in eventReminders.rows { eventReminders.delete(row.id) }
        check(!eventWatcher.isLooking && overlays.isEmpty, "the watcher stops looking once its reminders are gone")

        let last = s.prefs.string(forKey: "bootSession")
        s.prefs.removeObject(forKey: "bootSession")
        check(!EventWatcher.startedUp("a", s.prefs) && !EventWatcher.startedUp("a", s.prefs) && EventWatcher.startedUp("b", s.prefs) &&
              !EventWatcher.startedUp("b", s.prefs), "only the first launch after the Mac started counts as turning it on")
        check(!EventWatcher.startedUp(s.prefs) || s.prefs.string(forKey: "bootSession")?.count == 36, "the Mac's start can be read")
        s.prefs.set(last, forKey: "bootSession")
    }
}

/// A Mac whose time, apps and devices the checks set.
@MainActor private final class PretendMac {
    var apps: Set<String> = [], displays: Set<String> = [], charger: Set<String> = [], locked = false
    private var passed = 0.0, touched = 0.0, watching = false
    private let real = MacReadings()
    private var clock: TimeInterval { real.clock() + passed }

    var readings: MacReadings {
        touch()
        return MacReadings(clock: { self.clock }, apps: { self.apps }, displaysAsleep: { false }, session: { (self.locked, true) },
                           presence: { Presence(idle: self.clock - self.touched, watching: self.watching) },
                           displays: { self.displays }, charger: { self.charger })
    }
    func pass(_ seconds: TimeInterval, watching: Bool = false) { passed += seconds; self.watching = watching }
    func touch() { touched = clock; watching = false }
}

@_silgen_name("TockpinQADisplay") func qaDisplay(_ on: Bool) -> UInt32
extension Desktop {
    func liveProbe() {
        setbuf(stdout, nil)
        let w = EventWatcher(), t0 = Date(), m = MacReadings()
        func idle() -> Double { m.presence().idle }
        func log(_ x: String) { print("LIVE \(String(format: "%.2f", Date().timeIntervalSince(t0))) \(x) | idle=\(String(format: "%.1f", idle())) awake=\(MacReadings.displayKeptAwake) here=\(w.tracker.someoneIsHere) locked=\(w.tracker.locked) looking=\(w.isLooking)") }
        w.onEvent = { log("EVENT \($0) away=\($1.map { String(Int($0)) } ?? "nil")") }
        func run(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
        func sh(_ c: String) { log("$ " + c); let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", c]; try? p.run() }
        func touch() {
            sh("osascript -e 'tell application \"System Events\" to key code 63'"); run(1.5); log("after osascript key")
        }
        func assertions() { var f: Unmanaged<CFDictionary>?; IOPMCopyAssertionsStatus(&f); log("levels \(f!.takeRetainedValue() as! [String: Int])") }
        assertions(); sh("pmset -g assertions; pmset -g ps; pmset -g | grep -i displaysleep"); run(2)
        let info = IOPSCopyPowerSourcesInfo()!.takeRetainedValue()
        log("sources \((IOPSCopyPowerSourcesList(info)!.takeRetainedValue() as [CFTypeRef]).count) providing \(IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? ?? "nil") charger \(m.charger())")
        log("displays \(m.displays()) builtin/vendor \(CGDisplayIsBuiltin(CGMainDisplayID())) \(String(CGDisplayVendorNumber(CGMainDisplayID()), radix: 16))")
        for (name, body) in [("idle", { _ = idle() }), ("assertions", { _ = MacReadings.displayKeptAwake }), ("session", { _ = m.session() }), ("apps", { _ = m.apps() }), ("displays", { _ = m.displays() })] as [(String, () -> Void)] {
            let c = clock(), s = Date(); for _ in 0..<500 { body() }
            log("cost \(name): \(Int(Date().timeIntervalSince(s) / 500 * 1e6)) us, cpu \(Int(Double(clock() - c) / Double(CLOCKS_PER_SEC) / 500 * 1e6)) us")
        }
        w.start(startedUp: true); log("started, turned on"); run(4)
        touch(); run(4)
        sh("open -a Calculator"); run(5)
        sh("pkill -x Calculator"); run(6)
        sh("open -a Calculator"); run(5)
        sh("pkill -x Calculator; sleep 1.5; open -a Calculator"); run(9); log("restarted app, nothing expected")
        log("virtual display \(qaDisplay(true))"); run(6); log("displays \(m.displays())")
        let id = CGDirectDisplayID(NSScreen.screens.last?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0)
        if let modes = CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode], let mode = modes.first(where: { $0.width != CGDisplayPixelsWide(id) }) {
            log("resolution \(CGDisplaySetDisplayMode(id, mode, nil).rawValue) \(mode.width)"); run(5); log("nothing expected")
        }
        _ = qaDisplay(false); log("display gone"); run(5); _ = qaDisplay(true); log("display back soon, nothing expected"); run(5)
        _ = qaDisplay(false); log("display gone"); run(24); _ = qaDisplay(true); log("display back later"); run(5)
        sh("caffeinate -i -t 3"); run(1.5); log("caffeinate -i"); run(3)
        sh("caffeinate -d -t 3"); run(1.5); log("caffeinate -d"); run(3); log("over")
        log("woke with nobody there"); w.note(.woke); run(6); log("still nobody"); touch(); run(2)
        sh("pmset displaysleepnow"); run(6); log("display off: \(m.displaysAsleep())"); w.note(.woke); run(4)
        sh("open -a TextEdit"); run(4); log("app opened with the display off, nothing expected")
        sh("caffeinate -u -t 2"); run(7); log("display on by itself: \(m.displaysAsleep())"); touch(); run(5)
        w.listen(for: [EventReminder(title: "x", trigger: .comesBack, minAway: 5)]); log("listening for a break of 5 min")
        touch()
        for _ in 0..<11 { run(30); log("waiting, asleep \(m.displaysAsleep())") }
        touch(); run(8); log("back?")
        w.listen(for: []); log("no reminders"); w.listen(for: [EventReminder(title: "x", trigger: .wakes)])
        typealias Lock = @convention(c) () -> Int32
        if let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW), let sym = dlsym(lib, "SACLockScreenImmediate") {
            log("lock \(unsafeBitCast(sym, to: Lock.self)())"); run(6); w.note(.woke)
            sh("pkill -x TextEdit"); touch(); run(8); log("locked, nothing expected")
        }
        sh("log show --last 12m --style compact --predicate 'process == \"tccd\"' | grep -i tockpin | grep -oE 'AUTHREQ_[A-Z]+|service=[A-Za-z]+' | sort | uniq -c"); run(25)
    }
}
