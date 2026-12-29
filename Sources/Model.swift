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
    /// Started by an event on the Mac, not by the person. False once the person snoozed it: it is theirs from then on.
    var automatic: Bool?

    func isDue(at now: Date) -> Bool { alerted || dueAt <= now }
    /// Alerted the moment it was started, so perhaps in the middle of what the person was doing.
    var interrupts: Bool { automatic == true && dueAt <= createdAt }
}
struct Timeline {
    /// In the order they were added.
    private(set) var running: [Entry] = []
    /// Newest first. Apart from `running` because it only grows, while the clock reads the running rows every second.
    private(set) var history: [Entry] = []
    /// History lines that could not be read. They go back to disk as they were found.
    private(set) var damaged: [Data] = []
    // What the store still has to write: rows to append, or a history that must be written again.
    private(set) var unsavedHistory: [Entry] = []
    private(set) var historyEdited = false

    init(running: [Entry] = [], history: [Entry] = [], damaged: [Data] = []) {
        self.running = running; self.history = history.sorted(by: Self.newerFirst); self.damaged = damaged
    }
    private static func newerFirst(_ a: Entry, _ b: Entry) -> Bool {
        let x = a.endedAt ?? .distantPast, y = b.endedAt ?? .distantPast
        return x == y ? a.createdAt < b.createdAt : x > y
    }
    var rows: [Entry] { history.reversed() + running }
    var active: [Entry] { running.sorted { $0.dueAt < $1.dueAt } }
    /// One the person started, before any that started by itself.
    var lastCancellableReminder: Entry? {
        let reminders = running.filter { $0.kind == .reminder && !$0.alerted }
        return reminders.last { $0.automatic != true } ?? reminders.last
    }
    var pending: [Entry] { active.filter(\.alerted) }
    var statusEntry: Entry? {
        let entries = active
        // An overdue task may remain visible, but it isn't the next countdown.
        return entries.first { !$0.alerted } ?? entries.first { $0.kind == .task }
    }
    func entry(_ id: UUID) -> Entry? {
        running.first { $0.id == id } ?? history.first { $0.id == id }
    }
    mutating func add(_ title: String, _ kind: Kind, due: Date, now: Date = Date()) -> Entry {
        let row = Entry(title: Self.label(title), kind: kind, createdAt: now, dueAt: due)
        add(row)
        return row
    }
    mutating func add(_ row: Entry) { running.append(row) }
    private static func label(_ title: String) -> String {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? "Tockpin Timer" : label
    }
    mutating func rename(_ id: UUID, _ title: String) {
        if let i = running.firstIndex(where: { $0.id == id }) { running[i].title = Self.label(title) }
    }
    @discardableResult mutating func reconcile(at now: Date = Date()) -> Bool {
        var changed = false
        for i in running.indices where !running[i].alerted && running[i].dueAt <= now {
            running[i].alerted = true; changed = true
        }
        return changed
    }
    mutating func extend(_ id: UUID, seconds: Double, now: Date = Date()) {
        guard let i = running.firstIndex(where: { $0.id == id }) else { return }
        // A due timer counts from now, even if the clock has since moved back behind its deadline.
        let start = running[i].alerted ? now : max(now, running[i].dueAt)
        if running[i].alerted { running[i].automatic = false }
        running[i].dueAt = start.addingTimeInterval(seconds); running[i].alerted = false
    }
    mutating func finish(_ id: UUID, cancelled: Bool = false, now: Date = Date()) {
        guard let i = running.firstIndex(where: { $0.id == id }) else { return }
        var row = running.remove(at: i)
        row.endedAt = now; row.cancelled = cancelled; row.alerted = false
        history.insert(row, at: history.firstIndex { Self.newerFirst(row, $0) } ?? history.endIndex)
        unsavedHistory.append(row)
    }
    /// Starts a timer for an event on the Mac, in place of the one its last event left. One that was snoozed stays.
    /// `takesSyncID`: along with the Apple reminder linked to that one.
    mutating func startAutomatic(_ title: String, _ kind: Kind, due: Date, replacing last: UUID?, takesSyncID: Bool = false, now: Date) -> Entry {
        var row = add(title, kind, due: due, now: now)
        row.automatic = true
        let last = running.contains { $0.id == last && $0.automatic == false } ? nil : last
        if takesSyncID, let last, let link = entry(last)?.reminderID {
            setSyncID(last, nil)
            row.reminderID = link
        }
        running[running.count - 1] = row
        if let last, running.contains(where: { $0.id == last }) { finish(last, cancelled: true, now: now) }
        reconcile(at: now)
        return row
    }
    /// Starts an ended reminder again. An Apple reminder linked to it moves along.
    mutating func remindAgain(_ row: Entry, seconds: Double, now: Date = Date()) -> Entry {
        let link = entry(row.id)?.reminderID
        if link != nil { setSyncID(row.id, nil) }
        let again = Entry(title: row.title, kind: row.kind, createdAt: now, dueAt: now.addingTimeInterval(seconds), reminderID: link)
        add(again)
        return again
    }
    mutating func removeHistory(_ id: UUID? = nil) {
        if let id {
            guard let i = history.firstIndex(where: { $0.id == id }) else { return }
            history.remove(at: i)
        } else {
            history = []; damaged = []
        }
        historyEdited = true
    }
    func records(history: Bool, kind: Kind?, query: String) -> [Entry] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (history ? self.history : active).filter {
            (kind == nil || $0.kind == kind) && (text.isEmpty || $0.title.localizedStandardContains(text))
        }
    }
    mutating func setSyncID(_ id: UUID, _ syncID: String?) {
        if let i = running.firstIndex(where: { $0.id == id }) { running[i].reminderID = syncID }
        else if let i = history.firstIndex(where: { $0.id == id }) { history[i].reminderID = syncID; historyEdited = true }
    }
    mutating func markSaved() { unsavedHistory = []; historyEdited = false }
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
            if date > now { return .future(date) }
            // The hour that repeats when daylight saving ends.
            let again = date.addingTimeInterval(3600), clock = calendar.dateComponents([.hour, .minute], from: again)
            return again > now && clock.hour == h && clock.minute == minute ? .future(again) : .elapsed
        }
        // "1h 15m", "1.5h", "90s"; "1h 15" can only mean minutes.
        let units = s.wholeMatch(of: /[0-9.]+\s*h\s*[0-9]+/) == nil ? s : s + "m"
        if let m = units.wholeMatch(of: /(?:([0-9]+(?:\.[0-9]+)?)\s*h)?\s*(?:([0-9]+(?:\.[0-9]+)?)\s*m)?\s*(?:([0-9]+)\s*s)?/) {
            func amount(_ text: Substring?) -> Double { text.flatMap { Double($0) } ?? 0 }
            let seconds = amount(m.1) * 3600 + amount(m.2) * 60 + amount(m.3)
            return seconds >= 1 && seconds <= 86_400 ? .future(now.addingTimeInterval(seconds)) : .invalid
        }
        return .invalid
    }
    /// Text that is, or may still become, a time `resolve` reads. Letters may stand alone so a number can be retyped.
    static func allowsPartial(_ input: String) -> Bool {
        let s = input.lowercased()
        guard s.count <= 9 else { return false }
        if s.contains(":") { return s.wholeMatch(of: /[ ]*[0-9]{1,2}:[0-9]{0,2}[ ]*[ap]?m?[ ]*/) != nil }
        guard s.allSatisfy({ "0123456789hmsap. ".contains($0) }), s.filter({ $0 == "." }).count <= 1,
              s.firstMatch(of: /[0-9]{4}/) == nil else { return false }
        let letters = s.filter(\.isLetter), used = Set(letters)
        return used.count == letters.count && ["hms", "am", "pm"].contains { used.isSubset(of: $0) }
    }
}
