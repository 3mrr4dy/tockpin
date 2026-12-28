import Foundation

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

/// What the entry fields accept from a keyboard or the clipboard, and which way a title reads.
enum EntryText {
    /// Digits from any keyboard ("٢٥", "۲۵") and their separators, as the plain ones `Due` reads.
    static func time(_ text: String) -> String {
        String(text.map { character in
            if let digit = character.wholeNumberValue, (0...9).contains(digit), character.unicodeScalars.count == 1,
               character.unicodeScalars.first?.properties.numericType == .decimal { return Character(String(digit)) }
            switch character {
            case "٫", ",": return "."
            case "：": return ":"
            default: return character
            }
        })
    }
    /// Pasted text on one line, at a length the widget can lay out while the clock runs.
    static func oneLine(_ text: String) -> String {
        guard text.count > 500 || text.contains(where: { $0.isNewline || $0 == "\t" }) else { return text }
        return String(text.split { $0.isNewline || $0 == "\t" }.joined(separator: " ").prefix(500))
    }
    /// Decided by the first letter, as the system does for a paragraph.
    static func readsRightToLeft(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF:
                if scalar.properties.isAlphabetic { return true }
            default:
                if scalar.properties.isAlphabetic { return false }
            }
        }
        return false
    }
    /// For a title or a name inside an English sentence: Arabic or Hebrew in it would move the words and times around it.
    static func isolated(_ text: String) -> String {
        let turns = text.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFDFF).contains($0.value) || (0xFE70...0xFEFF).contains($0.value) }
        return turns ? "\u{2068}\(text)\u{2069}" : text
    }
}
