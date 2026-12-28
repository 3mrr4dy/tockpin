import Foundation

struct DragCueGate {
    private(set) var previousTime: TimeInterval?
    private(set) var previousGroup: Int?
    static let interval = 0.055
    mutating func allows(step: Int, at time: TimeInterval) -> Bool {
        guard step >= 2, previousGroup != step / 2 else { return false }
        if let previousTime, time - previousTime < Self.interval { return false }
        return true
    }
    mutating func didPlay(step: Int, at time: TimeInterval) {
        previousGroup = step / 2
        previousTime = time
    }
}

/// The click plays faster, so higher, as the duration grows.
struct DragCueProfile {
    let rate: Float
    static let cutoff: Double = 200
    static let mixerGain: Float = 2
    init(step: Int) {
        rate = 0.9 + 0.3 * Float(Double(min(98, max(0, step - 1))) / 98.0)
    }
}
