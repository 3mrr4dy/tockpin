import AppKit

private struct BlockedNotifications: NotificationService {
    func statusLabel() async -> String { "Permission Denied" }
    func authorize() async throws { throw SystemNotifications.DeliveryError.permission }
    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws {
        throw SystemNotifications.DeliveryError.permission
    }
    func remove(_ id: UUID) {}
}

extension Desktop {
    /// Run by runSmoke, with no timers active.
    func runAlertSmoke(_ check: (Bool, String) -> Void) {
        func titles(_ menu: NSMenu) -> [String] { menu.items.filter { !$0.isSeparatorItem }.map(\.title) }
        let usual = titles(statusMenu())
        s.create("QA running", due: Date().addingTimeInterval(600), kind: .task)
        let running = statusMenu().items
        check(running.first?.title == "Timers" && running.dropFirst().first?.title.hasPrefix("QA running, ") == true &&
              running.dropFirst().first?.submenu.map(titles) == ["+5 min", "+10 min", "Done", "Cancel"],
              "status menu lists a running timer with its actions")
        if let actions = running.dropFirst().first?.submenu, let before = s.timeline.active.first {
            actions.performActionForItem(at: 0)
            check(s.timeline.active.first.map { abs($0.dueAt.timeIntervalSince(before.dueAt) - 300) < 1 } == true,
                  "adding five minutes from the menu moves the deadline")
            actions.performActionForItem(at: actions.numberOfItems - 1)
        }
        check(s.timeline.active.isEmpty && titles(statusMenu()) == usual, "cancelling from the menu removes the timer")

        regularAlerts = RegularAlerts(state: s, service: BlockedNotifications())
        s.fullScreen = false
        s.create("QA blocked", due: Date().addingTimeInterval(-1), kind: .reminder)
        s.tick()
        let asked = Date()
        while displayed == nil && Date().timeIntervalSince(asked) < 5 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        print("Fallback alert after \(Date().timeIntervalSince(asked)) s")
        let row = s.timeline.pending.first
        check(row != nil && displayed == row?.id && !overlays.isEmpty, "a refused notification falls back to the full-screen alert")
        check(statusMenu().items.first.map { !$0.isEnabled && $0.title == s.error } == true, "the error is the first line of the status menu")
        s.error = nil
        if let row { timeoutOverlay(row) }
        check(overlays.isEmpty && titles(statusMenu()).first == "Missed" &&
              titles(statusMenu()).dropFirst().first?.hasPrefix("QA blocked, ") == true,
              "a reminder that closed unanswered is listed as missed")
        history()
        check(titles(statusMenu()) == usual, "opening History clears the missed list")
        windows["History"]?.close()
        regularAlerts = nil
        s.fullScreen = true
    }
}
