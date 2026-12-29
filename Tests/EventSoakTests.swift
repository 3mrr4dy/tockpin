import Foundation

/// Plays long random stretches of somebody's days against the real return, reminder and timer rules, with a
/// virtual clock. What the person should notice is worked out here from what truly happened to the Mac, never
/// from the app's own state. A failure is cut down to the shortest sequence that still shows it.
func runEventSoakTests() throws { MainActor.assumeIsolated { runEventSoak(seeds: 9000...17000) } }

/// For a wider search, use more seeds. A life takes about 35 ms.
@MainActor private func runEventSoak(seeds: ClosedRange<UInt64>, examples: Int = 3) {
    let zone = NSTimeZone.default
    defer { NSTimeZone.default = zone }
    var total = Life.Tally(), found: [String: [Plan]] = [:]
    for seed in seeds {
        let life = Life(Plan(seed: seed))
        life.improvise(steps: seed % 5 == 0 ? 600 : 250)
        total += life.tally
        if let failure = life.failure { found[failure.kind, default: []].append(life.plan) }
    }
    for (kind, plans) in found.sorted(by: { $0.value.count > $1.value.count }) {
        print("SOAK FAIL \(kind) (\(plans.count) of \(seeds.count) runs)")
        for plan in plans.sorted(by: { $0.steps.count < $1.steps.count }).prefix(examples) {
            let plan = shortened(plan, failing: kind), life = Life(plan, telling: true)
            life.replay()
            print("  Shortest sequence from seed \(plan.seed):")
            life.story.suffix(60).forEach { print("    \($0)") }
            print("    => \(life.failure?.text ?? "it no longer fails")")
        }
    }
    fflush(stdout)
    guard found.isEmpty else { fatalError("The event simulation found \(found.count) kinds of failure") }
    print("PASS \(seeds.count) random lives, \(total.days) days: \(total.returns) returns, \(total.events) events and \(total.alerts) alerts kept their promises")
}

/// Leaves out steps and reminders, and evens out times, for as long as the same thing goes wrong.
@MainActor private func shortened(_ plan: Plan, failing kind: String) -> Plan {
    var best = plan, tries = 0
    func fails(_ plan: Plan) -> Bool {
        tries += 1
        guard tries < 4000 else { return false }
        let life = Life(plan)
        life.replay()
        guard life.failure?.kind == kind else { return false }
        best = plan
        best.steps = Array(plan.steps.prefix(life.played))
        return true
    }
    _ = fails(plan)
    var changed = true
    while changed && tries < 4000 {
        changed = false
        var size = max(1, best.steps.count / 2)
        while size >= 1 {
            var i = 0
            while i < best.steps.count {
                var next = best
                next.steps.removeSubrange(i..<min(i + size, next.steps.count))
                if fails(next) { changed = true } else { i += size }
            }
            size /= 2
        }
        for i in best.reminders.indices.reversed() {
            var next = best
            next.reminders.remove(at: i)
            if fails(next) { changed = true }
        }
        for i in best.reminders.indices {
            for edit in [{ $0.delay = 0 }, { $0.frequency = .everyTime }] as [(inout EventReminder) -> Void] {
                var next = best
                edit(&next.reminders[i])
                if next.reminders != best.reminders, fails(next) { changed = true }
            }
        }
        for i in best.steps.indices where i < best.steps.count {
            if best.steps[i].seed != 0 {
                var next = best
                next.steps[i].seed = 0
                if fails(next) { changed = true }
            }
            let evens: [Double] = [5, 30, 120, 3600, 43_200]
            for even in evens where i < best.steps.count && best.steps[i].act == .wait && even < best.steps[i].seconds {
                var next = best
                next.steps[i].seconds = even
                if fails(next) { changed = true; break }
            }
        }
    }
    return best
}

private struct Dice {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * Double(next() >> 11) / Double(1 << 53) }
    mutating func pick<T>(_ values: [T]) -> T { values[below(values.count)] }
    /// Picks by weight.
    mutating func weigh<T>(_ values: [(Double, T)]) -> T {
        var x = between(0, values.reduce(0) { $0 + $1.0 })
        for (weight, value) in values { x -= weight; if x < 0 { return value } }
        return values.last!.1
    }
}

private enum Act {
    case wait, open, quit, relaunch, lock, displayOff, sleep, stirDark, stirLit, back, switchUser, shutDown, turnOn, restartLocked
    case quitTockpin, openTockpin, clock, zone, close, snooze, ignore, banners, fullScreen
    case toggle, retitle, delay, frequency, trigger, delete, add, ordinary, cancel, fillDisk, freeDisk
}

/// `seed` decides the small things, like how late macOS sends each notification. 0 means no lateness at all.
private struct Step { var act: Act, seed: UInt64 = 0, seconds = 0.0, n = 0 }

private struct Plan {
    static let apps = ["Notes", "Mail", "Xcode"]
    static let zones = ["Africa/Cairo", "America/New_York", "Asia/Tokyo", "Pacific/Auckland"]
    /// Minutes until the Mac asks for a password after its display goes off.
    enum Password { case never, atOnce, later }

    let seed: UInt64
    let start: Double, password: Password, opensAtLogin: Bool
    /// Whether the timers are really written, which is slow.
    let onDisk: Bool
    var reminders: [EventReminder]
    var steps: [Step] = []

    init(seed: UInt64) {
        var dice = Dice(state: seed)
        self.seed = seed
        // An ordinary week, and the ones in which Cairo loses and repeats an hour at midnight.
        start = dice.pick([1_800_000_000, 1_808_899_200, 1_824_537_600]) + dice.between(0, 86_400)
        password = dice.pick([.never, .atOnce, .atOnce, .later])
        opensAtLogin = dice.below(5) > 0
        onDisk = seed % 8 == 0
        reminders = (0..<(2 + dice.below(5))).map { Self.reminder("R\($0 + 1)", &dice) }
    }
    static func trigger(_ dice: inout Dice) -> EventReminder.Trigger {
        let app = dice.below(apps.count)
        return dice.pick([.startsUp, .wakes, .wakes, .unlocks, .unlocks, .opensApp(id: "app.\(app)", name: apps[app]), .opensApp(id: "app.0", name: apps[0])])
    }
    static func delay(_ dice: inout Dice) -> Int { dice.pick([0, 0, 0, 1, 5, 30, 50, 90, 480, 1439]) }
    static func reminder(_ title: String, _ dice: inout Dice) -> EventReminder {
        EventReminder(title: title, trigger: trigger(&dice), delay: delay(&dice), frequency: dice.pick([.everyTime, .oncePerDay]))
    }
}

