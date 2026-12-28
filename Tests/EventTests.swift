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
        var started: [(title: String, due: Date)] = [], active = Set<UUID>(), alerting = Set<UUID>(), refuses = false
        func attach(_ reminders: EventReminders) {
            reminders.isActive = { self.active.contains($0) }
            reminders.isAlerting = { self.alerting.contains($0) }
            reminders.cancel = { self.active.remove($0); self.alerting.remove($0) }
            reminders.start = { row, due in
                guard !self.refuses else { return nil }
                let id = UUID()
                self.active.insert(id); self.started.append((row.title, due))
                return id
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
        store.handle(.woke, at: morning + 60)
        check(timers.started.map(\.title) == ["each", "daily"], "nothing starts again while its timer is active")
        timers.active = []
        store.handle(.woke, at: morning + 120)
        check(timers.started.map(\.title) == ["each", "daily", "each"], "once a day waits while every time starts again")
        store.handle(.woke, at: nextMorning)
        check(timers.started.map(\.title) == ["each", "daily", "each", "daily"],
              "a new day starts the daily one, and an unanswered alert still isn't doubled")
    }
    do {
        var cairo = Calendar(identifier: .gregorian)
        cairo.timeZone = TimeZone(identifier: "Africa/Cairo")!
        // On this day 11 PM to midnight comes twice.
        let day = cairo.date(from: DateComponents(year: 2027, month: 10, day: 28))!
        var row = EventReminder(title: "daily", trigger: .wakes, frequency: .oncePerDay)
        check(row.mayStart(at: day, calendar: cairo), "a daily reminder that never ran may start")
        row.lastStarted = day + 23.5 * 3600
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

    // When a reminder is held back
    func calendar(_ zone: String, _ locale: String = "en_US") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: locale)
        return calendar
    }
    let cairo = calendar("Africa/Cairo")
    func time(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cairo.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
    }
    do {
        var row = EventReminder(title: "", trigger: .startsUp, hours: .init(from: 9 * 60, to: 17 * 60))
        check([time(3, 2, 9), time(3, 2, 16, 59)].allSatisfy { row.mayStart(at: $0, calendar: cairo) } &&
              ![time(3, 2, 8, 59), time(3, 2, 17)].contains { row.mayStart(at: $0, calendar: cairo) }, "hours begin on time and end on time")
        row.days = [2] // March 1, 2027 is a Monday.
        check(row.mayStart(at: time(3, 1, 10), calendar: cairo) && !row.mayStart(at: time(3, 2, 10), calendar: cairo) &&
              !row.mayStart(at: time(3, 1, 18), calendar: cairo), "days and hours must both fit")

        row.hours = .init(from: 22 * 60, to: 2 * 60)
        check([time(3, 1, 22), time(3, 1, 23, 59), time(3, 2, 0), time(3, 2, 1, 59)].allSatisfy { row.mayStart(at: $0, calendar: cairo) },
              "Monday night's hours last into Tuesday")
        check(![time(3, 1, 1), time(3, 2, 2), time(3, 2, 22), time(3, 1, 21, 59)].contains { row.mayStart(at: $0, calendar: cairo) },
              "the night before Monday and Tuesday night aren't Monday night")
        row.days = nil; row.frequency = .oncePerDay
        row.lastStarted = time(3, 1, 23)
        check(!row.mayStart(at: time(3, 2, 1), calendar: cairo), "once a day means once a night when the hours run past midnight")
        row.lastStarted = time(3, 2, 1)
        check(row.mayStart(at: time(3, 2, 22), calendar: cairo), "a start after midnight doesn't use up the next night")
    }
    do {
        // Clocks go from 11:59 PM on Thursday, April 29 to 1 AM, and on Thursday, October 28 the hour before midnight comes twice.
        var row = EventReminder(title: "", trigger: .startsUp, days: [5], hours: .init(from: 22 * 60, to: 3 * 60))
        let spring = time(4, 29, 23, 59) + 60, autumn = time(10, 28, 22, 59) + 60
        check(cairo.component(.hour, from: spring) == 1 && row.mayStart(at: spring, calendar: cairo) &&
              row.mayStart(at: spring + 7199, calendar: cairo) && !row.mayStart(at: spring + 7200, calendar: cairo),
              "a night with an hour missing still ends when the clock says so")
        check([0, 3600, 7200, 5 * 3600 - 1].allSatisfy { row.mayStart(at: autumn + $0, calendar: cairo) } &&
              !row.mayStart(at: autumn + 5 * 3600, calendar: cairo), "a night with an extra hour does too")
        row.hours = .init(from: 23 * 60, to: 23 * 60 + 30)
        check(row.mayStart(at: autumn + 60, calendar: cairo) && !row.mayStart(at: autumn + 2400, calendar: cairo) &&
              row.mayStart(at: autumn + 3660, calendar: cairo), "hours that come twice count both times")
    }
    do {
        let (store, timers) = reminders([
            EventReminder(title: "any", trigger: .unlocks), EventReminder(title: "long", trigger: .unlocks, minAway: 60),
            EventReminder(title: "back", trigger: .comesBack)
        ])
        func started(_ event: MacEvent, away: TimeInterval?) -> [String] {
            timers.started = []; timers.active = []
            store.handle(event, away: away, at: morning)
            return timers.started.map(\.title)
        }
        check(started(.unlocked, away: 3599) == ["any"] && started(.unlocked, away: 3600) == ["any", "long"], "a short absence starts only what doesn't ask for a long one")
        check(started(.unlocked, away: nil) == ["any", "long"], "an absence of unknown length counts for unlocking")
        check(started(.cameBack, away: nil).isEmpty && started(.cameBack, away: 899).isEmpty && started(.cameBack, away: 900) == ["back"],
              "coming back takes a known break of 15 minutes unless it says otherwise")
    }

    // Quitting an app before its reminder is due
    do {
        let opened = MacEvent.openedApp(id: "com.apple.Safari"), quit = MacEvent.quitApp(id: "com.apple.Safari")
        let row = EventReminder(title: "tidy", trigger: safari, delay: 30, frequency: .oncePerDay, cancelsOnQuit: true)
        let url = freshURL()
        let (store, timers) = reminders([row, EventReminder(title: "stays", trigger: safari, delay: 30),
                                         EventReminder(title: "quit", trigger: .quitsApp(id: "com.apple.Safari", name: "Safari"))], url: url)
        store.handle(opened, at: morning)
        let stays = store.rows[1].lastTimer!
        store.handle(.quitApp(id: "com.apple.mail"), at: morning + 30)
        check(timers.active.count == 2, "quitting another app cancels nothing")
        store.handle(quit, at: morning + 60)
        check(timers.active == [stays, store.rows[2].lastTimer!], "quitting the app cancels only the timer that asked for it, and starts what waits for quitting")
        store.delete(store.rows[2].id)
        store.save(row) // As a page that was open since before had it.
        check(EventReminders(url: url).rows == store.rows, "a cancelled start is remembered")
        store.handle(opened, at: morning + 120)
        check(timers.started.map(\.title) == ["tidy", "stays", "quit", "tidy"], "a cancelled one never alerted, so it may start again that day")
        timers.alerting = [store.rows[0].lastTimer!]
        store.handle(quit, at: morning + 3600)
        check(timers.active.contains(store.rows[0].lastTimer!), "quitting doesn't take away an alert that is already waiting")
        timers.active = []; timers.alerting = []
        store.handle(quit, at: morning + 3700); store.handle(opened, at: morning + 3800)
        check(timers.started.filter { $0.title == "tidy" }.count == 2, "one that did alert is done for the day, whatever quits later")

        var off = store.rows[0]
        off.frequency = .everyTime; store.save(off)
        store.handle(opened, at: morning + 4000)
        off.isOn = false; store.save(off)
        store.handle(quit, at: morning + 4060)
        check(!timers.active.contains(store.rows[0].lastTimer!), "its running timer is cancelled even after the reminder was turned off")
    }

    // Trying one out
    do {
        let row = EventReminder(title: "try", trigger: .startsUp, delay: 30, kind: .task, frequency: .oncePerDay, isOn: false, days: [2])
        let (store, timers) = reminders([row])
        store.tryNow(row.id, at: morning)
        check(timers.started.map(\.due) == [morning] && store.rows == [row], "a try is due at once, whatever the reminder waits for, and isn't recorded")
        store.tryNow(row.id, at: morning + 0.3)
        check(timers.started.count == 1, "a double click tries once")
        let first = timers.active
        store.tryNow(row.id, at: morning + 60)
        check(timers.started.count == 2 && timers.active.count == 1 && timers.active.isDisjoint(with: first), "a later try takes the place of one left unanswered")
        timers.active = []
        store.tryNow(row.id, at: morning + 60.5)
        check(timers.started.count == 3, "an answered try can be repeated right away")
    }
    do {
        let row = EventReminder(title: "real", trigger: .startsUp, delay: 30)
        let (store, timers) = reminders([row])
        store.handle(.startedUp, at: morning)
        let real = store.rows
        store.tryNow(row.id, at: morning + 60); store.tryNow(row.id, at: morning + 120)
        check(timers.active.count == 2 && timers.active.contains(real[0].lastTimer!) && store.rows == real, "the real timer keeps running beside a try")
        timers.active.remove(real[0].lastTimer!)
        store.handle(.startedUp, at: morning + 180)
        check(timers.started.count == 4, "a try that waits doesn't hold back the real event")
    }

    // Editing
    do {
        let extras = EventReminder(title: "x", trigger: .plugsIn, kind: .task, minAway: 20, days: Set(1...7),
                                   hours: .init(from: 0, to: 1440), cancelsOnQuit: true)
        let (store, _) = reminders([extras])
        check(store.rows == [EventReminder(id: extras.id, title: "x", trigger: .plugsIn)], "saving drops what the trigger can't use and conditions that hold nothing back")
        var row = EventReminder(title: "x", trigger: .comesBack, minAway: 1, days: [], hours: .init(from: 540, to: 1440))
        check(row.cleaned.minAway == 5 && row.cleaned.days == nil && row.cleaned.hours == .init(from: 540, to: 0), "values out of range are put right")
        row.trigger = safari; row.delay = 10; row.cancelsOnQuit = true
        check(row.cleaned.minAway == nil && row.cleaned.cancelsOnQuit == true, "an app reminder with a delay keeps cancelling when it quits")
        row.delay = 0
        check(row.cleaned.cancelsOnQuit == nil, "without a delay there is nothing to cancel")
    }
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
        timers.active = []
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
            EventReminder(title: "Read", trigger: safari, delay: 5, kind: .task, isOn: false, days: [1, 7], hours: .init(from: 1320, to: 120),
                          cancelsOnQuit: true), EventReminder(title: "Gone", trigger: .unlocks)
        ], url: url)
        store.handle(.startedUp, at: morning)
        store.delete(store.rows[2].id)
        let read = EventReminders(url: url)
        check(store.error == nil && read.error == nil && read.rows == store.rows && read.rows.count == 2 && read.rows[0].lastStarted == morning,
              "reminders and what they started survive a restart, in a folder that didn't exist")
        check(names(beside: url) == ["event-reminders.json"], "a good file leaves no copies")
    }

    // A file from the first test build, which knew no conditions
    do {
        let url = freshURL(), id = UUID(), timer = UUID()
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
            {"rows":[{"id":"\(id)","title":"Old","trigger":{"opensApp":{"id":"com.apple.Safari","name":"Safari"}},"delay":30,"kind":"Reminder",
            "frequency":"oncePerDay","isOn":true,"lastStarted":\(morning.timeIntervalSinceReferenceDate),"lastTimer":"\(timer)"},
            {"id":"\(UUID())","title":"Wake","trigger":{"wakes":{}},"delay":0,"kind":"Reminder","frequency":"everyTime","isOn":false}]}
            """.utf8).write(to: url)
        let store = EventReminders(url: url)
        check(store.error == nil && store.rows.map(\.title) == ["Old", "Wake"] &&
              store.rows[0] == EventReminder(id: id, title: "Old", trigger: safari, delay: 30, frequency: .oncePerDay, lastStarted: morning, lastTimer: timer),
              "reminders saved by the first test build still load")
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
        store.handle(.woke, at: morning); store.handle(.woke, at: morning + 60)
        check(timers.started.count == 1 && store.error != nil, "a start that can't be recorded still isn't repeated")
        try setWritable(url, true)
        store.handle(.unlocked, at: morning + 120)
        check(store.error == nil && EventReminders(url: url).rows == store.rows && store.rows[0].lastStarted == morning,
              "it is written with the next event, and the error goes away")
    }

    let timings = [-5: "Right away", 0: "Right away", 30: "After 30 min", 60: "After 1 h", 90: "After 1 h 30 min", 9999: "After 23 h 59 min"]
    check(timings.allSatisfy { EventReminder(title: "", trigger: .wakes, delay: $0).timingText == $1 }, "delays read as hours and minutes")
    do {
        func text(_ row: EventReminder, _ locale: String = "en_US") -> String? {
            row.conditionsText(calendar: calendar("Africa/Cairo", locale), locale: Locale(identifier: locale))?
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        var row = EventReminder(title: "", trigger: .unlocks)
        check(text(row) == nil, "a reminder that is never held back has nothing to say")
        row.minAway = 90
        check(text(row) == "After 1 h 30 min away", "an absence reads on its own")
        row.days = Set(2...6); row.hours = .init(from: 540, to: 1050)
        check(text(row) == "Weekdays 9 AM to 5:30 PM, after 1 h 30 min away", "conditions read as one phrase")
        row.minAway = nil
        print(["en_GB", "de_DE", "en_EG", "fr_FR", "ar_EG", "en_US@hours=h23"].map { "\($0): \(text(row, $0) ?? "nil")" })
        check(text(row, "en_GB") == "Weekdays 09:00 to 17:30", "a 24-hour clock shows its minutes")
        row.hours = nil
        check(text(row, "en_EG") == "Mon, Tue, Wed, Thu, Fri", "Monday to Friday isn't the working week everywhere")
        row.days = Set(1...5)
        check(text(row, "en_EG") == "Weekdays" && text(row) == "Sun, Mon, Tue, Wed, Thu", "weekdays follow the region")
        row.days = [1, 2]
        check(text(row) == "Sun, Mon" && text(row, "en_GB") == "Mon, Sun", "days are listed from the first day of the week")

        func last(_ date: Date?, now: Date) -> String {
            EventReminder(title: "", trigger: .wakes, lastStarted: date)
                .lastStartedText(now: now, calendar: cairo, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let now = time(4, 30, 8)
        check(last(nil, now: now) == "Hasn’t started yet" && last(time(4, 30, 7, 12), now: now) == "Last started today at 7:12 AM" &&
              last(time(4, 29, 23), now: now) == "Last started yesterday at 11:00 PM" && last(time(3, 1, 9), now: now) == "Last started on Mar 1 at 9:00 AM" &&
              last(time(3, 1, 9), now: now + 400 * 86_400) == "Last started on Mar 1, 2027 at 9:00 AM", "the last start names its day")
    }
    do {
        let (store, timers) = reminders(EventReminder.examples(hasCalendar: true))
        EventReminder.examples.forEach { store.save($0) }
        check(store.rows == EventReminder.examples, "adding an example twice adds it once, as shown")
        store.handle(.startedUp, at: morning); store.handle(.cameBack, away: 1800, at: morning); store.handle(.openedApp(id: "com.apple.iCal"), at: morning)
        check(timers.started.count == 3, "each example starts from its event")
        check(EventReminder.examples(hasCalendar: false).allSatisfy { !$0.triggerText.contains("Calendar") }, "a Mac without Calendar isn't offered its example")
    }
    check(EventReminder(title: "", trigger: safari).triggerText == "When I open Safari", "an app trigger names the app")
}
