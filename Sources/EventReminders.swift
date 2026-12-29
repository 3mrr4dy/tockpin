import Combine
import Foundation

/// The saved event reminders, and what happens when one of their events arrives.
@MainActor final class EventReminders: ObservableObject {
    enum Status: Equatable { case neverStarted, counting(until: Date), waiting(since: Date), doneToday(at: Date), last(Date) }

    /// The same event again this soon belongs to the same return, so it leaves an alert that just came alone.
    private static let sameReturn = 60.0
    private struct File: Codable { var rows: [EventReminder] }
    /// Reads the rows it can, so one that fails doesn't take the others with it.
    private struct FoundFile: Decodable {
        struct Row: Decodable {
            let value: EventReminder?
            init(from decoder: Decoder) { value = try? EventReminder(from: decoder) }
        }
        var rows: [Row]
    }

    @Published private(set) var rows: [EventReminder] = []
    @Published var error: String?
    /// Starts a timer for this reminder, due at this time, in place of its last one if that is still there and
    /// wasn't snoozed.
    /// Returns its id, or nil when it didn't start.
    var start: (EventReminder, Date) -> UUID? = { _, _ in nil }
    /// The timer with this id, while it runs or waits for an answer.
    var timer: (UUID) -> Entry? = { _ in nil }
    /// Cancels a timer this started.
    var cancel: (UUID) -> Void = { _ in }
    /// Gives a timer this started another title.
    var rename: (UUID, String) -> Void = { _, _ in }

    private let url: URL?
    /// The file holds something that couldn't be read. It is copied before the first change replaces it.
    private var mustKeepCopy = false
    /// `rows` holds something that could not be written yet.
    private(set) var unsaved = false
    private var saveFailure: String?

    /// Without a file the reminders are kept in memory only.
    init(url: URL?) {
        self.url = url
        guard let url else { return }
        do {
            let found = try JSONDecoder().decode(FoundFile.self, from: Data(contentsOf: url)).rows
            rows = found.compactMap { $0.value?.cleaned }
            guard rows.count < found.count else { return }
            error = "Some automatic reminders could not be read. The original file was kept."
        }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return }
        catch { self.error = "Could not read your automatic reminders. The original file was kept." }
        mustKeepCopy = true
    }

    /// Returns whether it was saved. If not, nothing changes and `error` says why.
    @discardableResult func save(_ row: EventReminder, at now: Date = Date()) -> Bool {
        var row = row.cleaned, next = rows
        guard let i = rows.firstIndex(where: { $0.id == row.id }) else {
            next.append(row)
            return write(next)
        }
        // The event may have come while the row was being edited, so its own record counts.
        // Another event is another reminder: it hasn't started anything today.
        let isOther = row.trigger.event != rows[i].trigger.event, counting = countingTimer(of: rows[i], at: now)
        let stops = counting != nil && rows[i].isOn && (!row.isOn || isOther)
        row.lastTimer = rows[i].lastTimer
        row.lastShown = rows[i].lastShown
        if stops && row.lastShown == nil { row.lastTimer = nil }
        row.lastStarted = isOther ? nil : rows[i].lastStarted
        let renames = row.title != rows[i].title
        next[i] = row
        guard write(next) else { return false }
        if let counting { if stops { cancel(counting) } else if renames { rename(counting, row.title) } }
        return true
    }
    /// Turning one off, like deleting it, also stops the timer it started, unless that is due already.
    func setOn(_ id: UUID, _ on: Bool, at now: Date = Date()) {
        guard var row = rows.first(where: { $0.id == id }) else { return }
        row.isOn = on
        save(row, at: now)
    }
    func delete(_ id: UUID, at now: Date = Date()) {
        let stopped = rows.first { $0.id == id }.flatMap { countingTimer(of: $0, at: now) }
        if write(rows.filter { $0.id != id }), let stopped { cancel(stopped) }
    }

    // MARK: Its timers

    /// Its last timer, while that runs or waits. One the person snoozed is no longer the reminder's.
    private func lastTimer(of row: EventReminder) -> Entry? {
        row.lastTimer.flatMap(timer).flatMap { $0.automatic == false ? nil : $0 }
    }
    func reminder(startedBy timer: UUID) -> EventReminder? {
        rows.first { $0.lastTimer == timer && lastTimer(of: $0) != nil }
    }

    func status(of row: EventReminder, now: Date) -> Status {
        if let started = lastTimer(of: row) {
            return started.isDue(at: now) ? .waiting(since: started.dueAt) : .counting(until: started.dueAt)
        }
        guard let last = row.lastStarted else { return .neverStarted }
        // One that is off doesn't start again tomorrow either.
        return row.isOn && !row.mayStart(at: now) ? .doneToday(at: last) : .last(last)
    }
    private func countingTimer(of row: EventReminder, at now: Date) -> UUID? {
        lastTimer(of: row).flatMap { $0.isDue(at: now) ? nil : $0.id }
    }

    /// Whether its event would start a timer now. A last one that still counts down is left alone. One that came
    /// due unanswered makes way, and if nobody saw its alert, it doesn't use up the day either.
    func starts(_ row: EventReminder, at now: Date) -> Bool {
        guard row.isOn else { return false }
        guard let last = lastTimer(of: row) else { return row.mayStart(at: now) }
        guard last.isDue(at: now) else { return false }
        if let started = row.lastStarted, (0..<Self.sameReturn).contains(now.timeIntervalSince(started)) { return false }
        return row.lastShown == nil || row.mayStart(at: now)
    }

    /// The alert of this timer is in front of somebody.
    func noteShown(_ timer: UUID, at now: Date = Date()) {
        guard let i = rows.firstIndex(where: { $0.lastTimer == timer }), rows[i].lastShown == nil else { return }
        var next = rows
        next[i].lastShown = now
        keep(next)
    }

    func handle(_ event: MacEvent, at now: Date = Date()) {
        var next = rows
        for (i, row) in rows.enumerated() where row.matches(event) && starts(row, at: now) {
            guard let timer = start(row, now.addingTimeInterval(Double(row.delay) * 60)) else { continue }
            next[i].lastStarted = now; next[i].lastTimer = timer; next[i].lastShown = nil
        }
        if next != rows { keep(next) } else { retrySave() }
    }

    func retrySave() { if unsaved { write(rows) } }
    /// For what already happened: it must be remembered even when it can't be written, or timers would start twice.
    private func keep(_ next: [EventReminder]) {
        if !write(next) { rows = next; unsaved = true }
    }

    @discardableResult private func write(_ next: [EventReminder]) -> Bool {
        do {
            if let url {
                let files = FileManager.default
                try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if mustKeepCopy { try files.copyItem(at: url, to: Self.freeCopyURL(for: url)); mustKeepCopy = false }
                try JSONEncoder().encode(File(rows: next)).write(to: url, options: .atomic)
            }
        } catch {
            saveFailure = "Could not save your automatic reminders: \(error.localizedDescription)"
            // Tried again every second while a timer counts, so say it once.
            if self.error != saveFailure { self.error = saveFailure }
            return false
        }
        rows = next; unsaved = false
        if saveFailure != nil && error == saveFailure { error = nil }
        saveFailure = nil
        return true
    }
    private static func freeCopyURL(for url: URL) -> URL {
        let name = url.deletingPathExtension().lastPathComponent, folder = url.deletingLastPathComponent()
        var copy = folder.appendingPathComponent("\(name)-unreadable.json"), n = 2
        while FileManager.default.fileExists(atPath: copy.path) {
            copy = folder.appendingPathComponent("\(name)-unreadable-\(n).json"); n += 1
        }
        return copy
    }
}
