import AppKit
import SwiftUI

/// Where the widget sits: the chosen display, a fixed edge, or the spot it was dragged to.
@MainActor final class WidgetPosition {
    struct Display: Identifiable { let id: UInt32; let name: String }
    private let s: TimerState
    private let panel: NSPanel
    private let remembers: Bool
    private var pointerDown: (frame: NSRect, point: NSPoint)?

    init(state: TimerState, panel: NSPanel, remembers: Bool) {
        s = state
        self.panel = panel
        self.remembers = remembers
    }

    private static func id(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    static var displays: [Display] { NSScreen.screens.map { Display(id: id($0), name: $0.localizedName) } }

    var preferredDisplay: UInt32 { UInt32(clamping: s.prefs.integer(forKey: "widgetPreferredDisplay")) }
    private var screen: NSScreen? {
        NSScreen.screens.first { preferredDisplay != 0 && Self.id($0) == preferredDisplay }
            ?? (preferredDisplay == 0 ? panel.screen : nil) ?? NSScreen.main
    }

    /// The edge a menu should open from to stay on the display.
    var menuEdge: Edge {
        guard let screen = panel.screen else { return .top }
        return panel.frame.midY >= screen.visibleFrame.midY ? .bottom : .top
    }

    /// The position as a fraction of the display, for the map in Settings.
    var fraction: CGPoint {
        if s.widgetPlacement == "Top" { return CGPoint(x: 0.5, y: 1) }
        if s.widgetPlacement == "Bottom" { return CGPoint(x: 0.5, y: 0) }
        guard s.prefs.object(forKey: "widgetPositionX") != nil else { return CGPoint(x: 0.5, y: 0.93) }
        return CGPoint(x: s.prefs.double(forKey: "widgetPositionX"), y: s.prefs.double(forKey: "widgetPositionY"))
    }

    func apply(_ placement: String) {
        s.widgetPlacement = placement
        fit()
    }

    func select(display: UInt32) {
        s.prefs.set(Int(display), forKey: "widgetPreferredDisplay")
        s.settingsPreferredDisplay = display
        fit()
    }

    func save(display: UInt32, point: CGPoint) {
        s.prefs.set(Int(display), forKey: "widgetPreferredDisplay")
        s.settingsPreferredDisplay = display
        s.prefs.set(Double(min(1, max(0, point.x))), forKey: "widgetPositionX")
        s.prefs.set(Double(min(1, max(0, point.y))), forKey: "widgetPositionY")
        apply("Custom")
    }

    func fit() {
        guard let usable = screen?.visibleFrame else { return }
        panel.isMovableByWindowBackground = s.widgetPlacement == "Custom"
        if s.widgetPlacement == "Top" || s.widgetPlacement == "Bottom" {
            let y = s.widgetPlacement == "Top" ? usable.maxY - panel.frame.height - 4 : usable.minY + 5
            panel.setFrameOrigin(NSPoint(x: usable.midX - panel.frame.width / 2, y: y))
            return
        }
        if s.prefs.object(forKey: "widgetPositionX") != nil {
            panel.setFrameOrigin(WidgetPlacement.origin(fraction: fraction, size: panel.frame.size, in: usable))
        } else if !usable.contains(NSPoint(x: panel.frame.midX, y: panel.frame.midY)) {
            panel.setFrameOrigin(NSPoint(x: usable.maxX - panel.frame.width - 18, y: usable.maxY - panel.frame.height - 18))
        }
    }

    /// Remembers where the widget was dropped, ignoring clicks and resizes.
    func track(_ event: NSEvent) {
        let isWidgetEvent = event.window === panel && s.showWidget && s.widgetPlacement == "Custom"
        if event.type == .leftMouseDown {
            pointerDown = isWidgetEvent ? (panel.frame, panel.convertPoint(toScreen: event.locationInWindow)) : nil
            return
        }
        let down = pointerDown
        pointerDown = nil
        guard isWidgetEvent, s.scrub == nil, let down else { return }
        let up = panel.convertPoint(toScreen: event.locationInWindow)
        guard WidgetPlacement.isUserMove(from: down.frame, to: panel.frame,
                                         pointerFrom: down.point, pointerTo: up) else { return }
        remember()
    }

    func cancelTracking() { pointerDown = nil }

    private func remember() {
        guard remembers, let screen = panel.screen else { return }
        let point = WidgetPlacement.fraction(origin: panel.frame.origin, size: panel.frame.size, in: screen.visibleFrame)
        s.prefs.set(Double(point.x), forKey: "widgetPositionX")
        s.prefs.set(Double(point.y), forKey: "widgetPositionY")
        s.prefs.set(Int(Self.id(screen)), forKey: "widgetPreferredDisplay")
    }
}
