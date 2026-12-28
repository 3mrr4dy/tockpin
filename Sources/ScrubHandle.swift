import AppKit
import SwiftUI

extension View {
    /// Bind cursor updates to the interactive view itself. Cursor rectangles
    /// in a detached overlay do not reliably win over NSHostingView's cursor.
    func quickEntryCursor(_ cursor: NSCursor) -> some View {
        onContinuousHover { phase in
            switch phase {
            case .active:
                if NSCursor.current !== cursor { cursor.set() }
            case .ended:
                if NSCursor.current === cursor { NSCursor.arrow.set() }
            }
        }
    }
}

/// Mouse capture belongs to a view that remains mounted until the release event.
/// Do not calculate translation from a coordinate space which itself is resizing.
struct ScrubHandle: NSViewRepresentable {
    let value: String
    var start: (CGPoint) -> Void
    var move: (CGPoint) -> Void
    var finish: (Bool) -> Void
    var adjust: (Int) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.slider)
        view.setAccessibilityLabel("Drag to adjust duration")
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.start = start
        view.move = move
        view.finish = finish
        view.adjust = adjust
        if view.accessibilityValue() as? String != value {
            view.setAccessibilityValue(value)
            NSAccessibility.post(element: view, notification: .valueChanged)
        }
    }

    final class TrackingView: NSView {
        var start: ((CGPoint) -> Void)?
        var move: ((CGPoint) -> Void)?
        var finish: ((Bool) -> Void)?
        var adjust: ((Int) -> Void)?
        private var down: CGPoint?
        private var dragging = false
        private var pointerTracking: NSTrackingArea?
        private var gripCursor: NSCursor { dragging ? .closedHand : .openHand }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let pointerTracking { removeTrackingArea(pointerTracking) }
            let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            pointerTracking = area
        }

        override func mouseEntered(with event: NSEvent) { gripCursor.set() }
        override func mouseMoved(with event: NSEvent) { gripCursor.set() }
        override func cursorUpdate(with event: NSEvent) { gripCursor.set() }
        override func mouseExited(with event: NSEvent) {
            if !dragging, NSCursor.current === NSCursor.openHand { NSCursor.arrow.set() }
        }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: gripCursor)
        }
        override func mouseDown(with event: NSEvent) {
            let point = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            down = point
            dragging = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard let down else { return }
            let point = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            guard dragging || DurationScrub.canBegin(dx: point.x - down.x, dy: point.y - down.y) else { return }
            if !dragging {
                dragging = true
                start?(down)
                NSCursor.closedHand.set()
                window?.invalidateCursorRects(for: self)
            }
            move?(point)
        }
        override func mouseUp(with event: NSEvent) {
            guard down != nil else { return }
            if dragging {
                let point = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                move?(point)
            }
            down = nil
            let didStretch = dragging
            dragging = false
            if didStretch {
                window?.invalidateCursorRects(for: self)
                if bounds.contains(convert(event.locationInWindow, from: nil)) {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            finish?(didStretch)
        }
        override func accessibilityPerformIncrement() -> Bool { adjust?(1); return true }
        override func accessibilityPerformDecrement() -> Bool { adjust?(-1); return true }
    }
}
