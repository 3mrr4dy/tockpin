import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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
        // The reference recognizes a 10-point drag in any direction.
        // Its duration handler separately clamps leftward translation to zero.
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

/// From the short (2 min) and long (99 min) reference releases:
/// morph into the editor in one spring, then show the caret after it settles.
enum ComposerRelease {
    static let stiffness: Double = 180
    static let damping: Double = 17
    static let crossfade: TimeInterval = 0.18
    static let editorHandoff: TimeInterval = 0.53
}

enum QuickGeometry {
    static let statusControlRadius: CGFloat = 16
    static let height: CGFloat = 86
    static let button: CGFloat = 42
    static let spacing: CGFloat = 10
    static let padding: CGFloat = 7
    static let ring: CGFloat = 34
    static let ringDiameter: CGFloat = 32
    static let maxTaskCardWidth: CGFloat = 174
    static let taskCardHeight: CGFloat = 36
    static let taskCardLeading: CGFloat = 16
    static let taskCardTrailing: CGFloat = 12
    static let taskCardSpacing: CGFloat = 8
    static let taskBadgeHorizontal: CGFloat = 8
    static let defaultComposer = CGFloat(DurationScrub.minWidth)
    private static let clockEditor: CGFloat = 210
    private static let editorFixedSpace: CGFloat = 13.3 + 4 + 1 + 120 + 20
    static let maxEditor = editorFixedSpace + 60

    static func editorWidth(for duration: String) -> CGFloat {
        guard !duration.isEmpty, duration.utf8.allSatisfy({ (48...57).contains($0) }) else { return clockEditor }
        let timeWidth: CGFloat = duration.count == 1 ? 40 : duration.count == 2 ? 50 : 60
        return editorFixedSpace + timeWidth
    }
    static func ringOffset(index: Int, visibleCount: Int, composer: CGFloat?) -> CGFloat {
        entryOffset(index: index, widths: Array(repeating: ring, count: min(5, max(0, visibleCount))), composer: composer)
    }
    static func entryOffset(index: Int, widths: [CGFloat], composer: CGFloat?, control: Bool = true) -> CGFloat {
        guard widths.indices.contains(index) else { return 0 }
        let contentWidth = panelWidth(composer: composer, entryWidths: widths, control: control) - 2 * padding
        let preceding = widths.prefix(index).reduce(0) { $0 + $1 + spacing }
        return (control ? button + spacing : 0) + preceding + widths[index] / 2 - contentWidth / 2
    }
    static func widthWithHover(_ base: CGFloat, card: CGFloat, offset: CGFloat) -> CGFloat {
        max(base, card + 2 * abs(offset) + padding * 2)
    }

    static func composerWidth(minutes: Int, editing: Bool) -> CGFloat {
        composerWidth(progress: Double(minutes), editing: editing)
    }
    static func composerWidth(progress: Double, editing: Bool) -> CGFloat {
        if editing { return editorWidth(for: String(Int(min(999, max(1, progress))))) }
        let extent = max(0, min(99, progress) - 1) / 98
        return defaultComposer + CGFloat(extent * (DurationScrub.maxWidth - DurationScrub.minWidth))
    }
    static func panelWidth(composer: CGFloat?, ringCount: Int) -> CGFloat {
        panelWidth(composer: composer, entryWidths: Array(repeating: ring, count: min(5, max(0, ringCount))))
    }
    static func panelWidth(composer: CGFloat?, entryWidths: [CGFloat], control: Bool = true) -> CGFloat {
        var widths = control ? [button] + entryWidths : entryWidths
        if let composer { widths.append(composer) }
        return 2 * padding + widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * spacing
    }
    static func resized(_ frame: CGRect, to width: CGFloat, within visibleScreen: CGRect?, centerX: CGFloat? = nil,
                        targetHeight: CGFloat = QuickGeometry.height) -> CGRect {
        let center = centerX ?? frame.midX
        guard let screen = visibleScreen else {
            return CGRect(x: center - width / 2, y: frame.minY, width: width, height: targetHeight)
        }
        let usableWidth = min(width, screen.width)
        let x = max(screen.minX, min(center - usableWidth / 2, screen.maxX - usableWidth))
        let y = max(screen.minY, min(frame.minY, screen.maxY - targetHeight))
        return CGRect(x: x, y: y, width: usableWidth, height: targetHeight)
    }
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

enum WidgetDensity: String, CaseIterable {
    case small = "Small", medium = "Medium", large = "Large"
    var scale: CGFloat {
        switch self { case .small: 0.85; case .medium: 1; case .large: 1.18 }
    }
}

/// Visibility is independent of deadlines and of the status item's presence.
enum TransientSavePreview {
    static let visibleTime: TimeInterval = 0.60

    static func mayPreviewShortcut(visible: Bool, pinned: Bool, editorOpen: Bool,
                                   menuOpen: Bool, transitionInProgress: Bool) -> Bool {
        shouldDismiss(visible: visible, pinned: pinned, editorOpen: editorOpen, menuOpen: menuOpen)
            && !transitionInProgress
    }

    static func shouldDismiss(visible: Bool, pinned: Bool, editorOpen: Bool, menuOpen: Bool) -> Bool {
        visible && !pinned && !editorOpen && !menuOpen
    }
}

struct EntryVisibility: Equatable {
    var pinned: Bool
    var hasEntries: Bool
    var editorInUse: Bool
    var hasDraft: Bool
    var pointerInside: Bool
    var alertVisible: Bool

