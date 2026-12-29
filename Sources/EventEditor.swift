import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the add and edit sheet holds until it's saved.
@MainActor final class EventDraft: ObservableObject, Identifiable {
    enum When: String, CaseIterable {
        case app = "I open an app", startsUp = "I turn on this Mac", wakes = "This Mac wakes up", unlocks = "I unlock this Mac"
    }
    struct App: Hashable { let id: String, name: String }

    /// The saved reminder being edited, if there is one.
    let original: EventReminder?
    /// The same for every try, so a second Return while the sheet closes can't add it twice.
    private let newID = UUID()
    @Published var title = ""
    /// Changing the side of a field that is being edited ends the editing, so this waits for the focus to leave.
    @Published private(set) var titleOnRight = false
    @Published var when = When.app { didSet { if !pickedFrequency { frequency = Self.usualFrequency(when) } } }
    @Published private(set) var app: App?
    @Published private(set) var appNote: String?
    /// The file panel is open, so the pop-up shows its last item until there's an answer.
    @Published private(set) var browsing = false
    @Published var waits = false
    @Published var time = "30"
    @Published private(set) var frequency = EventDraft.usualFrequency(.app)
    /// Open now, by name.
    @Published private(set) var running: [App] = []
    /// The switch stays in the sheet once it was offered.
    @Published private(set) var offersLogin = false
    /// Why Launch at login didn't change when it was pressed here.
    @Published private(set) var loginNote: String?
    @Published private(set) var couldNotSave = false
    /// Until then the choice follows the event.
    private var pickedFrequency = false

    init() {
        original = nil
        findRunningApps()
    }

    /// Fills the sheet in. `isNew`: nothing is saved yet, so Save adds it.
    init(_ row: EventReminder, isNew: Bool = false) {
        original = isNew ? nil : row
        findRunningApps()
        title = row.title
        switch row.trigger {
        case .opensApp(let id, let name): when = .app; app = App(id: id, name: name)
        case .startsUp: when = .startsUp
        case .wakes: when = .wakes
        case .unlocks: when = .unlocks
        }
        waits = row.delay > 0
        if waits { time = Self.typed(row.delay) }
        frequency = row.frequency
        pickedFrequency = !isNew
        titleOnRight = EntryText.readsRightToLeft(title)
    }

    /// The way the hint under the field teaches it.
    private static func typed(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        return h == 0 ? "\(m)" : m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    func settleTitleSide() { titleOnRight = EntryText.readsRightToLeft(title) }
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

    private var row: EventReminder? {
        guard hasTitle, let trigger, let delay else { return nil }
        var row = original ?? EventReminder(id: newID, title: title, trigger: trigger)
        row.title = title; row.trigger = trigger; row.delay = delay; row.frequency = frequency
        return row
    }

    var hasTitle: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// What it still needs. A time that can't be read says so beside its field.
    var missing: String? {
        if !hasTitle { return "Write what it should say." }
        return trigger == nil ? "Choose an app." : nil
    }
    var canSave: Bool { row != nil }
    /// Something was changed or tried, so it's time to say what's missing.
    @Published var touched = false

    func save(to reminders: EventReminders) -> Bool {
        guard let row else { return false }
        couldNotSave = !reminders.save(row)
        if couldNotSave, let error = reminders.error { Self.announce(error) }
        return !couldNotSave
    }

    /// The message was about a reminder that is given up now. One about reminders that still wait to be written stays.
    func giveUp(_ reminders: EventReminders) {
        if couldNotSave && !reminders.unsaved { reminders.error = nil }
    }

    /// VoiceOver says it even while the focus moves.
    private static func announce(_ text: String) {
        var text = AttributedString(text)
        text.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(text).post()
    }
    static let timeHint = "From 1 minute to 23h 59m, like 45 or 1h 30m."
    func announceMissing() {
        if let text = missing ?? (delay == nil ? Self.timeHint : nil) { Self.announce(text) }
    }

    /// For a screenshot.
    func failToSave() { couldNotSave = true }

    /// What the person can change here.
    var choicesMade: [String] { [title, when.rawValue, app?.id ?? "", String(waits), time, frequency.rawValue] }
    private var appIsGone: Bool { app.map { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) == nil } ?? false }
    var hintIsProblem: Bool { when == .app && (appNote != nil || appIsGone) || when == .startsUp && loginNote != nil }

