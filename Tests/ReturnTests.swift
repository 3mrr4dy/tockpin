import Foundation

func runReturnTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    /// Plays changes at their times, reading the Mac's real state whenever the tracker asks for it.
    func play(from start: ReturnTracker = ReturnTracker(locked: false), _ changes: [(TimeInterval, ReturnTracker.Change)],
              locked: @escaping (TimeInterval) -> Bool, asleep: @escaping (TimeInterval) -> Bool = { _ in false }) -> [(TimeInterval, MacEvent)] {
        var tracker = start, seen: [(TimeInterval, MacEvent)] = []
        func settle(until time: TimeInterval) {
            while let at = tracker.settlesAt, at <= time {
                seen += tracker.settle(locked: locked(at), displaysAsleep: asleep(at), at: at).map { (at, $0) }
            }
        }
        for (time, change) in changes {
            settle(until: time)
            seen += tracker.note(change, at: time).map { (time, $0) }
        }
        settle(until: .infinity)
        return seen
    }
    func same(_ seen: [(TimeInterval, MacEvent)], _ expected: [(TimeInterval, MacEvent)]) -> Bool {
        seen.count == expected.count && zip(seen, expected).allSatisfy { $0 == $1 }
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

    var apps = OpenApps(ids: ["com.example.open"])
    check(apps.update(["com.example.open", "com.example.new"]) == ["com.example.new"] && apps.update(["com.example.open"]).isEmpty &&
          apps.update(["com.example.open", "com.example.new"]) == ["com.example.new"], "an app counts as opened when it wasn't running")
}
