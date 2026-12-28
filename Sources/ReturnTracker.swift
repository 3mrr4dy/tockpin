import Foundation

/// What tells whether somebody is at the Mac.
struct Presence {
    /// Seconds since the last key press, click or movement.
    var idle: TimeInterval = 0
    /// Something keeps the display awake, as a video, a call or a presentation does. Nobody touches the Mac then, but somebody is there.
    var watching = false
}

/// An event, and how long the person had been gone if it ended an absence.
struct NoticedEvent: Equatable {
    let event: MacEvent
    var away: TimeInterval?
}

/// Decides when a person is really back at the Mac, and how long they were away. macOS sends its wake, display, lock
/// and user-switch notifications in no fixed order, a wake can come before the lock screen it leads to, and a Mac can
/// wake with nobody there. Times are seconds on a clock that keeps counting during sleep.
struct ReturnTracker {
    enum Change { case goingToSleep, woke, startedUp, locked, unlocked, displaysSlept, displaysWoke, switchedAway, switchedBack }

    /// How long a wake waits for the lock screen to appear before the Mac's real state is read.
    static let settling = 2.0
    /// The same event again this soon is the same return.
    static let repeated = 10.0
    /// Nobody watches this long without touching anything. Some apps keep the display awake for good.
    static let longestShow = 4 * 3600.0
    /// How often to look for a break that starts, and for the return from it.
    static let breakLooks = 60.0, returnLooks = 5.0

    /// Whether any reminder waits for an event. If not, nothing is worth looking for.
    var listening = true
    /// The shortest break that counts as one, if a reminder waits for it.
    var shortestBreak: TimeInterval?

    private(set) var locked: Bool
    private var displaysAsleep: Bool
    private var switchedAway: Bool
    private var fallingAsleep = false
    private var lockedAt = -Double.infinity
    private var unlockedAt = -Double.infinity
    /// The lock screen that covers a switch to another user isn't one the person locked.
    private var lockCounts: Bool
    private var waiting: [MacEvent] = []
    private var reported: [(event: MacEvent, at: TimeInterval)] = []
    /// When `look` should read the Mac's real state before anything else is reported.
    private(set) var settlesAt: TimeInterval?

    /// The last moment the person was surely there.
    private var lastThere: TimeInterval
    /// When the person left. Nil while they are there.
    private var gone: TimeInterval?
    /// Only a touch after this moment shows that somebody is there. The idle time may not count sleep, so an older one proves nothing.
    private var touchAfter: TimeInterval?
    /// The Mac slept, was locked, turned its display off or was used by someone else, rather than just left alone.
    private var sessionEnded = false
    /// When something last hinted that somebody may be back.
    private var hintedAt = -Double.infinity
    private var lastReturn: (at: TimeInterval, away: TimeInterval)?

    /// An absence that had already begun counts from now, so starting in the middle of one never makes it longer than it was.
    init(locked: Bool, switchedAway: Bool = false, displaysAsleep: Bool = false, at now: TimeInterval = 0) {
        self.locked = locked
        self.switchedAway = switchedAway
        self.displaysAsleep = displaysAsleep
        lockCounts = !switchedAway
        lastThere = now
        if !visible { gone = now; touchAfter = now; sessionEnded = true }
    }

    private var visible: Bool { !locked && !displaysAsleep && !switchedAway && !fallingAsleep }
    /// No absence waits for its end, so what happens now can be reported now.
    var someoneIsHere: Bool { visible && settlesAt == nil && !sessionEnded && waiting.isEmpty }

    /// Returns what can be reported now.
    mutating func note(_ change: Change, _ presence: Presence = Presence(), at now: TimeInterval) -> [NoticedEvent] {
        hintedAt = now
        switch change {
        case .goingToSleep:
            leave(presence, at: now)
            // Closing the lid can brush the trackpad. If the Mac stays awake after all, this passes.
            fallingAsleep = true; settlesAt = now + Self.repeated
        case .woke:
            if now - unlockedAt >= Self.repeated { leave(presence, at: now) }
            fallingAsleep = false
            wait(for: .woke, at: now)
        case .startedUp: wait(for: .startedUp, at: now)
        case .locked:
            guard !locked else { break }
            leave(presence, at: now)
            locked = true; lockedAt = now; lockCounts = !switchedAway
        case .unlocked:
            guard locked else { break }
            locked = false
            // Nothing left to settle. But where no password is asked for, the lock screen also goes away by itself.
            displaysAsleep = false; fallingAsleep = false; settlesAt = nil; unlockedAt = now
            if lockCounts { waiting.append(.unlocked) }
        case .displaysSlept: leave(presence, at: now); displaysAsleep = true
        case .displaysWoke:
            displaysAsleep = false
            if sessionEnded || !waiting.isEmpty { settlesAt = now + Self.settling }
        case .switchedAway:
            leave(presence, at: now)
            switchedAway = true
            if locked && now - lockedAt < Self.settling { lockCounts = false }
        case .switchedBack:
            switchedAway = false
            needTouch(after: now)
            settlesAt = now + Self.settling
        }
        return report(presence, at: now)
    }