/// One person, one Mac and one Tockpin.
@MainActor private final class Life {
    enum Need: Int, Comparable {
        case no, may, must
        static func < (a: Need, b: Need) -> Bool { a.rawValue < b.rawValue }
    }
    struct Tally {
        var days = 0, returns = 0, events = 0, alerts = 0
        static func += (a: inout Tally, b: Tally) { a.days += b.days; a.returns += b.returns; a.events += b.events; a.alerts += b.alerts }
    }
    /// A reminder as the person knows it.
    struct Mine {
        var row: EventReminder
        /// `usesDay`: its alert was seen. `.may` where that isn't decided, as for one cancelled by hand.
        var last: (at: Double, day: Int, usesDay: Need)?
        var days = Set<Int>()
        var editedAt = -Double.infinity
    }
    struct Running {
        var title: String, due: Double, owner: UUID?, startedAt: Double
        var isDue = false, dueSince = 0.0, automatic = false
        var presentedAt: Double?, hiddenAt: Double?, seenAt: Double?, snoozes = 0
    }
    struct Awaited { let event: MacEvent; var must: Bool, deadline: Double }
    struct Queued { let at: Double, order: Int, launch: Int?, run: () -> Void }

    /// EventWatcher looks for a sleep before it takes any notification or clock of its own, so didWake may come late.
    static let noticesSleepFirst = true

    private(set) var plan: Plan
    private(set) var failure: (kind: String, text: String)?
    private(set) var played = 0
    private(set) var tally = Tally()
    private(set) var story: [String] = []
    private let telling: Bool
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Tockpin-soak-\(UUID())")

    // Time: `clock` never stops or jumps, `asleepFor` is how much of it the Mac slept, `offset` is what the wall clock shows.
    private var clock = 0.0, asleepFor = 0.0, offset: Double
    private var uptime: Double { clock - asleepFor }
    private var wall: Double { clock + offset }
    private var date: Date { Date(timeIntervalSince1970: wall) }
    private var queue: [Queued] = [], order = 0
    private var channels: [Int: Double] = [:]

    // The Mac
    private var on = true, asleep = false, displayOn = true, locked = false, otherUser = false
    private var darkSince: Double?, darkFor = 0.0, slept = false, lockedByPerson = Need.no, usedByOther = false, darkness = 0
    private var openApps = Set<Int>(), quitAt: [Int: (at: Double, uptime: Double, launch: Int)] = [:], openedAt: [Int: Double] = [:], loginApps = Set<Int>()
    private var boot = 1, bootSeen = 1
    private var wokeAt = -Double.infinity

    // The person
    private var there = false, thereSince = 0.0, thereUptime = 0.0, leftAt = -Double.infinity, leftUptime = 0.0
    /// When Tockpin first heard about this return.
    private var heardBack: Double?
    private var habit = Act.close
    private var mine: [Mine] = [], timers: [UUID: Running] = [:], ended = Set<UUID>()
    private var awaited: [Awaited] = [], carried: [(event: MacEvent, need: Need)] = []
    private var handledAt: [(event: MacEvent, at: Double)] = []
    private var added = 0, clockSetAt = -Double.infinity

    // Tockpin
    private var launch = 0, running = false, launchedAt = 0.0
    private var store: TimelineStore, timeline = Timeline(), reminders: EventReminders
    private var tracker = ReturnTracker(locked: false), known = OpenApps(ids: [])
    private var ticks = true, bannersOn = false, unsaved = false, diskFull = false
    /// What it knows about the display, the lock and the account, from notifications only.
    private var away = Set<Int>(), sleepNoticed = 0.0, held = Set<UUID>(), opening = Set<String>(), loginEnds = 0.0
    private var displayed: UUID?, posted = Set<UUID>(), progressAt = 0.0
    private var startedNow: [(owner: UUID, id: UUID, due: Double)] = []

