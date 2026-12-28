import AppKit
import SwiftUI

/// Opens under the menu-bar icon with the reminders whose alert closed while nobody answered.
@MainActor final class MissedPopover: NSObject, ObservableObject, NSPopoverDelegate {
    static let limit = 5
    @Published private(set) var rows: [Entry] = []
    private let popover = NSPopover()
    private var outsideClicks: Any?
    private var closedAt = -Double.infinity
    var onSnooze: (Entry, Int) -> Void = { _, _ in }
    var onDone: (Entry) -> Void = { _ in }
    var onHistory: () -> Void = {}
    /// The list closed with these still on it, so they have been seen.
    var onSeen: ([Entry]) -> Void = { _ in }

    var isShown: Bool { popover.isShown }
    /// The click that closed the list also reaches the menu-bar icon.
    var justClosed: Bool { ProcessInfo.processInfo.systemUptime - closedAt < 0.6 }

    override init() {
        super.init()
        popover.behavior = .transient
        popover.delegate = self
    }

    func show(_ missed: [Entry], under view: NSView, animated: Bool) {
        rows = missed
        popover.animates = animated
        // Otherwise it takes the menu bar's look, which follows the wallpaper.
        popover.appearance = NSApp.effectiveAppearance
        let content = NSHostingController(rootView: MissedList(list: self))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        content.view.window?.makeKey()
        // The app is rarely active, and then macOS doesn't close the list for clicks elsewhere.
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func close() { popover.performClose(nil) }

    func snooze(_ row: Entry, minutes: Int) { remove(row); onSnooze(row, minutes) }
    func done(_ row: Entry) { remove(row); onDone(row) }
    func openHistory() { close(); onHistory() }
    private func remove(_ row: Entry) {
        rows.removeAll { $0.id == row.id }
        if rows.isEmpty { close() }
    }

    func popoverWillClose(_ notification: Notification) {
        closedAt = ProcessInfo.processInfo.systemUptime
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        onSeen(rows)
    }
}

struct MissedList: View {
    @ObservedObject var list: MissedPopover

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(list.rows.count == 1 ? "You missed a reminder" : "You missed \(list.rows.count) reminders")
                .font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(list.rows.prefix(MissedPopover.limit)) { row in
                VStack(alignment: .leading, spacing: 6) {
                    TimerTitle(row.title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(MenuContent.missedTime(row, now: Date())).font(.callout).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Menu("Snooze") {
                            ForEach(AlarmView.snoozeOptions, id: \.self) { minutes in
                                Button(minutes == 1 ? "1 minute" : "\(minutes) minutes") { list.snooze(row, minutes: minutes) }
                            }
                        }.fixedSize()
                        Button("Done") { list.done(row) }
                    }
                }
                .accessibilityElement(children: .contain)
                if row.id != list.rows.prefix(MissedPopover.limit).last?.id { Divider() }
            }
            if list.rows.count > MissedPopover.limit {
                Button("\(list.rows.count - MissedPopover.limit) more in History…") { list.openHistory() }.buttonStyle(.link)
            }
        }
        .padding(16).frame(width: 300, alignment: .leading)
    }
}