    /// Takes the state read from the Mac: a notification can be late or never come, and none tells that a break began or ended.
    mutating func look(locked isLocked: Bool, displaysAsleep: Bool, _ presence: Presence, at now: TimeInterval) -> [NoticedEvent] {
        if let settlesAt, now >= settlesAt { self.settlesAt = nil; fallingAsleep = false }
        if displaysAsleep { leave(presence, at: now) }
        self.displaysAsleep = displaysAsleep
        if isLocked && !locked { settlesAt = now + Self.settling }  // Read again, in case this was the end of an unlock.
        if isLocked != locked { return note(isLocked ? .locked : .unlocked, presence, at: now) }
        if visible && settlesAt == nil && !sessionEnded { lookForBreak(presence, at: now) }
        return report(presence, at: now)
    }

    /// When to call `look` next. Nil when a notification will tell, or when nobody asked.
    func nextLook(after now: TimeInterval) -> TimeInterval? {
        if let settlesAt { return settlesAt }
        guard listening, visible else { return nil }
        if touchAfter != nil { return now + (now - hintedAt < 30 ? 1 : Self.returnLooks) }
        return shortestBreak == nil ? nil : now + Self.breakLooks
    }

    private mutating func lookForBreak(_ presence: Presence, at now: TimeInterval) {
        guard waiting.isEmpty else { return }
        // A touch ends the break, whatever is playing.
        if let touchAfter, presence.idle < now - touchAfter { return }
        if isWatching(presence) { lastThere = now; gone = nil; touchAfter = nil }
        guard let shortestBreak, gone == nil else { return }
        let last = max(lastThere, now - presence.idle)
        // Noticed early, so that the end of a break just long enough isn't missed between two looks.
        if now - last >= shortestBreak - 2 * Self.breakLooks { gone = last; touchAfter = now }
    }

    private func isWatching(_ presence: Presence) -> Bool { presence.watching && presence.idle < Self.longestShow }

    private mutating func leave(_ presence: Presence, at now: TimeInterval) {
        defer { sessionEnded = true }
        guard !sessionEnded else { return }
        // A break that ended since the last look isn't part of this absence.
        if let touchAfter, presence.idle < now - touchAfter { gone = nil }
        if gone == nil { gone = isWatching(presence) ? now : min(now, max(lastThere, now - presence.idle)) }
        touchAfter = now
    }

    private mutating func needTouch(after now: TimeInterval) {
        if now - unlockedAt >= Self.repeated { touchAfter = now }
    }

    private mutating func wait(for event: MacEvent, at now: TimeInterval) {
        if !waiting.contains(event) { waiting.append(event) }
        needTouch(after: now)
        settlesAt = now + Self.settling
    }

    private mutating func report(_ presence: Presence, at now: TimeInterval) -> [NoticedEvent] {
        guard visible, settlesAt == nil else { return [] }
        if let touchAfter, listening, presence.idle >= now - touchAfter { return [] }
        touchAfter = nil; sessionEnded = false
        var away = gone.map { now - $0 }
        // A wake that is announced just after the unlock belongs to the same absence.
        if let last = lastReturn, now - last.at < Self.repeated { away = max(away ?? 0, last.away) }
        reported.removeAll { now - $0.at >= Self.repeated }
        var events = [.startedUp, .woke, .unlocked].filter(waiting.contains)
        if gone != nil, let away, let shortestBreak, away >= shortestBreak { events.append(.cameBack) }
        events.removeAll { event in reported.contains { $0.event == event } }
        reported += events.map { ($0, now) }
        if gone != nil { lastThere = now; lastReturn = away.map { (now, $0) } }
        waiting = []; gone = nil
        return events.map { NoticedEvent(event: $0, away: $0 == .startedUp ? nil : away) }
    }
}

/// Tells an app that opens from one that was already open, and one that quits from one that restarts itself.
struct OpenApps {
    /// How long a closed app gets to come back.
    static let restarting = 3.0
    private(set) var ids: Set<String>
    private var closed: [String: TimeInterval] = [:]
    init(ids: Set<String>) { self.ids = ids }

    /// When to call `update` again even if nothing changes.
    var settlesAt: TimeInterval? { closed.values.min().map { $0 + Self.restarting } }

    mutating func update(_ running: Set<String>, at now: TimeInterval) -> (opened: Set<String>, quit: Set<String>) {
        let opened = running.subtracting(ids).subtracting(closed.keys)
        for id in ids.subtracting(running) { closed[id] = now }
        for id in running { closed[id] = nil }
        ids = running
        let quit = closed.filter { now - $0.value >= Self.restarting }.keys
        for id in quit { closed[id] = nil }
        return (opened, Set(quit))
    }
}

/// Tells a display or charger that is connected from one that only drops out for a moment, as displays do when the Mac wakes.
struct Connections {
    static let dropout = 20.0
    private(set) var known: Set<String>
    private var missing: [String: TimeInterval] = [:]
    init(known: Set<String>) { self.known = known }

    /// Returns the ones that are new.
    mutating func update(_ found: Set<String>, at now: TimeInterval) -> Set<String> {
        let new = found.subtracting(known).filter { now - (missing[$0] ?? -.infinity) >= Self.dropout }
        for id in known.subtracting(found) { missing[id] = now }
        for id in found { missing[id] = nil }
        known = found
        return new
    }
}
