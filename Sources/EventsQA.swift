import AppKit

@MainActor private final class RecordingNotifications: NotificationService {
    private(set) var delivered: [UUID] = []
    func statusLabel() async -> String { "Permission Granted" }
    func authorize() async throws {}
    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws { delivered.append(id) }
    func remove(_ id: UUID) {}
}

extension Desktop {
    /// Run by runSmoke, with no timers active.
    func runEventSmoke(_ check: (Bool, String) -> Void) {
        let app = "com.example.qa"
        let now = EventReminder(title: "QA right away", trigger: .opensApp(id: app, name: "QA"))
        let later = EventReminder(title: "QA later", trigger: .startsUp, delay: 30, kind: .task)
        eventReminders.save(now)
        eventReminders.save(later)
        func active(_ title: String) -> [Entry] { s.timeline.active.filter { $0.title == title } }
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// Whether this event comes, however slow the machine is.
        func comes(_ event: MacEvent, after body: () -> Void) -> Bool {
            var seen = false
            let forward = eventWatcher.onEvent
            eventWatcher.onEvent = { seen = seen || $0 == event; forward($0) }
            body()
            let asked = Date()
            while !seen && Date().timeIntervalSince(asked) < 6 { spin(0.05) }
            eventWatcher.onEvent = forward
            return seen
        }

        let key = NSApp.keyWindow
        check(comes(.openedApp(id: app), after: { eventWatcher.appsChanged([app]) }), "an app that opens is noticed")
        let first = active("QA right away")
        check(first.count == 1 && first.first?.alerted == true && displayed == first.first?.id && !overlays.isEmpty,
              "a right-away reminder alerts without waiting for the next tick")
        check(!widget.isVisible && !s.showWidget && NSApp.keyWindow === key, "an automatic reminder leaves the widget and the keyboard alone")
        check(eventReminders.rows[0].lastShown != nil && eventReminders.status(of: eventReminders.rows[0], now: Date()) == first.first.map { .waiting(since: $0.dueAt) },
              "an alert on the screen counts as shown")
        eventWatcher.onEvent(.openedApp(id: app))
        check(active("QA right away").map(\.id) == first.map(\.id), "more events right after it leave the alert alone")
        first.forEach { s.finish($0) }
        check(overlays.isEmpty, "answering an automatic reminder closes its alert")
        eventWatcher.appsChanged([])
        eventWatcher.appsChanged([app])
        check(!eventWatcher.expects(.openedApp(id: app)), "an app that relaunches itself doesn't count as opened")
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
        eventReminders.setOn(later.id, false)
        check(active("QA later").isEmpty && s.timeline.entry(running[0].id)?.cancelled == true, "turning the reminder off cancels the timer it started")
        eventReminders.setOn(later.id, true)
        eventWatcher.onEvent(.startedUp)
        eventReminders.delete(later.id)
        check(active("QA later").isEmpty, "deleting it does too")
        setComposer(false)
        setWidget(false, animated: false)
        clearEventReminders()

        s.create("QA mine", due: Date().addingTimeInterval(600), kind: .reminder, keepComposer: true)
        eventReminders.save(EventReminder(title: "QA newer", trigger: .wakes, delay: 30))
        eventWatcher.onEvent(.woke)
        cancelLastReminder()
        check(active("QA mine").isEmpty && active("QA newer").count == 1, "Cancel Last Reminder leaves an automatic one for the person's own")
        cancelLastReminder()
        check(s.timeline.active.isEmpty, "and takes it when it is the only one")
        clearEventReminders()

        runKeyboardSmoke(check, spin)
        runReturnSmoke(check, comes, spin)
        runEventStorageSmoke(check)
        runOtherCopiesSmoke(check)

        let last = s.prefs.string(forKey: "bootSession")
        s.prefs.removeObject(forKey: "bootSession")
        func isNew(_ session: String) -> Bool { EventWatcher.isNew(session, "bootSession", s.prefs) }
        check(!isNew("a") && !isNew("a") && isNew("b") && !isNew("b"), "only the first launch after the Mac started counts as turning it on")
        _ = EventWatcher.firstLaunch(s.prefs)
        check(s.prefs.string(forKey: "bootSession")?.count == 36, "the Mac's start can be read")
        check(s.prefs.string(forKey: "loginSession").map { $0.count > 37 && !$0.hasSuffix(" 0") } == true && EventWatcher.firstLaunch(s.prefs) == (false, false),
              "the login can be read, and counts once")
        s.prefs.removeObject(forKey: "loginSession")
        s.prefs.set(last, forKey: "bootSession")
    }

    private func clearEventReminders() { for row in eventReminders.rows { eventReminders.delete(row.id) } }

