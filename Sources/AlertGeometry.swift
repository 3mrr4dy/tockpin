import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct AlertCountdown: Equatable {
    static let duration = 10.0
    private(set) var deadline: Date?
    private(set) var pausedSeconds: TimeInterval?

    init(deadline: Date? = nil) { self.deadline = deadline }

    func fraction(at now: Date) -> Double {
        let seconds = pausedSeconds ?? deadline?.timeIntervalSince(now) ?? Self.duration
        return min(1, max(0, seconds / Self.duration))
    }

    mutating func pause(at now: Date) {
        guard let deadline else { return }
        pausedSeconds = max(0, deadline.timeIntervalSince(now))
        self.deadline = nil
    }

    mutating func resume(at now: Date) {
        guard let pausedSeconds else { return }
        deadline = now.addingTimeInterval(pausedSeconds)
        self.pausedSeconds = nil
    }
}

struct AlertGeometry {
    let title: CGFloat
    let caption: CGFloat
    let actionFont: CGFloat
    let actionHeight: CGFloat
    let primaryWidth: CGFloat
    let secondaryWidth: CGFloat
    let gap: CGFloat
    let titleToActions: CGFloat
    let stacked: Bool

    init(size: CGSize) {
        let scale = min(1.04, max(0.76, size.height / 930))
        title = 48 * min(1, scale)
        caption = 13 * min(1, scale)
        actionFont = 18
        actionHeight = 54
        primaryWidth = min(168 * min(1, scale), max(120, size.width - 44))
        secondaryWidth = min(219 * min(1, scale), max(160, size.width - 44))
        gap = 15 * min(1, scale)
        titleToActions = 34 * min(1, scale)
        stacked = size.width < primaryWidth + secondaryWidth + gap + 44
    }
}
