import Combine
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
            reminders.rename = { self.active[$0]?.title = $1 }
            reminders.start = { row, due in
                guard !self.refuses else { return nil }
                let entry = Entry(title: row.title, kind: row.kind, dueAt: due)
                if let last = row.lastTimer, self.active[last]?.automatic != false { self.active[last] = nil }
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
        store.handle(opened, at: morning + 30)
        check(timers.started.count == 1, "editing doesn't forget the timer that still runs")
        timers.active = [:]
        for isOn in [false, true] { store.setOn(row.id, isOn) }
        store.handle(opened, at: morning + 120)
        check(timers.started.count == 1, "neither editing nor off and on repeats a daily reminder that day")
        edited.trigger = .opensApp(id: "com.apple.mail", name: "Mail")
        store.save(edited)
        store.handle(.openedApp(id: "com.apple.mail"), at: morning + 180)
        check(timers.started.count == 2, "a daily reminder moved to another event may start that day")
    }

    do {
        let mail = EventReminder.Trigger.opensApp(id: "com.apple.mail", name: "Mail")
        for (from, to, event) in [(EventReminder.Trigger.startsUp, mail, MacEvent.startedUp), (safari, mail, .openedApp(id: "com.apple.Safari"))] {
            let (store, timers) = reminders([EventReminder(title: "moved", trigger: from, delay: 180, frequency: .oncePerDay)])
            store.handle(event, at: morning)
            let timer = store.rows[0].lastTimer!
            var edited = store.rows[0]
            edited.title = "Renamed"; edited.delay = 5
            store.save(edited, at: morning + 60)
            check(timers.active[timer]?.title == "Renamed" && timers.active[timer]?.dueAt == morning + 180 * 60,
                  "another title reaches the timer that counts, and another delay waits for the next one")
            edited.trigger = to; edited.delay = 0
            store.save(edited, at: morning + 300)
            check(timers.active.isEmpty && store.status(of: store.rows[0], now: morning + 300) == .neverStarted, "another event or app stops the timer the old one started")
            store.handle(event, at: morning + 400)
            store.handle(.openedApp(id: "com.apple.mail"), at: morning + 600)
            check(timers.started.map(\.due) == [morning + 180 * 60, morning + 600], "and the new one starts its own")
        }
    }

    // A snoozed timer is the person's
    for delay in [0, 50] {
        let (store, _) = reminders([EventReminder(title: "each", trigger: .unlocks, delay: delay)])
        let id = store.rows[0].id
        var timeline = Timeline()
        store.timer = { id in timeline.running.first { $0.id == id } }
        store.cancel = { timeline.finish($0, cancelled: true, now: morning) }
        func unlock(at now: Date) {
            store.start = { row, due in timeline.startAutomatic(row.title, row.kind, due: due, replacing: row.lastTimer, takesSyncID: true, now: now).id }
            store.handle(.unlocked, at: now)
        }
        unlock(at: morning)
        let first = store.rows[0].lastTimer!, seen = morning + Double(delay) * 60
        timeline.setSyncID(first, "apple")
        timeline.reconcile(at: seen)
        store.noteShown(first, at: seen)
        timeline.extend(first, seconds: 600, now: seen + 5)
        check(store.reminder(startedBy: first) == nil && store.status(of: store.rows[0], now: seen + 6) == .last(morning), "a snoozed timer is no longer its reminder's")
        // Due again behind the lock screen.
        timeline.reconcile(at: seen + 700)
        unlock(at: seen + 900)
        check(timeline.entry(first)?.endedAt == nil && timeline.entry(first)?.reminderID == "apple" && timeline.running.count == 2 && timeline.history.isEmpty,
              "the next event starts its own timer beside it")
        store.setOn(id, false, at: seen + 901)
        check(timeline.running.contains { $0.id == first }, "and it stays when the reminder is turned off")
    }

    // What a new event does with the timer the last one left
    do {
        let (store, timers) = reminders([EventReminder(title: "later", trigger: .unlocks, delay: 30)])
        store.handle(.unlocked, at: morning)
        store.handle(.unlocked, at: morning + 29 * 60)
        check(timers.started.count == 1, "a timer that still counts down is left alone")
        store.handle(.unlocked, at: morning + 3600)
        check(timers.started.map(\.due) == [morning + 1800, morning + 5400] && timers.active.count == 1,
              "one that came due unanswered makes way for a new one")
        timers.refuses = true
        let row = store.rows[0]
        store.handle(.unlocked, at: morning + 7200)
        check(store.rows == [row], "a start that failed leaves the old timer's record")
    }
    do {
        let (store, timers) = reminders([EventReminder(title: "now", trigger: .unlocks)])
        for seconds in [0.0, 11, 40] { store.handle(.unlocked, at: morning + seconds) }
        check(timers.started.count == 1, "more events of the same return leave the fresh alert alone")
        store.handle(.unlocked, at: morning + 61)
        check(timers.started.count == 2 && timers.active.count == 1, "a later return starts it again")
        timers.active[store.rows[0].lastTimer!]?.alerted = true
        store.handle(.unlocked, at: morning)
        check(timers.started.count == 3, "a clock that was moved back doesn't make an old alert fresh")
    }
    do {
        let (store, timers) = reminders([EventReminder(title: "daily", trigger: .startsUp, delay: 30, frequency: .oncePerDay)])
        store.handle(.startedUp, at: morning)
        store.handle(.startedUp, at: morning + 3 * 3600)
        check(timers.started.last?.due == morning + 3.5 * 3600, "once a day starts again that day when its alert was never seen")
        store.noteShown(store.rows[0].lastTimer!, at: morning + 3.5 * 3600)
        store.noteShown(UUID(), at: morning)
        check(store.rows[0].lastShown == morning + 3.5 * 3600, "an alert somebody saw is recorded")
        store.handle(.startedUp, at: morning + 5 * 3600)
        check(timers.started.count == 2 && timers.active.count == 1, "and then the day is used up, answered or not")
        store.handle(.startedUp, at: nextMorning)
        check(timers.started.count == 3 && store.rows[0].lastShown == nil, "until the next day")
    }

    // Off, on and delete
    do {
        let (store, timers) = reminders([EventReminder(title: "daily", trigger: .wakes, delay: 30, frequency: .oncePerDay)])
        let id = store.rows[0].id
        store.handle(.woke, at: morning)
        store.setOn(id, false, at: morning + 60)
        check(timers.active.isEmpty && !store.rows[0].isOn, "turning a reminder off stops the timer it started")
        store.handle(.woke, at: morning + 120)
        check(timers.started.count == 1, "and its event starts nothing")
        store.setOn(id, true, at: morning + 180)
        check(store.status(of: store.rows[0], now: morning + 180) == .last(morning), "a stopped start is still the last one")
        store.handle(.woke, at: morning + 240)
        check(timers.started.count == 2, "turned on again the same day it starts, because nobody saw an alert")
        timers.active[store.rows[0].lastTimer!]?.alerted = true
        store.noteShown(store.rows[0].lastTimer!, at: morning + 2040)
        store.setOn(id, false, at: morning + 2100)
        check(timers.active.count == 1, "an alert that has come stays when its reminder is turned off")
        timers.active = [:]
        store.setOn(id, true, at: morning + 2200)
        store.handle(.woke, at: morning + 2300)
        check(timers.started.count == 2, "off and on doesn't repeat an alert somebody saw")
        store.handle(.woke, at: nextMorning)
        store.delete(id, at: nextMorning + 60)
        check(timers.started.count == 3 && timers.active.isEmpty && store.rows.isEmpty, "deleting a reminder stops its timer too")
    }
    do {
        // Cancelled from the menu: the person decided about today.
        let (store, timers) = reminders([EventReminder(title: "daily", trigger: .wakes, delay: 30, frequency: .oncePerDay)])
        store.handle(.woke, at: morning)
        timers.active = [:]
        store.handle(.woke, at: morning + 60)
        check(timers.started.count == 1, "a timer the person cancelled uses up the day")
    }

    // What the page can say
    do {
        let (store, timers) = reminders([EventReminder(title: "daily", trigger: .wakes, delay: 30, frequency: .oncePerDay)])
        func status(_ now: Date) -> EventReminders.Status { store.status(of: store.rows[0], now: now) }
        check(status(morning) == .neverStarted, "a new reminder never started")
        store.handle(.woke, at: morning)
        check(status(morning + 60) == .counting(until: morning + 1800) && status(morning + 1801) == .waiting(since: morning + 1800),
              "then it counts down, and then it waits for an answer")
        check(store.reminder(startedBy: store.rows[0].lastTimer!)?.title == "daily" && store.reminder(startedBy: UUID()) == nil, "a timer leads back to its reminder")
        timers.active = [:]
        check(status(morning + 3600) == .doneToday(at: morning) && status(nextMorning) == .last(morning), "and it is done for that day only")
        store.setOn(store.rows[0].id, false, at: morning + 3600)
        check(status(morning + 3600) == .last(morning), "one that is off doesn't promise another day")
    }

    // The Mac is shut down before the delay is over, with the real files.
    do {
        /// Tockpin opening: everything it knows comes from the files.
        @MainActor final class Launch {
            let reminders: EventReminders, store: TimelineStore
            var timeline: Timeline
            init(_ url: URL, _ ledger: URL) throws {
                reminders = EventReminders(url: url); store = TimelineStore(url: ledger); timeline = try store.load()
                reminders.timer = { [unowned self] id in self.timeline.running.first { $0.id == id } }
            }
            func handle(_ event: MacEvent, at now: Date) {
                reminders.start = { [unowned self] row, due in
                    let entry = self.timeline.startAutomatic(row.title, row.kind, due: due, replacing: row.lastTimer, now: now)
                    try! self.store.save(&self.timeline)
                    return entry.id
                }
                reminders.handle(event, at: now)
            }
        }
        for (event, trigger) in [(MacEvent.startedUp, EventReminder.Trigger.startsUp), (.woke, .wakes), (.unlocked, .unlocks), (.openedApp(id: "com.apple.Safari"), safari)] {
            let url = freshURL(), ledger = url.deletingLastPathComponent().appendingPathComponent("ledger.json")
            let first = try Launch(url, ledger)
            first.reminders.save(EventReminder(title: "Review client messages", trigger: trigger, delay: 30))
            first.handle(event, at: morning)
            let reopened = try Launch(url, ledger)
            reopened.handle(event, at: morning + 300)
            check(reopened.timeline.running.map(\.dueAt) == [morning + 1800], "a Tockpin that was reopened keeps the timer that still counts (\(trigger.event))")
            let next = try Launch(url, ledger)
            next.timeline.reconcile(at: nextMorning)
            check(next.reminders.starts(next.reminders.rows[0], at: nextMorning), "yesterday's timer is known to make way before the event comes")
            next.handle(event, at: nextMorning + 2)
            let running = next.timeline.running
            check(running.map(\.dueAt) == [nextMorning + 1802] && running.first?.alerted == false && next.timeline.history.map(\.cancelled) == [true],
                  "the next morning the alert comes half an hour later, and yesterday's ended quietly")
            let saved = try Launch(url, ledger)
            check(saved.timeline.running == running && saved.reminders.rows == next.reminders.rows, "and that is what the files say")
        }
    }

    // Files from the build before these fields
    do {
        let url = freshURL(), timer = UUID(), ledger = url.deletingLastPathComponent().appendingPathComponent("ledger.json")
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let started = morning.timeIntervalSinceReferenceDate
        try Data("""
        {"rows":[{"id":"\(UUID())","title":"Review client messages","trigger":{"startsUp":{}},"delay":30,"kind":"Reminder","frequency":"everyTime","isOn":true,
        "lastStarted":\(started),"lastTimer":"\(timer)"},
        {"id":"\(UUID())","title":"Mail","trigger":{"opensApp":{"id":"com.apple.mail","name":"Mail"}},"delay":0,"kind":"Reminder","frequency":"oncePerDay","isOn":false}]}
        """.utf8).write(to: url)
        try Data("""
        {"rows":[{"id":"\(timer)","title":"Review client messages","kind":"Reminder","createdAt":\(started),"dueAt":\(started + 1800),"alerted":true,"cancelled":false}]}
        """.utf8).write(to: ledger)
        let store = EventReminders(url: url), timeline = try Timeline.load(from: ledger)
        store.timer = { id in timeline.running.first { $0.id == id } }
        check(store.error == nil && store.rows.map(\.title) == ["Review client messages", "Mail"] && store.rows.map(\.isOn) == [true, false] &&
              store.rows[0].lastStarted == morning && timeline.running.map(\.id) == [timer], "files from the first test build load unchanged")
        check(store.starts(store.rows[0], at: nextMorning), "and the timer they left behind makes way too")
    }

    // The timers themselves
    do {
        var timeline = Timeline()
        let mine = timeline.add("Mine", .reminder, due: morning + 600, now: morning)
        let first = timeline.startAutomatic("Auto", .reminder, due: morning + 1800, replacing: nil, now: morning)
        check(timeline.lastCancellableReminder?.id == mine.id, "Cancel Last Reminder takes the person's own timer first")
        timeline.finish(mine.id, now: morning + 1)
        check(timeline.lastCancellableReminder?.id == first.id, "and an automatic one when there is no other")
        check(!first.interrupts && timeline.startAutomatic("Now", .reminder, due: morning, replacing: nil, now: morning).interrupts && !mine.interrupts,
              "only an automatic alert that comes right away interrupts")

        // Apple Reminders: one open item, however often it starts.
        timeline.setSyncID(first.id, "apple")
        let second = timeline.startAutomatic("Auto", .reminder, due: morning + 7200, replacing: first.id, takesSyncID: true, now: morning + 3600)
        check(timeline.entry(second.id)?.reminderID == "apple" && timeline.entry(first.id)?.reminderID == nil && !timeline.running.contains { $0.id == first.id },
              "a repeat takes over the Apple reminder of the timer it replaces")
        timeline.finish(second.id, now: morning + 7210)
        let third = timeline.startAutomatic("Auto", .reminder, due: morning + 9000, replacing: second.id, takesSyncID: true, now: morning + 8000)
        check(timeline.entry(third.id)?.reminderID == "apple" && timeline.entry(second.id).map { $0.reminderID == nil && !$0.cancelled } == true,
              "also when that one closed unanswered before")
        timeline.finish(third.id, now: morning + 9001)
        check(timeline.startAutomatic("Auto", .reminder, due: morning + 9900, replacing: third.id, now: morning + 9900).reminderID == nil &&
              timeline.entry(third.id)?.reminderID == "apple", "one that was ticked off keeps its own")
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
        store.noteShown(store.rows[0].lastTimer!, at: morning + 31)
        var changes = 0
        let watching = store.objectWillChange.sink { changes += 1 }
        for _ in 0..<5 { store.retrySave(); store.noteShown(store.rows[0].lastTimer!, at: morning + 32) }
        check(changes == 0 && store.error != nil, "trying again every second doesn't redraw the page every second")
        watching.cancel()
        try setWritable(url, true)
        store.retrySave()
        check(store.error == nil && EventReminders(url: url).rows == store.rows && store.rows[0].lastStarted == morning &&
              store.rows[0].lastShown == morning + 31, "it is written once the disk takes it, and the error goes away")
    }

    let timings = [-5: "Right away", 0: "Right away", 30: "After 30 min", 60: "After 1 h", 90: "After 1 h 30 min", 9999: "After 23 h 59 min"]
    check(timings.allSatisfy { EventReminder(title: "", trigger: .wakes, delay: $0).timingText == $1 }, "delays read as hours and minutes")
    check(EventReminder(title: "", trigger: safari).triggerText == "When I open Safari", "an app trigger names the app")
}
