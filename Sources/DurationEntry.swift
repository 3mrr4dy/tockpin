import Foundation

enum DurationInput {
    static func allowsPartial(_ text: String) -> Bool {
        if text.isEmpty { return true }
        let groups = text.split(separator: ":", omittingEmptySubsequences: false)
        guard groups.count <= 2,
              groups.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return false }
        if groups.count == 1 { return groups[0].count <= 3 }
        return (1...2).contains(groups[0].count) && groups[1].count <= 2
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
