import AppKit
import SwiftUI
import EventKit
import Carbon
import ServiceManagement
import UserNotifications

enum ComposerField: Equatable { case title, duration }

@MainActor final class TimerState: ObservableObject {
    @Published var timeline: Timeline { didSet { readRings() } }
    @Published var now = Date()
    @Published var error: String?
    @Published var mode: Kind
    @Published var sound: Bool { didSet { prefs.set(sound, forKey: "sound") } }
    @Published var fullScreen: Bool { didSet { prefs.set(fullScreen, forKey: "fullScreen") } }
    @Published var sync: Bool { didSet { prefs.set(sync, forKey: "sync") } }
    @Published var pinWidget: Bool { didSet { prefs.set(pinWidget, forKey: "desktopPinned") } }
    @Published var widgetBounce: Bool { didSet { prefs.set(widgetBounce, forKey: "widgetBounce") } }
    @Published var widgetBounceScale: CGFloat = 1
    @Published var showWidget = false
    @Published var statusControlVisible = true
    @Published var statusEntryCondensed = false
    @Published var statusShellOpening = false
    @Published var measuredStatusOpening = false
    @Published var statusOpenProgress: CGFloat = 1
    @Published var statusExitProgress: CGFloat = 0
    @Published var showingSavedPreview = false
    @Published var widgetDensity: WidgetDensity { didSet { prefs.set(widgetDensity.rawValue, forKey: "widgetDensity") } }
    @Published var idleHideSeconds: Int { didSet { prefs.set(idleHideSeconds, forKey: "idleHideSeconds") } }
    @Published var hideWidgetInFullscreen: Bool { didSet { prefs.set(hideWidgetInFullscreen, forKey: "hideWidgetInFullscreen") } }
    @Published var dragSounds: Bool { didSet { prefs.set(dragSounds, forKey: "dragSounds") } }
    @Published var alertClock = AlertCountdown()
    @Published var alertDim: Double { didSet { prefs.set(alertDim, forKey: "alertDim") } }
    var scrubCenterX: CGFloat?
    @Published var tint: String { didSet { prefs.set(tint, forKey: "tint") } }
    @Published var opacity: Double { didSet { prefs.set(opacity, forKey: "opacity") } }
    @Published var defaultMode: Kind { didSet { prefs.set(defaultMode.rawValue, forKey: "kind") } }
    let prefs: UserDefaults
    let url: URL
    let eventStore = EKEventStore()
    var onChange: (() -> Void)?
    @Published var draftTitle = ""
    @Published var draftTime = "1"
    @Published var draftMinutes = 1
    var scrub: DurationScrub?
    @Published var scrubProgress: Double?
    func endScrub() {
        scrub = nil
        scrubProgress = nil
        scrubCenterX = nil
    }
    @Published var composerOpen = false
    @Published var composerControlsVisible = true
    @Published var composerEditing = false
    @Published var composerField: ComposerField?
    @Published var stretchReleasing = false
    var hasDraft: Bool {
        !draftTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draftTime != "1"
    }
    var composerWidth: CGFloat {
        if composerEditing { return QuickGeometry.editorWidth(for: draftTime) }
        return QuickGeometry.composerWidth(progress: scrubProgress ?? Double(draftMinutes), editing: false)
    }
    /// Read many times per frame, so it is worked out when the timers change.
    private(set) var widgetRings: [Entry] = []
    var activeWidgetRings: [Entry] { widgetRings }
    /// Timers beyond the five rings, shown as "+N" at the end of the tray.
    private(set) var widgetOverflow = 0
    private func readRings() {
        let entries = timeline.active.filter { !$0.alerted || $0.kind == .task }
        widgetRings = Array(entries.prefix(5))
        widgetOverflow = max(0, entries.count - 5)
    }
    private struct Label: Hashable { let text: String, size: CGFloat, weight: CGFloat, digits: Bool }
    private var labelWidths: [Label: CGFloat] = [:]
    private func width(of text: String, size: CGFloat, weight: NSFont.Weight, digits: Bool = false) -> CGFloat {
        let label = Label(text: text, size: size, weight: weight.rawValue, digits: digits)
        if let known = labelWidths[label] { return known }
        let font = digits ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        if labelWidths.count >= 200 { labelWidths.removeAll(keepingCapacity: true) }
        labelWidths[label] = width
        return width
    }
    private var expandedTask: UUID? {
        guard focusMode && fullTaskText else { return nil }
        return widgetRings.first(where: { $0.kind == .task })?.id
    }
    func showsTaskCard(_ row: Entry) -> Bool { expandedTask == row.id }
    func taskCardCaption(_ row: Entry) -> String {
        guard !row.alerted else { return "Due" }
        let value = RingReading(createdAt: row.createdAt, dueAt: row.dueAt, now: now, isDue: false).compactValue ?? 0
        return "\(value) min"
    }
    func taskCardWidth(_ row: Entry) -> CGFloat {
        let title = width(of: row.title, size: 12, weight: .regular)
        let badge = width(of: taskCardCaption(row), size: 12, weight: .medium)
        let insets = QuickGeometry.taskCardLeading + QuickGeometry.taskCardTrailing
            + QuickGeometry.taskCardSpacing + 2 * QuickGeometry.taskBadgeHorizontal
        return min(QuickGeometry.maxTaskCardWidth, ceil(title) + ceil(badge) + insets)
    }
    var entryWidths: [CGFloat] {
        let expanded = expandedTask
        return widgetRings.map { $0.id == expanded ? taskCardWidth($0) : QuickGeometry.ring }
            + (widgetOverflow > 0 ? [QuickGeometry.ring] : [])
    }
    var showsEntryControl: Bool { composerOpen || widgetRings.isEmpty || showingSavedPreview }
    var widgetWidth: CGFloat {
        let base = QuickGeometry.panelWidth(composer: composerOpen ? composerWidth : nil, entryWidths: entryWidths,
                                            control: showsEntryControl)
        guard let row = selectedHoverRow else { return base }
        return QuickGeometry.widthWithHover(base, card: hoverWidth(row), offset: hoverOffset(row))
    }
    var selectedHoverRow: Entry? {
        widgetRings.first(where: { $0.id == hoverEntry && !showsTaskCard($0) })
    }
    func hoverOffset(_ row: Entry) -> CGFloat {
        guard let index = widgetRings.firstIndex(where: { $0.id == row.id }) else { return 0 }
        return QuickGeometry.entryOffset(index: index, widths: entryWidths, composer: composerOpen ? composerWidth : nil, control: showsEntryControl)
    }
    func hoverWidth(_ row: Entry) -> CGFloat {
        let title = width(of: row.title, size: 11, weight: .medium)
        let time = width(of: row.dueAt.formatted(date: .omitted, time: .shortened), size: 10, weight: .semibold, digits: true)
        return min(245, max(82, ceil(title + time + 36)))
    }
    @Published var hoverEntry: UUID?
    @Published var glassStyle: String { didSet { prefs.set(glassStyle, forKey: "glassStyle") } }
    @Published var animateWidget: Bool { didSet { prefs.set(animateWidget, forKey: "animateWidget") } }
    @Published var autoClose: Bool { didSet { prefs.set(autoClose, forKey: "autoClose") } }
    @Published var audioHaptics: Bool { didSet { prefs.set(audioHaptics, forKey: "audioHaptics") } }
    @Published var taskAlertSound: Bool { didSet { prefs.set(taskAlertSound, forKey: "taskAlertSound") } }
    @Published var alternateAlertSound: Bool { didSet { prefs.set(alternateAlertSound, forKey: "alternateAlertSound") } }
    @Published var focusTrack: CuePlayer.FocusTrack { didSet { prefs.set(focusTrack.rawValue, forKey: "focusTrack") } }
    var hasAvailableSounds: Bool {
        CuePlayer.bundledSounds.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("focus-ticking.wav").path) } == true
    }
    @Published var focusMode: Bool { didSet { prefs.set(focusMode, forKey: "focusMode") } }
    @Published var fullTaskText: Bool { didSet { prefs.set(fullTaskText, forKey: "fullTaskText") } }
    @Published var invalidTime = false
    @Published var elapsedClockTime = false
    @Published var widgetPlacement: String = "Custom" { didSet { prefs.set(widgetPlacement, forKey: "widgetPlacement") } }
    @Published var historyQuery = ""
    @Published var historyFilter: Kind?
    @Published var settingsTab = 0
    @Published var settingsPreferredDisplay: UInt32 = 0
    @Published var recordedShortcuts: [Int: Desktop.ShortcutBinding] = [:]
    @Published private(set) var fastReminderMinutes = FastReminderPresets.defaults
    @Published var recordingShortcut: Int?
    @Published var shortcutNote: String?
    @Published var showHistory = true
    @Published var notificationStatus = "Not Checked"
    @Published var notificationNote: String?
    @Published var remindersDenied = false
    @Published var focusSoundPreview = false
    @Published var focusSoundsEnabled: Bool {
        didSet { prefs.set(focusSoundsEnabled, forKey: "focusSoundsEnabled") }
    }
    @Published var collapseOnFocusLoss: Bool {
        didSet { prefs.set(collapseOnFocusLoss, forKey: "collapseOnFocusLoss") }
    }
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    private let store: TimelineStore
    private var canWrite = true
    /// Something in `timeline` could not be written yet.
    private var unsaved = false
    private var saveFailure: String?
    private var inFlight = Set<UUID>()
    /// Whether an Apple reminder is still there and not ticked off.
    lazy var isOpenInReminders: (String) -> Bool = { [eventStore] in
        (eventStore.calendarItem(withIdentifier: $0) as? EKReminder)?.isCompleted == false
    }

    init(url: URL, prefs: UserDefaults) {
        self.url = url; self.prefs = prefs; store = TimelineStore(url: url)
        let detectedGlass: String
        if #available(macOS 26.0, *) { detectedGlass = "Liquid Glass" } else { detectedGlass = "Frozen Blur" }
        prefs.register(defaults: ["sound": true, "fullScreen": true, "sync": false, "desktopPinned": false, "tint": "Violet", "opacity": 1.0, "glassStyle": detectedGlass, "animateWidget": true, "widgetBounce": true, "autoClose": true, "focusMode": true, "fullTaskText": true, "audioHaptics": true, "taskAlertSound": true, "dragSounds": true, "idleHideSeconds": 5,
                                  "hideWidgetInFullscreen": true, "collapseOnFocusLoss": true,
                                  "widgetDensity": "Medium", "alertDim": 0.18])
        sound = prefs.bool(forKey: "sound"); fullScreen = prefs.bool(forKey: "fullScreen")
        sync = prefs.bool(forKey: "sync"); pinWidget = prefs.bool(forKey: "desktopPinned")
        tint = prefs.string(forKey: "tint") ?? "Violet"; opacity = min(1, max(0.3, prefs.double(forKey: "opacity")))
        glassStyle = prefs.string(forKey: "glassStyle") ?? detectedGlass; animateWidget = prefs.bool(forKey: "animateWidget")
        alternateAlertSound = prefs.bool(forKey: "alternateAlertSound")
        let oldFocusTrack = CuePlayer.FocusTrack(rawValue: prefs.string(forKey: "focusTrack") ?? "") ?? .off
        focusTrack = oldFocusTrack == .off ? .binaural : oldFocusTrack
        focusSoundsEnabled = (prefs.object(forKey: "focusSoundsEnabled") as? Bool) ?? (oldFocusTrack != .off)
        collapseOnFocusLoss = prefs.bool(forKey: "collapseOnFocusLoss")
        autoClose = prefs.bool(forKey: "autoClose"); focusMode = prefs.bool(forKey: "focusMode"); fullTaskText = prefs.bool(forKey: "fullTaskText")
        audioHaptics = prefs.bool(forKey: "audioHaptics"); taskAlertSound = prefs.bool(forKey: "taskAlertSound")
        widgetBounce = prefs.bool(forKey: "widgetBounce")
        dragSounds = prefs.bool(forKey: "dragSounds")
        widgetDensity = WidgetDensity(rawValue: prefs.string(forKey: "widgetDensity") ?? "") ?? .medium
        let idle = prefs.integer(forKey: "idleHideSeconds")
        idleHideSeconds = [0, 3, 5, 10, 15].contains(idle) ? idle : 5
        hideWidgetInFullscreen = prefs.bool(forKey: "hideWidgetInFullscreen")
        alertDim = min(0.50, max(0.04, prefs.double(forKey: "alertDim")))
        let choice = Kind(rawValue: prefs.string(forKey: "kind") ?? "") ?? .reminder
        defaultMode = choice; mode = choice
        widgetPlacement = prefs.string(forKey: "widgetPlacement") ?? "Custom"
        settingsPreferredDisplay = UInt32(clamping: prefs.integer(forKey: "widgetPreferredDisplay"))
        fastReminderMinutes = FastReminderPresets.restore(prefs.array(forKey: "fastReminderMinutes") as? [Int])
        do { timeline = try store.load() }
        catch { timeline = Timeline(); canWrite = false; self.error = "Could not read timer history. The original file was kept." }
        readRings()
    }
    func setFastReminderMinutes(_ minutes: Int, index: Int) {
        guard fastReminderMinutes.indices.contains(index), FastReminderPresets.isValid(minutes),
              fastReminderMinutes[index] != minutes else { return }
        var presets = fastReminderMinutes
        presets[index] = minutes
        prefs.set(presets, forKey: "fastReminderMinutes")
        fastReminderMinutes = presets
    }
    var color: Color { switch tint { case "Blue": .blue; case "Green": .green; case "Orange": .orange; default: .purple } }
    private func save(_ next: inout Timeline) -> Bool {
        do { try store.save(&next) }
        catch {
            saveFailure = "Could not save: \(error.localizedDescription)"
            self.error = saveFailure
            return false
        }
        unsaved = false
        if saveFailure != nil && error == saveFailure { error = nil }
        saveFailure = nil
        return true
    }
    /// `keep` applies the change even when it can't be written; the next save includes it.
    func change(notify: Bool = true, keep: Bool = false, _ body: (inout Timeline) -> Void) {
        guard canWrite else {
            error = "Nothing was changed, because your saved timers could not be read. The original file was kept."
            return
        }
        var next = timeline; body(&next)
        if !save(&next) {
            guard keep else { return }
            unsaved = true
        }
        timeline = next
        if notify { onChange?() }
    }
    func retrySave() {
        guard unsaved else { return }
        var next = timeline
        if save(&next) { timeline = next }
    }
    func tick() {
        now = Date()
        if timeline.running.contains(where: { !$0.alerted && $0.dueAt <= now }) {
            var next = timeline; next.reconcile(at: now)
            // The alert is shown even when it can't be saved.
            if !save(&next) { unsaved = true }
            timeline = next
        } else { retrySave() }
        onChange?()
    }
    @discardableResult
    func create(_ title: String, due: Date, kind: Kind? = nil, keepComposer: Bool = false) -> Bool {
        let kind = kind ?? mode
        let creationTime = Date()
        var item: Entry?
        change(notify: false) { item = $0.add(title, kind, due: due, now: creationTime) }
        guard let item, timeline.running.contains(item) else {
            error = "The timer was not started. \(error ?? "")"
            return false
        }
        now = creationTime
        if sync { syncEntry(item.id, mayCreate: true) }
        if !keepComposer {
            draftTitle = ""; draftTime = "1"; draftMinutes = 1; invalidTime = false
            composerOpen = false; composerEditing = false; composerField = nil; endScrub()
        }
        onChange?()
        return true
    }
    func acceptRemoteReminder(_ command: RemoteReminderCommand, receivedAt: Date = Date()) -> RemoteReminderReply {
        var updated = timeline
        let (reply, modified) = updated.applyRemoteReminder(command, at: receivedAt)
        guard modified else { return reply }
        guard canWrite else { return .rejecting(command.id) }
        guard save(&updated) else { return .rejecting(command.id) }
        timeline = updated
        now = receivedAt
        if sync && command.type == "create_reminder" { syncEntry(command.id, mayCreate: true) }
        if let cancelled = command.reminderId, reply.status == "cancelled" {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [cancelled.uuidString])
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [cancelled.uuidString])
        }
        onChange?()
        return reply
    }

    func extend(_ item: Entry, by minutes: Int) {
        let extendedAt = Date()
        now = extendedAt
        change(keep: true) { $0.extend(item.id, seconds: Double(minutes) * 60, now: extendedAt) }
        if sync { syncEntry(item.id, mayCreate: true) }
    }
    func rename(_ id: UUID, _ title: String) {
        change(keep: true) { $0.rename(id, title) }
        if sync { syncEntry(id, mayCreate: false) }
    }
    /// Brings back a reminder that ended unanswered. Returns whether it started.
    func remindAgain(_ item: Entry, in minutes: Int) -> Bool {
        let startedAt = Date()
        var again: Entry?
        change(notify: false) { again = $0.remindAgain(item, seconds: Double(minutes) * 60, now: startedAt) }
        guard let again, timeline.running.contains(again) else {
            onChange?()
            return false
        }
        now = startedAt
        if sync { syncEntry(again.id, mayCreate: true) }
        onChange?()
        return true
    }
    func finish(_ item: Entry, cancel: Bool = false, mirrorToReminders: Bool = true) {
        // Refusing this would leave a full-screen alert that can't be closed.
        change(keep: true) { $0.finish(item.id, cancelled: cancel) }
        if sync && mirrorToReminders { syncEntry(item.id, mayCreate: false) }
    }
    func enableSync() {
        Task {
            do {
                sync = try await eventStore.requestFullAccessToReminders()
                remindersDenied = !sync
            } catch { self.error = error.localizedDescription }
        }
    }
    private func timerCalendar() throws -> EKCalendar? {
        if let identifier = prefs.string(forKey: "syncCalendarID"),
           let calendar = eventStore.calendar(withIdentifier: identifier), calendar.allowsContentModifications {
            return calendar
        }
        guard let source = eventStore.defaultCalendarForNewReminders()?.source else { return nil }
        if let calendar = eventStore.calendars(for: .reminder).first(where: {
            $0.title == "Tockpin" && $0.source.sourceIdentifier == source.sourceIdentifier && $0.allowsContentModifications
        }) {
            prefs.set(calendar.calendarIdentifier, forKey: "syncCalendarID")
            return calendar
        }
        let calendar = EKCalendar(for: .reminder, eventStore: eventStore)
        calendar.title = "Tockpin"; calendar.source = source
        try eventStore.saveCalendar(calendar, commit: true)
        prefs.set(calendar.calendarIdentifier, forKey: "syncCalendarID")
        return calendar
    }
    func syncEntry(_ id: UUID, mayCreate: Bool) {
        guard !inFlight.contains(id) else { return }
        inFlight.insert(id)
        Task {
            defer { inFlight.remove(id) }
            do {
                guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
                    sync = false; error = "Apple Reminders access is no longer available."; return
                }
                guard let current = timeline.entry(id) else { return }
                let old = current.reminderID.flatMap { eventStore.calendarItem(withIdentifier: $0) as? EKReminder }
                if current.cancelled { if let old { try eventStore.remove(old, commit: true) }; return }
                if current.endedAt != nil {
                    if let old {
                        old.isCompleted = true; old.completionDate = current.endedAt
                        old.alarms = []
                        try eventStore.save(old, commit: true)
                    }
                    return
                }
                guard old != nil || mayCreate else { return }
                let reminder = old ?? EKReminder(eventStore: eventStore)
                if old == nil {
                    guard let calendar = try timerCalendar() else { error = "No Apple Reminders list is available."; return }
                    reminder.calendar = calendar
                }
                reminder.title = current.title
                reminder.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: current.dueAt)
                reminder.alarms = [EKAlarm(absoluteDate: current.dueAt)]
                try eventStore.save(reminder, commit: true)
                if current.reminderID != reminder.calendarItemIdentifier {
                    change(keep: true) { $0.setSyncID(id, reminder.calendarItemIdentifier) }
                }
            } catch { self.error = "Apple Reminders: \(error.localizedDescription)" }
        }
    }
    func countdown(_ row: Entry) -> String {
        let n = max(0, Int(ceil(row.dueAt.timeIntervalSince(now))))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%02d:%02d", n / 60, n % 60)
    }
}

