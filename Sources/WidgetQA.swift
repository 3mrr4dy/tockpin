import AppKit
import Combine
import SwiftUI

var stressTrace: [String] = []
var stressFix = false
func stressNote(_ text: @autoclosure () -> String) {
    stressTrace.append("\(Int(ProcessInfo.processInfo.systemUptime * 1000) % 1_000_000) \(text())")
}

/// Widget scenes and checks for the visual fixture and the UI smoke run in DesktopQA.swift.
extension Desktop {
    private func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code) else { return }
        if flags.contains(.command) { _ = window.performKeyEquivalent(with: event) } else { window.sendEvent(event) }
    }
    private var fieldEditor: NSTextView? { widget.firstResponder as? NSTextView }
    private var timerMenuWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.className.contains("Popover") }
    }

    func showWidgetFixture(_ scene: String) {
        func later(_ delay: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(step) }
        }
        let landlord = "اتصل بـ Sara بخصوص عقد الشقة رقم 12"
        func cards(_ task: String, _ reminder: String, minutes: Double) {
            s.create(reminder, due: Date().addingTimeInterval(minutes * 60 - 5), kind: .reminder)
            s.create(task, due: Date().addingTimeInterval(1495), kind: .task)
            setWidget(true)
            later(0.8) {
                self.s.hoverEntry = self.s.widgetRings.first { $0.kind == .reminder }?.id
                self.layoutWidget(animated: false)
            }
        }
        switch scene {
        case "entry-arabic":
            showComposer()
            s.draftTitle = landlord
            later(0.5) { self.focusComposerText(duration: true) }
            later(1.5) { self.fieldEditor?.insertText("٢٥", replacementRange: NSRange(location: 0, length: 1)) }
        case "entry-arabic-title":
            showComposer()
            later(0.5) { self.fieldEditor?.insertText("اتصل بالبنك", replacementRange: NSRange(location: 0, length: 0)) }
        case "entry-arabic-card": cards(landlord, "راجع عرض السعر مع Omar قبل الساعة 5", minutes: 40)
        case "entry-arabic-menu":
            s.create(landlord, due: Date().addingTimeInterval(1495), kind: .reminder)
            setWidget(true)
            later(0.8) { self.widget.makeKeyAndOrderFront(nil); self.press("1", code: 18, .command, in: self.widget) }
        case "entry-long":
            cards("🧑‍🍳 Take the bread out\nand let it rest for a while", "📦 Send the parcel\nbefore the post office closes today", minutes: 1440)
            showComposer()
            s.draftTime = "1h 15m 30"
            adjustComposerWidth()
            later(0.5) { self.fieldEditor?.insertText("Milk\nEggs\nFlour", replacementRange: NSRange(location: 0, length: 0)) }
        case "entry-contrast", "entry-frosted":
            if scene == "entry-contrast" { NSApp.appearance = NSAppearance(named: .accessibilityHighContrastAqua) }
            else { s.glassStyle = "Frozen Blur" }
            cards("Review the draft", "Call the landlord", minutes: 40)
            showComposer()
            s.draftTime = "25"
            adjustComposerWidth()
            // Half bright and half dark, to see the cards against both.
            let area = widget.frame.insetBy(dx: -60, dy: -30)
            let backdrop = NSWindow(contentRect: area, styleMask: .borderless, backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.contentView = NSHostingView(rootView: HStack(spacing: 0) { Color.white; Color(red: 0.1, green: 0.2, blue: 0.4) })
            backdrop.orderFrontRegardless()
            widget.orderFrontRegardless()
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

    private func stressTyping() {
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// The real event loop, so posted keys are handled as a person's are.
        func pump(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            }
        }
        func state() -> String {
            "draft \(s.draftTime) title \(s.draftTitle) editor \(fieldEditor?.string ?? "nil") sel \(fieldEditor.map { "\($0.selectedRange())" } ?? "-")"
        }
        func fields(in view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) } }
        func clickTime() {
            guard let field = fields(in: widget.contentView!).first(where: { $0.stringValue == s.draftTime }) else { stressNote("no field to click"); return }
            let point = field.convert(NSPoint(x: field.bounds.maxX - 2, y: field.bounds.midY), to: nil)
            func mouse(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: widget.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
            if let up = mouse(.leftMouseUp) { NSApp.postEvent(up, atStart: false) }
            if let down = mouse(.leftMouseDown) { widget.sendEvent(down) }
        }
        var busy = 0.0
        let slow = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeSources.rawValue, true, 0) { _, _ in
            if busy > 0 { usleep(UInt32(Double.random(in: 0...busy) * 1_000_000)) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), slow, .commonModes)
        for fixed in [false, true] {
        stressFix = fixed
        for (label, settle, gap, load, posted, first) in [("as the check, very slow", 0.4, 0.1, 0.5, false, "2"), ("at once", 0.0, 0.1, 0.0, false, "2"),
                                                          ("at once 15", 0.0, 0.1, 0.0, false, "1"), ("keys", 0.0, 0.08, 0.0, true, "2"),
                                                          ("keys 15", 0.0, 0.08, 0.0, true, "1"), ("keys, slow", 0.0, 0.08, 0.06, true, "2")] {
            let name = "\(fixed ? "FIXED" : "BEFORE") \(label)", wanted = first + "5"
            var wrong = 0, noEditor = 0
            let runs = 20
            for run in 0..<runs {
                for row in s.timeline.active { s.finish(row) }
                stressTrace = []
                setComposer(false); setWidget(false)
                busy = 0
                spin(0.25)
                busy = load
                toggleFromWidgetShortcut()
                stressNote("opened \(state())")
                let end = Date().addingTimeInterval(2)
                while fieldEditor == nil && Date() < end { spin(0.001) }
                if fieldEditor == nil { noEditor += 1; continue }
                stressNote("editor there \(state())")
                if settle > 0 { spin(settle) }
                for (latin, arabic, code) in [(first, first == "1" ? "١" : "٢", UInt16(first == "1" ? 18 : 19)), ("5", "٥", 23)] {
                    stressNote("before \(latin) \(state())")
                    if posted {
                        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: widget.windowNumber, context: nil, characters: latin,
                                                        charactersIgnoringModifiers: latin, isARepeat: false, keyCode: code) { NSApp.postEvent(event, atStart: false) }
                        pump(gap)
                    } else if let editor = fieldEditor {
                        editor.insertText(arabic, replacementRange: editor.selectedRange())
                        spin(gap)
                    }
                    stressNote("after \(latin) \(state())")
                }
                let early = s.draftTime == wanted && fieldEditor?.string == wanted
                busy = 0
                if posted { pump(0.3) }
                spin(0.6)
                stressNote("settled \(state())")
                let right = s.draftTime == wanted && fieldEditor?.string == wanted
                if run == 0 {
                    focusComposerText(); spin(0.3); stressNote("in the title \(state())")
                    focusComposerText(duration: true); spin(0.3); stressNote("back in the time \(state())")
                    fieldEditor?.insertText("0", replacementRange: NSRange(location: 0, length: (fieldEditor?.string as NSString?)?.length ?? 0))
                    spin(0.2); press("\r", code: 36, in: widget); spin(0.4); stressNote("sent back \(state())")
                    fieldEditor?.insertText("45", replacementRange: NSRange(location: 0, length: 1)); spin(0.2)
                    focusComposerText(); spin(0.4)
                    clickTime(); spin(0.4); stressNote("clicked \(state())")
                    for note in stressTrace where note.contains("sent back") || note.contains("clicked") { print("STRESS CHECK \(fixed) \(note)") }
                }
                if !right { wrong += 1 }
                if (!right && wrong < 4) || run == 0 {
                    print("STRESS \(name) #\(run) \(right ? (early ? "right" : "right only later") : "WRONG")")
                    for line in stressTrace { print("STRESS   \(line)") }
                }
            }
            print("STRESS SUMMARY \(name): \(wrong) wrong of \(runs), \(noEditor) without an editor")
        }
        }
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), slow, .commonModes)
        setComposer(false); setWidget(false)
        spin(0.3)
    }

    func checkWidget(_ check: (Bool, String) -> Void) {
        stressTyping()
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// Runs the app until `done`, however slow the machine is, and fails if it never happens.
        func wait(_ done: () -> Bool) -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + 5
            while !done() {
                guard ProcessInfo.processInfo.systemUptime < end else { return false }
                spin(0.01)
            }
            return true
        }
        for row in s.timeline.active { s.finish(row) }
        s.mode = .reminder
        for minutes in 1...7 { s.create("Overflow \(minutes)", due: Date().addingTimeInterval(Double(minutes) * 60)) }
        setWidget(true)
        spin(0.2)
        check(s.widgetRings.count == 5 && s.widgetOverflow == 2 &&
              abs(widget.frame.width - QuickGeometry.panelWidth(composer: nil, entryWidths: Array(repeating: QuickGeometry.ring, count: 6),
                                                                control: false)) < 1,
              "timers beyond the fifth get a +N ring and room for it")

        // A runner's session can refuse the keyboard to an app nobody has clicked; there is nothing to give back then.
        var hadKeyboard = false
        func checkKeyboard(_ moment: String) {
            if hadKeyboard { check(widget.isKeyWindow, "the widget has the keyboard again \(moment)") }
            else { print("SKIP the widget never had the keyboard to get back \(moment)") }
        }
        widget.makeKeyAndOrderFront(nil)
        spin(0.1)
        hadKeyboard = widget.isKeyWindow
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
            checkKeyboard("after its menu stops a timer")
        } else { check(false, "Command-1 opens the first timer's menu") }

        for row in s.timeline.active { s.finish(row) }
        func type(_ text: String) {
            guard let editor = fieldEditor else { return }
            editor.insertText(text, replacementRange: editor.selectedRange())
            spin(0.1)
        }
        toggleFromWidgetShortcut()
        _ = wait { fieldEditor != nil }
        type("1"); type("5")
        check(wait { s.draftTime == "15" && fieldEditor?.string == "15" }, "digits typed as the field opens are all kept")
        setComposer(false)
        setWidget(false)
        spin(0.3)
        toggleFromWidgetShortcut()
        spin(0.4)
        check(wait { fieldEditor?.selectedRange() == NSRange(location: 0, length: 1) }, "the shortcut selects the minutes, ready to type over")
        type("٢"); type("٥")
        check(wait { s.draftTime == "25" && fieldEditor?.string == "25" }, "Arabic digits are read as the time")
        type("x")
        check(wait { s.draftTime == "25" && fieldEditor?.string == "25" }, "a letter that can't be part of a time is not shown")
        press("\t", code: 48, in: widget)
        spin(0.2)
        type("اتصل"); type(" Sara")
        check(wait { s.draftTitle == "اتصل Sara" && fieldEditor?.string == s.draftTitle }, "Tab reaches the title, and typing Arabic keeps the caret")
        type("\nغدا")
        check(wait { s.draftTitle == "اتصل Sara غدا" && fieldEditor?.string == s.draftTitle }, "pasted lines join into one")
        s.draftTime = "0"
        spin(0.1)
        press("\r", code: 36, in: widget)
        spin(0.4)
        check(wait { s.invalidTime && fieldEditor?.string == "0" && fieldEditor?.selectedRange().length == 1 },
              "a time that can't be used is selected for correcting")
        type("25")
        press("\r", code: 36, in: widget)
        spin(0.5)
        check(s.timeline.active.first?.title == "اتصل Sara غدا", "Return starts the timer once the time is corrected")
        hadKeyboard = widget.isKeyWindow
        press("1", code: 18, .command, in: widget)
        spin(0.6)
        check(timerMenuWindow != nil, "Command-1 opens the menu of the timer just started")
        if let menu = timerMenuWindow { press("\u{1B}", code: 53, in: menu) }
        spin(0.6)
        check(timerMenuWindow == nil, "Escape closes the menu")
        checkKeyboard("after Escape closes its menu")
        s.mode = .reminder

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
        for row in s.timeline.active { s.finish(row) }
    }
}
