import Foundation

// Stands in for the names that come with the event engine.
extension EventReminders {
    enum Status { case neverStarted, counting(until: Date), waiting(since: Date), doneToday(at: Date), last(Date) }
    func status(of row: EventReminder, now: Date) -> Status {
        guard let last = row.lastStarted else { return .neverStarted }
        if let timer = row.lastTimer, isActive(timer) {
            let due = last.addingTimeInterval(Double(row.delay) * 60)
            return due > now ? .counting(until: due) : .waiting(since: due)
        }
        return row.mayStart(at: now) ? .last(last) : .doneToday(at: last)
    }
    func setOn(_ id: UUID, _ on: Bool) {
        guard var row = rows.first(where: { $0.id == id }) else { return }
        row.isOn = on
        save(row)
    }
    func reminder(startedBy timer: UUID) -> EventReminder? { rows.first { $0.lastTimer == timer } }
}
