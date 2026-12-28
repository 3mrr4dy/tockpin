import Foundation

/// Something that happens on the Mac.
enum MacEvent: Equatable {
    case openedApp(id: String), quitApp(id: String), startedUp, woke, unlocked, cameBack, connectedDisplay, pluggedIn
}

/// A reminder that starts from an event instead of a set time.
struct EventReminder: Codable, Identifiable, Equatable {
    enum Trigger: Codable, Hashable {
        /// The app's bundle identifier, and its name for display.
        case opensApp(id: String, name: String), quitsApp(id: String, name: String)
        case startsUp, wakes, unlocks, comesBack, connectsDisplay, plugsIn
    }
    /// Minutes after midnight. `from` later than `to` runs past midnight.
    struct Hours: Codable, Equatable { var from: Int, to: Int }
    enum Frequency: String, Codable, CaseIterable { case everyTime, oncePerDay }

    var id = UUID()
    var title: String
    var trigger: Trigger
    /// Minutes from the event to the alert. 0 alerts right away.
    var delay = 0
    var kind = Kind.reminder
    var frequency = Frequency.everyTime
    var isOn = true
    var lastStarted: Date?
    /// The timer it started last, so one that still runs isn't started twice.
    var lastTimer: UUID?
    /// That timer was cancelled because its app quit, so it doesn't use up the day.
    var cancelledEarly: Bool?
    // Optional, so files saved before these existed still read.
    /// For waking, unlocking and coming back: only after at least this many minutes away.
    var minAway: Int?
    /// `Calendar` weekdays (1 is Sunday). Nil is every day.
    var days: Set<Int>?
    var hours: Hours?
    /// For a delayed reminder that starts with an app: quitting the app first cancels it.
    var cancelsOnQuit: Bool?

    /// The longest delay, 23 h 59 min.
    static let maxDelay = 23 * 60 + 59
    static func clampedDelay(_ minutes: Int) -> Int { min(maxDelay, max(0, minutes)) }
    /// The shortest break there is to come back from, and the usual one.
    static let shortestBreak = 5, usualBreak = 15
    /// Apps are opened many times a day; the other events are rarer, or something was finished with them.
    static func defaultFrequency(for trigger: Trigger) -> Frequency {
        if case .opensApp = trigger { return .oncePerDay }
        return .everyTime
    }
    static func defaultMinAway(for trigger: Trigger) -> Int? { trigger == .comesBack ? usualBreak : nil }

    /// For an empty page. Their ids stay the same, so adding one twice in a row doesn't double it.
    static let examples = [
        EventReminder(title: "Review messages", trigger: .startsUp, delay: 30),
        EventReminder(title: "Pick one thing to do next", trigger: .comesBack, minAway: usualBreak),
        EventReminder(title: "Plan the day", trigger: .opensApp(id: "com.apple.iCal", name: "Calendar"), frequency: .oncePerDay)
    ]
    static func examples(hasCalendar: Bool) -> [EventReminder] {
        examples.filter { hasCalendar || $0.trigger.event != .openedApp(id: "com.apple.iCal") }
    }

    var triggerText: String {
        switch trigger {
        case .opensApp(_, let name): "When I open \(name)"
        case .quitsApp(_, let name): "When I quit \(name)"
        case .startsUp: "When I turn on this Mac"
        case .wakes: "When this Mac wakes up"
        case .unlocks: "When I unlock this Mac"
        case .comesBack: "When I come back"
        case .connectsDisplay: "When I connect a display"
        case .plugsIn: "When I plug in the charger"
        }
    }
    var timingText: String {
        let minutes = Self.clampedDelay(delay)
        return minutes == 0 ? "Right away" : "After " + Self.length(minutes)
    }
    private static func length(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return [h > 0 ? "\(h) h" : nil, m > 0 ? "\(m) min" : nil].compactMap { $0 }.joined(separator: " ")
    }
    var frequencyText: String { frequency == .everyTime ? "Every time" : "Once a day" }

