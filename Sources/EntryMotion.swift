import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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

/// Letting go of the grip morphs the entry into the editor in one spring, then shows the caret once it settles.
enum ComposerRelease {
    static let stiffness: Double = 180
    static let damping: Double = 17
    static let crossfade: TimeInterval = 0.18
    static let editorHandoff: TimeInterval = 0.53
}
