import AppKit
import Combine
import SwiftUI

/// Widget scenes and checks for the visual fixture and the UI smoke run in DesktopQA.swift.
extension Desktop {
    private func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code) else { return }
        if flags.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
    }
    private var timerMenuWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.className.contains("Popover") }
    }

    func showWidgetFixture(_ scene: String) {
        func later(_ delay: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(step) }
        }
        switch scene {
        case "timers", "timer-menu":
            for minutes in [4, 9, 18, 32, 47, 63, 80].prefix(scene == "timers" ? 7 : 2) {
                s.create(minutes == 4 ? "Take the bread out of the oven" : "Example \(minutes)",
                         due: Date().addingTimeInterval(Double(minutes) * 60 - 5), kind: .reminder)
            }
            setWidget(true)
            guard scene == "timer-menu" else { return }
            later(0.8) { self.widget.makeKeyAndOrderFront(nil); self.press("1", code: 18, .command, in: self.widget) }
            later(1.8) { if let menu = self.timerMenuWindow { self.press("\u{F701}", code: 125, [.numericPad, .function], in: menu) } }
        default:
            showComposer()
            s.draftTitle = "Call the landlord"
            s.draftTime = scene == "late" ? "0:00" : "25"
            adjustComposerWidth()
            if scene == "save-failed" {
                // A file where the folder belongs makes every save fail.
                let folder = s.url.deletingLastPathComponent()
                try? FileManager.default.removeItem(at: folder)
                try? Data().write(to: folder)
            }
            later(1) { self.press("\r", code: 36, in: self.widget) }
        }
    }

    func checkWidget(_ check: (Bool, String) -> Void) {
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        for row in s.timeline.active { s.finish(row) }
        s.mode = .reminder
        for minutes in 1...7 { s.create("Overflow \(minutes)", due: Date().addingTimeInterval(Double(minutes) * 60)) }
        setWidget(true)
        spin(0.2)
        check(s.widgetRings.count == 5 && s.widgetOverflow == 2 &&
              abs(widget.frame.width - QuickGeometry.panelWidth(composer: nil, entryWidths: Array(repeating: QuickGeometry.ring, count: 6),
                                                                control: false)) < 1,
              "timers beyond the fifth get a +N ring and room for it")

        widget.makeKeyAndOrderFront(nil)
        press("1", code: 18, .command, in: widget)
        spin(0.6)
        let first = s.widgetRings.first
        if let menu = timerMenuWindow {
            press("\u{F701}", code: 125, [.numericPad, .function], in: menu)
            spin(0.1)
            press("\r", code: 36, in: menu)
            spin(0.6)
            check(s.timeline.history.first?.id == first?.id && s.timeline.history.first?.cancelled == true,
                  "a reminder can be stopped from its menu with the keyboard")
            check(timerMenuWindow == nil, "the menu closes once it has stopped the timer")
        } else { check(false, "Command-1 opens the first timer's menu") }

        setWidget(false)
        spin(0.2)
        var redraws = 0
        let updates = WidgetUpdates(s) { [unowned self] in widget.isVisible }
        let watcher = updates.objectWillChange.sink { redraws += 1 }
        for _ in 0..<3 { s.tick(); spin(0.05) }
        check(redraws == 0, "a hidden widget ignores the clock")
        s.mode = .task
        spin(0.05)
        check(redraws == 1, "a hidden widget still follows other changes")
        s.tick()
        setWidget(true)
        check(redraws > 1, "showing the widget brings it up to date at once")
        watcher.cancel()
        s.mode = .reminder
        setWidget(false); spin(0.5)
        for always in [true, false] {
            WidgetProbe.always = always; WidgetProbe.count = 0
            for _ in 0..<5 { s.tick(); spin(0.2) }
            print("PROBE always=\(always) hidden body evaluations in 5 ticks: \(WidgetProbe.count)")
        }
        for row in s.timeline.active { s.finish(row) }
    }
}
