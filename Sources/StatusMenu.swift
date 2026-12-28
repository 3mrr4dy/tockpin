import AppKit

/// The menu-bar item's right-click menu.
extension Desktop {
    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let error = s.error {
            let item = menu.addItem(withTitle: MenuContent.shortened(error, to: 90), action: nil, keyEquivalent: "")
            item.isEnabled = false
            item.toolTip = error
            menu.addItem(.separator())
        }
        if let release = updates.available {
            menu.addItem(withTitle: "Tockpin \(release.version) is available…", action: #selector(menuUpdate), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        addMissedReminders(to: menu)
        addTimers(to: menu)
        menu.addItem(withTitle: "Open Widget", action: #selector(menuEntry), keyEquivalent: "").target = self
        menu.addItem(withTitle: "History", action: #selector(menuHistory), keyEquivalent: "h").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Automatic Reminders…", action: #selector(menuAutomatic), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let cancel = menu.addItem(withTitle: "Cancel Last Reminder", action: #selector(cancelLastReminder), keyEquivalent: "")
        cancel.target = self
        cancel.isEnabled = s.timeline.lastCancellableReminder != nil
        menu.addItem(.separator())
        let pin = menu.addItem(withTitle: "Always on Desktop", action: #selector(menuToggle), keyEquivalent: "")
        pin.target = self
        pin.state = s.pinWidget ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tockpin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        return menu
    }

    private func addMissedReminders(to menu: NSMenu) {
        guard !missed.rows.isEmpty else { return }
        menu.addItem(.sectionHeader(title: "Missed"))
        for row in missed.rows.prefix(MenuContent.limit) {
            let item = menu.addItem(withTitle: MenuContent.missed(row), action: nil, keyEquivalent: "")
            let actions = NSMenu()
            for minutes in [5, 10, 30] {
                actions.addItem(withTitle: "Snooze \(minutes) min", action: #selector(menuSnoozeMissed), keyEquivalent: "").tag = minutes
            }
            actions.addItem(.separator())
            actions.addItem(withTitle: "Done", action: #selector(menuCompleteMissed), keyEquivalent: "")
            for action in actions.items { action.target = self; action.representedObject = row }
            addAutomaticItem(for: row.id, to: actions)
            item.submenu = actions
        }
        let hidden = missed.rows.count - MenuContent.limit
        if hidden > 0 {
            menu.addItem(withTitle: "\(hidden) more in History…", action: #selector(menuHistory), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
    }

    private func addTimers(to menu: NSMenu) {
        let rows = MenuContent.timers(s.timeline.active)
        guard !rows.isEmpty else { return }
        menu.addItem(.sectionHeader(title: "Timers"))
        for row in rows {
            let item = menu.addItem(withTitle: MenuContent.timer(row, now: Date()), action: nil, keyEquivalent: "")
            let actions = NSMenu()
            for minutes in [5, 10] {
                actions.addItem(withTitle: "+\(minutes) min", action: #selector(menuAddTime), keyEquivalent: "").tag = minutes
            }
            actions.addItem(.separator())
            actions.addItem(withTitle: row.kind == .task ? "Done" : "Close", action: #selector(menuFinishTimer), keyEquivalent: "")
            actions.addItem(withTitle: "Cancel", action: #selector(menuCancelTimer), keyEquivalent: "")
            for action in actions.items { action.target = self; action.representedObject = row.id }
            addAutomaticItem(for: row.id, to: actions)
            item.submenu = actions
        }
        menu.addItem(.separator())
    }

    /// Says where a timer nobody set by hand came from.
    private func addAutomaticItem(for timer: UUID, to actions: NSMenu) {
        guard let reminder = eventReminders.reminder(startedBy: timer) else { return }
        actions.addItem(.separator())
        let item = actions.addItem(withTitle: "Edit Automatic Reminder…", action: #selector(menuAutomatic), keyEquivalent: "")
        item.target = self
        item.representedObject = reminder.id
    }

    func showStatusMenu() {
        let listed = Set(missed.rows.map(\.id))
        bar.menu = statusMenu()
        defer {
            bar.menu = nil
            missed.remove(listed)
        }
        bar.button?.performClick(nil)
    }

    @objc func cancelLastReminder() {
        guard let row = s.timeline.lastCancellableReminder else { return }
        s.finish(row, cancel: true)
    }
    /// The timer may have ended while the menu was open.
    private func timer(for item: NSMenuItem) -> Entry? {
        s.timeline.active.first { $0.id == item.representedObject as? UUID }
    }
    @objc private func menuAddTime(_ item: NSMenuItem) { if let row = timer(for: item) { s.extend(row, by: item.tag) } }
    @objc private func menuFinishTimer(_ item: NSMenuItem) { if let row = timer(for: item) { s.finish(row) } }
    @objc private func menuCancelTimer(_ item: NSMenuItem) { if let row = timer(for: item) { s.finish(row, cancel: true) } }
    @objc private func menuSnoozeMissed(_ item: NSMenuItem) {
        if let row = item.representedObject as? Entry { snoozeMissed(row, minutes: item.tag) }
    }
    @objc private func menuCompleteMissed(_ item: NSMenuItem) {
        if let row = item.representedObject as? Entry { completeMissed(row) }
    }
    @objc private func menuToggle() { setWidgetPinned(!s.pinWidget) }
    @objc private func menuEntry() { showComposer() }
    @objc private func menuHistory() { history() }
    @objc private func menuUpdate() { updates.openReleasePage() }
    @objc private func menuSettings() { settings() }
    @objc private func menuAutomatic(_ item: NSMenuItem) { showAutomaticReminders(editing: item.representedObject as? UUID) }
}
