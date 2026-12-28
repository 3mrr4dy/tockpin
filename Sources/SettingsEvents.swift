import AppKit
import SwiftUI

@MainActor final class EventsUI: ObservableObject {
    @Published var draft: EventDraft?
    @Published var deleting: EventReminder?
    /// A screenshot scene opens the page with one of these.
    static var fixture: (draft: EventDraft?, deleting: EventReminder?)
    init() { (draft, deleting) = Self.fixture }
}

/// The Automatic tab.
struct EventSettings: View {
    @StateObject private var ui = EventsUI()
    @ObservedObject var reminders: EventReminders
    let s: TimerState
    let app: Desktop
    let launchAtLogin: Bool
    let loginError: String?

    var body: some View {
        VStack(spacing: 0) {
            SettingsPage(top: 28) {
                Text("Reminders that start by themselves").font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                SettingsHint("When you open an app, turn on this Mac, come back after a break, and more.").padding(.top, 4).padding(.bottom, 7)
                if reminders.rows.isEmpty {
                    Text("Start with one of these and change it to suit you, or add your own.")
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 14).padding(.bottom, 4)
                    ForEach(Self.examples) { row in
                        example(row)
                        SettingsRule()
                    }
                } else {
                    ForEach(reminders.rows) { row in
                        reminder(row)
                        SettingsRule()
                    }
                }
                Button("Add Reminder…") { ui.draft = EventDraft() }.padding(.top, 16)
            }
            if let error = reminders.error { SettingsError(text: error) { reminders.error = nil } }
        }
        .sheet(item: $ui.draft) { draft in
            EventEditor(draft: draft, reminders: reminders, s: s, launchAtLogin: launchAtLogin, loginError: loginError,
                        room: max(240, (app.appWindows.settings?.screen?.visibleFrame.height ?? 700) - 150))
        }
        .alert("Delete “\(Self.short(ui.deleting?.title ?? ""))”?",
               isPresented: Binding(get: { ui.deleting != nil }, set: { if !$0 { ui.deleting = nil } }),
               presenting: ui.deleting) { row in
            Button("Delete", role: .destructive) { reminders.delete(row.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It won’t start again. A timer it already started keeps running.")
        }
        .onChange(of: reminders.rows.count) { old, new in if new > old { app.appWindows.fitSettingsPage(7, onlyGrowing: true) } }
        .onAppear { s.checkLaunchAtLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in s.checkLaunchAtLogin() }
    }

    static let examples = EventReminder.examples.filter { !$0.trigger.isMissingApp }
    private static func short(_ title: String) -> String { title.count > 60 ? title.prefix(59).trimmingCharacters(in: .whitespaces) + "…" : title }

    private func example(_ row: EventReminder) -> some View {
        HStack(spacing: 12) {
            EventLabel(row: row)
            Button("Add") { reminders.save(row) }.accessibilityLabel("Add “\(row.title)”")
        }.frame(minHeight: 56)
    }

    private func reminder(_ row: EventReminder) -> some View {
        let note = Note(row, launchAtLogin: launchAtLogin)
        return HStack(spacing: 12) {
            Button { ui.draft = EventDraft(row) } label: { EventLabel(row: row).contentShape(Rectangle()) }
                .buttonStyle(.plain).help(row.detailText)
                .accessibilityLabel("\(row.title), \(row.detailText)").accessibilityHint("Edits this reminder")
            Menu { actions(row) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.secondary).fixedSize()
                .accessibilityLabel("Options for \(row.title)")
            SettingsSwitch(row.title, Binding(get: { row.isOn }, set: { on in
                var changed = row
                changed.isOn = on
                reminders.save(changed)
            }))
        }
        .frame(minHeight: 60)
        .contextMenu { actions(row) }
        .padding(.bottom, note == nil ? 0 : 30)
        .overlay(alignment: .bottomLeading) {
            if let note {
                HStack(spacing: 8) {
                    switch note {
                    case .needsLogin:
                        SettingsHint(EventEditor.loginNote)
                        Button("Turn On") { s.setLaunchAtLogin(true) }.accessibilityLabel("Turn on Launch at login")
                    case .missingApp(let name):
                        SettingsHint("\(name) isn’t on this Mac.").lineLimit(1)
                        Button("Choose Another App…") { ui.draft = EventDraft(row) }
                    }
                }.buttonStyle(.link).font(.system(size: 12)).padding(.leading, 36).padding(.bottom, 14)
            }
        }
    }

    @ViewBuilder private func actions(_ row: EventReminder) -> some View {
        Button("Edit…") { ui.draft = EventDraft(row) }
        Button("Try It Now") { reminders.tryNow(row.id) }
        Divider()
        Button("Delete…", role: .destructive) { ui.deleting = row }
        Divider()
        Button(row.lastStartedText(now: Date())) {}.disabled(true)
    }

    /// What keeps a reminder that is on from starting. It gets a second line in the list.
    enum Note: Equatable {
        case needsLogin, missingApp(String)
        @MainActor init?(_ row: EventReminder, launchAtLogin: Bool) {
            guard row.isOn else { return nil }
            if row.trigger == .startsUp && !launchAtLogin { self = .needsLogin }
            else if row.trigger.isMissingApp, let name = row.trigger.appName { self = .missingApp(name) }
            else { return nil }
        }
    }
}

/// A reminder's icon, title and one line about when it starts.
private struct EventLabel: View {
    let row: EventReminder
    var body: some View {
        HStack(spacing: 12) {
            EventIcon(trigger: row.trigger).frame(width: 24).opacity(row.isOn ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 4) {
                TimerTitle(row.title).fontWeight(.medium).lineLimit(1).foregroundStyle(row.isOn ? .primary : .secondary)
                // The days and hours show if there's room. The help tag always has them.
                ViewThatFits(in: .horizontal) {
                    Text(row.detailText)
                    Text(row.shortDetailText)
                }.font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }
}

private extension EventReminder {
    /// In the order it happens: the event, what holds it back, the alert.
    var detailText: String { Self.line([triggerText, conditionsText, timingText, frequencyText]) }
    var shortDetailText: String { Self.line([triggerText, timingText, frequencyText]) }
    private static func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: "  ·  ") }
}

struct EventIcon: View {
    let trigger: EventReminder.Trigger

    static func app(_ id: String, size: CGFloat) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return sized(NSWorkspace.shared.icon(forFile: url.path), size)
    }
    /// Menus draw an image at its own size.
    static func sized(_ icon: NSImage?, _ size: CGFloat) -> NSImage? {
        guard let icon = icon?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: size, height: size)
        return icon
    }

    var body: some View {
        Group {
            switch trigger {
            case .opensApp(let id, _), .quitsApp(let id, _):
                if let icon = Self.app(id, size: 24) { Image(nsImage: icon) } else { Image(systemName: "app.dashed") }
            case .startsUp: Image(systemName: "power")
            case .wakes: Image(systemName: "sunrise")
            case .unlocks: Image(systemName: "lock.open")
            case .comesBack: Image(systemName: "cup.and.saucer")
            case .connectsDisplay: Image(systemName: "display")
            case .plugsIn: Image(systemName: "powerplug")
            }
        }.font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}
