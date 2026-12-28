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
        switch scene {
        case "events-empty": break
        case "events-list", "events-delete":
            let safari = EventReminder.Trigger.opensApp(id: "com.apple.Safari", name: "Safari")
            for row in [EventReminder(title: "Review client messages", trigger: .startsUp, delay: 30),
                        EventReminder(title: "راجع مواعيد النهارده", trigger: .opensApp(id: "com.apple.iCal", name: "Calendar"), frequency: .oncePerDay),
                        EventReminder(title: "Close the tabs left over from yesterday before opening any new ones", trigger: safari,
                                      delay: 5, frequency: .oncePerDay),
                        EventReminder(title: "Stand up and stretch", trigger: .unlocks, delay: 50, isOn: false)] {
                eventReminders.save(row)
            }
            if scene == "events-delete" { EventsUI.fixture.deleting = eventReminders.rows[2] }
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
        case "events-apps":
            EventsUI.fixture.draft = EventDraft()
            func menus(in view: NSView) -> [NSPopUpButton] { ((view as? NSPopUpButton).map { [$0] } ?? []) + view.subviews.flatMap(menus) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                NSApp.keyWindow?.contentView.flatMap { menus(in: $0).last }?.performClick(nil)
            }
        default: return false
        }
        s.settingsTab = 7
        settings()
        return true
    }
}
