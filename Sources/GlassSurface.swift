import AppKit
import SwiftUI

struct Surface: ViewModifier {
    let style: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color(white: scheme == .dark ? 0.14 : 0.93), in: Capsule())
                .overlay { Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.2), lineWidth: 0.65).allowsHitTesting(false) }
        } else if #available(macOS 26.0, *), style == "Liquid Glass" {
            content.foregroundStyle(.white).background {
                ClearDesktopGlass(radius: 17).allowsHitTesting(false)
            }
        } else {
            content
                .background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.65).allowsHitTesting(false) }
        }
    }
}

/// Native refracting glass with a thin rim where available, otherwise a filled and outlined shape.
struct QuickEntrySurface: ViewModifier {
    let style: String
    var pinch: CGFloat = 0
    var radius: CGFloat = 15
    var compact = false
    var taskCard = false
    var rubberRim = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// White edges disappear on an opaque light fill, so without transparency the edge takes the text's color.
    private func filledRim(dark: Bool) -> LinearGradient {
        let opaqueEdge: Double = contrast == .increased ? 0.6 : 0.2
        let colors: [Color] = reduceTransparency
            ? [.primary.opacity(opaqueEdge), .primary.opacity(opaqueEdge)]
            : [.white.opacity(dark ? 0.23 : 0.74), .white.opacity(dark ? 0.12 : 0.30)]
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
    }
    private var glassRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.40), .white.opacity(0.10)],
                       startPoint: .top, endPoint: .bottom)
    }

    func body(content: Content) -> some View {
        let cornerRadius = compact || taskCard ? QuickGeometry.statusControlRadius : radius
        let shape = ComposerShell(pinch: pinch, radius: cornerRadius)
        let dark = scheme == .dark
        if #available(macOS 26.0, *), style == "Liquid Glass", !reduceTransparency {
            content.background {
                ClearDesktopGlass(radius: cornerRadius)
                    .modifier(StretchGlassMask(shape: shape))
                    .allowsHitTesting(false)
            }
            .overlay {
                if compact || taskCard {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(glassRim, lineWidth: 1.5)
                        .allowsHitTesting(false)
                } else if rubberRim {
                    shape.stroke(glassRim, lineWidth: 1.5)
                        .allowsHitTesting(false)
                } else {
                    EmptyView()
                }
            }
        } else {
            content.background {
                if reduceTransparency {
                    shape.fill(dark ? Color(white: 0.14) : Color(white: 0.93))
                } else {
                    shape.fill(style == "Regular" ? .regularMaterial : .ultraThinMaterial)
                    shape.fill(dark ? Color(white: 0.29).opacity(0.18) : .white.opacity(0.36))
                }
            }
            .overlay {
                shape.stroke(filledRim(dark: dark), lineWidth: 1.15)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Desktop glass is dark in both appearances, so its text fields need the light placeholder and caret colors.
struct FieldOnGlass: ViewModifier {
    let style: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var onGlass: Bool {
        if #available(macOS 26.0, *) { return style == "Liquid Glass" && !reduceTransparency }
        return false
    }
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, onGlass ? .dark : scheme)
    }
}

private struct StretchGlassMask: ViewModifier {
    let shape: ComposerShell
    @ViewBuilder func body(content: Content) -> some View {
        if shape.pinch > 0 { content.clipShape(shape) } else { content }
    }
}

/// Ask the window compositor for real desktop glass, rather than tinting a SwiftUI material.
@available(macOS 26.0, *)
struct ClearDesktopGlass: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> PanelGlass {
        let container = PanelGlass(frame: .zero)
        container.setGlassRadius(radius)
        return container
    }

    func updateNSView(_ container: PanelGlass, context: Context) {
        container.setGlassRadius(radius)
    }

    /// Native glass and the paint layer are siblings. Treating the paint as glass
    /// content interferes with AppKit's treatment of foreground content.
    final class PanelGlass: NSView {
        let effect = NSGlassEffectView(frame: .zero)
        private let tintCoat = NSView(frame: .zero)

        var tintCoatAlpha: CGFloat? { tintCoat.layer?.backgroundColor?.alpha }
        var hasSeparateTintLayer: Bool {
            effect.contentView == nil && tintCoat.superview === self &&
                subviews.first === effect && subviews.last === tintCoat
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            effect.style = .clear
            for view in [effect, tintCoat] {
                view.frame = bounds
                view.autoresizingMask = [.width, .height]
            }
            tintCoat.wantsLayer = true
            tintCoat.layer?.cornerCurve = .continuous
            addSubview(tintCoat)
            addSubview(effect, positioned: .below, relativeTo: tintCoat)
            adjustTint()
        }
        required init?(coder: NSCoder) { nil }

        func setGlassRadius(_ radius: CGFloat) {
            if effect.cornerRadius != radius { effect.cornerRadius = radius }
            tintCoat.layer?.cornerRadius = radius
        }

        override func layout() {
            super.layout()
            // Resize the native effect and independent tint to the same actual layout bounds.
            // Relying on autoresize deltas alone can leave the coat stale during a SwiftUI resize.
            effect.frame = bounds
            tintCoat.frame = bounds
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(windowFocusChanged(_:)),
                                   name: NSWindow.didBecomeKeyNotification, object: window)
                center.addObserver(self, selector: #selector(windowFocusChanged(_:)),
                                   name: NSWindow.didResignKeyNotification, object: window)
            }
            adjustTint()
        }

        @objc private func windowFocusChanged(_ notification: Notification) {
            adjustTint()
        }

        private func adjustTint() {
            let active = window?.isKeyWindow == true
            effect.tintColor = NSColor.black.withAlphaComponent(active ? 0.44 : 0.34)
            tintCoat.layer?.backgroundColor = NSColor.black.withAlphaComponent(active ? 0.35 : 0.25).cgColor
        }
    }
}
