import AppKit

// Screenshot scenes for reminders that start from a Mac event. The rows are kept in memory only.
extension Desktop {
    func showEventsFixture(_ scene: String) -> Bool {
        /// As from the keyboard, into the field that has the focus.
        func type(_ text: String, after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
                editor.insertText(text, replacementRange: editor.selectedRange())
            }
        }
        /// Opens a menu in the frontmost window, by its place among them.
        func openMenu(_ index: Int) {
            func menus(in view: NSView) -> [NSPopUpButton] { ((view as? NSPopUpButton).map { [$0] } ?? []) + view.subviews.flatMap(menus) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                let found = NSApp.keyWindow?.contentView.map { menus(in: $0) } ?? []
                if found.indices.contains(index) { found[index].performClick(nil) }
            }
        }
        let weekdays: Set = [1, 2, 3, 4, 5]
        switch scene {
        case "events-empty": break
        case "events-list", "events-delete":
            let safari = EventReminder.Trigger.opensApp(id: "com.apple.Safari", name: "Safari")
            for row in [EventReminder(title: "Review client messages", trigger: .startsUp, delay: 30),
                        EventReminder(title: "راجع مواعيد النهارده", trigger: .opensApp(id: "com.apple.iCal", name: "Calendar"),
                                      frequency: .oncePerDay, hours: .init(from: 9 * 60, to: 12 * 60)),
                        EventReminder(title: "Close the tabs left over from yesterday before opening any new ones", trigger: safari,
                                      delay: 5, frequency: .oncePerDay, days: weekdays, hours: .init(from: 9 * 60, to: 17 * 60)),
                        EventReminder(title: "Stand up and stretch", trigger: .comesBack, delay: 50, isOn: false, minAway: 15)] {
                eventReminders.save(row)
            }
            if scene == "events-delete" { EventsUI.fixture.deleting = eventReminders.rows[2] }
        case "events-missing":
            eventReminders.save(EventReminder(title: "Send the day’s hours", trigger: .quitsApp(id: "com.example.worklog", name: "Worklog")))
            eventReminders.save(EventReminder(title: "Back up the photos", trigger: .plugsIn, delay: 10, frequency: .oncePerDay))
            openMenu(1)
        case "events-add-app":
            let draft = EventDraft()
            draft.title = "Check the invoices"
            draft.choose(id: "com.apple.mail", name: "Mail")
            EventsUI.fixture.draft = draft
        case "events-add-startup":
            let draft = EventDraft()
            draft.when = .startsUp
            EventsUI.fixture.draft = draft
            type("راجع رسايل العملاء", after: 1.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { draft.waits = true }
            for (i, key) in ["٤", "٥", "x"].enumerated() { type(key, after: 1.9 + 0.2 * Double(i)) }
        case "events-add-invalid":
            let draft = EventDraft()
            draft.waits = true
            draft.time = "0"
            EventsUI.fixture.draft = draft
            for (i, word) in ["ابعت", " عرض السعر", " لـ Sara"].enumerated() { type(word, after: 1.2 + 0.2 * Double(i)) }
        case "events-more-app":
            // Everything the sheet can hold.
            EventsUI.fixture.draft = EventDraft(EventReminder(
                title: "Write the weekly report", trigger: .opensApp(id: "com.apple.TextEdit", name: "TextEdit"), delay: 25, kind: .task,
                frequency: .oncePerDay, days: weekdays, hours: .init(from: 22 * 60, to: 2 * 60), cancelsOnQuit: true))
        case "events-more-break":
            let draft = EventDraft()
            draft.title = "Pick up where you left off"
            draft.when = .comesBack
            draft.breakLength = 30
            EventsUI.fixture.draft = draft
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { draft.showsMore = true }
        case "events-when", "events-apps":
            EventsUI.fixture.draft = EventDraft()
            openMenu(scene == "events-when" ? 0 : 1)
        default: return false
        }
        s.settingsTab = 7
        settings()
        return true
    }
}
