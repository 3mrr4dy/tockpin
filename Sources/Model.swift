import Foundation

enum Kind: String, Codable, CaseIterable, Identifiable {
    case reminder = "Reminder", task = "Task"
    var id: Self { self }
    var symbol: String { self == .reminder ? "bell" : "checkmark.circle" }
}
struct Entry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var kind: Kind
    var createdAt = Date()
    var dueAt: Date
    var alerted = false
    var endedAt: Date?
    var cancelled = false
    var reminderID: String?
}
struct Timeline: Codable {
    var rows: [Entry] = []
    var active: [Entry] { rows.filter { $0.endedAt == nil }.sorted { $0.dueAt < $1.dueAt } }
    var history: [Entry] { rows.filter { $0.endedAt != nil }.sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) } }
    var lastCancellableReminder: Entry? { rows.last { $0.kind == .reminder && $0.endedAt == nil && !$0.alerted } }
    var pending: [Entry] { active.filter(\.alerted) }
    var statusEntry: Entry? {
        let entries = active
        // An overdue task may remain visible, but it isn't the next countdown.
        return entries.first { !$0.alerted } ?? entries.first { $0.kind == .task }
    }
    mutating func add(_ title: String, _ kind: Kind, due: Date, now: Date = Date()) -> Entry {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let row = Entry(title: label.isEmpty ? "Tockpin Timer" : label, kind: kind, createdAt: now, dueAt: due)
        rows.append(row)
        return row
    }
    @discardableResult mutating func reconcile(at now: Date = Date()) -> Bool {
        var changed = false
        for i in rows.indices where rows[i].endedAt == nil && !rows[i].alerted && rows[i].dueAt <= now {
            rows[i].alerted = true; changed = true
        }
        return changed
    }
    mutating func extend(_ id: UUID, seconds: Double, now: Date = Date()) {
        guard let i = rows.firstIndex(where: { $0.id == id && $0.endedAt == nil }) else { return }
        rows[i].dueAt = max(now, rows[i].dueAt).addingTimeInterval(seconds); rows[i].alerted = false
    }
    mutating func finish(_ id: UUID, cancelled: Bool = false, now: Date = Date()) {
        guard let i = rows.firstIndex(where: { $0.id == id && $0.endedAt == nil }) else { return }
        rows[i].endedAt = now; rows[i].cancelled = cancelled; rows[i].alerted = false
    }
    mutating func removeHistory(_ id: UUID? = nil) {
        rows.removeAll { $0.endedAt != nil && (id == nil || $0.id == id) }
    }
    func records(history: Bool, kind: Kind?, query: String) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (history ? self.history : active).filter {
            (kind == nil || $0.kind == kind) && (text.isEmpty || $0.title.localizedStandardContains(text))
        }
    }
    mutating func setSyncID(_ id: UUID, _ syncID: String?) {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[i].reminderID = syncID
    }
    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
    static func load(from url: URL) throws -> Timeline {
        do { return try JSONDecoder().decode(Timeline.self, from: Data(contentsOf: url)) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return Timeline() }
    }
}
enum AlertSoundChoice: Equatable {
    case silent, pong, notification, task

    init(kind: Kind, enabled: Bool, alternate: Bool, taskEnabled: Bool) {
        if !enabled { self = .silent }
        else if kind == .task { self = taskEnabled ? .task : .silent }
        else { self = alternate ? .notification : .pong }
    }

    var systemResourceName: String? {
        switch self {
        case .silent: nil
        case .pong: "TockpinAlertPong.wav"
        case .notification: "TockpinAlertNotification.wav"
        case .task: "TockpinAlertTask.wav"
        }
    }
}

enum Due {
    enum Resolution: Equatable {
        case future(Date), elapsed, invalid
        var date: Date? { if case .future(let date) = self { return date }; return nil }
    }
    static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
        resolve(input, now: now, calendar: calendar).date
    }
    static func resolve(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> Resolution {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let n = Int(s), (1...999).contains(n) { return .future(now.addingTimeInterval(Double(n) * 60)) }
        if let m = s.wholeMatch(of: /([0-9]{1,2})(?::([0-9]{2}))?\s*(am|pm)?/),
           m.2 != nil || m.3 != nil, let hour = Int(m.1) {
            let minute = m.2.flatMap { Int($0) } ?? 0
            guard minute < 60 else { return .invalid }
            let h: Int
            if let meridiem = m.3 {
                guard (1...12).contains(hour) else { return .invalid }
                h = hour % 12 + (meridiem == "pm" ? 12 : 0)
            } else {
                guard hour < 24 else { return .invalid }
                h = hour
            }
            guard let date = calendar.date(bySettingHour: h, minute: minute, second: 0, of: now,
                                           matchingPolicy: .strict),
                  calendar.isDate(date, inSameDayAs: now) else { return .invalid }
            return date > now ? .future(date) : .elapsed
        }
        return .invalid
    }
}
