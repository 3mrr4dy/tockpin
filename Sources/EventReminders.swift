import Combine
import Foundation

/// The saved event reminders, and what happens when one of their events arrives.
@MainActor final class EventReminders: ObservableObject {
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
    /// Starts a timer for this reminder, due at this time. Returns its id, or nil when it didn't start.
    var start: (EventReminder, Date) -> UUID? = { _, _ in nil }
    /// Whether the timer with this id still runs or waits for an answer.
    var isActive: (UUID) -> Bool = { _ in false }
    /// Whether that timer is due and waits for an answer.
    var isAlerting: (UUID) -> Bool = { _ in false }
    /// Cancels a timer this started, if it still runs or waits for an answer.
    var cancel: (UUID) -> Void = { _ in }

    private let url: URL?
    /// The file holds something that couldn't be read. It is copied before the first change replaces it.
    private var mustKeepCopy = false
    /// `rows` holds something that could not be written yet.
    private var unsaved = false
    private var saveFailure: String?
    /// The timer of each reminder's last try, and when that was.
    private var tries: [UUID: (timer: UUID, at: Date)] = [:]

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
    @discardableResult func save(_ row: EventReminder) -> Bool {
        var row = row.cleaned, next = rows
        guard let i = rows.firstIndex(where: { $0.id == row.id }) else {
            next.append(row)
            return write(next)
        }
        // The event may have come while the row was being edited, so its own record counts.
        // Another event hasn't started anything today.
        row.lastTimer = rows[i].lastTimer
        let sameEvent = row.trigger.event == rows[i].trigger.event
        row.lastStarted = sameEvent ? rows[i].lastStarted : nil
        row.cancelledEarly = sameEvent ? rows[i].cancelledEarly : nil
        next[i] = row
        return write(next)
    }
    func delete(_ id: UUID) { write(rows.filter { $0.id != id }) }

    /// Shows what this reminder does, right away and without counting as a start. A timer that an event
    /// started keeps running beside it. Another try takes the place of the last one, which may sit unanswered
    /// in the missed list, except that a double click counts once.
    func tryNow(_ id: UUID, at now: Date = Date()) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        if let last = tries[id], isActive(last.timer) {
            guard abs(now.timeIntervalSince(last.at)) >= 1 else { return }
            cancel(last.timer)
        }
        tries[id] = start(row, now).map { ($0, now) }
    }

    /// `away`: how long the person had been gone, for the events that end an absence. Nil when that isn't known.
    func handle(_ event: MacEvent, away: TimeInterval? = nil, at now: Date = Date()) {
        var next = rows
        for (i, row) in rows.enumerated() {
            // Also for a reminder that was turned off meanwhile. Once it's due, the person decides.
            if row.isCancelled(by: event), let timer = row.lastTimer, isActive(timer), !isAlerting(timer) {
                cancel(timer)
                if !isActive(timer) { next[i].cancelledEarly = true }
            }
            guard row.isOn, row.matches(event), row.mayStart(at: now, away: away) else { continue }
            if let timer = row.lastTimer, isActive(timer) { continue }
            guard let timer = start(row, now.addingTimeInterval(Double(row.delay) * 60)) else { continue }
            next[i].lastStarted = now; next[i].lastTimer = timer; next[i].cancelledEarly = nil
        }
        guard next != rows || unsaved else { return }
        if !write(next) {
            // The timers run, so this must be remembered or they would start twice.
            rows = next; unsaved = true
        }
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
            self.error = saveFailure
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
