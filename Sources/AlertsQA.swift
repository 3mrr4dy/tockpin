import AppKit

private struct BlockedNotifications: NotificationService {
    func statusLabel() async -> String { "Permission Denied" }
    func authorize() async throws { throw SystemNotifications.DeliveryError.permission }
    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws {
        throw SystemNotifications.DeliveryError.permission
    }
    func remove(_ id: UUID) {}
}

@MainActor private final class CountingNotifications: NotificationService {
    private(set) var delivered: [UUID] = []
    func statusLabel() async -> String { "Permission Granted" }
    func authorize() async throws {}
    func deliver(id: UUID, title: String, kind: Kind, sound: AlertSoundChoice, interactive: Bool) async throws { delivered.append(id) }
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
        check(bar.button?.accessibilityLabel() == "Tockpin, 1 missed reminder" && bar.button?.toolTip == "Missed: QA blocked",
              "the menu-bar icon says a reminder was missed")
        check(TrayDisplay.image("", marked: true).tiffRepresentation != TrayDisplay.image("").tiffRepresentation &&
              TrayDisplay.image("2:40", marked: true).size == TrayDisplay.image("2:40").size && TrayDisplay.image("", marked: true).isTemplate,
              "the missed mark changes the icon without moving anything")
        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.3)) }
        check(showMissedReminders() && missedPopover.isShown && missedPopover.rows.map(\.title) == ["QA blocked"] && !widget.isVisible,
              "clicking the icon opens the missed reminder")
        settle()
        if let row { missedPopover.snooze(row, minutes: 10) }
        settle()
        let snoozed = s.timeline.active.first
        check(!missedPopover.isShown && missed.rows.isEmpty && snoozed?.title == "QA blocked" &&
              snoozed.map { abs($0.dueAt.timeIntervalSinceNow - 600) < 5 } == true, "snoozing it starts it again and clears the mark")
        if let snoozed { s.finish(snoozed, cancel: true) }
        if let row {
            missed.add(row)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            check(showMissedReminders() && missedPopover.isShown, "a later one opens again")
            settle()
            missedPopover.close()
            settle()
            check(missed.rows.isEmpty && bar.button?.accessibilityLabel() == "Tockpin", "closing the list counts as seeing it")
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            check(!showMissedReminders(), "with nothing missed the icon opens the widget as before")
            missed.add(row)
        }
        history()
        check(titles(statusMenu()) == usual, "opening History clears the missed list")
        windows["History"]?.close()
        s.create("QA seen", due: Date().addingTimeInterval(-1), kind: .task)
        regularAlerts = nil
        s.fullScreen = true
        s.tick()
        if let task = s.timeline.pending.first {
            let countdown = s.autoClose
            s.autoClose = true
            alerts.clear(); refresh()
            check(displayed == task.id && s.alertClock.deadline != nil, "an alert counts down while it can be seen")
            alerts.setAway(.displaysAsleep, true); alerts.setAway(.locked, true); alerts.setAway(.displaysAsleep, false)
            check(displayed == task.id && s.alertClock.deadline == nil, "an alert on a locked screen waits")
            alerts.setAway(.locked, false)
            check(s.alertClock.deadline.map { $0.timeIntervalSinceNow > AlertCountdown.duration - 1 } == true,
                  "unlocking gives an alert its full time")
            s.autoClose = countdown
            timeoutOverlay(task)
            let service = CountingNotifications()
            regularAlerts = RegularAlerts(state: s, service: service)
            s.fullScreen = false
            refresh()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            check(service.delivered.isEmpty, "switching to banners does not repeat an alert that was already shown")

            s.fullScreen = true
            regularAlerts = nil
            s.extend(task, by: 1)
            s.create("QA full disk", due: Date().addingTimeInterval(-1), kind: .reminder)
            s.tick()
            let folder = s.url.deletingLastPathComponent().path, files = FileManager.default
            try? files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
            if let row = s.timeline.pending.first { s.finish(row) }
            check(overlays.isEmpty && s.timeline.pending.isEmpty && s.error != nil, "an alert can be closed when the disk refuses the change")
            check(!s.create("QA refused", due: Date().addingTimeInterval(60)), "a timer that can't be saved is reported as not started")
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            s.error = nil
            s.tick()
            check((try? Timeline.load(from: s.url))?.rows == s.timeline.rows, "the next tick saves what the disk refused")
            s.finish(task, cancel: true)
            s.error = nil
        }
        s.prefs.removeObject(forKey: "postedAlerts")
    }
}
