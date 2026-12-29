import AppKit

// Screenshot scenes for reminders that start from a Mac event. The rows are kept in memory only.
extension Desktop {
    func showEventsFixture(_ scene: String) -> Bool {
        func later(_ delay: Double, _ step: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(step) }
        }
        /// As from the keyboard, into the field that has the focus.
        func type(_ text: String, after delay: Double) {
            later(delay) {
                guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                editor.insertText(text, replacementRange: editor.selectedRange())
            }
        }
        /// Every state a row can have.
        func addRows() {
            let today = Date().addingTimeInterval(-60), yesterday = Date().addingTimeInterval(-86400)
            for row in [EventReminder(title: "Review client messages", trigger: .startsUp, delay: 30),
                        EventReminder(title: "راجع مواعيد النهارده", trigger: .opensApp(id: "com.apple.iCal", name: "Calendar"),
                                      frequency: .oncePerDay, lastStarted: today, lastTimer: UUID()),
                        EventReminder(title: "Close the tabs left over from yesterday before opening any new ones, and answer Sara about the offer",
                                      trigger: .opensApp(id: "com.apple.Safari", name: "Safari"), delay: 5, frequency: .oncePerDay),
                        EventReminder(title: "Commit before lunch", trigger: .opensApp(id: "com.example.editor", name: "Panorama Studio Code"), delay: 90),
                        EventReminder(title: "Check the backup", trigger: .opensApp(id: "com.apple.DiskUtility", name: "Disk Utility and Its Friends"),
                                      delay: 90, frequency: .oncePerDay, lastStarted: yesterday, lastTimer: UUID()),
                        EventReminder(title: "Stand up and stretch", trigger: .unlocks, delay: 50, isOn: false)] {
                eventReminders.save(row)
            }
            eventReminders.handle(.openedApp(id: "com.apple.Safari"))
        }
        let draft = EventDraft()
        switch scene {
        case "events-empty": break
        case "events-list": addRows()
        case "events-delete":
            eventReminders.save(EventReminder(title: "راجع رسايل Sara", trigger: .unlocks, delay: 30))
            eventReminders.handle(.unlocked)
            EventsUI.shared.deleting = eventReminders.rows[0]
        case "events-add-app":
            draft.title = "Check the invoices"
            draft.choose(id: "com.apple.mail", name: "Mail")
            EventsUI.shared.draft = draft
        case "events-add-open-app":
            draft.title = "Check the invoices"
            draft.choose(id: "com.apple.calculator", name: "Calculator")
            EventsUI.shared.draft = draft
        case "events-add-startup":
            draft.when = .startsUp
            EventsUI.shared.draft = draft
            type("راجع رسايل العملاء", after: 1.2)
            later(1.5) { draft.waits = true }
            for (i, key) in ["٤", "٥", "x"].enumerated() { type(key, after: 2 + 0.2 * Double(i)) }
        case "events-add-wake":
            draft.when = .wakes
            EventsUI.shared.draft = draft
        case "events-add-missing":
            EventsUI.shared.draft = draft
            for (i, word) in ["ابعت", " عرض السعر", " لـ Sara"].enumerated() { type(word, after: 1.2 + 0.2 * Double(i)) }
        case "events-add-invalid":
            draft.title = "Check the invoices"
            draft.when = .unlocks
            draft.waits = true
            draft.time = "0"
            EventsUI.shared.draft = draft
        case "events-edit":
            addRows()
            EventsUI.shared.draft = EventDraft(eventReminders.rows[4])
        case "events-edit-missing-app":
            addRows()
            EventsUI.shared.draft = EventDraft(eventReminders.rows[3])
        case "events-eight", "events-eight-added":
            addRows()
            eventReminders.save(EventReminder(title: "Plan the day", trigger: .wakes, delay: 10))
            let eighth = EventReminder(title: "Send the daily report", trigger: .unlocks, delay: 240, frequency: .oncePerDay)
            if scene == "events-eight" { eventReminders.save(eighth) } else { later(1.5) { self.eventReminders.save(eighth) } }
        case "events-save-failed":
            draft.title = "Check the invoices"
            draft.when = .unlocks
            EventsUI.shared.draft = draft
            later(1.5) {
                self.eventReminders.error = "Could not save your automatic reminders: You can’t save the file “event-reminders.json” because the volume “Macintosh HD” is out of space."
                draft.failToSave()
            }
        case "events-apps":
            EventsUI.shared.draft = draft
            func menus(in view: NSView) -> [NSPopUpButton] { ((view as? NSPopUpButton).map { [$0] } ?? []) + view.subviews.flatMap(menus) }
            later(1.2) { NSApp.keyWindow?.contentView.flatMap { menus(in: $0).last }?.performClick(nil) }
        case "events-menu", "events-menu-timer":
            addRows()
            s.create("Call the landlord", due: Date().addingTimeInterval(1500), kind: .reminder)
            s.create("ابعت العرض لـ Sara", due: Date().addingTimeInterval(2700), kind: .reminder)
            later(1) {
                guard scene == "events-menu-timer" else { return self.showStatusMenu() }
                let timer = self.statusMenu().items.first { $0.submenu != nil }
                timer?.submenu?.popUp(positioning: nil, at: NSPoint(x: 400, y: 600), in: nil)
            }
            return true
        default: return false
        }
        s.settingsTab = 7
        settings()
        return true
    }
}
