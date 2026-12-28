import Foundation

/// What became of each due timer's notification.
struct DeliveryLog {
    private enum State { case sending, posted, failed }
    private var states: [UUID: State]

    /// `pending` must be read before the first tick: only timers that were already due when the ledger
    /// was saved had their notification posted, the rest came due while the app was closed.
    init(pending: [Entry], fullScreen: Bool) {
        states = fullScreen ? [:] : Dictionary(pending.map { ($0.id, .posted) }, uniquingKeysWith: { first, _ in first })
    }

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
