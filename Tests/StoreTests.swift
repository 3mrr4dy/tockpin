import Foundation

/// How timers were kept before: every row in one array and one file.
private struct SingleFile: Codable {
    var rows: [Entry]
    var active: [Entry] { rows.filter { $0.endedAt == nil }.sorted { $0.dueAt < $1.dueAt } }
    var pending: [Entry] { active.filter(\.alerted) }
    var statusEntry: Entry? {
        let entries = active
        return entries.first { !$0.alerted } ?? entries.first { $0.kind == .task }
    }
}

func runStoreTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent("Tockpin-store-\(UUID())")
    defer { try? files.removeItem(at: root) }
    func fresh() throws -> TimelineStore {
        let folder = root.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        return TimelineStore(url: folder.appendingPathComponent("ledger.json"))
    }
    func reopened(_ store: TimelineStore) throws -> Timeline { try TimelineStore(url: store.url).load() }
    func ids(_ rows: [Entry]) -> Set<UUID> { Set(rows.map(\.id)) }
    func setWritable(_ store: TimelineStore, _ writable: Bool) throws {
        try files.setAttributes([.posixPermissions: writable ? 0o755 : 0o555],
                                ofItemAtPath: store.url.deletingLastPathComponent().path)
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    // Saving and reading back
    do {
        let store = try fresh()
        var t = try store.load()
        check(t.rows.isEmpty && !files.fileExists(atPath: store.url.path), "fresh storage")
        let bread = t.add("Bread\n\"line\" خبز", .reminder, due: now + 60, now: now)
        let draft = t.add("Draft", .task, due: now + 30, now: now + 1)
        let call = t.add("Call", .reminder, due: now + 90, now: now + 2)
        try store.save(&t)
        t.setSyncID(bread.id, "sample-id")
        t.finish(bread.id, now: now + 60); try store.save(&t)
        let oneLine = try Data(contentsOf: store.historyURL)
        t.finish(draft.id, cancelled: true, now: now + 61); try store.save(&t)
        let twoLines = try Data(contentsOf: store.historyURL)
        check(twoLines.starts(with: oneLine) && twoLines.filter { $0 == 10 }.count == 2, "ending a timer only appends a history line")
        var read = try reopened(store)
        check(read.running == t.running && read.history == t.history && read.history.last?.reminderID == "sample-id",
              "persist timers and reminder linkage")
        check(read.history.map(\.id) == [draft.id, bread.id] && read.active.map(\.id) == [call.id], "history reads newest first")
        t.setSyncID(draft.id, "late-id"); try store.save(&t)
        read = try reopened(store)
        check(read.history == t.history && read.history.first?.reminderID == "late-id", "a changed ended row replaces its line")
        t.removeHistory(draft.id); try store.save(&t)
        check(try! reopened(store).history.map(\.id) == [bread.id], "deleting one item survives a restart")
        t.removeHistory(); try store.save(&t)
        read = try reopened(store)
        check(read.history.isEmpty && read.running == t.running && (try! Data(contentsOf: store.historyURL)).isEmpty,
              "clearing history empties its file and keeps running timers")
    }

    // Moving from the single file
    var old = SingleFile(rows: (0..<40).map { n in
        var row = Entry(title: "Row \(n)", kind: n % 3 == 0 ? .task : .reminder, createdAt: now + Double(n), dueAt: now + Double(500 - n))
        if n % 4 != 0 { row.endedAt = now + Double(1000 + n * 7 % 11); row.cancelled = n % 5 == 0 }
        return row
    })
    let oldHistory = old.rows.filter { $0.endedAt != nil }.sorted { $0.endedAt! > $1.endedAt! }
    let oldData = try JSONEncoder().encode(old)
    do {
        let store = try fresh()
        try oldData.write(to: store.url)
        let t = try store.load()
        check(t.history == oldHistory && t.active == old.active && t.running == old.rows.filter { $0.endedAt == nil },
              "an old ledger loads with every row in the same order")
        let ledger = try JSONDecoder().decode(SingleFile.self, from: Data(contentsOf: store.url))
        check(ledger.rows == t.running && !files.fileExists(atPath: store.backupURL.path),
              "migration leaves running timers in the ledger and drops the verified backup")
        check(try! reopened(store).rows == t.rows, "a migrated ledger reads the same again")
        // The app stopped after writing the history, before writing the ledger.
        try oldData.write(to: store.url); try oldData.write(to: store.backupURL)
        let resumed = try reopened(store)
        check(resumed.rows == t.rows && !files.fileExists(atPath: store.backupURL.path), "an interrupted migration finishes without duplicates")
    }
    do {
        let store = try fresh()
        try oldData.write(to: store.url)
        try setWritable(store, false)
        var t = try store.load()
        check(t.history == oldHistory && (try! Data(contentsOf: store.url)) == oldData, "a migration that can't be written keeps the old file")
        try setWritable(store, true)
        t.removeHistory(oldHistory[0].id); try store.save(&t)
        let read = try reopened(store)
        check(read.history == Array(oldHistory.dropFirst()) && read.running == t.running, "the next save completes the migration")
    }

    // Stopping between the two writes
    do {
        let store = try fresh()
        var t = try store.load()
        let a = t.add("A", .reminder, due: now + 60, now: now), b = t.add("B", .task, due: now + 70, now: now)
        try store.save(&t)
        let before = try Data(contentsOf: store.url)
        t.finish(a.id, now: now + 60); try store.save(&t)
        try before.write(to: store.url)
        let next = TimelineStore(url: store.url)
        var read = try next.load()
        check(read.running.map(\.id) == [b.id] && read.history.map(\.id) == [a.id], "a row in both files is kept once, as ended")
        read.removeHistory(a.id); try next.save(&read)
        check(try! reopened(store).rows.map(\.id) == [b.id], "deleting it later does not bring the running copy back")
    }

    // Damaged lines
    do {
        let store = try fresh()
        var t = try store.load()
        let rows = (0..<9).map { t.add("Row \($0)", .reminder, due: now + 60, now: now + Double($0)) }
        try store.save(&t)
        for (n, row) in rows.dropLast().enumerated() { t.finish(row.id, now: now + 100 + Double(n)); try store.save(&t) }
        var lines = try Data(contentsOf: store.historyURL).split(separator: 10).map { Data($0) }
        let broken = Data("{\"id\":\"12".utf8), cut = Data(lines[7].prefix(40))
        lines[3] = broken; lines[7] = cut
        var text = Data()
        for line in lines { text.append(line); text.append(10) }
        text.removeLast()
        try text.write(to: store.historyURL)
        let next = TimelineStore(url: store.url)
        var read = try next.load()
        check(read.history.count == 6 && ids(read.history).isDisjoint(with: [rows[3].id, rows[7].id]) && read.damaged == [broken, cut],
              "damaged history lines are skipped and the rest is read")
        read.finish(rows[8].id, now: now + 200); try next.save(&read)
        check(try! reopened(store).history.first?.id == rows[8].id, "a line cut short does not swallow the next one")
        read.removeHistory(rows[0].id); try next.save(&read)
        let kept = try reopened(store)
        check(kept.damaged == [broken, cut] && kept.history.count == 6, "rewriting history keeps damaged lines as they were")
        read.removeHistory(); try next.save(&read)
        check(try! Data(contentsOf: store.historyURL).isEmpty, "deleting all history leaves nothing behind")
    }

    // Unreadable ledger and failed saves
    do {
        let store = try fresh()
        let junk = Data("not json".utf8)
        try junk.write(to: store.url)
        check((try? store.load()) == nil && (try! files.contentsOfDirectory(atPath: store.url.deletingLastPathComponent().path)) == ["ledger.json"]
              && (try! Data(contentsOf: store.url)) == junk, "an unreadable ledger is reported and left alone")
    }
    do {
        let store = try fresh()
        var t = try store.load()
        let a = t.add("A", .reminder, due: now + 60, now: now), b = t.add("B", .reminder, due: now + 60, now: now)
        t.finish(b.id, now: now + 10)
        try store.save(&t)
        let lines = try Data(contentsOf: store.historyURL)
        try setWritable(store, false)
        var refused = t
        refused.finish(a.id, now: now + 60)
        let failed = (try? store.save(&refused)) == nil
        try setWritable(store, true)
        check(failed && (try! Data(contentsOf: store.historyURL)) == lines && (try! reopened(store)).running.map(\.id) == [a.id],
              "a refused finish leaves the timer running after a restart")
        _ = refused.add("C", .task, due: now + 90, now: now + 62)
        try store.save(&refused)
        check(try! reopened(store).rows == refused.rows, "a finish the disk refused is written with the next change")
    }

    // Remote commands
    do {
        let store = try fresh()
        var t = try store.load()
        let command = RemoteReminderCommand(version: 1, id: UUID(), type: "create_reminder", issuedAtMs: 20_000_000,
                                            expiresAtMs: 20_005_000, title: "Stretch", minutes: 20)
        let at = Date(timeIntervalSince1970: 20_001)
        _ = t.applyRemoteReminder(command, at: at); try store.save(&t)
        t.finish(command.id, now: at + 1); try store.save(&t)
        var read = try reopened(store)
        let (reply, changed) = read.applyRemoteReminder(command, at: at + 2)
        check(reply.status == "saved" && !changed && read.running.isEmpty && read.history.count == 1,
              "a replayed command is recognised after its reminder ended")
    }

    // Typed times
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 7200)!
    let morning = cal.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
    for (text, seconds) in [("90s", 90.0), ("1h", 3600), ("1h 15m", 4500), ("1H15M", 4500), ("1h 15", 4500), ("1.5h", 5400), ("45m", 2700),
                            ("45 m", 2700), ("1h 90s", 3690), ("24h", 86_400), ("999", 59_940), ("1", 60),
                            ("2:30pm", 19_800), ("2 pm", 18_000), ("14:30", 19_800)] {
        check(Due.resolve(text, now: morning, calendar: cal) == .future(morning + seconds), "\(text) is \(Int(seconds)) seconds away")
        check(text.indices.allSatisfy { Due.allowsPartial(String(text[...$0])) }, "\(text) can be typed")
    }
    check(["1000", "25h", "24h 1m", "0m", "0h", "h", "1.5", "5m 1h", "1h 2h", "1h 5 9s", "15 30s", "13pm", ""].allSatisfy {
        Due.resolve($0, now: morning, calendar: cal) == .invalid
    }, "amounts out of range or out of order are refused")
    var egypt = Calendar(identifier: .gregorian)
    egypt.timeZone = TimeZone(identifier: "Africa/Cairo")!
    func cairo(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        egypt.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    // Clocks there skip 0:00 to 1:00 on 24 April, and repeat 23:00 to 24:00 on 29 October.
    let spring = cairo(4, 24, 1, 30), autumn = cairo(10, 29, 22, 45)
    check(Due.parse("14:30", now: spring, calendar: egypt) == spring + 13 * 3600 && Due.parse("0:15", now: spring, calendar: egypt) == nil,
          "clock times on a day without its first hour")
    check(Due.parse("23:50", now: autumn, calendar: egypt) == autumn + 65 * 60, "a repeated clock time means the first one")
    check(Due.parse("23:50", now: autumn + 75 * 60, calendar: egypt) == autumn + 125 * 60, "then the second once the first has passed")
    check(Due.resolve("23:50", now: autumn + 126 * 60, calendar: egypt) == .elapsed, "and neither after both")
    check(Due.parse("0:15", now: morning - 32_100, calendar: cal) == morning - 31_500 &&
          Due.resolve("12am", now: morning, calendar: cal) == .elapsed, "times just after midnight belong to today")
    check(["", "1", "999", "9:", "09:3", "09:30", "h", "pm", "2:30 PM"].allSatisfy(Due.allowsPartial), "partial times can be edited")
    check(["abc", "12x", "1000", ":20", "12:300", "9:30:12", "maps", "1..5", "1h 1h", "1h 15m 30s"].allSatisfy { !Due.allowsPartial($0) },
          "unrelated or oversize typing is refused")

    // Cost with a long history
    func milliseconds(_ body: () throws -> Void) rethrows -> String {
        let start = DispatchTime.now().uptimeNanoseconds
        try body()
        return String(format: "%.1f ms", Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    let store = try fresh()
    old.rows = (0..<20_005).map { n in
        var row = Entry(title: "Timer number \(n)", kind: n % 2 == 0 ? .reminder : .task, createdAt: now + Double(n), dueAt: now + Double(n + 60))
        if n < 20_000 { row.endedAt = row.dueAt }
        return row
    }
    try JSONEncoder().encode(old).write(to: store.url)
    var big = Timeline(), found = 0
    print("COST migrate 20000 ended rows:", try milliseconds { big = try store.load() })
    print("COST load after migration:", try milliseconds { big = try reopened(store) })
    check(big.history.count == 20_000 && big.running.count == 5, "a long history migrates whole")
    print("COST 1000 reads, before:", milliseconds {
        for _ in 0..<1000 { found += old.active.count + old.pending.count + (old.statusEntry == nil ? 0 : 1) }
    })
    print("COST 1000 reads, after:", milliseconds {
        for _ in 0..<1000 { found += big.active.count + big.pending.count + (big.statusEntry == nil ? 0 : 1) }
    })
    check(found == 12_000, "both read the same running timers")
    let oldURL = store.url.deletingLastPathComponent().appendingPathComponent("before.json")
    print("COST 20 saves, before:", try milliseconds {
        for n in 0..<20 { old.rows[20_000 + n % 5].dueAt += 60; try JSONEncoder().encode(old).write(to: oldURL, options: .atomic) }
    })
    print("COST 20 saves of a running timer, after:", try milliseconds {
        for n in 0..<20 { big.extend(big.running[n % 5].id, seconds: 60, now: now); try store.save(&big) }
    })
    var extra = (0..<20).map { big.add("Extra \($0)", .task, due: now + 60, now: now + Double($0)).id }
    try store.save(&big)
    print("COST 20 finished timers, after:", try milliseconds {
        while let id = extra.popLast() { big.finish(id, now: now + 90_000); try store.save(&big) }
    })
    check(try! reopened(store).rows == big.rows, "the long history is intact after those saves")
}
