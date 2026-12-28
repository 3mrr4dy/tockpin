import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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
    static let maxEditor = max(editorFixedSpace + 60, clockEditor + 12)

    static func editorWidth(for duration: String) -> CGFloat {
        guard !duration.isEmpty, isMinutes(duration) else { return clockEditor + max(0, timeFieldWidth(for: duration) - 60) }
        let timeWidth: CGFloat = duration.count == 1 ? 40 : duration.count == 2 ? 50 : 60
        return editorFixedSpace + timeWidth
    }
    /// Plain minutes leave room for the "min" label; "1h 15m" and "2:30 pm" need more.
    static func timeFieldWidth(for text: String) -> CGFloat {
        let count = CGFloat(max(1, text.count))
        if isMinutes(text) { return count * 9 }
        return text.count > 3 ? max(60, count * 8) : count * 8 + 8
    }
    private static func isMinutes(_ text: String) -> Bool { text.utf8.allSatisfy { (48...57).contains($0) } }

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

enum WidgetDensity: String, CaseIterable {
    case small = "Small", medium = "Medium", large = "Large"
    var scale: CGFloat {
        switch self { case .small: 0.85; case .medium: 1; case .large: 1.18 }
    }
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
