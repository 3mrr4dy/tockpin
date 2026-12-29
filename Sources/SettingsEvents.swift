import AppKit
import Combine
import SwiftUI

/// What the Automatic tab shows over its list. Shared, because the menu-bar menu opens a reminder here too.
@MainActor final class EventsUI: ObservableObject {
    static let shared = EventsUI()
    @Published var draft: EventDraft?
    @Published var deleting: EventReminder?
    /// How tall the page would like to be, once it has been laid out.
    var pageHeight: CGFloat?
    /// The window follows the page when it opens, and when a reminder needs more room.
    enum Fit { case exactly, growing }
    var fit: Fit?
}

/// The Automatic tab.
struct EventSettings: View {
    @ObservedObject private var ui = EventsUI.shared
    @ObservedObject var reminders: EventReminders
    let s: TimerState
    let app: Desktop
    let launchAtLogin: Bool
    /// The states below the reminders are as of this moment.
    @State private var now = Date()

    @State private var pointedAt: UUID?
    /// How tall the list is. The button follows it, and stays in sight when the list is taller than the window.
    @State private var listHeight: CGFloat?

    private static let suggestions = [
        (EventReminder(title: "Review messages", trigger: .startsUp, delay: 30), "30 min after I turn on this Mac"),
        (EventReminder(title: "Stand up and stretch", trigger: .unlocks, delay: 50), "50 min after I unlock this Mac"),
        (EventReminder(title: "Close the inbox", trigger: .opensApp(id: "com.apple.mail", name: "Mail"), delay: 20, frequency: .oncePerDay), "20 min after I open Mail")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { list in
                SettingsPage(top: 28, bottom: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Reminders that start by themselves").font(.system(size: 14, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        SettingsHint("When you open an app, or when you turn on, wake or unlock this Mac." +
                                     (reminders.rows.isEmpty ? "\nStart with one of these, or add your own." : ""))
                            .padding(.top, 4).padding(.bottom, 7)
                        if reminders.rows.isEmpty {
                            ForEach(Self.suggestions, id: \.0.id) { suggestion($0, $1) }
                        } else {
                            ForEach(reminders.rows) { row in
                                VStack(spacing: 0) {
                                    if row.id != reminders.rows.first?.id { SettingsRule() }
                                    reminder(row)
                                }
                            }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0; fitWindow(to: $0) }
                }
                .frame(maxHeight: listHeight.map { 28 + $0 })
                .onChange(of: reminders.rows.map(\.id)) { old, new in
                    guard new.count > old.count, let added = new.last else { return }
                    ui.fit = .growing
                    // Once the window has grown and laid the new row out.
                    DispatchQueue.main.async { DispatchQueue.main.async { list.scrollTo(added, anchor: .bottom) } }
                }
            }.layoutPriority(1)
            VStack(alignment: .leading, spacing: 16) {
                SettingsRule().opacity(reminders.rows.isEmpty ? 0 : 1)
                Button("Add Reminder…") { ui.draft = EventDraft() }.frame(height: 24)
            }.font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 35).padding(.bottom, 24)
            Spacer(minLength: 0)
            // One about the open sheet is in the sheet.
            if ui.draft?.couldNotSave != true, let error = reminders.error { SettingsError(text: error) { reminders.error = nil } }
        }
        // Esc can close the sheet without pressing Cancel, so what a cancel does is here.
        .sheet(item: Binding(get: { ui.draft }, set: { draft in
            if draft == nil { ui.draft?.giveUp(reminders) }
            ui.draft = draft
        })) { draft in
            EventEditor(draft: draft, reminders: reminders, s: s, launchAtLogin: launchAtLogin)
        }
        .alert("Delete “\(EntryText.isolated(MenuContent.shortened(ui.deleting?.title ?? "", to: 60)))”?",
               isPresented: Binding(get: { ui.deleting != nil }, set: { if !$0 { ui.deleting = nil } }),
               presenting: ui.deleting) { row in
            Button("Delete", role: .destructive) { reminders.delete(row.id) }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            if case .counting(let due) = reminders.status(of: row, now: now) {
                Text("It won’t start again. The timer it started, due \(EventState.day(due, now)), stops too.")
            } else { Text("It won’t start again.") }
        }
        .onAppear { ui.fit = .exactly; now = Date(); s.checkLaunchAtLogin() }
        // A timer that starts, ends or comes due changes what its row says. The clock alone doesn't.
        .onReceive(s.$timeline.map(\.running).removeDuplicates().receive(on: DispatchQueue.main)) { _ in now = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in now = Date() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            now = Date()
            s.checkLaunchAtLogin()
        }
    }

    private func fitWindow(to content: CGFloat) {
        ui.pageHeight = 83 + 28 + content + 65
        guard let fit = ui.fit else { return }
        ui.fit = nil
        // The window can't change its size while it is laying out this page.
        DispatchQueue.main.async { if s.settingsTab == 7 { app.appWindows.fitSettingsPage(7, onlyGrowing: fit == .growing) } }
    }

    /// Opens the sheet filled in. Nothing is added until Save.
    private func suggestion(_ row: EventReminder, _ words: String) -> some View {
        Button { ui.draft = EventDraft(row, isNew: true) } label: {
            HStack(spacing: 12) {
                EventIcon(trigger: row.trigger).frame(width: 24)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.title).foregroundStyle(Color(nsColor: .linkColor))
                    Text(words).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Opens a new reminder filled in like this")
    }

    private func reminder(_ row: EventReminder) -> some View {
        let state = EventState(row, reminders.status(of: row, now: now), now: now, launchAtLogin: launchAtLogin)
        return HStack(spacing: 12) {
            Button { ui.draft = EventDraft(row) } label: {
                HStack(spacing: 12) {
                    EventIcon(trigger: row.trigger).frame(width: 24).opacity(row.isOn ? 1 : 0.55)
                    VStack(alignment: .leading, spacing: 4) {
                        TimerTitle(row.title).fontWeight(.medium).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(row.isOn ? .primary : .secondary)
                        detail(row, state)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 12).frame(minHeight: 60).contentShape(Rectangle())
            }.buttonStyle(.plain).help(state.tooltip)
             .accessibilityLabel(state.spoken).accessibilityHint("Edits this reminder")
             .overlay(alignment: .bottomLeading) {
                 if state.needsLogin {
                     detail(row, state, link: true).padding(.leading, 36).padding(.bottom, 12)
                 }
             }
            Menu {
                actions(row)
            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle()) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(pointedAt == row.id ? .primary : .secondary).fixedSize()
                .accessibilityLabel("Options for \(row.title)")
            SettingsSwitch(row.title, Binding(get: { row.isOn }, set: { reminders.setOn(row.id, $0) }))
        }
        .onHover { over in if over { pointedAt = row.id } else if pointedAt == row.id { pointedAt = nil } }
        .contextMenu { actions(row) }
    }

    /// The event, then how it's set, or in the same place what it's up to when that matters more.
    /// `link`: only the button at the end, which can't be inside the button that is the row.
    private func detail(_ row: EventReminder, _ state: EventState, link: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(row.triggerText).foregroundStyle(.secondary).truncationMode(.tail)
                Text("  ·  ").foregroundStyle(.secondary).fixedSize()
                Text(state.line).foregroundStyle(state.isProblem ? .primary : .secondary).fixedSize()
            }.opacity(link ? 0 : 1).accessibilityHidden(link)
            if state.needsLogin {
                let label = Text("Turn On").fixedSize().frame(height: 21).contentShape(Rectangle())
                Group {
                    if link { Button { s.setLaunchAtLogin(true) } label: { label }.buttonStyle(.link).accessibilityLabel("Turn on Launch at login") }
                    else { label.hidden() }
                }.padding(.leading, 8).padding(.vertical, -3)
            }
        }.font(.system(size: 12)).lineLimit(1)
    }

    @ViewBuilder private func actions(_ row: EventReminder) -> some View {
        Button("Edit…") { ui.draft = EventDraft(row) }
        Button("Delete…", role: .destructive) { ui.deleting = row }
    }
}

