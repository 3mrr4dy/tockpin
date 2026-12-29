import Foundation

/// Decides when a person is really back at the Mac. macOS sends its wake, display, lock and user-switch
/// notifications in no fixed order, and a wake can come before the lock screen it leads to.
/// Times are seconds on a clock that keeps counting during sleep.
struct ReturnTracker {
    enum Change { case woke, startedUp, locked, unlocked, displaysSlept, displaysWoke, switchedAway, switchedBack }

    /// How long a wake waits for the lock screen to appear before the Mac's real state is read.
    static let settling = 2.0
    /// The same event again this soon is the same return.
    static let repeated = 10.0
    /// Displays that were off at least this long count like a Mac that slept.
    static let shortestBreak = 60.0
    /// How often the displays are read again while they are off although nothing said so.
    static let rechecking = 5.0

    private(set) var locked: Bool
    private var displaysAsleep = false
    private var displaysSleptAt: TimeInterval?
    private var switchedAway = false
    private var lockedAt = -Double.infinity
    /// The lock screen that covers a switch to another user isn't one the person locked.
    private var lockCounts = true
    private var waiting: [MacEvent] = []
    private var reported: [(event: MacEvent, at: TimeInterval)] = []
    /// When `settle` should be called with the Mac's real state.
    private(set) var settlesAt: TimeInterval?

    init(locked: Bool, switchedAway: Bool = false) {
        self.locked = locked
        self.switchedAway = switchedAway
        lockCounts = !switchedAway
    }

    /// Returns what can be reported now.
    mutating func note(_ change: Change, at now: TimeInterval) -> [MacEvent] {
        switch change {
        case .woke: wait(for: .woke, at: now)
        case .startedUp: wait(for: .startedUp, at: now)
        case .locked:
            guard !locked else { break }
            locked = true; lockedAt = now; lockCounts = !switchedAway
        case .unlocked:
            guard locked else { break }
            locked = false
            // Somebody just typed a password or touched the sensor, so there is nothing left to wait for.
            displaysWoke(at: now); settlesAt = nil
            if lockCounts, !waiting.contains(.unlocked) { waiting.append(.unlocked) }
        case .displaysSlept:
            displaysAsleep = true
            if displaysSleptAt == nil { displaysSleptAt = now }
        case .displaysWoke:
            displaysWoke(at: now)
            if !waiting.isEmpty { settlesAt = now + Self.settling }
        case .switchedAway:
            switchedAway = true
            if locked && now - lockedAt < Self.settling { lockCounts = false }
        case .switchedBack:
            switchedAway = false
            if locked || !waiting.isEmpty { settlesAt = now + Self.settling }
        }
        return report(at: now)
    }

    /// Takes the state read from the Mac, in case a notification is late or never came.
    mutating func settle(locked isLocked: Bool, displaysAsleep: Bool, at now: TimeInterval) -> [MacEvent] {
        // Without a notification that they went off, there may be none when they come back either.
        let unannounced = displaysAsleep && displaysSleptAt == nil && !isLocked && !switchedAway
        settlesAt = unannounced && !waiting.isEmpty ? now + Self.rechecking : nil
        if displaysAsleep { self.displaysAsleep = true } else { displaysWoke(at: now) }
        return isLocked == locked ? report(at: now) : note(isLocked ? .locked : .unlocked, at: now)
    }

    /// Whether this event will be reported once the person is back.
    func expects(_ event: MacEvent, at now: TimeInterval) -> Bool {
        if waiting.contains(event) { return true }
        switch event {
        // A wake may turn out to lead to the lock screen.
        case .unlocked: return (locked && lockCounts) || !waiting.isEmpty
        case .woke: return displaysSleptAt.map { now - $0 >= Self.shortestBreak } == true
        default: return false
        }
    }

    private mutating func displaysWoke(at now: TimeInterval) {
        displaysAsleep = false
        if let slept = displaysSleptAt, now - slept >= Self.shortestBreak, !waiting.contains(.woke) { waiting.append(.woke) }
        displaysSleptAt = nil
    }

    private mutating func wait(for event: MacEvent, at now: TimeInterval) {
        if !waiting.contains(event) { waiting.append(event) }
        settlesAt = now + Self.settling
    }

    private mutating func report(at now: TimeInterval) -> [MacEvent] {
        guard !locked, !displaysAsleep, !switchedAway, settlesAt == nil else { return [] }
        reported.removeAll { now - $0.at >= Self.repeated }
        let events = waiting.filter { event in !reported.contains { $0.event == event } }
        waiting = []
        reported += events.map { ($0, now) }
        return events
    }
}

/// Tells an app that opens from one that was already open.
struct OpenApps {
    /// One that is back this soon relaunched itself. A person who quits an app and opens it again takes longer.
    static let relaunching = 2.0
    private(set) var ids: Set<String>
    private var closedAt: [String: TimeInterval] = [:]
    init(ids: Set<String>) { self.ids = ids }

    /// Returns the ones that weren't running before.
    mutating func update(_ running: Set<String>, at now: TimeInterval) -> Set<String> {
        closedAt = closedAt.filter { now - $0.value < Self.relaunching }
        for id in ids.subtracting(running) { closedAt[id] = now }
        defer { ids = running }
        return running.subtracting(ids).filter { closedAt[$0] == nil }
    }
}
