import Foundation

/// Commands arrive only from a paired transport. This layer still validates the payload,
/// and must not touch the user's current editor or replace existing ledger entries.
struct RemoteReminderCommand: Decodable {
    let version: Int
    let id: UUID
    let type: String
    let issuedAtMs: Int64
    let expiresAtMs: Int64
    let title: String?
    let minutes: Int?
    var reminderId: UUID? = nil

    var validatedTitle: String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              (1...160).contains(title.unicodeScalars.count),
              !title.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return title
    }

    func accepts(at now: Date) -> Bool {
        let current = Self.milliseconds(now)
        let (ttl, overflow) = expiresAtMs.subtractingReportingOverflow(issuedAtMs)
        return version == 1 && !overflow && (1...5000).contains(ttl)
            && issuedAtMs <= current + 2000 && current < expiresAtMs
    }

    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

struct RemoteReminderReply: Encodable {
    var version = 1
    let id: String
    let status: String
    var dueAtMs: Int64?
    var timers: [TimerSummary]?
    var reminderId: String?

    struct TimerSummary: Encodable {
        let id: String
        let title: String
        let kind: String
        let dueAtMs: Int64
    }

    static func rejecting(_ id: UUID) -> Self {
        Self(id: id.uuidString.lowercased(), status: "rejected")
    }
}

extension Timeline {
    /// Caller must commit the ledger before returning a saved reply. Stable reminder IDs
    /// prevent a retry with the same request ID from adding the same reminder twice.
    mutating func applyRemoteReminder(_ command: RemoteReminderCommand, at now: Date) -> (RemoteReminderReply, Bool) {
        let id = command.id.uuidString.lowercased()
        let rejected = (RemoteReminderReply.rejecting(command.id), false)
        guard command.accepts(at: now) else { return rejected }
        switch command.type {
        case "get_mac_status":
            return (.init(id: id, status: "online"), false)
        case "cancel_reminder":
            guard let target = command.reminderId,
                  rows.contains(where: { $0.id == target && $0.kind == .reminder && $0.endedAt == nil })
            else { return rejected }
            finish(target, cancelled: true, now: now)
            return (.init(id: id, status: "cancelled", reminderId: target.uuidString.lowercased()), true)
        case "list_active_timers":
            let summaries = active.prefix(50).map { row in
                RemoteReminderReply.TimerSummary(id: row.id.uuidString.lowercased(), title: String(String.UnicodeScalarView(row.title.unicodeScalars.prefix(160))),
                                                  kind: row.kind.rawValue,
                                                  dueAtMs: RemoteReminderCommand.milliseconds(row.dueAt))
            }
            return (.init(id: id, status: "listed", timers: summaries), false)
        case "create_reminder":
            guard let title = command.validatedTitle, let minutes = command.minutes,
                  (1...999).contains(minutes) else { return rejected }
            let requestedDueMs = command.issuedAtMs + Int64(minutes) * 60_000
            let due = Date(timeIntervalSince1970: Double(requestedDueMs) / 1000)
            if let previous = rows.first(where: { $0.id == command.id }) {
                guard previous.kind == .reminder, previous.title == title,
                      RemoteReminderCommand.milliseconds(previous.dueAt) == requestedDueMs else { return rejected }
                return (.init(id: id, status: "saved", dueAtMs: requestedDueMs), false)
            }
            rows.append(Entry(id: command.id, title: title, kind: .reminder, createdAt: now, dueAt: due))
            return (.init(id: id, status: "saved", dueAtMs: requestedDueMs), true)
        default:
            return rejected
        }
    }
}
