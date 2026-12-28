import Foundation

/// Reminders whose alert closed by itself, kept until the person has seen the list.
struct MissedReminders {
    private(set) var rows: [Entry] = []
    mutating func add(_ row: Entry) {
        guard !rows.contains(where: { $0.id == row.id }) else { return }
        rows.insert(row, at: 0)
    }
    mutating func clear() { rows.removeAll() }
}

/// The wording and order of the timers listed in the status menu.
enum MenuContent {
    static let limit = 8

    /// Running timers, soonest first. Ones that are due but unanswered follow.
    static func timers(_ active: [Entry]) -> [Entry] {
        Array((active.filter { !$0.alerted } + active.filter(\.alerted)).prefix(limit))
    }
    static func timer(_ row: Entry, now: Date) -> String {
        "\(shortened(row.title)), " + (row.alerted ? "due" : "\(StatusCountdown.label(now: now, dueAt: row.dueAt)) left")
    }
    static func missed(_ row: Entry) -> String {
        "\(shortened(row.title)), \(row.dueAt.formatted(date: .omitted, time: .shortened))"
    }
    static func shortened(_ text: String, to length: Int = 40) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count <= length ? line : line.prefix(length - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