    /// When it's held back, in a few words. Nil when it never is.
    var conditionsText: String? { conditionsText(calendar: .current, locale: .current) }
    func conditionsText(calendar: Calendar, locale: Locale) -> String? {
        let time = [days.map { Self.text(for: $0, calendar: calendar, locale: locale) }, hours?.text(locale: locale)]
            .compactMap { $0 }.joined(separator: " ")
        guard let minAway else { return time.isEmpty ? nil : time }
        let away = "\(Self.length(minAway)) away"
        return time.isEmpty ? "After \(away)" : "\(time), after \(away)"
    }
    /// The days that aren't the weekend, which isn't the same everywhere.
    static func weekdays(calendar: Calendar = .current, locale: Locale = .current) -> Set<Int> {
        var calendar = calendar
        calendar.locale = locale
        let noon = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0)) + 12 * 3600
        return Set((0..<7).map { noon + Double($0) * 86_400 }.filter { !calendar.isDateInWeekend($0) }
            .map { calendar.component(.weekday, from: $0) })
    }
    private static func text(for days: Set<Int>, calendar: Calendar, locale: Locale) -> String {
        var calendar = calendar
        calendar.locale = locale
        let week = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }, weekdays = Self.weekdays(calendar: calendar, locale: locale)
        if days == weekdays { return "Weekdays" }
        if days == Set(week).subtracting(weekdays) { return "Weekends" }
        func names(_ days: [Int]) -> String { days.map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ") }
        if days.count == 6 { return "Every day but " + names(week.filter { !days.contains($0) }) }
        return names(week.filter(days.contains))
    }

    func lastStartedText(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let lastStarted else { return "Hasn’t started yet" }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let day: String
        if calendar.isDate(lastStarted, inSameDayAs: now) { day = "today" }
        else if calendar.isDate(lastStarted, inSameDayAs: calendar.startOfDay(for: now) - 1) { day = "yesterday" }
        else {
            let date = style.day().month(.abbreviated)
            day = "on " + lastStarted.formatted(calendar.isDate(lastStarted, equalTo: now, toGranularity: .year) ? date : date.year())
        }
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return "Last started \(day) at \(lastStarted.formatted(time))"
    }

    /// Only what can be used: a title and delay a timer can be started from, and nothing its trigger has no use for.
    var cleaned: EventReminder {
        var row = self
        row.title = EntryText.oneLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        row.delay = Self.clampedDelay(delay)
        if row.delay == 0 { row.kind = .reminder }
        switch trigger {
        case .comesBack: row.minAway = min(Self.maxDelay, max(Self.shortestBreak, minAway ?? Self.usualBreak))
        case .wakes, .unlocks: row.minAway = minAway.flatMap { $0 > 0 ? min(Self.maxDelay, $0) : nil }
        default: row.minAway = nil
        }
        if case .opensApp = trigger, row.delay > 0, cancelsOnQuit == true {} else { row.cancelsOnQuit = nil }
        let known = days?.intersection(1...7) ?? []
        row.days = known.isEmpty || known.count == 7 ? nil : known
        row.hours = hours?.cleaned
        return row
    }

    func matches(_ event: MacEvent) -> Bool { trigger.event == event }
    /// Whether this event ends the wait of the timer it started.
    func isCancelled(by event: MacEvent) -> Bool {
        // Without `lastStarted` that timer came from another event, before this one was chosen.
        guard case .opensApp(let id, _) = trigger, cancelsOnQuit == true, lastStarted != nil else { return false }
        return event == .quitApp(id: id)
    }

    /// Whether an event at this time, after this long away, may start it.
    func mayStart(at now: Date, away: TimeInterval? = nil, calendar: Calendar = .current) -> Bool {
        let day = self.day(of: now, calendar)
        if let hours, !hours.contains(now, calendar) { return false }
        if let days, !days.contains(calendar.component(.weekday, from: day)) { return false }
        switch trigger {
        case .comesBack:
            guard let away, away >= Double(minAway ?? Self.usualBreak) * 60 else { return false }
        case .wakes, .unlocks:
            if let away, let minAway, away < Double(minAway) * 60 { return false }
        default: break
        }
        // Compares days instead of counting hours, so a `lastStarted` left in the future by a clock that was
        // moved back doesn't hold the reminder until that day comes.
        guard frequency == .oncePerDay, cancelledEarly != true, let lastStarted else { return true }
        return !calendar.isDate(self.day(of: lastStarted, calendar), inSameDayAs: day)
    }
    /// A moment in the day this time counts for. Hours past midnight still belong to the day they began on.
    private func day(of date: Date, _ calendar: Calendar) -> Date {
        guard let hours, hours.from > hours.to, Hours.minute(of: date, calendar) < hours.to else { return date }
        return calendar.startOfDay(for: date) - 1
    }
}

extension EventReminder.Hours {
    static func minute(of date: Date, _ calendar: Calendar) -> Int {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }
    /// Reads the clock instead of adding up time, so it stays right on days that are longer or shorter.
    func contains(_ date: Date, _ calendar: Calendar) -> Bool {
        let minute = Self.minute(of: date, calendar)
        return from <= to ? from <= minute && minute < to : from <= minute || minute < to
    }
    /// Nil when it's the whole day.
    var cleaned: Self? {
        func clock(_ minute: Int) -> Int { (minute % 1440 + 1440) % 1440 }
        let hours = Self(from: clock(from), to: clock(to))
        return hours.from == hours.to ? nil : hours
    }
    func text(locale: Locale = .current) -> String { "\(Self.text(from, locale)) to \(Self.text(to, locale))" }
    private static func text(_ minute: Int, _ locale: Locale) -> String {
        // Any day will do, in a time zone without changes.
        let time = Date(timeIntervalSinceReferenceDate: Double(minute) * 60)
        let whole = time.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: .gmt))
        // "9 AM" is enough, but a bare "09" isn't.
        guard minute % 60 == 0 && whole.contains(where: \.isLetter) else { return whole }
        return time.formatted(Date.FormatStyle(locale: locale, timeZone: .gmt).hour())
    }
}

extension EventReminder.Trigger {
    var event: MacEvent {
        switch self {
        case .opensApp(let id, _): .openedApp(id: id)
        case .quitsApp(let id, _): .quitApp(id: id)
        case .startsUp: .startedUp
        case .wakes: .woke
        case .unlocks: .unlocked
        case .comesBack: .cameBack
        case .connectsDisplay: .connectedDisplay
        case .plugsIn: .pluggedIn
        }
    }
}