    /// What the chosen event needs explained, or what's wrong with it.
    func hint(launchesAtLogin: Bool) -> String {
        switch when {
        case .app:
            if let appNote { return appNote }
            if let app, appIsGone { return "\(EntryText.isolated(app.name)) isn’t on this Mac. Choose another app, or install it again." }
            guard let app, running.contains(where: { $0.id == app.id }) else { return "Counts when the app opens, not when you switch to it." }
            return "\(EntryText.isolated(app.name)) is open now, so this starts the next time you open it. Closing its window isn’t enough: quit it with ⌘Q."
        case .startsUp:
            return loginNote ?? "Only after a shutdown or restart\(launchesAtLogin ? "" : ", and only if Tockpin launches at login"). For opening the lid, choose “\(When.wakes.rawValue)”."
        case .wakes: return "Opening the lid counts, and so does the screen turning back on. If this Mac is locked, it counts once you unlock it."
        case .unlocks: return "Every unlock counts, even after a short break."
        }
    }

    // MARK: Launch at login

    func offerLogin() { offersLogin = true }

    /// Keeps what the switch has to say here, and leaves an older message where it was.
    func setLaunchAtLogin(_ on: Bool, _ s: TimerState) {
        let before = s.error
        s.error = nil
        s.setLaunchAtLogin(on)
        loginNote = s.launchAtLogin == on ? nil : s.error
        s.error = before
        if let loginNote { Self.announce(loginNote) }
    }

    // MARK: Choosing an app

    /// The one chosen earlier may not be open now.
    var choices: [App] {
        guard let app, !running.contains(where: { $0.id == app.id }) else { return running }
        return Self.sorted(running + [app])
    }

    /// The Finder never quits, so opening it can't start anything.
    func findRunningApps() {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0 != .current && $0.bundleIdentifier != "com.apple.finder" }
            .compactMap { app in app.bundleIdentifier.flatMap { id in app.localizedName.map { App(id: id, name: $0) } } }
        // Two copies of an app share one row.
        running = Self.sorted(Array(Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values))
    }
    private static func sorted(_ apps: [App]) -> [App] {
        apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func choose(id: String?, name: String) {
        guard let id else { return refuse("macOS can’t identify \(EntryText.isolated(name)), so Tockpin can’t tell when it opens. Choose another app.") }
        guard id != Bundle.main.bundleIdentifier else { return refuse("Tockpin can’t wait for itself. Choose another app.") }
        app = App(id: id, name: name)
        appNote = nil
    }

    private func refuse(_ note: String) { appNote = note; Self.announce(note) }

    func browse() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose the app that starts this reminder."
        panel.prompt = "Choose"
        browsing = true
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.browsing = false
            guard response == .OK, let url = panel.url else { return }
            var name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            self?.choose(id: Bundle(url: url)?.bundleIdentifier, name: name)
        }
        if let sheet = NSApp.keyWindow { panel.beginSheetModal(for: sheet, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }
}

struct EventEditor: View {
    @ObservedObject var draft: EventDraft
    @ObservedObject var reminders: EventReminders
    let s: TimerState
    let launchAtLogin: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Field { case title, time }
    @FocusState private var focus: Field?
    /// Every control on the right starts and ends on the same lines.
    private static let column: CGFloat = 200
    private static let otherApp = "other"

