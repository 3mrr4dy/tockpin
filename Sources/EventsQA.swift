import AppKit

extension Desktop {
    /// Run by runSmoke, with no timers active.
    func runEventSmoke(_ check: (Bool, String) -> Void) {
        if ProcessInfo.processInfo.environment["CI"] != nil { liveProbe() }
        let app = "com.example.qa"
        let now = EventReminder(title: "QA right away", trigger: .opensApp(id: app, name: "QA"))
        let later = EventReminder(title: "QA later", trigger: .startsUp, delay: 30, kind: .task)
        eventReminders.save(now)
        eventReminders.save(later)
        func active(_ title: String) -> [Entry] { s.timeline.active.filter { $0.title == title } }

        func openApp() {
            var opened = false
            let forward = eventWatcher.onEvent
            eventWatcher.onEvent = { opened = true; forward($0) }
            eventWatcher.appsChanged([app])
            let asked = Date()
            while !opened && Date().timeIntervalSince(asked) < 5 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            eventWatcher.onEvent = forward
            check(opened, "an app that opens is noticed")
        }

        let key = NSApp.keyWindow
        openApp()
        let first = active("QA right away")
        check(first.count == 1 && first.first?.alerted == true && displayed == first.first?.id && !overlays.isEmpty,
              "a right-away reminder alerts without waiting for the next tick")
        check(!widget.isVisible && !s.showWidget && NSApp.keyWindow === key, "an automatic reminder leaves the widget and the keyboard alone")
        eventWatcher.appsChanged([])
        openApp()
        check(active("QA right away").count == 1, "the event does nothing while its alert waits")
        first.forEach { s.finish($0) }
        check(overlays.isEmpty, "answering an automatic reminder closes its alert")
        eventReminders.delete(now.id)

        showComposer(editing: false)
        s.draftTitle = "Half typed"; s.draftTime = "42"
        eventReminders.save(EventReminder(title: "QA over a draft", trigger: .wakes))
        let frame = widget.frame
        eventWatcher.onEvent(.woke)
        let interrupting = active("QA over a draft")
        check(displayed != nil && displayed == interrupting.first?.id && widget.frame == frame,
              "an automatic alert doesn't move the open widget")
        interrupting.forEach { s.finish($0) }
        let start = Date()
        eventWatcher.onEvent(.startedUp)
        let running = active("QA later")
        check(running.count == 1 && running.first.map { !$0.alerted && $0.kind == .task && abs($0.dueAt.timeIntervalSince(start) - 1800) < 1 } == true &&
              overlays.isEmpty, "a delayed reminder starts a timer for its time")
        check(s.composerOpen && s.draftTitle == "Half typed" && s.draftTime == "42" && widget.isVisible,
              "automatic reminders keep what is being typed")
        eventWatcher.onEvent(.startedUp)
        check(active("QA later").map(\.id) == running.map(\.id), "a second event while the timer runs starts nothing")
        running.forEach { s.finish($0, cancel: true) }
        setComposer(false)
        setWidget(false, animated: false)
        for row in eventReminders.rows { eventReminders.delete(row.id) }

        let last = s.prefs.string(forKey: "bootSession")
        s.prefs.removeObject(forKey: "bootSession")
        check(!EventWatcher.startedUp("a", s.prefs) && !EventWatcher.startedUp("a", s.prefs) && EventWatcher.startedUp("b", s.prefs) &&
              !EventWatcher.startedUp("b", s.prefs), "only the first launch after the Mac started counts as turning it on")
        check(!EventWatcher.startedUp(s.prefs) || s.prefs.string(forKey: "bootSession")?.count == 36, "the Mac's start can be read")
        s.prefs.set(last, forKey: "bootSession")
    }
}

extension Desktop {
    func liveProbe() {
        let w = EventWatcher(), t0 = Date()
        func log(_ x: String) { print("LIVE \(String(format: "%.2f", Date().timeIntervalSince(t0))) \(x) locked=\(w.tracker.locked) front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")") }
        w.onEvent = { log("EVENT \($0)") }
        func run(_ s: Double) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }
        func sh(_ c: String) { log("$ " + c); let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", c]; try? p.run() }
        w.start(startedUp: true); log("started"); run(4)
        sh("open -a Calculator"); run(5)
        sh("open -a TextEdit"); run(5)
        sh("open -a Calculator"); run(4)
        sh("open '/System/Library/CoreServices/Menu Extras/TextInput.menu' ; open -a 'Keychain Access'; open /System/Library/CoreServices/Siri.app"); run(6)
        log("note woke, unlocked Mac"); w.note(.woke); run(4)
        sh("pmset displaysleepnow"); run(6); log("note woke, display off"); w.note(.woke); run(5)
        sh("caffeinate -u -t 2"); run(8)
        typealias Lock = @convention(c) () -> Int32
        if let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW), let sym = dlsym(lib, "SACLockScreenImmediate") {
            run(5); log("note woke just before the lock"); w.note(.woke)
            log("lock \(unsafeBitCast(sym, to: Lock.self)())"); run(8)
            log("after lock"); w.note(.woke); run(5); log("still held")
            let late = EventWatcher(); late.start(startedUp: true); log("a watcher started now says locked=\(late.tracker.locked)")
        }
    }
}