    var mayIdleHide: Bool { !pinned && !hasEntries && !editorInUse && !hasDraft && !pointerInside && !alertVisible }
    var mayHideEmptyTray: Bool { !pinned && !hasEntries && !editorInUse && !hasDraft }
}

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

enum EntryMotion {
    static let alertTextExit = 0.45
    static let alertBackdropDelay = 0.18
    static let alertBackdropExit = 0.70
    static let alertTextEnterOffset: CGFloat = 40
    static let alertTextExitOffset: CGFloat = 40
    static func stretchShape(_ extent: Double) -> (bend: CGFloat, radius: CGFloat) {
        let f = min(1, max(0, extent))
        return (5.6 * CGFloat(f), 14 + 4 * CGFloat(f))
    }
    static let openContentLead = 0.10
    static let statusContentLead = 0.10
    static let statusKeyLead: TimeInterval = 0.07
    static let closeContentLead = 0.08
    static let statusCollapse = 0.23
    static let statusPanelExit: TimeInterval = 0.32

    static let statusOpenDuration: TimeInterval = 0.43
    enum StatusOpenPart { case shell, detail, control }

    static func statusOpenPose(_ progress: CGFloat, part: StatusOpenPart)
        -> (x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, alpha: Double) {
        let seconds = min(1, max(0, progress)) * CGFloat(statusOpenDuration)
        func sample(_ points: [(CGFloat, CGFloat)]) -> CGFloat {
            for (a, b) in zip(points, points.dropFirst()) where seconds <= b.0 {
                return a.1 + (b.1 - a.1) * max(0, (seconds - a.0) / (b.0 - a.0))
            }
            return points.last?.1 ?? 1
        }
        switch part {
        case .shell:
            return (sample([(0, 9), (0.10, 4), (0.20, 0), (0.27, -1), (0.38, 0)]),
                    sample([(0, 3), (0.12, 0)]),
                    sample([(0, 0.22), (0.033, 0.48), (0.067, 0.75), (0.10, 0.94),
                            (0.15, 1.08), (0.20, 1.10), (0.26, 1.045), (0.38, 1)]),
                    sample([(0, 0.46), (0.05, 0.79), (0.10, 0.99), (0.14, 1)]),
                    Double(sample([(0, 0.17), (0.06, 0.63), (0.13, 0.91), (0.23, 1)])))
        case .detail:
            return (0, 0, 1, 1, Double(sample([(0, 0), (0.075, 0), (0.13, 0.17),
                                                (0.21, 0.62), (0.30, 0.91), (0.40, 1)])))
        case .control:
            let scale = sample([(0, 0.11), (0.09, 0.13), (0.13, 0.36),
                                (0.19, 0.69), (0.27, 0.98), (0.33, 1.03), (0.43, 1)])
            return (0, 0, scale, scale, Double(sample([(0, 0), (0.083, 0),
                                                       (0.15, 0.38), (0.23, 0.82), (0.36, 1)])))
        }
    }

    static func statusExitPose(_ progress: CGFloat, control: Bool) -> (x: CGFloat, width: CGFloat, height: CGFloat, alpha: Double) {
        func ease(_ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            let t = min(1, max(0, (progress - lo) / (hi - lo)))
            return t * t * (3 - 2 * t)
        }
        if control {
            let shrink = ease(0.22, 0.99)
            return (77 * ease(0, 0.95), 1 - 0.88 * shrink, 1 - 0.88 * shrink,
                    Double(1 - ease(0.38, 1)))
        }
        let shrink = ease(0.02, 0.70)
        let alpha = 1 - 0.64 * ease(0, 0.30) - 0.36 * ease(0.22, 0.79)
        return (22 * shrink, 1 - 0.89 * shrink, 1 - 0.82 * shrink, Double(max(0, alpha)))
    }
}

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
}


enum WidgetPlacement {
    static func isUserMove(from old: CGRect, to new: CGRect, pointerFrom start: CGPoint, pointerTo end: CGPoint) -> Bool {
        // A resize or a click isn't a new persisted position. This avoids
        // saving the transient composer/hover envelope instead of the widget.
        guard abs(old.width - new.width) < 0.5, abs(old.height - new.height) < 0.5 else { return false }
        let pointer = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let window = CGPoint(x: new.minX - old.minX, y: new.minY - old.minY)
        return pointer.x * pointer.x + pointer.y * pointer.y >= 9 &&
            window.x * window.x + window.y * window.y >= 1 &&
            pointer.x * window.x + pointer.y * window.y > 0
    }
    static func origin(fraction: CGPoint, size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + min(1, max(0, fraction.x)) * max(0, frame.width - size.width),
                y: frame.minY + min(1, max(0, fraction.y)) * max(0, frame.height - size.height))
    }
    static func fraction(origin: CGPoint, size: CGSize, in frame: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (origin.x - frame.minX) / max(1, frame.width - size.width))),
                y: min(1, max(0, (origin.y - frame.minY) / max(1, frame.height - size.height))))
    }
}

/// Observed in the DeskMinder 2.1.3 build 70 arm64 drag playback branch.
struct DragCueProfile {
    let rate: Float
    static let cutoff: Double = 200
    static let mixerGain: Float = 2
    init(step: Int) {
        rate = 0.9 + 0.3 * Float(Double(min(98, max(0, step - 1))) / 98.0)
    }
}
