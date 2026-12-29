import AppKit
import Combine

extension Desktop {
    /// Run by runSmoke after runEventSmoke, with no timers active.
    func runEventsPageSmoke(_ check: (Bool, String) -> Void) {
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func wait(_ done: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(5)
            while !done() { guard Date() < end else { return false }; spin(0.05) }
            return true
        }
        let row = EventReminder(title: "راجع الرسايل", trigger: .unlocks, delay: 30)
        eventReminders.save(row)
        eventReminders.handle(.unlocked)
        s.create("By hand", due: Date().addingTimeInterval(3600))
        func submenu(_ title: String) -> NSMenu? { statusMenu().items.first { $0.title.contains(title) }?.submenu }
        let edit = submenu(row.title)?.items.last
        check(edit?.title == "Edit Automatic Reminder…" && edit?.representedObject as? UUID == row.id &&
              submenu("By hand")?.items.contains { $0.title == edit?.title } == false,
              "only a timer that started by itself offers its automatic reminder")
        s.settingsTab = 0
        if let edit, let action = edit.action { _ = edit.target?.perform(action, with: edit) }
        check(wait { appWindows.settings?.attachedSheet != nil } && s.settingsTab == 7 && EventsUI.shared.draft?.original?.id == row.id,
              "the menu opens the sheet of that reminder")
        showAutomaticReminders()
        check(EventsUI.shared.draft?.original?.id == row.id, "the menu leaves a sheet that is open alone")
        EventsUI.shared.draft = nil
        _ = wait { appWindows.settings?.attachedSheet == nil }
        appWindows.settings?.close()
        s.settingsTab = 0

        let draft = EventDraft()
        check(!draft.canSave && draft.missing != nil, "an empty sheet can't be saved")
        draft.title = "Tea"; draft.when = .unlocks
        check(draft.canSave && draft.frequency == .everyTime && draft.missing == nil, "a title is enough for an event that needs no app")
        draft.waits = true; draft.time = "0"
        check(!draft.canSave, "a time under a minute can't be saved")
        draft.time = "1h 30m"
        check(draft.delay == 90 && draft.save(to: eventReminders) && eventReminders.rows.last?.title == "Tea", "the sheet adds the reminder")
        for (minutes, text) in [(45, "45"), (90, "1h 30m"), (120, "2h"), (1439, "23h 59m")] {
            let saved = EventDraft(EventReminder(title: "Tea", trigger: .wakes, delay: minutes))
            check(saved.time == text && saved.delay == minutes, "a delay of \(minutes) min opens as \(text)")
        }
        let off = EventReminder(title: "Tea", trigger: .opensApp(id: "com.apple.finder", name: "Finder"), frequency: .oncePerDay, isOn: false)
        for status in [EventReminders.Status.neverStarted, .doneToday(at: Date())] {
            let state = EventState(off, status, now: Date(), launchAtLogin: true)
            check(![state.tooltip, state.spoken].contains { $0.contains("tomorrow") || $0.contains("next time") },
                  "a reminder that is off doesn't promise to start")
        }

        runReturnChecks(check, wait: wait, spin: spin)
        s.timeline.active.forEach { s.finish($0, cancel: true) }
        eventReminders.rows.forEach { eventReminders.delete($0.id) }
    }

