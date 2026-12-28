import AppKit
import CoreText

@MainActor enum TrayDisplay {
    static let iconDiameter: CGFloat = 13.6
    private static let canvas: CGFloat = 18
    private static let textLeading: CGFloat = 19.8
    private static let trailing: CGFloat = 1

    private static let nativeClockFont = NSFont.menuBarFont(ofSize: 0)
    private static let clockFont: NSFont = {
        // Keep the native menu-bar size and weight. Only add tabular numerals so
        // the counter does not move sideways as individual digits change.
        let feature: [NSFontDescriptor.FeatureKey: Int] = [
            .typeIdentifier: Int(kNumberSpacingType), .selectorIdentifier: Int(kMonospacedNumbersSelector)
        ]
        let descriptor = nativeClockFont.fontDescriptor.addingAttributes([.featureSettings: [feature]])
        return NSFont(descriptor: descriptor, size: nativeClockFont.pointSize) ?? nativeClockFont
    }()

    private static func line(_ title: String, font: NSFont? = nil) -> CTLine {
        let text = NSAttributedString(string: title, attributes: [
            .font: font ?? clockFont,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): NSColor.black.cgColor
        ])
        return CTLineCreateWithAttributedString(text as CFAttributedString)
    }

    static var matchesNativeClockTypography: Bool {
        let rendered = CTLineGetBoundsWithOptions(line("0"), .useGlyphPathBounds).height
        let native = CTLineGetBoundsWithOptions(line("0", font: nativeClockFont), .useGlyphPathBounds).height
        return abs(clockFont.pointSize - nativeClockFont.pointSize) < 0.01 && abs(rendered - native) < 0.25 &&
            clockFont.fontDescriptor.symbolicTraits == nativeClockFont.fontDescriptor.symbolicTraits
    }

    static func image(_ title: String, previous: String? = nil, progress: Double = 1, marked: Bool = false) -> NSImage {
        let pose = StatusCountdown.formatTransition(progress: progress)
        let titleLine = title.isEmpty ? nil : line(title)
        let previousLine = previous.map { line($0) }
        let display = pose.usesPrevious ? (previousLine ?? titleLine) : titleLine
        func bounds(_ text: CTLine?) -> CGRect {
            text.map { CTLineGetBoundsWithOptions($0, .useGlyphPathBounds) } ?? .zero
        }
        func advance(_ text: CTLine?, for label: String) -> CGFloat {
            guard let text else { return 0 }
            let own = CGFloat(CTLineGetTypographicBounds(text, nil, nil, nil))
            let secondsSlot = label.hasSuffix("s")
                ? CGFloat(CTLineGetTypographicBounds(line("00s"), nil, nil, nil)) : 0
            return max(own, secondsSlot)
        }
        func measuredWidth(_ text: CTLine?, for label: String) -> CGFloat {
            text == nil ? canvas : ceil(textLeading + advance(text, for: label) + trailing)
        }
        let endWidth = measuredWidth(titleLine, for: title)
        let startWidth = previousLine == nil ? endWidth : measuredWidth(previousLine, for: previous ?? "")
        let width = (startWidth + (endWidth - startWidth) * pose.widthProgress).rounded()
        let ink = bounds(display)
        let cell = advance(display, for: pose.usesPrevious ? (previous ?? title) : title)
        let alpha = previousLine == nil ? 1 : pose.alpha
        let size = NSSize(width: width, height: canvas)
        let result = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let center = canvas / 2
            let radius = iconDiameter / 2
            context.saveGState()
            defer { context.restoreGState() }

            let face = CGMutablePath()
            face.addEllipse(in: CGRect(x: center - radius, y: center - radius, width: iconDiameter, height: iconDiameter))
            let hand = CGMutablePath()
            hand.move(to: CGPoint(x: center, y: center))
            hand.addLine(to: CGPoint(x: center + 2.7, y: center + 2.7))
            face.addPath(hand.copy(strokingWithWidth: 1.85, lineCap: .round, lineJoin: .round, miterLimit: 1))
            context.addPath(face)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            if marked {
                // A dot in a gap of its own, so it reads as a mark in one colour on any menu bar.
                let dot = CGRect(x: 12.6, y: 12.6, width: 4.8, height: 4.8)
                context.setBlendMode(.clear)
                context.fillEllipse(in: dot.insetBy(dx: -1.2, dy: -1.2))
                context.setBlendMode(.normal)
                context.fillEllipse(in: dot)
            }

            if let display {
                // Compare ink bounds, not the font's ascender/descender box.
                // Keep the smaller glyphs centered with the icon.
                context.setAlpha(alpha)
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: textLeading + (cell - ink.width) / 2 - ink.minX, y: center - ink.midY)
                CTLineDraw(display, context)
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
