import Foundation

enum StatusCountdown {
    static func label(now: Date, dueAt: Date) -> String {
        let seconds = Int(ceil(max(0, dueAt.timeIntervalSince(now))))
        guard seconds >= 60 else { return "\(seconds)s" }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func crossesFinalMinute(from old: String, to new: String) -> Bool {
        old.contains(":") && new.hasSuffix("s")
    }

    static let formatTransitionDuration = 0.18
    static func formatTransition(progress: Double) -> (usesPrevious: Bool, alpha: Double, widthProgress: Double) {
        let p = max(0, min(1, progress))
        func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
        if p < 0.4 { return (true, 1 - smooth(p / 0.4), 0) }
        let reveal = smooth((p - 0.4) / 0.6)
        return (false, reveal, reveal)
    }

    static func next(now: Date, dueAt: Date) -> (delay: TimeInterval, atDeadline: Bool) {
        let remaining = dueAt.timeIntervalSince(now)
        guard remaining > 0 else { return (1, false) }
        // Align the next label change to the absolute deadline, not a repeating clock.
        if remaining <= 1 { return (remaining, true) }
        return (max(0.001, remaining - (ceil(remaining) - 1)), false)
    }
}

struct RingReading: Equatable {
    let fraction: Double
    let label: String
    let secondsRemaining: Int

    init(createdAt: Date, dueAt: Date, now: Date, isDue: Bool) {
        let remaining = max(0, dueAt.timeIntervalSince(max(now, createdAt)))
        fraction = isDue ? 0 : min(1, remaining / max(1, dueAt.timeIntervalSince(createdAt)))
        secondsRemaining = isDue ? 0 : Int(ceil(remaining))
        label = isDue ? "!" : String(format: "%d:%02d", secondsRemaining / 60, secondsRemaining % 60)
    }
    // The running ring shows a ceiling-minute integer, including the last
    // minute. Exact elapsed seconds still drive the arc and accessibility.
    var compactValue: Int? {
        guard label != "!" else { return nil }
        return secondsRemaining / 60 + (secondsRemaining % 60 == 0 ? 0 : 1)
    }
    var compactLabel: String { compactValue.map { String($0) } ?? "!" }
    /// Time left in words, for VoiceOver.
    var spoken: String {
        guard let minutes = compactValue else { return "due now" }
        func count(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }
        if secondsRemaining < 60 { return count(secondsRemaining, "second") + " left" }
        let hours = minutes / 60
        let parts = [hours > 0 ? count(hours, "hour") : nil, minutes % 60 > 0 ? count(minutes % 60, "minute") : nil]
        return parts.compactMap { $0 }.joined(separator: " ") + " left"
    }
}
