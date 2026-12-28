import Foundation

func runAlertTests() throws {
    func check(_ value: Bool, _ name: String) {
        guard value else { fatalError("FAIL: \(name)") }
        print("PASS \(name)")
    }
    let now = Date(timeIntervalSince1970: 50_000)
    func entry(_ title: String, dueIn seconds: Double, alerted: Bool = false) -> Entry {
        Entry(title: title, kind: .reminder, createdAt: now - 900, dueAt: now + seconds, alerted: alerted)
    }

    let answered = entry("Posted last time", dueIn: -300, alerted: true)
    let closedApp = entry("Came due while closed", dueIn: -60)
    let interrupted = entry("App stopped before its notification", dueIn: -200, alerted: true)
    var ledger = Timeline(running: [answered, closedApp, interrupted])
    var log = DeliveryLog(posted: [answered.id])
    ledger.reconcile(at: now)
    check(ledger.pending.filter { log.begin($0.id) }.map(\.id) == [interrupted.id, closedApp.id],
          "a relaunch posts what never reached Notification Center, and nothing twice")
    log.finish(interrupted.id, posted: true)
    check(log.posted == [answered.id, interrupted.id], "only delivered notifications count as posted")
    check(ledger.pending.allSatisfy { !log.begin($0.id) }, "each due timer is posted once")

    check(log.covers(closedApp.id) && !log.failed(closedApp.id), "a notification on its way needs no other alert")
    log.finish(closedApp.id, posted: false)
    check(log.failed(closedApp.id) && !log.covers(closedApp.id), "a refused notification asks for the full-screen alert")
    log.forgetFailures()
    check(log.begin(closedApp.id) && !log.begin(answered.id), "allowing notifications retries only the refused ones")
    check(log.prune(keeping: [closedApp]) == [answered.id, interrupted.id] && log.begin(answered.id),
          "a snoozed timer can be posted again when it comes due")
    let late = UUID()
    log.finish(late, posted: true)
    check(!log.covers(late), "a delivery that ends after its timer leaves no trace")

    var missed = MissedReminders()
    missed.add(answered); missed.add(closedApp); missed.add(answered)
    check(missed.rows.map(\.id) == [closedApp.id, answered.id], "missed reminders are listed once, latest first")
    check(MissedReminders(saved: missed.saved) == missed, "a relaunch still knows what was missed")
    check(MissedReminders(saved: Data("?".utf8)).rows.isEmpty, "an unreadable list starts empty")
    missed.remove([closedApp.id])
    check(missed.rows.map(\.id) == [answered.id], "answering one missed reminder keeps the others")
    missed.clear()
    check(missed.rows.isEmpty && missed.saved == nil, "seeing the list clears it")
    check(MenuContent.iconLabel(stamp: "", missed: 0) == "Tockpin" && MenuContent.iconLabel(stamp: "Due", missed: 1) == "Tockpin, Due, 1 missed reminder" &&
          MenuContent.iconLabel(stamp: "", missed: 2) == "Tockpin, 2 missed reminders", "VoiceOver hears about missed reminders")
    let yesterday = entry("Old", dueIn: -86_400 * 2)
    check(MenuContent.missedTime(yesterday, now: now).count > MenuContent.missedTime(entry("New", dueIn: 0), now: now).count,
          "a reminder missed on another day shows its date")

    var again = Timeline(running: [entry("Take the bread out", dueIn: -60)])
    let first = again.running[0]
    again.setSyncID(first.id, "apple")
    again.finish(first.id, now: now)
    let second = again.remindAgain(first, seconds: 600, now: now)
    check(again.running == [second] && second.title == first.title && second.dueAt == now.addingTimeInterval(600) &&
          second.reminderID == "apple" && again.entry(first.id)?.reminderID == nil && again.history.count == 1,
          "snoozing a missed reminder starts it again with its Apple reminder")

    var many = Timeline(running: (1...9).map { entry("Timer \($0)", dueIn: Double($0) * 60) })
    many.add(answered)
    check(MenuContent.timers(many.active).map(\.title) == (1...8).map { "Timer \($0)" },
          "old unanswered timers never push running ones out of the menu")
    check(MenuContent.timers(Array(many.active.prefix(3))).map(\.title) == ["Timer 1", "Timer 2", "Posted last time"],
          "running timers come first, soonest first")
    check(MenuContent.timer(entry("Tea", dueIn: 245), now: now) == "Tea, 4:05 left" &&
          MenuContent.timer(entry("Tea", dueIn: 40), now: now) == "Tea, 40s left" &&
          MenuContent.timer(answered, now: now) == "Posted last time, due", "menu rows show the time left or due")
    check(MenuContent.missed(answered).hasPrefix("Posted last time, "), "missed rows show when they were due")
    let long = MenuContent.shortened(String(repeating: "word ", count: 20))
    check(long.count <= 40 && long.hasSuffix("d…") && MenuContent.shortened("Two\nlines") == "Two lines",
          "long and multi-line titles fit one menu row")
}