    /// Real key events in the sheet, from both of its fields.
    private func runReturnChecks(_ check: (Bool, String) -> Void, wait: (() -> Bool) -> Bool, spin: (Double) -> Void) {
        let ui = EventsUI.shared
        var sheet: NSWindow? { appWindows.settings?.attachedSheet }
        var editor: NSTextView? { sheet?.firstResponder as? NSTextView }
        func type(_ text: String) {
            editor?.selectAll(nil)
            editor?.insertText(text, replacementRange: editor?.selectedRange() ?? NSRange())
            spin(0.1)
        }
        func pressReturn() { if let sheet { press("\r", code: 36, in: sheet) } }
        func open(_ when: EventDraft.When) -> EventDraft {
            let draft = EventDraft()
            draft.when = when
            ui.draft = draft
            check(wait { editor != nil }, "the sheet opens with the title ready to type in")
            spin(0.4)
            return draft
        }
        s.settingsTab = 7
        settings()
        spin(0.3)
        var writes = 0
        let watch = eventReminders.$rows.dropFirst().sink { _ in writes += 1 }

        for fromTime in [false, true] {
            let place = fromTime ? "time" : "title", before = eventReminders.rows.count
            let draft = open(.unlocks)
            type("Return in \(place)")
            if fromTime {
                draft.waits = true
                check(wait { editor?.string == "30" }, "Later puts the cursor in the time")
                type("0")
                pressReturn()
                spin(0.5)
                check(sheet != nil && ui.draft === draft && eventReminders.rows.count == before && draft.time == "0" && editor?.string == "0",
                      "Return does nothing while the time can't be read")
                type("1h 30m")
            }
            writes = 0
            pressReturn()
            check(writes == 1, "Return in the \(place) saves once")
            // Again before the sheet is gone.
            pressReturn()
            check(wait { sheet == nil }, "Return in the \(place) saves and closes the sheet")
            spin(0.3)
            let added = eventReminders.rows.dropFirst(before)
            check(added.count == 1 && added.first?.title == "Return in \(place)" && added.first?.delay == (fromTime ? 90 : 0),
                  "Return in the \(place) adds exactly one reminder")
            ui.draft = nil
            _ = wait { sheet == nil }
        }

        let before = eventReminders.rows
        var draft = open(.unlocks)
        pressReturn()
        spin(0.5)
        check(sheet != nil && eventReminders.rows == before && draft.touched && editor?.string == "", "Return without a title saves nothing")
        draft.waits = true
        _ = wait { editor?.string == "30" }
        pressReturn()
        check(wait { editor?.string == "" } && sheet != nil && eventReminders.rows == before, "Return in the time goes to the title that is missing")
        eventReminders.error = "Could not save"
        draft.failToSave()
        spin(0.1)
        if let sheet {
            print("INFO sheet key \(sheet.isKeyWindow), app active \(NSApp.isActive), first responder \(sheet.firstResponder?.className ?? "none")")
            press("\u{1b}", code: 53, in: sheet)
        }
        spin(1)
        if let sheet {
            print("INFO Esc through the window left the sheet, error \(eventReminders.error ?? "none")")
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: sheet.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                            isARepeat: false, keyCode: 53) {
                print("INFO as a key equivalent: \(sheet.performKeyEquivalent(with: event))")
                spin(1)
                print("INFO sheet still there: \(appWindows.settings?.attachedSheet != nil)")
                if appWindows.settings?.attachedSheet != nil { NSApp.sendEvent(event); spin(1); print("INFO after the app got it: \(appWindows.settings?.attachedSheet != nil)") }
            }
        }
        check(wait { sheet == nil } && eventReminders.error == nil && eventReminders.rows == before, "Cancel takes a failed save's message with it")
        ui.draft = nil

        draft = open(.app)
        type("No app yet")
        pressReturn()
        spin(0.5)
        check(sheet != nil && eventReminders.rows == before && editor?.string == "No app yet" && draft.missing == "Choose an app.",
              "Return without an app saves nothing")
        ui.draft = nil
        _ = wait { sheet == nil }

        func scroller(in view: NSView?) -> NSScrollView? { view.flatMap { ($0 as? NSScrollView) ?? $0.subviews.lazy.compactMap(scroller).first } }
        while eventReminders.rows.count < 9 { eventReminders.save(EventReminder(title: "Row \(eventReminders.rows.count)", trigger: .wakes)) }
        let list = scroller(in: appWindows.settings?.contentView)
        check(wait {
            guard let list, let page = list.documentView else { return false }
            return page.frame.height > list.contentView.bounds.height + 1 && page.frame.height - list.contentView.bounds.maxY < 2
        }, "a new reminder is scrolled to when the list is taller than the window")
        watch.cancel()
        appWindows.settings?.close()
        s.settingsTab = 0
    }
}
