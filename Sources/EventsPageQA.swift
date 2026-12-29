import AppKit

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

        s.timeline.active.forEach { s.finish($0, cancel: true) }
        eventReminders.rows.forEach { eventReminders.delete($0.id) }
    }
}