    init(_ plan: Plan, telling: Bool = false) {
        self.plan = plan; self.telling = telling
        offset = plan.start
        NSTimeZone.default = TimeZone(identifier: Plan.zones[0])!
        store = TimelineStore(url: folder.appendingPathComponent("ledger.json"))
        reminders = EventReminders(url: nil)
        look()
        launchTockpin()
        for row in plan.reminders { reminders.save(row); mine.append(Mine(row: row)) }
        awaited = []
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func improvise(steps: Int) {
        var dice = Dice(state: plan.seed &* 0x9E37)
        for _ in 0..<steps where failure == nil {
            let step = suggest(&dice)
            plan.steps.append(step)
            play(step)
        }
        finish()
    }
    func replay() {
        for step in plan.steps where failure == nil { play(step) }
        finish()
    }
    private func finish() {
        setDiskFull(false)
        if failure == nil && running { quitTockpin(); launchTockpin() }
        tally.days = Int(clock / 86_400)
    }
    private func fail(_ kind: String, _ text: String) {
        guard failure == nil else { return }
        failure = (kind, "\(clockText): \(text)")
    }

    // MARK: Choosing what happens

    private func suggest(_ dice: inout Dice) -> Step {
        var step = Step(act: .wait, seed: dice.next() | 1, n: dice.below(60))
        let seconds = (dice.between(0.2, 12), dice.between(30, 5400), dice.between(3600, 11 * 3600))
        let act: Act, disk = plan.onDisk ? 1.0 : 0
        if !on {
            act = dice.weigh([(3, .wait), (5, .turnOn), (1, .restartLocked)])
            step.seconds = dice.weigh([(2, seconds.0), (2, seconds.1), (5, seconds.2)])
        } else if asleep {
            act = dice.weigh([(6, .wait), (1, .stirDark), (1, .stirLit), (4, .back)])
            step.seconds = dice.weigh([(1, seconds.0), (3, seconds.1), (4, seconds.2)])
        } else if !there {
            act = dice.weigh([(4, .wait), (2, .sleep), (6, .back), (0.4, .switchUser), (0.3, .displayOff)])
            step.seconds = dice.weigh([(2, seconds.0), (4, seconds.1), (1, seconds.2)])
        } else if !running {
            act = dice.weigh([(3, .wait), (6, .openTockpin), (2, .open), (1, .quit), (1, .sleep), (1, .shutDown), (1, .clock)])
            step.seconds = dice.weigh([(3, seconds.0), (2, seconds.1)])
        } else {
            act = dice.weigh([(18, .wait), (6, .open), (4, .quit), (1.5, .relaunch), (3, .lock), (3, .displayOff), (5, .sleep), (1, .switchUser),
                             (1.5, .shutDown), (1, .quitTockpin), (0.5, .clock), (0.4, .zone), (1, .close), (0.7, .snooze), (1, .ignore),
                             (0.4, .banners), (0.4, .fullScreen), (2.5, .toggle), (0.4, .retitle), (0.6, .delay), (0.4, .frequency), (0.4, .trigger),
                             (0.4, .delete), (0.6, .add), (1.2, .ordinary), (0.6, .cancel), (disk * 0.6, .fillDisk), (disk * 1.5, .freeDisk)])
            step.seconds = dice.weigh([(4, seconds.0), (5, seconds.1), (0.7, seconds.2)])
        }
        step.act = act
        return step
    }

    private func play(_ step: Step) {
        played += 1
        var dice = Dice(state: step.seed)
        /// How late something happens, at most this much.
        func late(_ most: Double) -> Double { step.seed == 0 ? 0 : dice.between(0, most) }
        // Nobody does anything in the first moments after coming back.
        if there && step.act != .wait && uptime - thereUptime < 2 { pass(2 - (uptime - thereUptime)) }
        let here = on && there, app = step.n % Plan.apps.count, index = mine.isEmpty ? 0 : step.n % mine.count
        switch step.act {
        case .wait:
            tell("\(there ? "waits" : "nothing for") \(length(step.seconds))")
            pass(step.seconds)
        case .open:
            guard here, !openApps.contains(app) else { break }
            tell("opens \(Plan.apps[app])")
            openApp(app, late: late(0.2))
        case .quit:
            guard here, openApps.contains(app) else { break }
            pass(max(0, 2 - (clock - (openedAt[app] ?? 0))))
            tell("quits \(Plan.apps[app])")
            quitApp(app, late: late(0.2))
        case .relaunch:
            guard here, openApps.contains(app) else { break }
            pass(2)
            tell("\(Plan.apps[app]) relaunches itself")
            quitApp(app, late: late(0.2))
            pass(step.seed == 0 ? 1 : dice.between(0.3, 1.4))
            openApps.insert(app); openedAt[app] = clock; appsChanged(late: late(0.2)); pass(0.3)
        case .lock:
            guard here else { break }
            tell("locks the screen")
            lockScreen(late: late(0.5))
        case .displayOff:
            guard on, !asleep, displayOn else { break }
            tell("the display goes off")
            darken(late: (late(0.3), late(1.5)))
        case .sleep:
            guard on, !asleep else { break }
            tell("the Mac goes to sleep")
            if displayOn { darken(late: (late(1.5), late(1.5))) }
            pass(step.seed == 0 ? 1 : dice.between(0.05, 2.5))
            guard failure == nil else { break }
            asleep = true; slept = true
            look()
        case .stirDark, .stirLit:
            guard on, asleep else { break }
            // Without a lock screen, a lit display is a return like any other.
            let lit = step.act == .stirLit && (locked || otherUser || locksOnWaking)
            tell("the Mac wakes with nobody there, display \(lit ? "on" : "off"), then sleeps again")
            wake(lit: lit, late: (late(1.5), late(1.5), late(1.8)))
            pass(step.seed == 0 ? 20 : dice.between(0.5, 90))
            if lit { darken(late: (late(0.3), late(1.5))) }
            pass(0.5)
            asleep = true; slept = true
            look()
        case .back:
            guard on, !there else { break }
            comeBack(&dice, prompt: step.seed == 0)
        case .switchUser:
            guard on, !asleep, displayOn, !otherUser else { break }
            tell("another person's account is switched to")
            // Long enough ago that the lock was this person's own.
            if locked { pass(8) }
            if !locked { locked = true; notify(.locked, late: late(0.8)) }
            otherUser = true; usedByOther = true
            notify(.switchedAway, late: late(0.8))
            look()
            pass(3)
        case .shutDown:
            guard on, !asleep else { break }
            tell("shuts the Mac down")
            setDiskFull(false)
            if running { quitTockpin() }
            on = false; displayOn = false; queue = []; channels = [:]; openApps = []; quitAt = [:]; openedAt = [:]; loginApps = []
            look()
        case .turnOn, .restartLocked:
            guard !on else { break }
            turnOn(&dice, prompt: step.seed == 0, lockedAfter: step.act == .restartLocked)
        case .quitTockpin:
            guard here, running else { break }
            tell("quits Tockpin")
            setDiskFull(false)
            quitTockpin()
        case .openTockpin:
            guard here, !running else { break }
            tell("opens Tockpin")
            launchTockpin()
        case .clock:
            guard here else { break }
            let hours = dice.pick([-26, -3, -1, 1, 3, 26])
            tell("the clock is set \(abs(hours)) h \(hours < 0 ? "back" : "forward")")
            offset += Double(hours) * 3600; clockSetAt = clock
            if running { tick() }
        case .zone:
            guard here else { break }
            let name = Plan.zones[step.n % Plan.zones.count]
            tell("the time zone changes to \(name)")
            NSTimeZone.default = TimeZone(identifier: name)!
        case .close, .snooze, .ignore:
            habit = step.act
            tell("from now on \(["close": "closes", "snooze": "snoozes", "ignore": "ignores"]["\(habit)"]!) alerts")
        case .banners, .fullScreen:
            guard here, running else { break }
            bannersOn = step.act == .banners
            tell("chooses \(bannersOn ? "banners" : "full-screen alerts")")
            refresh()
        case .toggle, .retitle, .delay, .frequency, .trigger, .delete, .add:
            guard here, running, !diskFull else { break }
            change(step.act, at: index, &dice)
        case .ordinary:
            guard here, running else { break }
            let minutes = step.seed == 0 ? 5 : dice.pick([1, 5, 25, 120, 600])
            added += 1
            tell("starts a timer T\(added) for \(minutes) min")
            var row: Entry?
            changeTimers { row = $0.add("T\(self.added)", .reminder, due: self.date + Double(minutes) * 60, now: self.date) }
            timers[row!.id] = Running(title: row!.title, due: wall + Double(minutes) * 60, owner: nil, startedAt: clock)
        case .cancel:
            guard here, running else { break }
            let counting = timeline.running.filter { timers[$0.id]?.isDue == false }
            guard !counting.isEmpty else { break }
            let row = counting[step.n % counting.count]
            tell("cancels \(row.title)")
            if let i = mine.firstIndex(where: { $0.row.id == timers[row.id]?.owner }) { mine[i].last?.usesDay = .may }
            changeTimers { $0.finish(row.id, cancelled: true, now: self.date) }
            end(row.id)
        case .fillDisk, .freeDisk:
            guard here, running, plan.onDisk else { break }
            setDiskFull(step.act == .fillDisk)
        }
        verify()
    }

    private func change(_ act: Act, at index: Int, _ dice: inout Dice) {
        markDue(); confirmSeen()
        if act == .add {
            added += 1
            let row = Plan.reminder("N\(added)", &dice)
            tell("adds \(describe(row))")
            reminders.save(row); mine.append(Mine(row: row))
            return
        }
        guard mine.indices.contains(index) else { return }
        var row = mine[index].row
        let old = timers.first { $0.value.owner == row.id }
        switch act {
        case .toggle:
            row.isOn.toggle()
            tell("turns \(row.title) \(row.isOn ? "on" : "off")")
            reminders.setOn(row.id, row.isOn, at: date)
            if !row.isOn { stopped(old, index: index) }
        case .delete:
            tell("deletes \(row.title)")
            reminders.delete(row.id, at: date)
            stopped(old, index: index)
            mine.remove(at: index)
            return
        default:
            var moved = false
            switch act {
            case .retitle: row.title += "'"
            case .delay: row.delay = Plan.delay(&dice)
            case .frequency: row.frequency = row.frequency == .everyTime ? .oncePerDay : .everyTime
            default:
                let trigger = Plan.trigger(&dice)
                moved = trigger.event != row.trigger.event
                row.trigger = trigger
            }
            tell("edits \(row.title): now \(describe(row))")
            // As the page sends it, with whatever it knew about the last start.
            reminders.save(row, at: date)
            if moved {
                // Like turning the old one off and a new one on.
                stopped(old, index: index)
                mine[index].last = nil; mine[index].days = []
            } else if let old, !old.value.isDue { timers[old.key]!.title = row.title }
            if act == .frequency, mine[index].last?.usesDay == .must { mine[index].last?.usesDay = .may }
        }
        mine[index].row = row; mine[index].editedAt = clock
    }
    /// The timer of a reminder that was turned off or deleted goes with it, unless its alert is already up.
    private func stopped(_ timer: (key: UUID, value: Running)?, index: Int) {
        guard let timer, !timer.value.isDue else {
            // Whether an alert that is up stays is not decided.
            if let timer, timeline.running.allSatisfy({ $0.id != timer.key }) { end(timer.key) }
            return
        }
        if let last = mine[index].last, last.usesDay == .no { mine[index].days.remove(last.day); mine[index].last = nil }
        if let entry = timeline.running.first(where: { $0.id == timer.key }) {
            return fail("stopped reminder still counting", "\(entry.title) was turned off or deleted, but its timer goes on")
        }
        if timeline.history.first(where: { $0.id == timer.key })?.cancelled != true {
            fail("stopped timer not cancelled", "the timer of \(timer.value.title) isn't in the history as cancelled")
        }
        end(timer.key)
    }

    // MARK: The Mac

    private var locksOnWaking: Bool {
        plan.password == .atOnce || plan.password == .later && clock - (darkSince ?? clock) > 300
    }
    private func lockScreen(late: Double) {
        guard !locked else { return }
        locked = true; lockedByPerson = .must
        notify(.locked, late: late)
        look()
    }
    private func darken(late: (Double, Double)) {
        displayOn = false; darkSince = clock; darkness += 1
        notify(.displaysSlept, late: late.0)
        look()
        guard !locked else { return }
        let this = darkness
        if plan.password == .atOnce { lockScreen(late: late.1) }
        else if plan.password == .later {
            after(300) { if self.darkness == this && !self.displayOn { self.lockScreen(late: late.1) } }
        }
    }
    private func lighten() {
        if let since = darkSince { darkFor = max(darkFor, clock - since) }
        displayOn = true; darkSince = nil; darkness += 1
    }
    private func wake(lit: Bool, late: (Double, Double, Double)) {
        pass(2) // No sleep is shorter.
        let locks = locksOnWaking
        asleep = false; wokeAt = clock; ticks = false
        notify(.woke, late: Self.noticesSleepFirst ? late.0 : 0)
        if locks { lockScreen(late: late.2) }
        if lit { lighten(); notify(.displaysWoke, late: late.1) }
        guard Self.noticesSleepFirst else { return look() }
        // One of Tockpin's own clocks can go off before macOS says anything.
        if late.0 > 0.7 { after(late.0 / 2, launch: launch) { self.clockTick() } }
        look()
    }
    private func comeBack(_ dice: inout Dice, prompt: Bool) {
        func late(_ most: Double) -> Double { prompt ? 0 : dice.between(0, most) }
        tell("comes back\(asleep ? " and wakes the Mac" : "")\(locked || locksOnWaking ? ", then unlocks it" : "")\(otherUser ? " from the other account" : "")")
        if asleep { wake(lit: true, late: (late(1.5), late(1.5), late(1.8))) }
        else if !displayOn { lighten(); notify(.displaysWoke, late: late(0.8)); wokeAt = clock; look() }
        guard locked || otherUser else { return }
        pass(prompt ? 5 : dice.pick([dice.between(0.2, 1.5), dice.between(2, 25)]))
        if otherUser { otherUser = false; notify(.switchedBack, late: late(0.6)) }
        locked = false
        notify(.unlocked, late: late(0.8))
        look()
    }
    private func turnOn(_ dice: inout Dice, prompt: Bool, lockedAfter: Bool) {
        on = true; asleep = false; otherUser = false; locked = lockedAfter; lighten(); boot += 1; darkFor = 0; wokeAt = clock
        lockedByPerson = lockedAfter ? .must : .no; slept = false; carried = []; awaited = []
        let opens = prompt ? [] : (0..<Plan.apps.count).filter { _ in dice.below(3) == 0 }
        tell("turns the Mac on\(lockedAfter ? ", it signs in by itself and locks" : "")\(opens.isEmpty ? "" : ", " + opens.map { Plan.apps[$0] }.joined(separator: " and ") + " open at login")")
        for app in opens {
            after(dice.between(0, 15)) {
                guard !self.openApps.contains(app) else { return }
                self.tell("\(Plan.apps[app]) opened at login")
                self.loginApps.insert(app)
                self.openApp(app, late: 0)
            }
        }
        if plan.opensAtLogin { after(prompt ? 3 : dice.between(0, 15)) { if !self.running { self.tell("Tockpin opened at login"); self.launchTockpin() } } }
        look()
    }
    private func openApp(_ app: Int, late: Double) {
        openApps.insert(app); openedAt[app] = clock
        guard running else { return }
        // Back within about 2 s it relaunched itself, unless Tockpin wasn't there to see it quit.
        let quit = quitAt[app], gone = quit.map { uptime - $0.uptime } ?? .infinity
        if gone >= 1.5 || clock - quit!.at >= 1.5 || quit!.launch != launch { expect(.openedApp(id: "app.\(app)"), must: gone >= 3, within: 6) }
        appsChanged(late: late)
    }
    private func quitApp(_ app: Int, late: Double) {
        openApps.remove(app); quitAt[app] = (clock, uptime, launch)
        // Closed before anybody could look: either is right.
        for i in awaited.indices where awaited[i].event == .openedApp(id: "app.\(app)") { awaited[i].must = false }
        appsChanged(late: late)
    }

    /// Notes whether the person can see and use the Mac, and what a return should lead to.
    private func look() {
        let now = on && !asleep && displayOn && !locked && !otherUser
        guard now != there else { return }
        guard now else {
            confirmSeen()
            there = false
            leftAt = clock; leftUptime = uptime; heardBack = nil
            // Not handled yet: it belongs to the next return, unless Tockpin is just about to do it.
            for i in awaited.indices where !awaited[i].event.isApp {
                carry(awaited[i].event, awaited[i].must ? .must : .may)
                awaited[i].must = false; awaited[i].deadline = uptime + 5
            }
            return
        }
        there = true; thereSince = clock; thereUptime = uptime
        tally.returns += 1
        // The display being dark for a minute counts as a wake; around a minute either is right.
        carry(.woke, slept || darkFor >= 70 && !usedByOther ? .must : darkFor >= 50 ? .may : .no)
        carry(.unlocked, lockedByPerson)
        let events = carried
        slept = false; darkFor = 0; lockedByPerson = .no; carried = []; usedByOther = false
        guard running else { return }
        for (event, need) in events where need != .no {
            // Two returns this close may count as one.
            let recent = handledAt.contains { $0.event == event && clock - $0.at < 20 }
            expect(event, must: need == .must && !recent, within: 8)
        }
        for id in shownNow { see(id) }
    }
    private func carry(_ event: MacEvent, _ need: Need) {
        if let i = carried.firstIndex(where: { $0.event == event }) { carried[i].need = max(carried[i].need, need) }
        else { carried.append((event, need)) }
    }
    private func expect(_ event: MacEvent, must: Bool, within seconds: Double) {
        awaited.removeAll { $0.event == event }
        awaited.append(Awaited(event: event, must: must, deadline: uptime + seconds))
    }

    // MARK: Time

    private func after(_ seconds: Double, launch: Int? = nil, _ run: @escaping () -> Void) {
        order += 1
        queue.append(Queued(at: uptime + max(0, seconds), order: order, launch: launch, run: run))
    }
    private func pass(_ seconds: Double) {
        let end = clock + seconds
        guard on, !asleep else {
            clock = end; asleepFor += seconds
            return
        }
        while failure == nil {
            let first = queue.min { ($0.at, $0.order) < ($1.at, $1.order) }
            var next = (first.map { $0.at + asleepFor } ?? .infinity, 0)
            if running {
                if ticks, let due = timers.values.filter({ !$0.isDue }).map(\.due).min(), due - offset < next.0 { next = (due - offset, 1) }
                if let at = reaction?.at, at < next.0 { next = (at, 2) }
            }
            guard next.0 <= end else { break }
            clock = max(clock, next.0)
            switch next.1 {
            case 0:
                let i = queue.indices.min { (queue[$0].at, queue[$0].order) < (queue[$1].at, queue[$1].order) }!
                let item = queue.remove(at: i)
                if item.launch == nil || item.launch == launch && running { item.run() }
            case 1:
                clock += 0.001 // Past it, whatever the rounding.
                clockTick()
            default: react(reaction!.id)
            }
            checkWaits()
        }
        if failure == nil { clock = end; checkWaits() }
    }
    private func checkWaits() {
        guard running else { return }
        for wait in awaited where wait.deadline < uptime && wait.must && (there || wait.event.isApp) {
            return fail("missed: \(describe(wait.event).hasSuffix("opened") ? "an app was opened" : describe(wait.event))", "Tockpin never noticed: \(describe(wait.event))")
        }
        awaited.removeAll { $0.deadline < uptime && !$0.must }
        guard there else { return }
        for (id, timer) in timers where timer.seenAt == nil && (timer.isDue || timer.due <= wall) {
            // For 30 s after a login its app may still open by itself and start it again.
            if clock < loginEnds + 5, let i = owner(of: id), mine[i].row.trigger.event.isApp { continue }
            let since = max(timer.isDue ? timer.dueSince : uptime - (wall - timer.due), thereUptime, launchedAt, progressAt)
            if uptime - since > 25 { return fail("alert never shown", "\(timer.title) is due and nothing shows it\(shownNow.contains(id) ? " although it is up" : "")") }
        }
    }

    // MARK: Tockpin, wired as Desktop, TimerState and EventWatcher wire it

    private func notify(_ change: ReturnTracker.Change, late: Double) {
        let channel: Int
        switch change {
        case .locked, .unlocked: channel = 0
        case .displaysSlept, .displaysWoke: channel = 1
        case .switchedAway, .switchedBack: channel = 2
        case .woke, .startedUp: channel = 3
        }
        let at = max(uptime + late, channels[channel] ?? 0)
        channels[channel] = at
        guard running else { return }
        after(at - uptime, launch: launch) {
            if change == .woke { self.catchUp() }
            if self.there && self.heardBack == nil && [.woke, .displaysWoke, .unlocked, .switchedBack].contains(change) { self.heardBack = self.clock }
            switch change {
            case .locked, .displaysSlept, .switchedAway: self.away.insert(channel)
            case .unlocked, .displaysWoke, .switchedBack:
                if self.away.remove(channel) != nil && self.away.isEmpty { self.noteShown() }
            case .woke, .startedUp: break
            }
            self.note(change)
        }
    }
    private func note(_ change: ReturnTracker.Change) {
        if Self.noticesSleepFirst {
            if change != .woke { noticeSleep() } else if asleepFor - sleepNoticed <= 1 { return }
        }
        if change == .woke { sleepNoticed = asleepFor }
        report(tracker.note(change, at: clock))
    }
    private func noticeSleep() { if asleepFor - sleepNoticed > 1 { note(.woke) } }
    private func catchUp() { ticks = true; noticeSleep(); tick() }
    private func clockTick() { catchUp(); reminders.retrySave() }
    private func report(_ events: [MacEvent]) {
        if let at = tracker.settlesAt {
            after(at - clock, launch: launch) {
                if Self.noticesSleepFirst { self.noticeSleep() }
                guard let at = self.tracker.settlesAt, self.clock >= at - 0.01 else { return }
                self.settle()
            }
        }
        events.forEach(arrive)
        refresh()
    }
    private func settle() { report(tracker.settle(locked: locked, displaysAsleep: !displayOn, at: clock)) }
    private var openIDs: Set<String> { Set(openApps.map { "app.\($0)" }) }
    private func appsChanged(late: Double) {
        guard running else { return }
        after(late, launch: launch) { self.updateApps() }
    }
    private func updateApps() {
        let opened = known.update(openIDs, at: clock)
        guard !opened.isEmpty else { return }
        opening.formUnion(opened)
        after(1, launch: launch) {
            if Self.noticesSleepFirst { self.noticeSleep() }
            self.opening.subtract(opened)
            self.report(opened.sorted().map { .openedApp(id: $0) })
        }
        refresh()
    }
    /// Whether the event that starts this reminder again is on its way.
    private func isComing(_ event: MacEvent) -> Bool {
        if case .openedApp(let id) = event { return opening.contains(id) || (clock < loginEnds && !known.ids.contains(id)) }
        return tracker.expects(event, at: clock)
    }

    private func launchTockpin() {
        let before = (rows: reminders.rows, running: timeline.running, history: timeline.history)
        launch += 1; running = true; launchedAt = uptime; ticks = true
        // What began before Tockpin opened may or may not count.
        if lockedByPerson == .must && otherUser { lockedByPerson = .may }
        if !displayOn { usedByOther = true }
        slept = false; darkFor = 0; carried = []; awaited = []; handledAt = []; heardBack = there ? clock : nil
        displayed = nil; if !bannersOn { posted = [] }
        reminders = EventReminders(url: folder.appendingPathComponent("event-reminders.json"))
        if plan.onDisk {
            store = TimelineStore(url: folder.appendingPathComponent("ledger.json"))
            do { timeline = try store.load() } catch { fail("files unreadable", "\(error)") }
        }
        if launch > 1 && (reminders.rows != before.rows || reminders.error != nil) {
            fail("reminders changed on disk", "after a relaunch \(reminders.rows.map(describe)) instead of \(before.rows.map(describe)) \(reminders.error ?? "")")
        }
        if timeline.running != before.running || byID(timeline.history) != byID(before.history) {
            fail("timers changed on disk", "running or ended timers differ after a relaunch")
        }
        connect()
        let startedUp = bootSeen != boot
        bootSeen = boot
        away = locked ? [0] : []
        tracker = ReturnTracker(locked: locked, switchedAway: otherUser)
        sleepNoticed = asleepFor; held = []; opening = []; loginEnds = -.infinity
        if locked {
            after(ReturnTracker.settling, launch: launch) {
                if self.tracker.settlesAt == nil { self.settle() }
                if !self.locked && self.away.remove(0) != nil && self.away.isEmpty { self.noteShown() }
            }
        }
        known = OpenApps(ids: Set(openApps.filter { !startedUp || clock - (openedAt[$0] ?? 0) >= 180 }.map { "app.\($0)" }))
        if startedUp {
            for app in openApps {
                // Opened at login just before Tockpin: it counts all the same. Longer ago, or by hand, either is right.
                expect(.openedApp(id: "app.\(app)"), must: loginApps.contains(app) && clock - openedAt[app]! < 30, within: 8)
            }
            if there { expect(.startedUp, must: true, within: 8) } else { carry(.startedUp, .must) }
            loginEnds = clock + 30
            after(30, launch: launch) { self.refresh() }
            updateApps()
            note(.startedUp)
        }
        tick()
    }
    private func byID(_ rows: [Entry]) -> [UUID: Entry] { Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    private func connect() {
        reminders.timer = { [unowned self] id in self.timeline.running.first { $0.id == id } }
        reminders.cancel = { [unowned self] id in self.changeTimers { $0.finish(id, cancelled: true, now: self.date) } }
        reminders.rename = { [unowned self] id, title in self.changeTimers { $0.rename(id, title) } }
        reminders.start = { [unowned self] row, due in
            var entry: Entry?
            self.changeTimers { entry = $0.startAutomatic(row.title, row.kind, due: due, replacing: row.lastTimer, now: self.date) }
            self.startedNow.append((row.id, entry!.id, due.timeIntervalSince1970))
            return entry!.id
        }
    }
    private func quitTockpin() {
        if unsaved { changeTimers { _ in } }
        reminders.retrySave()
        confirmSeen()
        if let displayed { timers[displayed]?.hiddenAt = clock }
        running = false; awaited = []; carried = []; displayed = nil
    }

    private func changeTimers(_ body: (inout Timeline) -> Void) {
        var next = timeline
        body(&next)
        if plan.onDisk { do { try store.save(&next); unsaved = false } catch { unsaved = true } } else { next.markSaved() }
        timeline = next
        // Whoever changed the timers first notes it in `timers`.
        after(0, launch: launch) { self.refresh() }
    }
    private func tick() {
        markDue()
        if timeline.running.contains(where: { !$0.alerted && $0.dueAt <= date }) { changeTimers { $0.reconcile(at: self.date) } }
        refresh()
    }

    private func markDue() {
        for (id, timer) in timers where !timer.isDue && timer.due <= wall { timers[id]!.isDue = true; timers[id]!.dueSince = uptime }
    }

    /// What Desktop's refresh and RegularAlerts put on the screen.
    private func refresh() {
        guard failure == nil else { return }
        let due = timeline.pending
        let held = Set(due.map(\.id).filter { id in reminders.reminder(startedBy: id).map { isComing($0.trigger.event) && reminders.starts($0, at: date) } == true })
        if !held.isSubset(of: self.held) { after(ReturnTracker.settling, launch: launch) { if self.tracker.settlesAt == nil { self.settle() } } }
        self.held = held
        posted.formIntersection(due.map(\.id))
        if bannersOn {
            displayed = nil
            for row in due where !held.contains(row.id) && posted.insert(row.id).inserted { present(row) }
        } else {
            let next = due.first { !held.contains($0.id) && !posted.contains($0.id) }
            guard next?.id != displayed else { return }
            if let displayed { timers[displayed]?.hiddenAt = clock }
            displayed = next?.id; progressAt = uptime
            if let next { present(next) }
        }
    }
    private func present(_ row: Entry) {
        guard let timer = timers[row.id] else { return }
        if !timer.isDue { return fail("alert before its time", "\(row.title) alerts \(length(timer.due - wall)) early") }
        timers[row.id]!.presentedAt = clock; timers[row.id]!.hiddenAt = nil
        if there { see(row.id) }
        if away.isEmpty || bannersOn { noteShown() }
    }
    /// An alert that was up for a moment only may or may not have been seen.
    private func confirmSeen() {
        guard there else { return }
        for id in shownNow where clock - max(timers[id]?.presentedAt ?? clock, thereSince) > 2 {
            if let i = owner(of: id) { mine[i].last?.usesDay = .must }
        }
    }
    /// Tells the reminders which alert is in front of somebody, as far as Tockpin can know.
    private func noteShown() {
        for id in shownNow {
            // Behind the lock or in the dark, it can't know yet, and a banner waits in Notification Center.
            if timers[id]?.seenAt == nil, let i = owner(of: id), mine[i].last?.usesDay == .no { mine[i].last?.usesDay = .may }
            reminders.noteShown(id, at: date)
        }
    }
    private func owner(of timer: UUID) -> Int? { timers[timer]?.owner.flatMap { id in mine.firstIndex { $0.row.id == id } } }
    private var shownNow: [UUID] { displayed.map { [$0] } ?? posted.filter { timers[$0]?.presentedAt != nil }.map { $0 } }
    private func see(_ id: UUID) {
        guard let timer = timers[id], timer.seenAt == nil else { return }
        timers[id]!.seenAt = clock
        if let i = owner(of: id), mine[i].last?.usesDay == .no { mine[i].last?.usesDay = .may }
        tally.alerts += 1
        tell("  the alert of \(timer.title) shows")
    }

    /// When the person next answers, or lets an alert close by itself.
    private var reaction: (at: Double, id: UUID)? {
        guard there else { return nil }
        func since(_ id: UUID) -> Double { max(timers[id]?.presentedAt ?? thereSince, thereSince) }
        if let displayed { return (since(displayed) + (habit == .ignore ? 10 : 3), displayed) }
        guard bannersOn, habit != .ignore else { return nil }
        guard let next = shownNow.min(by: { (since($0), timers[$0]!.title) < (since($1), timers[$1]!.title) }) else { return nil }
        return (since(next) + 4, next)
    }
    private func react(_ id: UUID) {
        confirmSeen()
        guard let timer = timers[id] else { return fail("alert of an ended timer", "an alert is still up after its timer ended") }
        if habit == .snooze && timer.snoozes < 2 {
            timers[id]!.snoozes += 1
            tell("  snoozes \(timer.title) for 5 min")
            // The person's own from now on.
            timers[id]!.owner = nil; timers[id]!.automatic = false
            timers[id]!.due = wall + 300; timers[id]!.isDue = false; timers[id]!.seenAt = nil; timers[id]!.presentedAt = nil
            changeTimers { $0.extend(id, seconds: 300, now: self.date) }
        } else {
            tell("  \(habit == .ignore ? "the alert of \(timer.title) closes by itself" : "closes \(timer.title)")")
            changeTimers { $0.finish(id, now: self.date) }
            end(id)
        }
        refresh()
    }
    private func end(_ id: UUID) { timers[id] = nil; ended.insert(id); if displayed == id { displayed = nil; progressAt = uptime } }

    // MARK: What an event should lead to

    private func arrive(_ event: MacEvent) {
        guard failure == nil else { return }
        tell("  Tockpin: \(describe(event))")
        tally.events += 1
        if !event.isApp && !there && uptime - leftUptime > 3 {
            return fail("alert with nobody there", "Tockpin took it as: \(describe(event)), but nobody can use the Mac")
        }
        let happened = awaited.contains { $0.event == event }
        awaited.removeAll { $0.event == event }
        carried.removeAll { $0.event == event }
        if happened && !event.isApp { handledAt.append((event, clock)) }

        markDue(); confirmSeen()
        startedNow = []
        let expected = mine.map { expectation(for: $0, event) }
        let old = Dictionary(timers.filter { $0.value.owner != nil }.map { ($0.value.owner!, $0.key) }, uniquingKeysWith: { a, _ in a })
        reminders.handle(event, at: date)
        // Counting something twice only matters if it starts something.
        if !happened, let start = startedNow.first(where: { start in mine.contains { $0.row.id == start.owner } }) {
            let row = mine.first { $0.row.id == start.owner }!.row
            return fail("started without a reason", "\(describe(row)) started, but the event didn't happen or was counted already")
        }
        if !happened { return verify() }
        for (i, (need, why)) in expected.enumerated() {
            let row = mine[i].row, starts = startedNow.filter { $0.owner == row.id }, before = old[row.id]
            guard let start = starts.first else {
                if need == .must { return fail(why, "\(describe(row)) didn't start") }
                if let before, !timeline.running.contains(where: { $0.id == before }) {
                    return fail("timer ended for nothing", "the timer of \(row.title) ended and no new one started")
                }
                continue
            }
            if starts.count > 1 { return fail("started twice", "\(describe(row)) started twice for one event") }
            if need == .no { return fail(why, "\(describe(row)) started") }
            let late = start.due - (wall + Double(row.delay) * 60)
            if abs(late) > 0.01 { return fail("wrong delay", "\(describe(row)) is due \(length(abs(late))) too \(late > 0 ? "late" : "early")") }
            if let before, let timer = timers[before] {
                if timeline.running.contains(where: { $0.id == before }) { return fail("old timer left", "the earlier timer of \(row.title) still runs beside the new one") }
                // Changed on this very return, or past midnight since: nobody could know this event would start it.
                if !event.isApp && mine[i].editedAt < thereSince && self.day(of: thereSince + offset) == self.day(of: wall) { checkFlash(timer) }
                end(before)
            }
            let day = self.day(of: wall)
            mine[i].last = (wall, day, .no)
            mine[i].days.insert(day)
            timers[start.id] = Running(title: row.title, due: start.due, owner: row.id, startedAt: clock, isDue: start.due <= wall + 0.001, dueSince: uptime, automatic: true)
            tell("  \(row.title) starts, due \(row.delay == 0 ? "now" : "in \(length(Double(row.delay) * 60))")")
        }
        refresh()
        verify()
    }
    /// The alert a new start replaced should not have come up on this same return.
    private func checkFlash(_ old: Running) {
        guard let shown = old.presentedAt else { return }
        let hidden = old.hiddenAt ?? clock
        if !bannersOn, let heardBack, let seen = old.seenAt, seen >= thereSince, hidden - max(shown, heardBack) > 0.05 {
            fail("stale alert flashed", "the earlier alert of \(old.title) was up for \(length(hidden - max(shown, heardBack))) before the new one replaced it")
        } else if shown >= wokeAt && shown > leftAt && old.due - offset < wokeAt && thereSince - wokeAt < 30 && shown < hidden - 0.05 {
            fail("stale alert sounded", "the earlier alert of \(old.title) came up on waking, before the new one replaced it")
        }
    }
    private func expectation(for mine: Mine, _ event: MacEvent) -> (Need, String) {
        guard mine.row.isOn, mine.row.trigger.event == event else { return (.no, "started without its event") }
        let old = timers.values.first { $0.owner == mine.row.id }
        if let old, !old.isDue && old.due > wall { return (.no, "started while still counting") }
        if mine.row.frequency == .oncePerDay, let last = mine.last {
            let today = day(of: wall), sameDay = day(of: last.at) == today
            // After the clock or the zone was changed, two starts can fall on one day either way.
            guard sameDay == (last.day == today), sameDay || !mine.days.contains(today) else { return (.may, "") }
            if sameDay {
                // One whose alert nobody saw makes way. One that ended unseen was ended by hand.
                if last.usesDay == .must { return (.no, "once a day started again") }
                if last.usesDay == .may || old == nil { return (.may, "") }
            }
        } else if mine.row.frequency == .oncePerDay, mine.days.contains(day(of: wall)) { return (.may, "") }
        guard let old else { return (.must, "event started nothing") }
        // Several events for one return must not replace a fresh alert.
        let fresh = clock - old.startedAt < 60 || clockSetAt > old.startedAt && abs(wall - (mine.last?.at ?? 0)) < 60
        return fresh ? (.may, "") : (.must, "stale alert kept its place")
    }
    /// The calendar day shown on the Mac's clock, counted without Calendar.
    private func day(of wall: Double) -> Int {
        Int(((wall + Double(NSTimeZone.default.secondsFromGMT(for: Date(timeIntervalSince1970: wall)))) / 86_400).rounded(.down))
    }

    /// The timers, the reminders and the history are exactly what the person's own actions made them.
    private func verify() {
        guard failure == nil, launch > 0 else { return }
        for row in timeline.running {
            guard let timer = timers[row.id] else { return fail("unexpected timer", "\(row.title) runs, but nothing should have started it or it ended") }
            if row.title != timer.title || abs(row.dueAt.timeIntervalSince1970 - timer.due) > 0.001 {
                return fail("timer changed", "\(timer.title) should be due \(length(timer.due - wall)) from now, not \(row.title) \(length(row.dueAt.timeIntervalSince1970 - wall))")
            }
        }
        for row in timeline.running {
            let owner = owner(of: row.id), found = reminders.reminder(startedBy: row.id)
            if found?.id != owner.map({ mine[$0].row.id }) { return fail("timer without its reminder", "\(row.title) isn't known as started by its reminder") }
            if let found {
                let status = reminders.status(of: found, now: date), isDue = timers[row.id]!.isDue || timers[row.id]!.due <= wall
                if status != (isDue ? .waiting(since: row.dueAt) : .counting(until: row.dueAt)) { return fail("wrong status", "\(row.title) says \(status)") }
            }
        }
        let cancellable = timeline.running.filter { !$0.alerted }
        if timeline.lastCancellableReminder != (cancellable.last { timers[$0.id]!.automatic == false } ?? cancellable.last) {
            return fail("wrong last reminder", "Cancel Last Reminder would take \(timeline.lastCancellableReminder?.title ?? "none")")
        }
        if timeline.running.count != timers.count { return fail("timer lost", "\(timers.count) timers should run, \(timeline.running.count) do") }
        if timeline.history.count != ended.count || !timeline.history.allSatisfy({ ended.contains($0.id) }) { return fail("history changed", "\(ended.count) timers ended, \(timeline.history.count) are in the history") }
        let rows = reminders.rows
        if rows.count != mine.count || !zip(rows, mine).allSatisfy({ $0.id == $1.row.id && $0.title == $1.row.title && $0.trigger == $1.row.trigger && $0.delay == $1.row.delay && $0.frequency == $1.row.frequency && $0.isOn == $1.row.isOn }) {
            return fail("reminders changed", "\(rows.map(describe)) instead of \(mine.map { describe($0.row) })")
        }
    }

    private func setDiskFull(_ full: Bool) {
        guard full != diskFull else { return }
        tell(full ? "the disk fills up" : "the disk has room again")
        diskFull = full
        try? FileManager.default.setAttributes([.posixPermissions: full ? 0o555 : 0o755], ofItemAtPath: folder.path)
    }

    // MARK: Words

    private func tell(_ text: @autoclosure () -> String) { if telling { story.append("\(clockText)  \(text())") } }
    private var clockText: String {
        let local = wall + Double(NSTimeZone.default.secondsFromGMT(for: date)), day = Int((local / 86_400).rounded(.down)), second = Int(local) - day * 86_400
        return "\(["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"][day % 7]) " + String(format: "%02d:%02d:%02d", second / 3600, second / 60 % 60, second % 60)
    }
    private func length(_ seconds: Double) -> String {
        if abs(seconds) < 90 { return String(format: "%.1f s", seconds) }
        return abs(seconds) < 5400 ? String(format: "%.0f min", seconds / 60) : String(format: "%.1f h", seconds / 3600)
    }
    private func describe(_ row: EventReminder) -> String {
        "\(row.title) (\(row.triggerText.lowercased()), \(row.timingText.lowercased()), \(row.frequencyText.lowercased())\(row.isOn ? "" : ", off"))"
    }
    private func describe(_ event: MacEvent) -> String {
        switch event {
        case .openedApp(let id): "\(Plan.apps[Int(id.dropFirst(4))!]) was opened"
        case .startedUp: "the Mac was turned on"
        case .woke: "the Mac woke up"
        case .unlocked: "the Mac was unlocked"
        }
    }
}

private extension MacEvent {
    var isApp: Bool { if case .openedApp = self { return true }; return false }
}