/// What a reminder says about itself in the list.
@MainActor struct EventState {
    /// Follows the event in the row: the settings, or what keeps it from starting, or when it alerts.
    let line: String
    let isProblem: Bool
    let needsLogin: Bool
    /// The row in full, with what it did last.
    let tooltip: String
    let spoken: String

    init(_ row: EventReminder, _ status: EventReminders.Status, now: Date, launchAtLogin: Bool) {
        let timing = "\(row.timingText)  ·  \(row.frequencyText)"
        var app: (name: String, isOpen: Bool)?, problem: String?, progress: String?, rest: String?
        if case .opensApp(let id, let name) = row.trigger {
            app = (EntryText.isolated(name), !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty)
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) == nil { problem = "Not on this Mac" }
        }
        needsLogin = row.isOn && row.trigger == .startsUp && !launchAtLogin
        if needsLogin { problem = "Needs Launch at login" }
        switch status {
        case .neverStarted:
            rest = "Hasn’t started yet." + (row.isOn && app?.isOpen == true ? " \(app?.name ?? "") is open now, so it starts the next time you open it." : "")
        case .counting(let due): progress = "Alerts \(Self.day(due, now))"
        case .waiting(let due): progress = "Waiting for you since \(Self.day(due, now, at: ""))"
        case .doneToday(let date): rest = "Started today \(Self.day(date, now))." + (row.isOn ? " It can start again tomorrow." : "")
        case .last(let date): rest = "Last started \(Self.day(date, now))."
        }
        isProblem = row.isOn && problem != nil
        line = row.isOn ? problem ?? progress ?? timing : timing
        let notes = [row.isOn ? problem.map { $0 + "." } : nil, progress.map { $0 + "." }, rest].compactMap { $0 }
        tooltip = ([row.title, "\(row.triggerText)  ·  \(timing)"] + notes).joined(separator: "\n")
        spoken = ([row.title, row.triggerText, row.timingText, row.frequencyText + "."].joined(separator: ", ") + " " + notes.joined(separator: " "))
            .trimmingCharacters(in: .whitespaces)
    }

    /// "at 9:42 AM", with the day once that isn't today.
    static func day(_ date: Date, _ now: Date, at: String = "at ", calendar: Calendar = .current) -> String {
        let time = at + date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: next) { return "tomorrow " + time }
        return date.formatted(.dateTime.day().month(.abbreviated)) + " " + time
    }
}

struct EventIcon: View {
    let trigger: EventReminder.Trigger

    static func app(_ id: String, size: CGFloat) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let icon = NSWorkspace.shared.icon(forFile: url.path).copy() as? NSImage else { return nil }
        // Menus draw an image at its own size.
        icon.size = NSSize(width: size, height: size)
        return icon
    }

    var body: some View {
        Group {
            switch trigger {
            case .opensApp(let id, _):
                if let icon = Self.app(id, size: 24) { Image(nsImage: icon) } else { Image(systemName: "app.dashed") }
            case .startsUp: Image(systemName: "power")
            case .wakes: Image(systemName: "sunrise")
            case .unlocks: Image(systemName: "lock.open")
            }
        }.font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

extension Desktop {
    /// Opens the Automatic tab, and one reminder's sheet over it.
    func showAutomaticReminders(editing id: UUID? = nil) {
        // Something being edited or asked there stays as it is.
        let isBusy = appWindows.settings?.attachedSheet != nil
        if !isBusy { s.settingsTab = 7 }
        settings()
        guard !isBusy, let row = eventReminders.rows.first(where: { $0.id == id }) else { return }
        DispatchQueue.main.async { EventsUI.shared.draft = EventDraft(row) }
    }
}
