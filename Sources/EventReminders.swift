import Foundation

/// The saved event reminders, and what happens when one of their events arrives.
@MainActor final class EventReminders: ObservableObject {
    @Published private(set) var rows: [EventReminder] = []
    @Published var error: String?
    /// Starts a timer for this reminder, due at this time. Returns its id, or nil when it didn't start.
    var start: (EventReminder, Date) -> UUID? = { _, _ in nil }
    /// Whether the timer with this id still runs or waits for an answer.
    var isActive: (UUID) -> Bool = { _ in false }

    /// Without a file the reminders are kept in memory only.
    init(url: URL?) {}

    func save(_ row: EventReminder) {
        if let i = rows.firstIndex(where: { $0.id == row.id }) { rows[i] = row } else { rows.append(row) }
    }
    func delete(_ id: UUID) { rows.removeAll { $0.id == id } }

    func handle(_ event: MacEvent, at now: Date = Date()) {}
}