    /// The person is typing in the app they just opened when the alert comes.
    private func runKeyboardSmoke(_ check: (Bool, String) -> Void, _ spin: (Double) -> Void) {
        eventReminders.save(EventReminder(title: "QA typing", trigger: .wakes))
        alerts.takesKeyboard = true
        let sinceKeyPress = alerts.sinceKeyPress
        alerts.sinceKeyPress = { 0.3 }
        eventWatcher.onEvent(.woke)
        spin(2.6)
        check(!overlays.isEmpty && !overlays.contains { $0.isKeyWindow }, "a right-away alert doesn't take the keyboard from somebody who types")
        let surface = overlays.first?.contentView
        check(surface.flatMap { $0.hitTest(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY)) }?.acceptsFirstMouse(for: nil) == true,
              "and one click still answers it")
        alerts.sinceKeyPress = { 60 }
        let asked = Date()
        while overlays.first?.isKeyWindow != true && Date().timeIntervalSince(asked) < 3 { spin(0.05) }
        check(overlays.first?.isKeyWindow == true, "once they pause it can be answered from the keyboard")
        s.timeline.pending.forEach { s.finish($0) }

        var asks = 0
        alerts.sinceKeyPress = { asks += 1; return 60 }
        alerts.setAway(.locked, true)
        eventWatcher.onEvent(.woke)
        spin(2.5)
        check(!overlays.isEmpty && asks == 0 && !overlays.contains { $0.isKeyWindow }, "behind the lock screen an alert waits without looking at the keyboard")
        let unlocked = Date()
        alerts.setAway(.locked, false)
        while overlays.first?.isKeyWindow != true && Date().timeIntervalSince(unlocked) < 5 { spin(0.05) }
        check(overlays.first?.isKeyWindow == true && Date().timeIntervalSince(unlocked) >= 2, "and takes it two seconds after the unlock at the earliest")
        s.timeline.pending.forEach { s.finish($0) }
        alerts.sinceKeyPress = { 0.3 }
        s.create("QA ordinary", due: Date().addingTimeInterval(0.2), kind: .reminder, keepComposer: true)
        spin(0.3)
        s.tick()
        check(overlays.first?.isKeyWindow == true, "an ordinary alert takes the keyboard at once, as before")
        s.timeline.pending.forEach { s.finish($0) }
        alerts.takesKeyboard = false
        alerts.sinceKeyPress = sinceKeyPress
        clearEventReminders()
    }

    /// Yesterday's timer never got to its alert, and the event it belongs to is about to come again.
    private func runReturnSmoke(_ check: (Bool, String) -> Void, _ comes: (MacEvent, () -> Void) -> Bool, _ spin: @escaping (Double) -> Void) {
        let read = eventWatcher.read, yesterday = Date().addingTimeInterval(-12 * 3600)
        var state = EventWatcher.State()
        eventWatcher.read = { state }
        let app = "com.example.login"
        struct Return {
            let name: String, trigger: EventReminder.Trigger, before: () -> Void, back: () -> Void
        }
        let returns = [
            Return(name: "turning on the Mac", trigger: .startsUp, before: {}, back: { self.beginAlerts(startedUp: true, loggedIn: false) }),
            Return(name: "a wake", trigger: .wakes, before: {},
                   back: { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared) }),
            Return(name: "an unlock", trigger: .unlocks, before: { state.locked = true; self.eventWatcher.note(.locked) },
                   back: { state.locked = false; self.eventWatcher.note(.unlocked) }),
            Return(name: "an app that opens at login", trigger: .opensApp(id: app, name: "QA"), before: {},
                   back: { self.beginAlerts(startedUp: false, loggedIn: true); spin(0.5); self.eventWatcher.appsChanged([app]) })
        ]
        for fullScreen in [true, false] {
            let service = RecordingNotifications()
            s.fullScreen = fullScreen
            regularAlerts = fullScreen ? nil : RegularAlerts(state: s, service: service)
            let kind = fullScreen ? "full-screen alerts" : "banners"
            for step in returns {
                eventReminders.save(EventReminder(title: "QA return", trigger: step.trigger, delay: 30))
                step.before()
                // Started yesterday, so it came due while nobody was there.
                eventReminders.handle(step.trigger.event, at: yesterday)
                let old = s.timeline.running.first
                var shown: [UUID] = []
                let seen = alerts.onSeen
                alerts.onSeen = { shown.append($0); seen($0) }
                if state.locked {
                    s.tick()
                    spin(0.3)
                    check(overlays.isEmpty && service.delivered.isEmpty, "a timer whose unlock is still to come stays quiet behind the lock screen, with \(kind)")
                }
                let came = comes(step.trigger.event, step.back)
                spin(0.3)
                alerts.onSeen = seen
                let new = s.timeline.running
                check(old?.alerted == true && came && shown.isEmpty && service.delivered.isEmpty && overlays.isEmpty,
                      "\(step.name) doesn't show yesterday's alert first, with \(kind)")
                check(new.count == 1 && new.first?.id != old?.id && new.first.map { !$0.alerted && abs($0.dueAt.timeIntervalSinceNow - 1800) < 5 } == true &&
                      old.flatMap { s.timeline.entry($0.id) }?.cancelled == true && missed.rows.isEmpty, "and starts the half hour again, with \(kind)")
                eventWatcher.stop()
                clearEventReminders()
            }

            // Another reminder's overdue timer, and one whose event doesn't start it again.
            eventReminders.save(EventReminder(title: "QA other", trigger: .unlocks, delay: 30))
            eventReminders.handle(.unlocked, at: yesterday)
            beginAlerts(startedUp: true, loggedIn: false)
            let other = s.timeline.running.first?.id
            _ = comes(.startedUp, {})
            spin(0.3)
            check(other != nil && (fullScreen ? displayed == other : service.delivered.last == other), "an overdue timer of another event alerts, with \(kind)")
            check(eventReminders.rows.first?.lastShown != nil, "and counts as shown, with \(kind)")
            if !fullScreen {
                // Swiped away: the timer still waits, and used to block this reminder for good.
                eventReminders.handle(.unlocked, at: Date())
                check(s.timeline.running.count == 1 && s.timeline.running.first?.id != other && s.timeline.running.first?.alerted == false,
                      "a banner nobody answered doesn't stop the next start")
            }
            eventWatcher.stop()
            s.timeline.running.forEach { s.finish($0, cancel: true) }
            clearEventReminders()
        }
        check(EventWatcher.openedByLogin(Date().addingTimeInterval(-20)) && !EventWatcher.openedByLogin(Date().addingTimeInterval(-3600)),
              "only apps launched along with the login count as opened by it")
        regularAlerts = nil
        s.fullScreen = true
        s.prefs.removeObject(forKey: "postedAlerts")
        // Opened while the screen unlocks: the notification went out before anybody listened.
        let closes = s.autoClose
        s.autoClose = true
        state.locked = true
        beginAlerts(startedUp: false, loggedIn: false)
        state.locked = false
        s.create("QA stale lock", due: Date().addingTimeInterval(0.1), kind: .reminder, keepComposer: true)
        spin(0.2)
        s.tick()
        check(!overlays.isEmpty && s.alertClock.deadline == nil, "an alert waits while the screen reads as locked")
        let asked = Date()
        while s.alertClock.deadline == nil && Date().timeIntervalSince(asked) < 5 { spin(0.05) }
        check(s.alertClock.deadline != nil && !eventWatcher.tracker.locked, "a lock that was read too late doesn't keep alerts open")
        eventWatcher.stop()
        s.timeline.running.forEach { s.finish($0, cancel: true) }
        s.autoClose = closes
        eventWatcher.read = read
        refresh()
    }

    private func runEventStorageSmoke(_ check: (Bool, String) -> Void) {
        let folder = s.url.deletingLastPathComponent().path, files = FileManager.default
        s.error = nil
        eventReminders.save(EventReminder(title: "QA full disk", trigger: .wakes, delay: 30))
        try? files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        eventWatcher.onEvent(.woke)
        check(s.timeline.running.map(\.title) == ["QA full disk"] && s.error != nil, "a full disk doesn't lose the event")
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        s.tick()
        check((try? Timeline.load(from: s.url))?.running == s.timeline.running && s.error == nil, "and its timer is written later")
        clearEventReminders()

        // Without access to Apple Reminders this stops before anything is written there.
        let isOpen = s.isOpenInReminders
        s.isOpenInReminders = { $0 == "QA open" }
        eventReminders.save(EventReminder(title: "QA synced", trigger: .wakes))
        for (link, moves) in [("QA open", true), ("QA ticked off", false)] {
            eventReminders.handle(.woke, at: Date().addingTimeInterval(-600))
            guard let old = s.timeline.running.first else { check(false, "a synced reminder starts"); continue }
            s.change(notify: false) { $0.setSyncID(old.id, link); $0.finish(old.id) }
            s.sync = true
            eventReminders.handle(.woke, at: Date().addingTimeInterval(-300))
            s.sync = false
            check(s.timeline.running.map(\.reminderID) == [moves ? link : nil], moves ? "a repeat takes over the Apple reminder nobody ticked off" : "and leaves one that is done")
            s.timeline.running.forEach { s.finish($0) }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        s.error = nil
        s.isOpenInReminders = isOpen
        clearEventReminders()
    }

    private func runOtherCopiesSmoke(_ check: (Bool, String) -> Void) {
        check(OtherCopies().find().isEmpty, "this copy doesn't mistake itself for another one")
        let me = getpid(), parent = getppid()
        check(OtherCopies.opened(parent, before: me) && !OtherCopies.opened(me, before: parent) && !OtherCopies.opened(me, before: me),
              "of two copies, only the one that opened later asks")
        var others = [NSRunningApplication.current], asked = 0, told = 0, quits = true, answer = true
        let copies = OtherCopies(find: { others }, ask: { _ in asked += 1; return answer },
                                 quit: { _ in if quits { others = [] } }, sayItStays: { told += 1 }, patience: 0.2)
        answer = false
        check(!copies.makeWay() && asked == 1 && others.count == 1, "with another copy open, Cancel leaves that one alone")
        answer = true; quits = false
        check(!copies.makeWay() && told == 1, "one that doesn't quit is reported, and this copy doesn't run beside it")
        quits = true
        check(copies.makeWay() && others.isEmpty && asked == 3, "agreeing quits the other copy and goes on")
        check(copies.makeWay() && asked == 3, "without another copy nothing is asked")
    }
}
