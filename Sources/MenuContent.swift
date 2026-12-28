import Foundation

/// Reminders whose alert closed by itself, newest first, kept until the person has seen the list.
struct MissedReminders: Codable, Equatable {
    private(set) var rows: [Entry] = []
    init() {}
    /// Reads what an earlier launch kept.
    init(saved: Data?) { if let saved, let read = try? JSONDecoder().decode(Self.self, from: saved) { self = read } }
    var saved: Data? { rows.isEmpty ? nil : try? JSONEncoder().encode(self) }
    mutating func add(_ row: Entry) {
        guard !rows.contains(where: { $0.id == row.id }) else { return }
        rows.insert(row, at: 0)
    }
    mutating func remove(_ ids: Set<UUID>) { rows.removeAll { ids.contains($0.id) } }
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
        "\(EntryText.isolated(shortened(row.title))), " + (row.alerted ? "due" : "\(StatusCountdown.label(now: now, dueAt: row.dueAt)) left")
    }
    static func missed(_ row: Entry) -> String {
        "\(EntryText.isolated(shortened(row.title))), \(row.dueAt.formatted(date: .omitted, time: .shortened))"
    }
    /// When a missed reminder was due, with the day once that isn't today.
    static func missedTime(_ row: Entry, now: Date, calendar: Calendar = .current) -> String {
        let today = calendar.isDate(row.dueAt, inSameDayAs: now)
        return "Due " + row.dueAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
    }
    /// What VoiceOver reads for the menu-bar icon.
    static func iconLabel(stamp: String, missed: Int) -> String {
        (["Tockpin"] + (stamp.isEmpty ? [] : [stamp]) + (missed == 0 ? [] : ["\(missed) missed reminder\(missed == 1 ? "" : "s")"]))
            .joined(separator: ", ")
    }
    static func shortened(_ text: String, to length: Int = 40) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count <= length ? line : line.prefix(length - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
