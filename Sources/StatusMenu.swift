import AppKit

/// The menu-bar item's right-click menu.
extension Desktop {
    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Open Widget", action: #selector(menuEntry), keyEquivalent: "").target = self
        menu.addItem(withTitle: "History", action: #selector(menuHistory), keyEquivalent: "h").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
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

    func showStatusMenu() {
        bar.menu = statusMenu()
        defer { bar.menu = nil }
        bar.button?.performClick(nil)
    }

    @objc func cancelLastReminder() {
        guard let row = s.timeline.lastCancellableReminder else { return }
        s.finish(row, cancel: true)
    }
    @objc private func menuToggle() { setWidgetPinned(!s.pinWidget) }
    @objc private func menuEntry() { showComposer() }
    @objc private func menuHistory() { history() }
    @objc private func menuSettings() { settings() }
}
