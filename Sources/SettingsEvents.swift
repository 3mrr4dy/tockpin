import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the add and edit sheet holds until it's saved.
@MainActor final class EventDraft: ObservableObject, Identifiable {
    enum When: String, CaseIterable {
        case app = "I open an app", startsUp = "I turn on this Mac", wakes = "This Mac wakes up", unlocks = "I unlock this Mac"
    }
    struct App: Equatable { let id: String, name: String }

    let original: EventReminder?
    @Published var title = ""
    @Published var when = When.app { didSet { if !pickedFrequency { frequency = Self.usualFrequency(when) } } }
    @Published var app: App?
    @Published var appNote: String?
    @Published var waits = false
    @Published var time = "30"
    @Published private(set) var frequency = EventDraft.usualFrequency(.app)
    @Published private(set) var running: [NSRunningApplication] = []
    /// The switch stays in the sheet once it's on.
    @Published var offeredLogin = false
    /// Until then the choice follows the event.
    private var pickedFrequency = false

    init(_ row: EventReminder? = nil) {
        original = row
        findRunningApps()
        guard let row else { return }
        title = row.title
        switch row.trigger {
        case .opensApp(let id, let name): when = .app; app = App(id: id, name: name)
        case .startsUp: when = .startsUp
        case .wakes: when = .wakes
        case .unlocks: when = .unlocks
        }
        waits = row.delay > 0
        if waits { time = row.delay < 1000 ? String(row.delay) : "\(row.delay / 60)h \(row.delay % 60)m" }
        pick(row.frequency)
    }

    func pick(_ value: EventReminder.Frequency) { frequency = value; pickedFrequency = true }
    private static func usualFrequency(_ when: When) -> EventReminder.Frequency {
        switch when {
        case .app: EventReminder.defaultFrequency(for: .opensApp(id: "", name: ""))
        case .startsUp: EventReminder.defaultFrequency(for: .startsUp)
        case .wakes: EventReminder.defaultFrequency(for: .wakes)
        case .unlocks: EventReminder.defaultFrequency(for: .unlocks)
        }
    }

    private var trigger: EventReminder.Trigger? {
        switch when {
        case .app: app.map { .opensApp(id: $0.id, name: $0.name) }
        case .startsUp: .startsUp
        case .wakes: .wakes
        case .unlocks: .unlocks
        }
    }

    /// Whole minutes, from anything the widget's entry reads as a length of time.
    var delay: Int? {
        guard waits else { return 0 }
        guard !time.contains(where: { ":ap".contains($0) }) else { return nil }
        let now = Date(timeIntervalSinceReferenceDate: 0)
        guard let seconds = Due.parse(time, now: now)?.timeIntervalSince(now), seconds >= 60,
              seconds.truncatingRemainder(dividingBy: 60) == 0, Int(seconds / 60) <= EventReminder.maxDelay else { return nil }
        return Int(seconds / 60)
    }

    var row: EventReminder? {
        let title = EntryText.oneLine(title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let trigger, let delay else { return nil }
        var row = original ?? EventReminder(title: title, trigger: trigger)
        // A new event may still start it today.
        if row.trigger != trigger { row.lastStarted = nil }
        row.title = title; row.trigger = trigger; row.delay = delay; row.frequency = frequency
        return row
    }

    /// Why it can't be saved yet.
    var missing: String? {
        if delay == nil { return "Enter 1 minute to 24 hours, like 30 or 1h 30m." }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write what it should say." }
        return trigger == nil ? "Choose an app." : nil
    }

    // MARK: Choosing an app

    /// The Finder never quits, so opening it can't start anything.
    func findRunningApps() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.localizedName != nil && $0 != .current && $0.bundleIdentifier != "com.apple.finder" }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    func choose(id: String?, name: String) {
        guard let id else { appNote = "macOS can’t identify \(name), so Tockpin can’t tell when it opens. Choose another app."; return }
        guard id != Bundle.main.bundleIdentifier else { appNote = "Tockpin can’t wait for itself. Choose another app."; return }
        app = App(id: id, name: name)
        appNote = nil
    }