    /// How long the sheet takes to grow or shrink. Nil when the person turned motion off.
    private var motion: Double? { s.animateWidget && !reduceMotion ? 0.18 : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(draft.original == nil ? "New Reminder" : "Edit Reminder").font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader).padding(.bottom, 16)
            Text("What should it say?").padding(.bottom, 7).accessibilityHidden(true)
            title.padding(.bottom, 4)
            group {
                line("When") {
                    Picker("When", selection: $draft.when) {
                        ForEach(EventDraft.When.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().fillsWidth()
                }
                SmoothHeight(duration: motion) {
                    VStack(alignment: .leading, spacing: 12) {
                        if draft.when == .app { line("App") { chooser }.transition(fade) }
                        if draft.when == .startsUp && (draft.offersLogin || !launchAtLogin) {
                            line("Launch at login") {
                                SettingsSwitch("Launch at login", Binding(get: { launchAtLogin }, set: { draft.setLaunchAtLogin($0, s) }))
                            }.transition(fade)
                        }
                        hint(draft.hint(launchesAtLogin: launchAtLogin), isProblem: draft.hintIsProblem)
                    }.padding(.top, 12)
                }
            }
            SettingsRule()
            group {
                line("Alert") {
                    ChoiceStrip("Alert", $draft.waits, [("Right away", false), ("Later", true)], width: Self.column)
                }
                SmoothHeight(duration: motion) {
                    VStack(alignment: .leading, spacing: 12) {
                        if draft.waits {
                            line("How long after") { time }.padding(.top, 12).transition(fade)
                            hint(EventDraft.timeHint, isProblem: draft.delay == nil).transition(fade)
                        }
                    }
                }
            }
            SettingsRule()
            group {
                line("How often") {
                    ChoiceStrip("How often", Binding(get: { draft.frequency }, set: draft.pick),
                                [("Every time", .everyTime), ("Once a day", .oncePerDay)], width: Self.column)
                }.help("Once a day counts only the first time each day")
            }
            if draft.couldNotSave, let error = reminders.error {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                    Text(error).fixedSize(horizontal: false, vertical: true)
                }.font(.system(size: 12)).padding(.top, 4).padding(.bottom, 4)
            }
            HStack(spacing: 8) {
                SettingsHint(draft.touched ? draft.missing ?? "" : "")
                Spacer(minLength: 8)
                Button("Cancel", role: .cancel) { draft.giveUp(reminders); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(!draft.canSave)
            }.padding(.top, 10)
        }
        .font(.system(size: 13))
        .padding(20).frame(width: 420)
        .tint(Color.tockpinBlue)
        .onAppear { focus = .title; if !launchAtLogin { draft.offerLogin() } }
        .onChange(of: focus) { old, _ in if old == .title { draft.settleTitleSide(); draft.touched = true } }
        .onChange(of: draft.choicesMade) { _, _ in draft.touched = true }
        .onChange(of: draft.waits) { _, waits in if waits { focus = .time } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in draft.findRunningApps() }
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content).padding(.vertical, 12)
    }
    private var fade: AnyTransition { motion.map { .opacity.animation(.easeOut(duration: $0)) } ?? .identity }
    private func line<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        SettingsRow(title, height: 24) { content().frame(width: Self.column, alignment: .trailing) }
    }

    private func hint(_ text: String, isProblem: Bool) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(isProblem ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.top, -5)
    }

    private func save() { if draft.save(to: reminders) { dismiss() } }
    /// A field keeps its Return from the Save button. While Save is off, it goes to what that's waiting for.
    private func submit() {
        if draft.canSave { return save() }
        draft.touched = true
        draft.announceMissing()
        if !draft.hasTitle { focus = .title } else if draft.delay == nil { focus = .time }
    }

    private var title: some View {
        TextField("What should it say?", text: Binding(get: { draft.title }, set: { typed in
            draft.title = EntryText.oneLine(typed)
            correctEditor(.title, showing: typed)
        }), prompt: Text("Review messages"))
            .multilineTextAlignment(draft.titleOnRight ? .trailing : .leading)
            .modifier(EventField(editing: focus == .title))
            .focused($focus, equals: .title)
            .onSubmit(submit)
    }

    /// As wide as the choice above it that brings it up.
    private var time: some View {
        HStack(spacing: 6) {
            TextField("How long after, in minutes", text: Binding(get: { draft.time }, set: { typed in
                let time = EntryText.time(typed)
                if Due.allowsPartial(time), !time.contains(":") { draft.time = time }
                correctEditor(.time, showing: typed)
            }))
            .multilineTextAlignment(.center).monospacedDigit()
            .modifier(EventField(editing: focus == .time, isWrong: draft.delay == nil))
            .focused($focus, equals: .time)
            .accessibilityHint(EventDraft.timeHint)
            .onSubmit(submit)
            Text("min").opacity(draft.time.allSatisfy(\.isNumber) ? 1 : 0).accessibilityHidden(true)
        }.frame(width: (Self.column - 1) / 2)
    }

    /// SwiftUI keeps showing what was typed when the binding stores something else.
    private func correctEditor(_ field: Field, showing typed: String) {
        DispatchQueue.main.async {
            let text = field == .time ? draft.time : draft.title
            guard focus == field, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                  !editor.hasMarkedText(), editor.string == typed else { return }
            if field == .title {
                let rightToLeft = EntryText.readsRightToLeft(text)
                if rightToLeft != (editor.alignment == .right) { editor.alignment = rightToLeft ? .right : .left }
            }
            guard editor.string != text else { return }
            let afterCaret = (editor.string as NSString).length - NSMaxRange(editor.selectedRange())
            editor.string = text
            editor.setSelectedRange(NSRange(location: max(0, (text as NSString).length - afterCaret), length: 0))
        }
    }

    private var chooser: some View {
        Picker("App", selection: Binding(get: { draft.browsing ? Self.otherApp : draft.app?.id ?? "" }, set: { id in
            if id == Self.otherApp { draft.browse() }
            else if let app = draft.choices.first(where: { $0.id == id }) { draft.choose(id: app.id, name: app.name) }
        })) {
            if draft.app == nil {
                Text("Choose an App").tag("")
                Divider()
            }
            ForEach(draft.choices, id: \.id) { app in
                Label { Text(app.name) } icon: { if let icon = EventIcon.app(app.id, size: 16) { Image(nsImage: icon) } }.tag(app.id)
            }
            Divider()
            Text("Choose Another App…").tag(Self.otherApp)
        }.labelsHidden().labelStyle(.titleAndIcon).fillsWidth()
    }
}

