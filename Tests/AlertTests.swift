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
    var ledger = Timeline(rows: [answered, closedApp])
    var log = DeliveryLog(pending: ledger.pending, fullScreen: false)
    ledger.reconcile(at: now)
    check(ledger.pending.filter { log.begin($0.id) }.map(\.id) == [closedApp.id],
          "a relaunch posts only what came due while the app was closed")
    check(ledger.pending.allSatisfy { !log.begin($0.id) }, "each due timer is posted once")
    check(!DeliveryLog(pending: ledger.pending, fullScreen: true).covers(answered.id),
          "a relaunch with full-screen alerts still shows what is waiting")

    check(log.covers(closedApp.id) && !log.failed(closedApp.id), "a notification on its way needs no other alert")
    log.finish(closedApp.id, posted: false)
    check(log.failed(closedApp.id) && !log.covers(closedApp.id), "a refused notification asks for the full-screen alert")
    log.forgetFailures()
    check(log.begin(closedApp.id) && !log.begin(answered.id), "allowing notifications retries only the refused ones")
    check(log.prune(keeping: [closedApp]) == [answered.id] && log.begin(answered.id),
          "a snoozed timer can be posted again when it comes due")
    let late = UUID()
    log.finish(late, posted: true)
    check(!log.covers(late), "a delivery that ends after its timer leaves no trace")
}
