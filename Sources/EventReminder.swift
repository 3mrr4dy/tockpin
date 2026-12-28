import Foundation

/// Something that happens on the Mac.
enum MacEvent: Equatable {
    case openedApp(id: String), startedUp, woke, unlocked
}

/// A reminder that starts from an event instead of a set time.
struct EventReminder: Codable, Identifiable, Equatable {
    enum Trigger: Codable, Hashable {
        /// The app's bundle identifier, and its name for display.
        case opensApp(id: String, name: String)
        case startsUp, wakes, unlocks
    }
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

    func matches(_ event: MacEvent) -> Bool {
        switch (trigger, event) {
        case (.opensApp(let id, _), .openedApp(let opened)): id == opened
        case (.startsUp, .startedUp), (.wakes, .woke), (.unlocks, .unlocked): true
        default: false
        }
    }
}
