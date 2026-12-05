import AppKit
import SwiftUI

enum Glyph: String, CaseIterable {
    case add, clock, check, bell, timer, history, window, new, settings, power, more, close, enter, grip, x, search

    private static let originals: [Self: NSImage] = Dictionary(uniqueKeysWithValues: allCases.compactMap { glyph in
        guard let url = Bundle.main.url(forResource: glyph.rawValue, withExtension: "svg", subdirectory: "Hugeicons"),
              let image = NSImage(contentsOf: url), image.isValid else { return nil }
        image.isTemplate = true
        return (glyph, image)
    })

    var hasAsset: Bool { Self.originals[self] != nil }

    func image(_ size: CGFloat, label: String? = nil) -> NSImage {
        if let original = Self.originals[self], let copy = original.copy() as? NSImage {
            copy.size = NSSize(width: size, height: size)
            copy.accessibilityDescription = label
            return copy
        }
        let names: [Self: String] = [
            .add: "plus", .clock: "clock.fill", .check: "checkmark.circle.fill",
            .bell: "bell.fill", .timer: "timer", .history: "clock.arrow.circlepath", .window: "macwindow",
            .new: "plus.circle.fill", .settings: "gearshape.fill", .power: "power",
            .more: "ellipsis.circle.fill", .close: "xmark.circle.fill", .enter: "return", .grip: "line.3.vertical", .x: "xmark", .search: "magnifyingglass"
        ]
        let fallback = NSImage(systemSymbolName: names[self] ?? "circle", accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium)) ?? NSImage(size: NSSize(width: size, height: size))
        fallback.isTemplate = true
        return fallback
    }
}

struct RoundedIcon: View {
    let glyph: Glyph
    let size: CGFloat

    init(_ glyph: Glyph, size: CGFloat) { self.glyph = glyph; self.size = size }

    var body: some View {
        Image(nsImage: glyph.image(size))
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
