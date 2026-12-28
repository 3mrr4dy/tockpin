import Foundation

func runEventTests() throws { try MainActor.assumeIsolated { try runEventReminderTests() } }

@MainActor private func runEventReminderTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("Tockpin-events-\(UUID())")
    defer { try? files.removeItem(at: root) }
    func freshURL() -> URL { root.appendingPathComponent(UUID().uuidString).appendingPathComponent("event-reminders.json") }
    func names(beside url: URL) -> [String] {
        ((try? files.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []).sorted()
    }
    func setWritable(_ url: URL, _ writable: Bool) throws {
        try files.setAttributes([.posixPermissions: writable ? 0o755 : 0o555], ofItemAtPath: url.deletingLastPathComponent().path)
    }
    /// Stands in for the timers.
    @MainActor final class Timers {
        var started: [(title: String, due: Date)] = [], active: [UUID: Entry] = [:], refuses = false
        func attach(_ reminders: EventReminders) {
            reminders.timer = { self.active[$0] }
            reminders.cancel = { self.active[$0] = nil }
            reminders.start = { row, due in
                guard !self.refuses else { return nil }
                let entry = Entry(title: row.title, kind: row.kind, dueAt: due)
                if let last = row.lastTimer { self.active[last] = nil }
                self.active[entry.id] = entry; self.started.append((row.title, due))
                return entry.id
            }
        }
    }
    func reminders(_ rows: [EventReminder], url: URL? = nil) -> (EventReminders, Timers) {
        let reminders = EventReminders(url: url), timers = Timers()
        timers.attach(reminders)
        for row in rows { reminders.save(row) }
        return (reminders, timers)
    }
    let safari = EventReminder.Trigger.opensApp(id: "com.apple.Safari", name: "Safari")
    let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_800_000_000))!
    let nextMorning = Calendar.current.date(byAdding: .day, value: 1, to: morning)!

    // Which event starts what, and when it is due
    do {
        let (store, timers) = reminders([
            EventReminder(title: "app", trigger: safari), EventReminder(title: "start", trigger: .startsUp, delay: 30),
            EventReminder(title: "wake", trigger: .wakes), EventReminder(title: "unlock", trigger: .unlocks),
            EventReminder(title: "off", trigger: .wakes, isOn: false)
        ])
        for (event, title) in [(MacEvent.openedApp(id: "com.apple.Safari"), "app"), (.startedUp, "start"), (.woke, "wake"), (.unlocked, "unlock")] {
            timers.started = []
            store.handle(event, at: morning)
            check(timers.started.map(\.title) == [title], "only the \(title) reminder starts from its event")
            check(timers.started.first?.due == morning + (title == "start" ? 1800 : 0), "the \(title) reminder is due after its delay")
        }
        timers.started = []
        store.handle(.openedApp(id: "com.apple.mail"), at: morning)
        check(timers.started.isEmpty, "another app starts nothing")
    }

    // How often
    do {
        let (store, timers) = reminders([EventReminder(title: "each", trigger: .wakes),
                                         EventReminder(title: "daily", trigger: .wakes, frequency: .oncePerDay)])
        store.handle(.woke, at: morning)
        store.handle(.woke, at: morning + 30)
        check(timers.started.map(\.title) == ["each", "daily"], "nothing starts again while its timer is active")
        timers.active = [:]
        store.handle(.woke, at: morning + 120)
        check(timers.started.map(\.title) == ["each", "daily", "each"], "once a day waits while every time starts again")
        store.handle(.woke, at: nextMorning)
        check(timers.started.map(\.title) == ["each", "daily", "each", "each", "daily"] && timers.active.count == 2,
              "a new day starts the daily one, and an unanswered alert from the day before makes way")
    }
    do {
        var cairo = Calendar(identifier: .gregorian)
        cairo.timeZone = TimeZone(identifier: "Africa/Cairo")!
        // On this day 11 PM to midnight comes twice.
        let day = cairo.date(from: DateComponents(year: 2027, month: 10, day: 28))!
        var row = EventReminder(title: "daily", trigger: .wakes, frequency: .oncePerDay)
        check(row.mayStart(at: day, calendar: cairo), "a daily reminder that never ran may start")
        row.lastStarted = day + 23.5 * 3600; row.lastTimer = UUID()
        check(!row.mayStart(at: day + 24.5 * 3600, calendar: cairo) && row.mayStart(at: day + 25 * 3600, calendar: cairo),
              "a 25-hour day counts once, and midnight starts a new one")
        row.lastStarted = day + 400 * 86_400
        check(row.mayStart(at: day, calendar: cairo), "a clock moved back from next year doesn't hold the reminder until then")
        row.lastStarted = day + 10 * 3600
        check(!row.mayStart(at: day + 9 * 3600, calendar: cairo), "a clock moved back an hour doesn't start it twice in a day")
    }
    do {
        let (store, timers) = reminders([EventReminder(title: "daily", trigger: .startsUp, frequency: .oncePerDay)])
        timers.refuses = true
        store.handle(.startedUp, at: morning)
        check(store.rows[0].lastStarted == nil && store.rows[0].lastTimer == nil, "a timer that didn't start isn't recorded")
        timers.refuses = false
        store.handle(.startedUp, at: morning + 60)
        check(timers.started.count == 1 && store.rows[0].lastStarted == morning + 60, "the next event tries again")
    }

    // Editing
    do {
        let row = EventReminder(title: "daily", trigger: safari, frequency: .oncePerDay)
        let (store, timers) = reminders([row])
        let opened = MacEvent.openedApp(id: "com.apple.Safari")
        store.handle(opened, at: morning)
        var edited = row // As the page had it before the event.
        edited.title = " Pay\nrent "; edited.delay = 5000
        store.save(edited)
        check(store.rows[0].title == "Pay rent" && store.rows[0].delay == EventReminder.maxDelay, "a saved row is cleaned up")
        store.handle(opened, at: morning + 60)
        check(timers.started.count == 1, "editing doesn't forget the timer that still runs")
        timers.active = [:]
        for isOn in [false, true] { edited.isOn = isOn; store.save(edited) }
        store.handle(opened, at: morning + 120)
        check(timers.started.count == 1, "neither editing nor off and on repeats a daily reminder that day")
        edited.trigger = .opensApp(id: "com.apple.mail", name: "Mail")
        store.save(edited)
        store.handle(.openedApp(id: "com.apple.mail"), at: morning + 180)
        check(timers.started.count == 2, "a daily reminder moved to another event may start that day")
    }

    // Saving and reading back
    do {
        let url = freshURL()
        let (store, _) = reminders([
            EventReminder(title: "راجع رسايل العملاء", trigger: .startsUp, delay: 30, frequency: .oncePerDay),
            EventReminder(title: "Read", trigger: safari, kind: .task, isOn: false), EventReminder(title: "Gone", trigger: .unlocks)
        ], url: url)
        store.handle(.startedUp, at: morning)
        store.delete(store.rows[2].id)
        let read = EventReminders(url: url)
        check(store.error == nil && read.error == nil && read.rows == store.rows && read.rows.count == 2 && read.rows[0].lastStarted == morning,
              "reminders and what they started survive a restart, in a folder that didn't exist")
        check(names(beside: url) == ["event-reminders.json"], "a good file leaves no copies")
    }

    // Damaged files
    do {
        let url = freshURL()
        let (store, _) = reminders([EventReminder(title: "A", trigger: .wakes), EventReminder(title: "B", trigger: safari),
                                    EventReminder(title: "C", trigger: .unlocks)], url: url)
        let good = store.rows
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self).replacingOccurrences(of: "opensApp", with: "opensDoor")
        try Data(text.utf8).write(to: url)
        let next = EventReminders(url: url)
        check(next.rows == [good[0], good[2]] && next.error != nil, "one unreadable row is reported and the others are read")
        check(names(beside: url) == ["event-reminders.json"] && (try! Data(contentsOf: url)) == Data(text.utf8), "reading changes nothing on disk")
        next.delete(good[0].id)
        let copy = url.deletingLastPathComponent().appendingPathComponent("event-reminders-unreadable.json")
        check((try! Data(contentsOf: copy)) == Data(text.utf8) && EventReminders(url: url).rows == [good[2]],
              "the first change keeps a copy with the unreadable row")

        let junk = Data("not json".utf8)
        try junk.write(to: url)
        let empty = EventReminders(url: url)
        check(empty.rows.isEmpty && empty.error != nil && (try! Data(contentsOf: url)) == junk, "an unreadable file is reported and left alone")
        check(empty.save(good[1]) && empty.save(good[2]) && EventReminders(url: url).rows == [good[1], good[2]], "new reminders can still be saved")
        let second = url.deletingLastPathComponent().appendingPathComponent("event-reminders-unreadable-2.json")
        check((try! Data(contentsOf: second)) == junk && (try! Data(contentsOf: copy)) == Data(text.utf8) && names(beside: url).count == 3,
              "each unreadable file is kept once, without replacing an earlier copy")
    }

    // Failed saves
    do {
        let url = freshURL()
        let (store, timers) = reminders([EventReminder(title: "A", trigger: .wakes)], url: url)
        let before = store.rows
        try setWritable(url, false)
        var edited = before[0]
        edited.title = "Changed"
        check(!store.save(edited) && store.rows == before && store.error != nil, "an edit the disk refused is reported and not shown as saved")
        store.delete(before[0].id)
        check(store.rows == before, "a delete the disk refused keeps the reminder")
        store.error = nil
        store.handle(.woke, at: morning); store.handle(.woke, at: morning + 30)
        check(timers.started.count == 1 && store.error != nil, "a start that can't be recorded still isn't repeated")
        try setWritable(url, true)
        store.handle(.unlocked, at: morning + 120)
        check(store.error == nil && EventReminders(url: url).rows == store.rows && store.rows[0].lastStarted == morning,
              "it is written with the next event, and the error goes away")
    }

    let timings = [-5: "Right away", 0: "Right away", 30: "After 30 min", 60: "After 1 h", 90: "After 1 h 30 min", 9999: "After 23 h 59 min"]
    check(timings.allSatisfy { EventReminder(title: "", trigger: .wakes, delay: $0).timingText == $1 }, "delays read as hours and minutes")
    check(EventReminder(title: "", trigger: safari).triggerText == "When I open Safari", "an app trigger names the app")
}
