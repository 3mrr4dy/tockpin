import AppKit
import UniformTypeIdentifiers

/// What the add and edit sheet holds until it's saved.
@MainActor final class EventDraft: ObservableObject, Identifiable {
    enum When: String, CaseIterable {
        case opensApp = "I open an app", quitsApp = "I quit an app"
        case startsUp = "I turn on this Mac", wakes = "This Mac wakes up", unlocks = "I unlock this Mac", comesBack = "I come back after a break"
        case connectsDisplay = "I connect a display", plugsIn = "I plug in the charger"

        static let groups: [[When]] = [[.opensApp, .quitsApp], [.startsUp, .wakes, .unlocks, .comesBack], [.connectsDisplay, .plugsIn]]
        var needsApp: Bool { self == .opensApp || self == .quitsApp }

        init(_ trigger: EventReminder.Trigger) {
            switch trigger {
            case .opensApp: self = .opensApp
            case .quitsApp: self = .quitsApp
            case .startsUp: self = .startsUp
            case .wakes: self = .wakes
            case .unlocks: self = .unlocks
            case .comesBack: self = .comesBack
            case .connectsDisplay: self = .connectsDisplay
            case .plugsIn: self = .plugsIn
            }
        }
        func trigger(_ app: App) -> EventReminder.Trigger {
            switch self {
            case .opensApp: .opensApp(id: app.id, name: app.name)
            case .quitsApp: .quitsApp(id: app.id, name: app.name)
            case .startsUp: .startsUp
            case .wakes: .wakes
            case .unlocks: .unlocks
            case .comesBack: .comesBack
            case .connectsDisplay: .connectsDisplay
            case .plugsIn: .plugsIn
            }
        }
        var usualFrequency: EventReminder.Frequency { EventReminder.defaultFrequency(for: trigger(App(id: "", name: ""))) }
    }
    struct App: Equatable { let id: String, name: String }

    static let everyDay = Set(1...7)
    static let awayLengths = [EventReminder.shortestBreak, 10, 15, 30, 60, 120]

    let original: EventReminder?
    @Published var title = ""
    /// Changing the side of a field that is being edited ends the editing, so this waits for the focus to leave.
    @Published private(set) var titleOnRight = false
    @Published var when = When.opensApp { didSet { if !pickedFrequency { frequency = when.usualFrequency } } }
    @Published var app: App?
    @Published var appNote: String?
    @Published var breakLength = EventReminder.usualBreak
    @Published var waits = false
    @Published var time = "30"
    @Published private(set) var frequency = When.opensApp.usualFrequency
    @Published private(set) var running: [NSRunningApplication] = []
    // More options
    @Published var showsMore = false
    @Published var days = everyDay
    @Published var limitsHours = false
    @Published var hours = EventReminder.Hours(from: 9 * 60, to: 17 * 60)
    @Published var kind = Kind.reminder
    @Published var cancelsOnQuit = false
    /// For waking and unlocking. Nil is any length.
    @Published var awayLength: Int?
    /// The switch stays in the sheet once it's on.
    @Published var offeredLogin = false
    @Published var couldNotSave = false
    /// Until then the choice follows the event.
    private var pickedFrequency = false

    init(_ row: EventReminder? = nil) {
        original = row
        findRunningApps()
        guard let row else { return }
        title = row.title
        when = When(row.trigger)
        if let id = row.trigger.appID, let name = row.trigger.appName {
            app = App(id: id, name: name)
            if row.trigger.isMissingApp { appNote = "\(name) isn’t on this Mac. Choose another app." }
        }
        waits = row.delay > 0
        if waits { time = row.delay < 1000 ? String(row.delay) : "\(row.delay / 60)h \(row.delay % 60)m" }
        pick(row.frequency)
        if let days = row.days { self.days = days }
        if let hours = row.hours { self.hours = hours; limitsHours = true }
        kind = row.kind
        cancelsOnQuit = row.cancelsOnQuit == true
        if when == .comesBack { breakLength = row.minAway ?? breakLength } else { awayLength = row.minAway }
        showsMore = days != Self.everyDay || limitsHours || (waits && kind == .task) || offersCancel && cancelsOnQuit || offersAway && awayLength != nil
    }

    func settleTitleSide() { titleOnRight = EntryText.readsRightToLeft(title) }
    func pick(_ value: EventReminder.Frequency) { frequency = value; pickedFrequency = true }

    var offersCancel: Bool { when == .opensApp && waits }
    var offersAway: Bool { when == .wakes || when == .unlocks }

    /// Whole minutes, from anything the widget's entry reads as a length of time.
    var delay: Int? {
        guard waits else { return 0 }
        guard !time.contains(where: { ":ap".contains($0) }) else { return nil }
        let now = Date(timeIntervalSinceReferenceDate: 0)
        guard let seconds = Due.parse(time, now: now)?.timeIntervalSince(now), seconds >= 60,
              seconds.truncatingRemainder(dividingBy: 60) == 0, Int(seconds / 60) <= EventReminder.maxDelay else { return nil }
        return Int(seconds / 60)
    }

    /// What isn't offered for the chosen event isn't saved with it.
    var row: EventReminder? {
        guard missing == nil, let delay else { return nil }
        let trigger = when.trigger(app ?? App(id: "", name: ""))
        var row = original ?? EventReminder(title: title, trigger: trigger)
        row.title = title; row.trigger = trigger; row.delay = delay; row.frequency = frequency
        row.days = days == Self.everyDay ? nil : days
        row.hours = limitsHours ? hours : nil
        row.kind = waits ? kind : .reminder
        row.cancelsOnQuit = offersCancel && cancelsOnQuit ? true : nil
        row.minAway = when == .comesBack ? breakLength : offersAway ? awayLength : nil
        return row
    }

    /// Why it can't be saved yet.
    var missing: String? {
        if delay == nil { return "Enter whole minutes under 24 hours, like 30 or 1h 30m." }
        if days.isEmpty { return "Choose at least one day." }
        if limitsHours && hours.from == hours.to { return "Choose two different times." }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write what it should say." }
        return when.needsApp && app == nil ? "Choose an app." : nil
    }

    // MARK: Choosing an app

    /// The Finder never quits, so opening it can't start anything.
    func findRunningApps() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.localizedName != nil && $0 != .current && $0.bundleIdentifier != "com.apple.finder" }
            .sorted { ($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending }
    }

    func choose(id: String?, name: String) {
        guard let id else { appNote = "macOS can’t identify \(name), so Tockpin can’t tell when it opens or quits. Choose another app."; return }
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

extension EventReminder.Trigger {
    var appID: String? {
        switch self {
        case .opensApp(let id, _), .quitsApp(let id, _): id
        default: nil
        }
    }
    var appName: String? {
        switch self {
        case .opensApp(_, let name), .quitsApp(_, let name): name
        default: nil
        }
    }
    /// Its app was removed from this Mac.
    @MainActor var isMissingApp: Bool {
        appID.map { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) == nil } ?? false
    }
}
