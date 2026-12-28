import Foundation

private struct Seen { let at: TimeInterval, event: MacEvent, away: TimeInterval? }

func runReturnTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    /// Plays changes at their times, reading the Mac's real state whenever the tracker asks for it.
    func play(from start: ReturnTracker = ReturnTracker(locked: false), _ changes: [(TimeInterval, ReturnTracker.Change)],
              locked: @escaping (TimeInterval) -> Bool = { _ in false }, asleep: @escaping (TimeInterval) -> Bool = { _ in false },
              touches: [TimeInterval]? = nil, watching: ClosedRange<TimeInterval>? = nil, shortestBreak: TimeInterval? = nil,
              until end: TimeInterval? = nil) -> [Seen] {
        var tracker = start, seen: [Seen] = [], now = 0.0
        tracker.shortestBreak = shortestBreak
        /// Without touches the person keeps their hand on the mouse.
        func presence(_ now: TimeInterval) -> Presence {
            Presence(idle: touches.map { now - ($0.last { $0 <= now } ?? 0) } ?? 0, watching: watching?.contains(now) == true)
        }
        func look(until time: TimeInterval) {
            while let at = tracker.nextLook(after: now), at <= time {
                now = at
                seen += tracker.look(locked: locked(at), displaysAsleep: asleep(at), presence(at), at: at).map { Seen(at: at, event: $0.event, away: $0.away) }
            }
        }
        for (time, change) in changes {
            look(until: time)
            now = time
            seen += tracker.note(change, presence(time), at: time).map { Seen(at: time, event: $0.event, away: $0.away) }
        }
        look(until: end ?? now + 100)
        return seen
    }
    func same(_ seen: [Seen], _ expected: [(TimeInterval, MacEvent)]) -> Bool {
        seen.count == expected.count && zip(seen, expected).allSatisfy { $0.at == $1.0 && $0.event == $1.1 }
    }
    let settling = ReturnTracker.settling

    check(same(play([(100, .woke)], locked: { _ in false }), [(100 + settling, .woke)]) &&
          same(play([(0, .displaysSlept), (100, .displaysWoke), (100.5, .woke)], locked: { _ in false }), [(100.5 + settling, .woke)]) &&
          same(play([(0, .displaysSlept), (100, .woke), (101, .displaysWoke)], locked: { _ in false }), [(101 + settling, .woke)]),
          "waking a Mac without a lock screen is reported as soon as it settles")
    check(same(play([(0, .locked), (100, .woke), (130, .unlocked)], locked: { $0 < 130 }), [(130, .woke), (130, .unlocked)]),
          "waking a locked Mac waits until it is unlocked")
    check(same(play([(100, .woke), (100.4, .displaysWoke), (101, .locked), (900, .unlocked)], locked: { $0 >= 101 && $0 < 900 }),
               [(900, .woke), (900, .unlocked)]) &&
          same(play([(100, .woke), (104, .locked), (900, .unlocked)], locked: { $0 < 900 }), [(900, .woke), (900, .unlocked)]),
          "a lock screen that is announced after the wake still holds it back")
    check(same(play([(0, .locked), (100, .unlocked), (100.3, .woke)], locked: { $0 < 100 }),
               [(100, .unlocked), (100.3 + settling, .woke)]), "unlocking before the wake arrives reports each once")
    check(same(play([(0, .locked), (100, .woke)], locked: { $0 < 100 }), [(100 + settling, .woke), (100 + settling, .unlocked)]),
          "an unlock that was never announced is found after the wake")
    check(same(play([(0, .displaysSlept), (100, .woke), (500, .displaysWoke)], locked: { _ in false }, asleep: { $0 < 500 }),
               [(500 + settling, .woke)]), "a Mac that wakes with its display off waits until it is on")
    check(same(play([(0, .locked), (50, .woke), (60, .displaysSlept), (400, .woke), (401, .displaysWoke), (405, .unlocked)], locked: { $0 < 405 }),
               [(405, .woke), (405, .unlocked)]), "two wakes behind one lock screen are one return")
    check(same(play([(100, .woke), (103, .woke), (110, .locked), (111, .unlocked), (112, .unlocked), (113, .locked), (114, .unlocked), (200, .woke)],
                    locked: { ($0 >= 110 && $0 < 111) || ($0 >= 113 && $0 < 114) }),
               [(102, .woke), (111, .unlocked), (202, .woke)]), "a second wake or unlock right after the first is not reported again")
    check(same(play([(0, .switchedAway), (500, .switchedBack)], locked: { _ in false }), []) &&
          same(play([(0, .locked), (0.5, .switchedAway), (500, .switchedBack), (500.2, .unlocked)], locked: { $0 < 500.2 }), []) &&
          same(play([(0, .switchedAway), (0.5, .locked), (500, .unlocked), (500.2, .switchedBack)], locked: { $0 < 500 }), []) &&
          same(play([(0, .locked), (0.5, .switchedAway), (500, .switchedBack)], locked: { $0 < 500 }), []),
          "switching users is not an unlock")
    check(same(play([(0, .switchedAway), (100, .woke), (500, .switchedBack)], locked: { _ in false }), [(500 + settling, .woke)]),
          "a wake while someone else uses the Mac waits for this person")
    check(same(play(from: ReturnTracker(locked: true), [(0, .startedUp), (60, .unlocked)], locked: { $0 < 60 }), [(60, .startedUp), (60, .unlocked)]) &&
          same(play([(0, .startedUp)], locked: { _ in false }), [(settling, .startedUp)]), "turning the Mac on is reported once somebody is there")

    /// The events and how long the person had been away, in minutes.
    func away(_ seen: [Seen]) -> [String] { seen.map { "\($0.event) \($0.away.map { "\(Int(($0 / 60).rounded()))" } ?? "-")" } }
    let quarter = 900.0, night = 28_800.0

    check(away(play([(100, .locked), (110, .goingToSleep), (night, .woke), (night + 60, .unlocked)], locked: { $0 >= 100 && $0 < night + 60 },
                    touches: [95, night + 59], shortestBreak: quarter)) == ["woke 479", "unlocked 479", "cameBack 479"], "a night away is one return with each event once")
    check(away(play([(700, .displaysSlept), (720, .goingToSleep), (1000, .woke)], asleep: { $0 >= 700 && $0 < 1000 }, touches: [100, 1001],
                    shortestBreak: quarter)) == ["woke 15", "cameBack 15"], "an absence begins at the last touch, not when the Mac fell asleep")
    check(away(play([(100, .locked), (700, .unlocked)], locked: { $0 >= 100 && $0 < 700 }, shortestBreak: quarter)) == ["unlocked 10"],
          "a short absence isn't a break")
    check(play([(0, .goingToSleep), (3600, .woke), (3700, .displaysSlept), (3710, .goingToSleep)], asleep: { $0 >= 3700 }, touches: [0]).isEmpty &&
          away(play([(0, .goingToSleep), (3600, .woke), (3700, .displaysSlept), (3710, .goingToSleep), (night, .woke), (night, .displaysWoke)],
                    asleep: { $0 >= 3700 && $0 < night }, touches: [0, night + 7], shortestBreak: quarter)) == ["woke 480", "cameBack 480"],
          "a Mac that wakes by itself reports nothing until somebody touches it")
    let selfUnlocked: [(TimeInterval, ReturnTracker.Change)] = [(100, .displaysSlept), (100, .locked), (5000, .displaysWoke), (5000.5, .unlocked)]
    check(play(selfUnlocked, locked: { $0 >= 100 && $0 < 5000.5 }, touches: [50]).isEmpty &&
          same(play(selfUnlocked, locked: { $0 >= 100 && $0 < 5000.5 }, touches: [50, 5003]), [(5003.5, .unlocked)]),
          "a lock screen that goes away by itself waits for a touch")
    var brushed = ReturnTracker(locked: false)
    brushed.shortestBreak = quarter
    check(brushed.note(.goingToSleep, at: 100).isEmpty && !brushed.someoneIsHere &&
          brushed.look(locked: false, displaysAsleep: false, Presence(idle: 0), at: 101).isEmpty &&
          brushed.note(.woke, Presence(idle: 2), at: 5000).isEmpty && brushed.look(locked: false, displaysAsleep: false, Presence(idle: 4), at: 5002).isEmpty &&
          brushed.look(locked: false, displaysAsleep: false, Presence(idle: 0.5), at: 5004).map(\.event) == [.woke, .cameBack],
          "touching the trackpad while closing the lid isn't coming back")

    check(away(play([], touches: [50, 1250], shortestBreak: quarter, until: 1300)) == ["cameBack 20"] &&
          play([], touches: [50, 800], shortestBreak: quarter, until: 900).isEmpty && play([], touches: [50, 1250], until: 1300).isEmpty,
          "coming back is noticed without the Mac sleeping, only when asked for")
    check(play([], touches: [50, 1250], shortestBreak: 1201, until: 1300).isEmpty &&
          away(play([], touches: [50, 370], shortestBreak: 300, until: 400)) == ["cameBack 5"], "the break asked for decides")
    check(play([], touches: [50, 7300], watching: 100...7200, shortestBreak: quarter, until: 7400).isEmpty &&
          away(play([], touches: [50, 9000], watching: 100...7200, shortestBreak: quarter, until: 9100)) == ["cameBack 30"],
          "a break begins when the video ends")
    check(away(play([], touches: [0, 30_000], watching: 100...40_000, shortestBreak: quarter, until: 31_000)) == ["cameBack 261"],
          "something that keeps the display awake for good doesn't hide the night")
    check(away(play([(7000, .locked), (7600, .unlocked)], locked: { $0 >= 7000 && $0 < 7600 }, touches: [50, 7599], watching: 100...7000)) == ["unlocked 10"],
          "locking the Mac after a video counts from then")
    check(play([], touches: [], shortestBreak: quarter, until: 5000).isEmpty, "a break that doesn't end reports nothing")
    check(away(play(from: ReturnTracker(locked: true, at: 1000), [(1300, .unlocked)], locked: { $0 < 1300 }, touches: [0, 1299], shortestBreak: quarter)) == ["unlocked 5"] &&
          away(play(from: ReturnTracker(locked: false, at: 1000), [(1000, .displaysWoke)], touches: [0, 1200], shortestBreak: quarter, until: 1400)) == [],
          "starting in the middle of an absence doesn't make it longer")
    check(away(play([(100, .locked), (4000, .unlocked), (4000.4, .woke)], locked: { $0 >= 100 && $0 < 4000 }, touches: [99, 3999], shortestBreak: quarter)) ==
          ["unlocked 65", "cameBack 65", "woke 65"], "a wake announced after the unlock has the same absence")
    var idle = ReturnTracker(locked: false)
    idle.listening = false
    check(idle.nextLook(after: 0) == nil && idle.note(.woke, Presence(idle: 9), at: 9).isEmpty && idle.nextLook(after: 9) == 11 &&
          idle.look(locked: false, displaysAsleep: false, Presence(idle: 11), at: 11).map(\.event) == [.woke] && idle.nextLook(after: 11) == nil,
          "nothing is looked for when no reminder waits")

    let open = "com.example.open", new = "com.example.new"
    var apps = OpenApps(ids: [open])
    check(apps.update([open, new], at: 0).opened == [new] && apps.settlesAt == nil, "an app counts as opened when it wasn't running")
    check(apps.update([open], at: 10) == ([], []) && apps.settlesAt == 13 && apps.update([open], at: 13) == ([], [new]) && apps.settlesAt == nil &&
          apps.update([open, new], at: 20).opened == [new], "an app counts as quit once it stays closed")
    check(apps.update([new], at: 30) == ([], []) && apps.update([open, new], at: 32) == ([], []) && apps.update([open, new], at: 40) == ([], []),
          "an app that restarts itself neither quit nor opened")
    var screens = Connections(known: ["a"])
    check(screens.update(["a"], at: 0).isEmpty && screens.update([], at: 10).isEmpty && screens.update(["a"], at: 15).isEmpty &&
          screens.update(["a", "b"], at: 20) == ["b"] && screens.update([], at: 30).isEmpty && screens.update(["b"], at: 60) == ["b"],
          "a display counts as connected unless it only dropped out")
}