    func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose the app that starts this reminder."
        panel.prompt = "Choose"
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            self?.choose(id: Bundle(url: url)?.bundleIdentifier, name: name)
        }
        if let sheet = NSApp.keyWindow { panel.beginSheetModal(for: sheet, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }
}

@MainActor final class EventsUI: ObservableObject {
    @Published var draft: EventDraft?
    @Published var deleting: EventReminder?
    /// A screenshot scene opens the page with this sheet.
    static var fixture: EventDraft?
    init() { draft = Self.fixture }
}

private let loginNote = "Tockpin has to launch at login for this."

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
                SettingsHint("When you open an app, or when you turn on, wake or unlock this Mac.").padding(.top, 4).padding(.bottom, 7)
                if reminders.rows.isEmpty {
                    Text("For example, “Review messages” half an hour after you turn on this Mac.")
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 14)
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
            EventEditor(draft: draft, s: s, launchAtLogin: launchAtLogin, loginError: loginError) { save($0) }
        }
        .alert("Delete “\(ui.deleting?.title ?? "")”?", isPresented: Binding(get: { ui.deleting != nil }, set: { if !$0 { ui.deleting = nil } }),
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

    /// It may have started a timer while the sheet was open.
    private func save(_ edited: EventReminder) {
        var row = edited
        if let current = reminders.rows.first(where: { $0.id == row.id }) {
            row.isOn = current.isOn
            row.lastTimer = current.lastTimer
            if row.trigger == current.trigger { row.lastStarted = current.lastStarted }
        }
        reminders.save(row)
    }

    private func reminder(_ row: EventReminder) -> some View {
        let detail = [row.triggerText, row.timingText, row.frequencyText].joined(separator: "  ·  ")
        return HStack(spacing: 12) {
            Button { ui.draft = EventDraft(row) } label: {
                HStack(spacing: 12) {
                    EventIcon(trigger: row.trigger).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        TimerTitle(row.title).fontWeight(.medium).lineLimit(1)
                        Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.opacity(row.isOn ? 1 : 0.55).contentShape(Rectangle())
            }.buttonStyle(.plain).help(detail)
             .accessibilityLabel("\(row.title), \(detail)").accessibilityHint("Edits this reminder")
            Menu {
                Button("Edit…") { ui.draft = EventDraft(row) }
                Button("Delete…", role: .destructive) { ui.deleting = row }
            } label: { RoundedIcon(.more, size: 15) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Options for \(row.title)")
            SettingsSwitch(row.title, Binding(get: { row.isOn }, set: { on in
                var changed = row
                changed.isOn = on
                reminders.save(changed)
            }))
        }
        .frame(minHeight: 60)
        .contextMenu {
            Button("Edit…") { ui.draft = EventDraft(row) }
            Button("Delete…", role: .destructive) { ui.deleting = row }
        }
        .padding(.bottom, needsLogin(row) ? 30 : 0)
        .overlay(alignment: .bottomLeading) {
            if needsLogin(row) {
                HStack(spacing: 8) {
                    SettingsHint(loginNote)
                    Button("Turn On") { s.setLaunchAtLogin(true) }.buttonStyle(.link).font(.system(size: 12))
                        .accessibilityLabel("Turn on Launch at login")
                }.padding(.leading, 36).padding(.bottom, 14)
            }
        }
    }

    private func needsLogin(_ row: EventReminder) -> Bool { row.trigger == .startsUp && row.isOn && !launchAtLogin }
}

private struct EventIcon: View {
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
            case .opensApp(let id, _):
                if let icon = Self.app(id, size: 24) { Image(nsImage: icon) } else { Image(systemName: "app.dashed") }
            case .startsUp: Image(systemName: "power")
            case .wakes: Image(systemName: "sunrise")
            case .unlocks: Image(systemName: "lock.open")
            }
        }.font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

private struct EventEditor: View {
    @ObservedObject var draft: EventDraft
    let s: TimerState
    let launchAtLogin: Bool
    let loginError: String?
    let save: (EventReminder) -> Void
    @Environment(\.dismiss) private var dismiss
    private enum Field { case title, time }
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(draft.original == nil ? "New Reminder" : "Edit Reminder").font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader).padding(.bottom, 16)
            Text("What should it say?").padding(.bottom, 7).accessibilityHidden(true)
            TextField("What should it say?", text: Binding(get: { draft.title }, set: { draft.title = EntryText.oneLine($0) }),
                      prompt: Text("Review messages"))
                .environment(\.layoutDirection, EntryText.readsRightToLeft(draft.title) ? .rightToLeft : .leftToRight)
                .modifier(EventField(editing: focus == .title))
                .focused($focus, equals: .title)
                .padding(.bottom, 12)
            SettingsRow("When") {
                Picker("When", selection: $draft.when) {
                    ForEach(EventDraft.When.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
            }
            event
            SettingsRule()
            SettingsRow("Alert") {
                ChoiceStrip("Alert", $draft.waits, [("Right away", false), ("After", true)], width: 180)
            }
            if draft.waits {
                SettingsRow("How long after", height: 36) {
                    TextField("How long after, in minutes", text: Binding(get: { draft.time }, set: { typed in
                        let time = EntryText.time(typed)
                        if Due.allowsPartial(time), !time.contains(":") { draft.time = time }
                    }))
                    .multilineTextAlignment(.center).monospacedDigit()
                    .modifier(EventField(editing: focus == .time)).frame(width: 76)
                    .focused($focus, equals: .time)
                    if draft.time.allSatisfy(\.isNumber) { Text("min").accessibilityHidden(true) }
                }.padding(.bottom, 8)
            }
            SettingsRule()
            SettingsRow("How often") {
                ChoiceStrip("How often", Binding(get: { draft.frequency }, set: draft.pick),
                            [("Every time", .everyTime), ("Once a day", .oncePerDay)], width: 180)
            }
            HStack(spacing: 8) {
                SettingsHint(draft.missing ?? "")
                Spacer(minLength: 8)
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let row = draft.row else { return }
                    save(row)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(draft.row == nil)
            }.padding(.top, 14)
        }
        .font(.system(size: 13))
        .padding(20).frame(width: 420)
        .tint(Color.tockpinBlue)
        .onAppear { focus = .title; draft.offeredLogin = !launchAtLogin }
        .onChange(of: draft.waits) { _, waits in if waits { focus = .time } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in draft.findRunningApps() }
    }

    /// What the chosen event needs, or needs explaining.
    @ViewBuilder private var event: some View {
        switch draft.when {
        case .app:
            SettingsRow("App", height: 30) { chooser }
            SettingsHint(draft.appNote ?? "Counts when the app starts, not when you switch to it.").padding(.top, 5).padding(.bottom, 14)
        case .startsUp:
            if draft.offeredLogin || !launchAtLogin {
                SettingsRow("Launch at login", height: 30) {
                    SettingsSwitch("Launch at login", Binding(get: { launchAtLogin }, set: s.setLaunchAtLogin))
                }
                SettingsHint(launchAtLogin ? loginNote : loginError ?? loginNote).padding(.top, 5).padding(.bottom, 14)
            }
        case .wakes:
            SettingsHint("If it wakes up locked, it counts from when you unlock it.").padding(.bottom, 14)
        case .unlocks: EmptyView()
        }
    }

    private var chooser: some View {
        Menu {
            ForEach(draft.running, id: \.processIdentifier) { app in
                Button { draft.choose(id: app.bundleIdentifier, name: app.localizedName ?? "") } label: {
                    if let icon = EventIcon.sized(app.icon, 16) { Image(nsImage: icon) }
                    Text(app.localizedName ?? "")
                }
            }
            Divider()
            Button("Choose Another App…") { draft.browse() }
        } label: {
            if let app = draft.app {
                if let icon = EventIcon.app(app.id, size: 16) { Image(nsImage: icon) }
                Text(app.name)
            } else { Text("Choose an App") }
        }.fixedSize().accessibilityLabel("App").accessibilityValue(draft.app?.name ?? "None")
    }
}

/// The quick timers' field, for a sheet.
private struct EventField: ViewModifier {
    let editing: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 27)
            .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(editing ? Color.tockpinBlue : Color.primary.opacity(0.08)) }
    }
}