private extension View {
    /// Pop-up buttons hug their title from macOS 26 on.
    @ViewBuilder func fillsWidth() -> some View {
        if #available(macOS 26.0, *) { buttonSizing(.flexible) } else { self }
    }
}

/// Slides what's below when its content gets taller or shorter. A sheet takes its final size at the start of a
/// SwiftUI animation, so the height goes there in steps the sheet can follow.
private struct SmoothHeight<Content: View>: View {
    let duration: Double?
    @ViewBuilder let content: Content
    @StateObject private var steps = HeightSteps()

    var body: some View {
        content.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { steps.go(to: $0, over: duration) }
            .frame(height: steps.height, alignment: .top)
            .clipShape(Rectangle().inset(by: -3))
    }
}

@MainActor private final class HeightSteps: ObservableObject {
    /// Nil until the content has been measured.
    @Published private(set) var height: CGFloat?
    private var timer: Timer?

    func go(to target: CGFloat, over duration: Double?) {
        timer?.invalidate()
        guard let from = height, let duration, from != target else { height = target; return }
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
                // Whole points keep the text sharp on the way.
                self.height = t == 1 ? target : (from + (target - from) * t * t * (3 - 2 * t)).rounded()
                if t == 1 { timer.invalidate() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// The quick timers' field, for a sheet.
private struct EventField: ViewModifier {
    let editing: Bool
    var isWrong = false
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.horizontal, 8).frame(minHeight: 24)
            .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isWrong ? Color.red : editing ? Color.tockpinBlue : Color.primary.opacity(contrast == .increased ? 0.6 : 0.08))
            }
    }
}
