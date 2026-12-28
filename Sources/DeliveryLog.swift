import Foundation

/// What became of each due timer's notification.
struct DeliveryLog {
    private enum State { case sending, posted, failed }
    private var states: [UUID: State]

    /// `posted` holds what an earlier launch handed to Notification Center. A timer saved as due is not
    /// enough to go by: the app may have stopped before its alert, or its notification was refused.
    init(posted: Set<UUID> = []) {
        states = Dictionary(uniqueKeysWithValues: posted.map { ($0, .posted) })
    }
    var posted: Set<UUID> { Set(states.filter { $0.value == .posted }.keys) }

    /// Posted, or on its way.
    func covers(_ id: UUID) -> Bool { states[id] == .posted || states[id] == .sending }
    func failed(_ id: UUID) -> Bool { states[id] == .failed }

    /// Returns false when this timer already had its attempt.
    mutating func begin(_ id: UUID) -> Bool {
        guard states[id] == nil else { return false }
        states[id] = .sending
        return true
    }
    mutating func finish(_ id: UUID, posted: Bool) {
        guard states[id] == .sending else { return }
        states[id] = posted ? .posted : .failed
    }
    mutating func forgetFailures() { states = states.filter { $0.value != .failed } }

    /// Forgets timers that ended or were rescheduled, and returns them.
    mutating func prune(keeping pending: [Entry]) -> Set<UUID> {
        let ended = Set(states.keys).subtracting(pending.map(\.id))
        ended.forEach { states[$0] = nil }
        return ended
    }
}
