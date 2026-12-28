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
    /// Apps are opened many times a day; the other events are rarer.
    static func defaultFrequency(for trigger: Trigger) -> Frequency {
        if case .opensApp = trigger { return .oncePerDay }
        return .everyTime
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
        let minutes = Self.clampedDelay(delay), h = minutes / 60, m = minutes % 60
        if minutes == 0 { return "Right away" }
        return "After " + [h > 0 ? "\(h) h" : nil, m > 0 ? "\(m) min" : nil].compactMap { $0 }.joined(separator: " ")
    }
    var frequencyText: String { frequency == .everyTime ? "Every time" : "Once a day" }

    /// With a title and delay a timer can be started from.
    var cleaned: EventReminder {
        var row = self
        row.title = EntryText.oneLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        row.delay = Self.clampedDelay(delay)
        return row
    }

    func matches(_ event: MacEvent) -> Bool { trigger.event == event }
    /// Compares days instead of counting hours, so a `lastStarted` left in the future by a clock that was
    /// moved back doesn't hold the reminder until that day comes.
    func mayStart(at now: Date, calendar: Calendar = .current) -> Bool {
        guard frequency == .oncePerDay, let lastStarted else { return true }
        return !calendar.isDate(lastStarted, inSameDayAs: now)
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
