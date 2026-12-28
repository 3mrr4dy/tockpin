import Foundation

enum DurationInput {
    /// Accepts any step on the way to "25", "1.5h", "1h 15m", "90s", "14:30" or "2pm".
    static func allowsPartial(_ text: String) -> Bool {
        guard text.count <= 9, text.filter({ $0 == "." }).count <= 1 else { return false }
        let s = text.lowercased()
        return s.wholeMatch(of: /(?:[0-9]{1,3}(?:\.[0-9]{0,2})? ?[hms] ?)*(?:[0-9]{1,3}(?:\.[0-9]{0,2})? ?)?/) != nil
            || s.wholeMatch(of: /[0-9]{1,2}(?::[0-9]{0,2})? ?(?:[ap]m?)?/) != nil
    }
}

/// Translation is measured in desktop points, independent of the moving window.
struct DurationScrub: Equatable {
    static let activationDistance = 10.0
    let startX: Double
    let startY: Double
    let startMinutes: Int
    static let minWidth = 140.0
    static let maxWidth = 300.0
    static let movementGain = 0.3
    static let pointsPerMinute = (maxWidth - minWidth) / (98 * movementGain)

    static func canBegin(dx: Double, dy: Double) -> Bool {
        // Any direction starts the drag; sample(x:) ignores leftward movement.
        dx * dx + dy * dy >= activationDistance * activationDistance
    }

    func sample(x: Double) -> Double {
        min(99, Double(startMinutes) + max(0, x - startX) / Self.pointsPerMinute)
    }

    func quantize(_ value: Double) -> Int {
        startMinutes + Int((min(99, max(Double(startMinutes), value)) - Double(startMinutes)).rounded(.towardZero))
    }

    func commits(_ value: Double) -> Bool { quantize(value) > startMinutes }

    static func etaOpacity(_ progress: Double) -> Double { min(1, max(0, (progress - 15) / 6)) }
}

enum FastReminderPresets {
    static let defaults = [5, 10, 15, 25]
    static func isValid(_ minutes: Int) -> Bool { (1...999).contains(minutes) }

    static func restore(_ stored: [Int]?) -> [Int] {
        defaults.enumerated().map { index, fallback in
            guard let stored, stored.indices.contains(index), isValid(stored[index]) else { return fallback }
            return stored[index]
        }
    }
}
