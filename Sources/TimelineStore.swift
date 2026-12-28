import Foundation

/// Running timers live in `ledger.json`, rewritten on every change. Ended ones live next to it in
/// `ledger-history.jsonl`, one per line, so ending a timer only appends.
/// History is always written first: after a crash in between, the row is in both files and the ended copy wins.
final class TimelineStore {
    private struct Ledger: Codable { var rows: [Entry] }
    let url: URL
    let historyURL: URL
    let backupURL: URL
    private var saved = Timeline()
    /// False while the files on disk don't add up to `saved`. Both are then written in full before the next change.
    private var settled = true
    /// A ledger that still holds ended rows, exactly as it was found.
    private var original: Data?

    init(url: URL) {
        self.url = url
        let base = url.deletingPathExtension().lastPathComponent, folder = url.deletingLastPathComponent()
        historyURL = folder.appendingPathComponent("\(base)-history.jsonl")
        backupURL = folder.appendingPathComponent("\(base)-backup.json")
    }

    func load() throws -> Timeline {
        let data = try Self.contents(of: url)
        let ledger = try data.map { try JSONDecoder().decode(Ledger.self, from: $0).rows } ?? []
        let (lines, damaged) = try readHistory()
        var seen = Set<UUID>()
        var ended = lines.reversed().filter { seen.insert($0.id).inserted }
        ended += ledger.filter { $0.endedAt != nil && seen.insert($0.id).inserted }
        let running = ledger.filter { $0.endedAt == nil && seen.insert($0.id).inserted }
        saved = Timeline(running: running, history: ended, damaged: damaged)
        settled = running.count == ledger.count
        original = ledger.contains { $0.endedAt != nil } ? data : nil
        // If this fails, the old file is still whole and the next save tries again.
        if settled { removeBackup() } else { try? settle() }
        return saved
    }

    func save(_ next: inout Timeline) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try settle()
        var appendedAt: UInt64?
        if next.historyEdited { try writeHistory(next) }
        else if !next.unsavedHistory.isEmpty { appendedAt = try append(next.unsavedHistory) }
        if next.running != saved.running {
            do { try writeLedger(next.running) }
            catch {
                // The change is refused, so its history rows must go too or they would end a running timer on the next launch.
                settled = false
                if let appendedAt, (try? truncateHistory(to: appendedAt)) != nil { settled = true }
                throw error
            }
        }
        next.markSaved()
        saved = next
    }

    private func settle() throws {
        guard !settled else { return }
        if let original, !FileManager.default.fileExists(atPath: backupURL.path) {
            try original.write(to: backupURL, options: .atomic)
        }
        try writeHistory(saved)
        try writeLedger(saved.running)
        settled = true; original = nil
        removeBackup()
    }

    /// The backup goes only once every row in it can be read back from the new files.
    private func removeBackup() {
        guard let backup = try? Data(contentsOf: backupURL),
              let rows = try? JSONDecoder().decode(Ledger.self, from: backup).rows,
              let data = try? Data(contentsOf: url),
              let running = try? JSONDecoder().decode(Ledger.self, from: data).rows,
              let ended = try? readHistory().rows else { return }
        if Set(rows.map(\.id)).isSubset(of: (running + ended).map(\.id)) {
            try? FileManager.default.removeItem(at: backupURL)
        }
    }

    private func writeLedger(_ running: [Entry]) throws {
        try JSONEncoder().encode(Ledger(rows: running)).write(to: url, options: .atomic)
    }

    private func writeHistory(_ timeline: Timeline) throws {
        var text = Data()
        for line in timeline.damaged { text.append(line); text.append(Self.newline) }
        text.append(try Self.lines(timeline.history.reversed()))
        try text.write(to: historyURL, options: .atomic)
    }

    /// Returns where the file ended before, to undo the append.
    private func append(_ rows: [Entry]) throws -> UInt64 {
        var text = try Self.lines(rows)
        if !FileManager.default.fileExists(atPath: historyURL.path) {
            FileManager.default.createFile(atPath: historyURL.path, contents: nil)
        }
        let file = try FileHandle(forUpdating: historyURL)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        if end > 0 {
            // A line cut short by a crash must not swallow this one.
            try file.seek(toOffset: end - 1)
            if try file.read(upToCount: 1) != Data([Self.newline]) { text.insert(Self.newline, at: 0) }
        }
        do { try file.write(contentsOf: text); try file.synchronize() }
        catch {
            if (try? file.truncate(atOffset: end)) == nil { settled = false }
            throw error
        }
        return end
    }

    private func truncateHistory(to end: UInt64) throws {
        let file = try FileHandle(forUpdating: historyURL)
        defer { try? file.close() }
        try file.truncate(atOffset: end)
    }

    private func readHistory() throws -> (rows: [Entry], damaged: [Data]) {
        guard let data = try Self.contents(of: historyURL) else { return ([], []) }
        var rows: [Entry] = [], damaged: [Data] = []
        // One array is much faster to decode than single lines, so split only around a line that fails.
        func read(_ lines: ArraySlice<Data>) {
            guard !lines.isEmpty else { return }
            var array = Data("[".utf8)
            for line in lines {
                if array.count > 1 { array.append(UInt8(ascii: ",")) }
                array.append(line)
            }
            array.append(UInt8(ascii: "]"))
            if let found = try? JSONDecoder().decode([Entry].self, from: array),
               found.count == lines.count, found.allSatisfy({ $0.endedAt != nil }) {
                rows += found
            } else if lines.count == 1 {
                damaged += lines
            } else {
                let middle = lines.startIndex + lines.count / 2
                read(lines[..<middle]); read(lines[middle...])
            }
        }
        read(data.split(separator: Self.newline)[...])
        return (rows, damaged)
    }

    private static let newline = UInt8(ascii: "\n")
    private static func lines(_ rows: [Entry]) throws -> Data {
        let encoder = JSONEncoder()
        var text = Data()
        for row in rows { text.append(try encoder.encode(row)); text.append(newline) }
        return text
    }
    private static func contents(of url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let e as CocoaError where e.code == .fileReadNoSuchFile { return nil }
    }
}

extension Timeline {
    static func load(from url: URL) throws -> Timeline { try TimelineStore(url: url).load() }
}
