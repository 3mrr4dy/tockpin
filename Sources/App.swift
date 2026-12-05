import AppKit
import SwiftUI
import EventKit
import Carbon
import ServiceManagement
import UserNotifications

enum ComposerField: Equatable { case title, duration }

@MainActor final class TimerState: ObservableObject {
    @Published var timeline: Timeline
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
    var activeWidgetRings: [Entry] { Array(timeline.active.filter { !$0.alerted || $0.kind == .task }.prefix(5)) }
    var widgetRings: [Entry] { activeWidgetRings }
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
        let title = (row.title as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular)
        ]).width
        let badge = (taskCardCaption(row) as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium)
        ]).width
        let insets = QuickGeometry.taskCardLeading + QuickGeometry.taskCardTrailing
            + QuickGeometry.taskCardSpacing + 2 * QuickGeometry.taskBadgeHorizontal
        return min(QuickGeometry.maxTaskCardWidth, ceil(title) + ceil(badge) + insets)
    }
    var entryWidths: [CGFloat] {
        widgetRings.map { showsTaskCard($0) ? taskCardWidth($0) : QuickGeometry.ring }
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
        let title = (row.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width
        let time = (row.dueAt.formatted(date: .omitted, time: .shortened) as NSString)
            .size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)]).width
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
        prefs.string(forKey: "localSoundsDirectory") != nil ||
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
    private var canWrite = true
    private var inFlight = Set<UUID>()

    init(url: URL, prefs: UserDefaults) {
        self.url = url; self.prefs = prefs
        let detectedGlass: String
        if #available(macOS 26.0, *) { detectedGlass = "Liquid Glass" } else { detectedGlass = "Frozen Blur" }
        prefs.register(defaults: ["sound": true, "fullScreen": true, "sync": false, "desktopPinned": false, "tint": "Violet", "opacity": 1.0, "glassStyle": detectedGlass, "animateWidget": true, "widgetBounce": true, "autoClose": true, "focusMode": true, "fullTaskText": true, "audioHaptics": true, "taskAlertSound": true, "dragSounds": true, "idleHideSeconds": 5,
                                  "hideWidgetInFullscreen": true, "collapseOnFocusLoss": true,
                                  "widgetDensity": "Medium", "alertDim": 0.18])
        sound = prefs.bool(forKey: "sound"); fullScreen = prefs.bool(forKey: "fullScreen")
        sync = prefs.bool(forKey: "sync"); pinWidget = prefs.bool(forKey: "desktopPinned")
        tint = prefs.string(forKey: "tint") ?? "Violet"; opacity = prefs.double(forKey: "opacity")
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
        do { timeline = try Timeline.load(from: url) }
        catch { timeline = Timeline(); canWrite = false; self.error = "Could not read timer history. The original file was kept." }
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
    func change(notify: Bool = true, _ body: (inout Timeline) -> Void) {
        guard canWrite else { return }
        var next = timeline; body(&next)
        do {
            try next.save(to: url)
            timeline = next
            if notify { onChange?() }
        }
        catch { self.error = "Could not save: \(error.localizedDescription)" }
    }
    func tick() {
        now = Date()
        guard timeline.active.contains(where: { !$0.alerted && $0.dueAt <= now }) else { onChange?(); return }
        change { _ = $0.reconcile(at: now) }
    }
    @discardableResult
    func create(_ title: String, due: Date, kind: Kind? = nil, keepComposer: Bool = false) -> Bool {
        let kind = kind ?? mode
        let creationTime = Date()
        var item: Entry?
        change(notify: false) { item = $0.add(title, kind, due: due, now: creationTime) }
        guard let item, timeline.rows.contains(item) else { return false }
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
        do {
            try updated.save(to: url)
            timeline = updated
        } catch {
            self.error = "Could not save: \(error.localizedDescription)"
            return .rejecting(command.id)
        }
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
        change { $0.extend(item.id, seconds: Double(minutes) * 60, now: extendedAt) }
        if sync { syncEntry(item.id, mayCreate: true) }
    }
    func finish(_ item: Entry, cancel: Bool = false, mirrorToReminders: Bool = true) {
        change { $0.finish(item.id, cancelled: cancel) }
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
                guard let current = timeline.rows.first(where: { $0.id == id }) else { return }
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
                    change { $0.setSyncID(id, reminder.calendarItemIdentifier) }
                }
            } catch { self.error = "Apple Reminders: \(error.localizedDescription)" }
        }
    }
    func countdown(_ row: Entry) -> String {
        let n = max(0, Int(ceil(row.dueAt.timeIntervalSince(now))))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%02d:%02d", n / 60, n % 60)
    }
}

final class AlertPresentation: ObservableObject {
    @Published var contentVisible = false
}

// Anchor a wide feathered ellipse below the visible screen. Its opaque core
// spans the lower third edge to edge, and only the upper fade is curved.
@MainActor private final class AlertShadeView: NSView {
    var dimming = 0.18 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 0, bounds.height > 0,
              let ctx = NSGraphicsContext.current?.cgContext,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }

        let density = { (alpha: CGFloat) in min(0.98, alpha * 1.10) }
        let amount = CGFloat(dimming)
        let dark = NSColor(srgbRed: 0.091, green: 0.094, blue: 0.105, alpha: density(min(0.97, 0.72 + amount)))
        let lower = NSColor(srgbRed: 0.080, green: 0.082, blue: 0.090, alpha: density(min(0.88, 0.54 + amount)))
        let middle = NSColor(srgbRed: 0.061, green: 0.063, blue: 0.071, alpha: density(0.28 + amount * 0.90))
        let upper = NSColor(srgbRed: 0.045, green: 0.045, blue: 0.052, alpha: density(0.16 + amount * 0.65))
        let edge = NSColor(srgbRed: 0.020, green: 0.020, blue: 0.025, alpha: density(0.07 + amount * 0.27))
        let colors = [dark, dark, lower, middle, upper, edge].map { $0.cgColor } as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.60, 0.66, 0.73, 0.86, 1]) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: bounds.midX, y: bounds.minY - bounds.height * 0.48)
        ctx.scaleBy(x: bounds.width * 1.80, y: bounds.height * 1.50)
        ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

// The backdrop and the controls are siblings so the desktop blur never masks the content.
@MainActor final class AlertSurface: NSView {
    let backdrop: NSVisualEffectView
    let content = NSView(frame: .zero)
    private let shade = AlertShadeView(frame: .zero)
    static let backdropAlpha: CGFloat = 0.30
    private(set) var presentationBegan = false
    let presentation = AlertPresentation()
    var contentRevealBegan: Bool { presentation.contentVisible }
    private var revealTimer: Timer?
    private(set) var exitPhase = 0

    private func afterExit(_ delay: Double, _ action: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func withdraw(completion: @escaping @MainActor () -> Void) {
        cancelReveal()
        exitPhase = 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = EntryMotion.alertTextExit
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            content.animator().alphaValue = 0
            if let host = content.subviews.first {
                host.animator().setFrameOrigin(NSPoint(x: host.frame.minX,
                                                       y: host.frame.minY - EntryMotion.alertTextExitOffset))
            }
        }
        afterExit(EntryMotion.alertBackdropDelay) {
            self.exitPhase = 2
            NSAnimationContext.runAnimationGroup { context in
                context.duration = EntryMotion.alertBackdropExit
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.shade.animator().alphaValue = 0
                self.backdrop.animator().alphaValue = 0
            }
            self.afterExit(EntryMotion.alertBackdropExit) {
                self.exitPhase = 4
                completion()
            }
        }
    }

    override init(frame: NSRect) {
        backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        for view in [backdrop, shade, content] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        shade.wantsLayer = true
        backdrop.maskImage = NSImage(size: NSSize(width: 4, height: 120), flipped: false) { frame in
            let gradient = NSGradient(starting: NSColor.black, ending: .clear)
            gradient?.draw(from: NSPoint(x: frame.midX, y: frame.minY),
                           to: NSPoint(x: frame.midX, y: frame.maxY),
                           options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
            return true
        }
    }

    required init?(coder: NSCoder) { return nil }

    func setDimming(_ amount: Double) {
        shade.dimming = amount
    }

    func setAlert(_ view: AlarmView) {
        content.subviews.forEach { $0.removeFromSuperview() }
        let host = NSHostingView(rootView: view)
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)
    }

    func prepare(animated: Bool) {
        let alpha: CGFloat = animated ? 0 : 1
        backdrop.alphaValue = animated ? 0 : Self.backdropAlpha
        shade.alphaValue = alpha
        content.alphaValue = 1
        presentation.contentVisible = !animated
    }

    func begin(animated: Bool) {
        presentationBegan = true
        guard animated else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.70
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            backdrop.animator().alphaValue = Self.backdropAlpha
            shade.animator().alphaValue = 1
        }
        let clock = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.revealTimer = nil
                withAnimation(.interpolatingSpring(mass: 1, stiffness: 180, damping: 18, initialVelocity: 0)) {
                    self.presentation.contentVisible = true
                }
            }
        }
        revealTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func cancelReveal() {
        revealTimer?.invalidate()
        revealTimer = nil
    }
}

private final class AlarmPopoverState: ObservableObject {
    @Published var expanded = false
}

struct AlarmView: View {
    @ObservedObject var s: TimerState
    let row: Entry
    var dismissPreview: (() -> Void)? = nil
    var menuChanged: ((Bool) -> Void)? = nil
    @StateObject private var popup = AlarmPopoverState()
    @ObservedObject var presentation: AlertPresentation
    static let snoozeOptions = [1, 5, 7, 10, 15, 30]

    init(s: TimerState, row: Entry, dismissPreview: (() -> Void)? = nil,
         menuChanged: ((Bool) -> Void)? = nil, presentation: AlertPresentation) {
        self.s = s
        self.row = row
        self.dismissPreview = dismissPreview
        self.presentation = presentation
        self.menuChanged = menuChanged
    }

    var body: some View {
        GeometryReader { canvas in
            let metrics = AlertGeometry(size: canvas.size)
            let arrangement = metrics.stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: metrics.gap))
            VStack(spacing: 0) {
                Text(row.kind == .task ? "TASK COMPLETED" : "REMINDER")
                    .font(.system(size: metrics.caption, weight: .semibold)).tracking(3.8)
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.bottom, 19)
                Text(row.title).font(.system(size: metrics.title, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.52)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, metrics.titleToActions)
                arrangement {
                    Button { if let dismissPreview { dismissPreview() } else { s.finish(row) } } label: {
                        alertAction(row.kind == .task ? "Done" : "Close", primary: true, metrics: metrics)
                    }
                    .buttonStyle(AlarmButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    Button { popup.expanded.toggle() } label: {
                        alertAction(row.kind == .task ? "Extend Task" : "Snooze Reminder", primary: false, metrics: metrics)
                    }
                    .buttonStyle(AlarmButtonStyle(primary: false))
                    .accessibilityHint("Choose a snooze duration")
                    .popover(isPresented: $popup.expanded, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(row.kind == .task ? [1, 10] : Self.snoozeOptions, id: \.self) { minutes in
                                Button {
                                    snooze(minutes)
                                    popup.expanded = false
                                } label: {
                                    Text(minutes == 1 ? "1 minute" : "\(minutes) minutes")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 10).padding(.vertical, 4)
                                }.buttonStyle(.borderless)
                            }
                        }.padding(8).frame(width: 176)
                    }
                    .onChange(of: popup.expanded) { _, open in menuChanged?(open) }
                }
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: 950)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(y: presentation.contentVisible ? 0 : EntryMotion.alertTextEnterOffset)
            .opacity(presentation.contentVisible ? 1 : 0)
            .allowsHitTesting(presentation.contentVisible)
            .accessibilityHidden(!presentation.contentVisible)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("DeskTempoAlarm")
        .onExitCommand { if let dismissPreview { dismissPreview() } }
    }

    private func snooze(_ minutes: Int) {
        if let dismissPreview { dismissPreview() } else { s.extend(row, by: minutes) }
    }

    private func alertAction(_ title: String, primary: Bool, metrics: AlertGeometry) -> some View {
        HStack(spacing: primary ? 9 : 11) {
            if primary && row.kind == .reminder {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: s.alertClock.deadline == nil)) { context in
                    ZStack {
                        Circle().strokeBorder(.white.opacity(0.25), lineWidth: 2)
                        Circle().trim(from: 0, to: s.alertClock.fraction(at: context.date))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            } else {
                RoundedIcon(primary ? .check : .timer, size: 22)
            }
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
        }
        .font(.system(size: metrics.actionFont, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: primary ? metrics.primaryWidth : metrics.secondaryWidth, height: metrics.actionHeight)
    }
}

private struct AlarmButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let top = primary ? Color(red: 0.34, green: 0.35, blue: 0.38) : Color(red: 0.14, green: 0.16, blue: 0.20)
        let bottom = primary ? Color(red: 0.26, green: 0.27, blue: 0.30) : Color(red: 0.10, green: 0.12, blue: 0.16)
        let border = primary ? Color.white.opacity(0.18) : Color(red: 0.56, green: 0.66, blue: 0.82).opacity(0.50)
        return configuration.label
            .background(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(shape)
            .brightness(configuration.isPressed ? -0.055 : 0)
    }
}

final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class Desktop: NSObject, NSApplicationDelegate {
    let remoteConnection = RemoteConnection()
    let hostedMac = HostedMac()
    private var postponedRemoteURLs: [URL] = []

    private var testing: Bool { visualProbe || motionProbe || hostedSetupProbe || CommandLine.arguments.contains("--ui-smoke") }
    private let hostedSetupProbe = CommandLine.arguments.contains("--hosted-setup-smoke")
    private let visualProbe = CommandLine.arguments.contains("--visual-fixture")
    private let motionProbe = CommandLine.arguments.contains("--motion-smoke")
    private var s: TimerState!
    private let cues = CuePlayer()
    private var systemNotifications: SystemNotifications?
    private var regularDeliveries: [UUID: Task<Void, Never>] = [:]
    private var regularAttempted = Set<UUID>()
    private var regularPosted = Set<UUID>()
    private var bar: NSStatusItem!
    private var widget: KeyPanel!
    private var overlays: [KeyPanel] = []
    private var displayed: UUID?
    private var closingAlarm: Task<Void, Never>?
    private var dismissedOverlays: [UUID: Date] = [:]
    private var hideWidgetTimer: Timer?
    private var statusDismissal: Timer?
    private var statusOpening: Timer?
    private var statusOpeningFrames: Timer?
    private var idleHideTimer: Timer?
    private var savedPreviewTimer: Timer?
    private var pointerInsideWidget = false
    private var timerMenuOwner: UUID?
    private var trayHadEntries = false
    private var trayLabel = ""
    private var trayEntryID: UUID?
    private var trayFormatClock: Timer?
    private var alertPreviewActive = false
    private var alertPreviewTimer: Timer?
    private var hoverExit: Task<Void, Never>?
    private var widgetWidthTarget: CGFloat?
    private var composerRelease: (id: UUID, width: CGFloat)?
    private var discardComposerAfterHide = false
    private var composerReveal: Timer?
    private var pendingStretchFocus: UUID?
    private var pendingPresetFocus: UUID?
    private var composerClosing = false
    private var widgetOpacityTarget: CGFloat?
    private var motionEnabled: Bool {
        (!testing || motionProbe || visualProbe) && s.animateWidget && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private var windows: [String: NSWindow] = [:]
    private var timer: Timer?
    private var bounceJob: Task<Void, Never>?
    private var knownDueDates: [UUID: Date] = [:]
    private var bounceAfterAlert = false
    private var screenObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var widgetKeyObserver: NSObjectProtocol?
    private var widgetDragMonitor: Any?
    private var widgetPointerDown: (frame: NSRect, point: NSPoint)?
    private var settingsCloseObserver: NSObjectProtocol?
    private var shortcutMonitor: Any?
    private var ownHotkeys: [Int: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var smokeFailed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        let url = testing ? FileManager.default.temporaryDirectory.appendingPathComponent("DeskTempo-QA-\(UUID())/ledger.json") :
            URL.applicationSupportDirectory.appendingPathComponent("DeskTempo/ledger.json")
        s = TimerState(url: url, prefs: testing ? UserDefaults(suiteName: "com.amrrady.desktempo.qa")! : .standard)
        if !testing {
            let local = s.prefs.string(forKey: "localSoundsDirectory").map { URL(fileURLWithPath: $0, isDirectory: true) }
            cues.configure(directory: local)
        }
        s.onChange = { [weak self] in self?.refresh() }
        bar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        bar.autosaveName = "com.amrrady.tockpin.status"
        if let b = bar.button { b.target = self; b.action = #selector(menuClick(_:)); b.sendAction(on: [.leftMouseUp, .rightMouseUp]); b.imagePosition = .imageOnly; b.image = TrayDisplay.image(""); b.setAccessibilityLabel("Tockpin") }
        makeWidget()
        widget.alphaValue = 0
        widget.ignoresMouseEvents = true
        if !testing {
            widgetKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: widget, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.s.collapseOnFocusLoss, self.s.showWidget,
                          self.timerMenuOwner == nil, self.statusDismissal == nil,
                          self.s.scrub == nil, self.displayed == nil,
                          !self.alertPreviewActive else { return }
                    self.s.composerEditing = false
                    self.s.composerField = nil
                    if !self.s.pinWidget {
                        // Losing key focus dismisses the unpinned host even while
                        // a separate countdown is running. Keep unsaved input.
                        self.dismissTransientWidget(discardComposer: !self.s.hasDraft, lostKeyFocus: true)
                    } else if self.s.composerOpen && !self.s.hasDraft {
                        self.setComposer(false)
                    }
                }
            }
            widgetDragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
                MainActor.assumeIsolated { self?.trackWidgetPositionGesture(event) }
                return event
            }
            setupKeys()
            let presenter = SystemNotifications()
            presenter.onAction = { [weak self] id, action in self?.handleNotification(id, action: action) }
            presenter.register()
            systemNotifications = presenter
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.alertPreviewActive = false
                self?.alertPreviewTimer?.invalidate()
                self?.clearOverlays(); self?.widgetWidthTarget = nil; self?.fitWidget(); self?.refresh()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.s.tick() }
        }
        if !testing {
            remoteConnection.start { [weak self] command in
                self?.s.acceptRemoteReminder(command) ?? .rejecting(command.id)
            }
            hostedMac.onConsent = { [weak self] in
                guard let self else { return }
                self.s.settingsTab = 4
                self.settings()
            }
            hostedMac.start { [weak self] command in
                self?.s.acceptRemoteReminder(command) ?? .rejecting(command.id)
            }
            let pending = postponedRemoteURLs
            postponedRemoteURLs.removeAll()
            if !pending.isEmpty { DispatchQueue.main.async { self.application(NSApp, open: pending) } }
        }
        s.tick()
        if visualProbe { DispatchQueue.main.async { self.showVisualFixture() } }
        else if motionProbe { DispatchQueue.main.async { self.runMotionSmoke() } }
        else if hostedSetupProbe {
            Task { @MainActor in
                var handedOff = false
                await hostedMac.begin { url in
                    handedOff = url.scheme == "https" && url.path == "/pair" && url.fragment?.split(separator: ".").count == 2
                    return false // Verify the handoff without opening a real sign-in.
                }
                print(handedOff ? "PASS hosted setup reaches the browser without reading a previous approval key" :
                                  "FAIL hosted setup did not reach the browser")
                exit(handedOff ? 0 : 1)
            }
        }
        else if testing { runSmoke() }
        else if !s.prefs.bool(forKey: "hasCompletedOnboarding") {
            if FileManager.default.fileExists(atPath: s.url.path) {
                s.prefs.set(true, forKey: "hasCompletedOnboarding")
            } else { showWelcome() }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !testing else { return }
        guard s != nil else { postponedRemoteURLs = Array(urls.prefix(1)); return }
        guard let first = urls.first else { return }
        remoteConnection.accept(first)
    }

    func applicationWillTerminate(_ notification: Notification) {
        remoteConnection.stop()
        for hotkey in ownHotkeys.values { UnregisterEventHotKey(hotkey) }
        stopShortcutRecording()
        if let widgetKeyObserver { NotificationCenter.default.removeObserver(widgetKeyObserver) }
        if let widgetDragMonitor { NSEvent.removeMonitor(widgetDragMonitor) }
        if let settingsCloseObserver { NotificationCenter.default.removeObserver(settingsCloseObserver) }
        if let handler { RemoveEventHandler(handler) }
        timer?.invalidate()
        trayFormatClock?.invalidate()
        bounceJob?.cancel()
        idleHideTimer?.invalidate()
        endSavedPreview()
        cancelStatusOpening()
        statusOpeningFrames?.invalidate()
        cancelStatusDismissal()
        alertPreviewTimer?.invalidate()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
    }
    private func makeWidget() {
        let host = NSHostingView(rootView: WidgetCanvas(s: s, app: self))
        host.sizingOptions = []
        widget = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 70, height: QuickGeometry.height), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        widget.title = "Tockpin Quick Entry"
        widget.contentView = host
        widget.isOpaque = false; widget.backgroundColor = .clear; widget.hasShadow = false
        widget.level = .floating; widget.hidesOnDeactivate = false; widget.isMovableByWindowBackground = true
        updateFullscreenWidgetOption()
        if !testing { widget.setFrameAutosaveName("DeskTempo.Widget") }
        if !widget.setFrameUsingName("DeskTempo.Widget"), let frame = NSScreen.main?.visibleFrame {
            widget.setFrameOrigin(NSPoint(x: frame.midX - 35, y: frame.maxY - 72))
        }
        fitWidget()
    }
    private func screenID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    struct DisplayChoice: Identifiable { let id: UInt32; let name: String }
    var displays: [DisplayChoice] { NSScreen.screens.map { DisplayChoice(id: screenID($0), name: $0.localizedName) } }
    var preferredScreenID: UInt32 { UInt32(clamping: s.prefs.integer(forKey: "widgetPreferredDisplay")) }
    private var placementScreen: NSScreen? {
        NSScreen.screens.first { preferredScreenID != 0 && screenID($0) == preferredScreenID }
            ?? (preferredScreenID == 0 ? widget?.screen : nil) ?? NSScreen.main
    }
    func applyPlacement(_ placement: String) {
        s.widgetPlacement = placement
        fitWidget()
    }
    func timerMenuEdge() -> Edge {
        guard let widget, let screen = widget.screen else { return .top }
        return widget.frame.midY >= screen.visibleFrame.midY ? .bottom : .top
    }
    func positionPreview() -> CGPoint {
        if s.widgetPlacement == "Top" { return CGPoint(x: 0.5, y: 1) }
        if s.widgetPlacement == "Bottom" { return CGPoint(x: 0.5, y: 0) }
        guard s.prefs.object(forKey: "widgetPositionX") != nil else { return CGPoint(x: 0.5, y: 0.93) }
        return CGPoint(x: s.prefs.double(forKey: "widgetPositionX"), y: s.prefs.double(forKey: "widgetPositionY"))
    }
    func selectWidgetDisplay(_ screen: UInt32) {
        s.prefs.set(Int(screen), forKey: "widgetPreferredDisplay")
        s.settingsPreferredDisplay = screen
        fitWidget()
    }
    func savePlacement(screen: UInt32, point: CGPoint) {
        s.prefs.set(Int(screen), forKey: "widgetPreferredDisplay")
        s.settingsPreferredDisplay = screen
        s.prefs.set(Double(min(1, max(0, point.x))), forKey: "widgetPositionX")
        s.prefs.set(Double(min(1, max(0, point.y))), forKey: "widgetPositionY")
        applyPlacement("Custom")
    }
    private func trackWidgetPositionGesture(_ event: NSEvent) {
        let isWidgetEvent = event.window === widget && s.showWidget && s.widgetPlacement == "Custom"
        if event.type == .leftMouseDown {
            widgetPointerDown = isWidgetEvent
                ? (widget.frame, widget.convertPoint(toScreen: event.locationInWindow))
                : nil
            return
        }
        let down = widgetPointerDown
        widgetPointerDown = nil
        guard isWidgetEvent, s.scrub == nil, let down else { return }
        let up = widget.convertPoint(toScreen: event.locationInWindow)
        guard WidgetPlacement.isUserMove(from: down.frame, to: widget.frame,
                                         pointerFrom: down.point, pointerTo: up) else { return }
        rememberWidgetPosition()
    }

    private func rememberWidgetPosition() {
        guard !testing, let screen = widget.screen else { return }
        let point = WidgetPlacement.fraction(origin: widget.frame.origin, size: widget.frame.size, in: screen.visibleFrame)
        s.prefs.set(Double(point.x), forKey: "widgetPositionX")
        s.prefs.set(Double(point.y), forKey: "widgetPositionY")
        s.prefs.set(Int(screenID(screen)), forKey: "widgetPreferredDisplay")
    }
    private func fitWidget() {
        guard let widget, let usable = placementScreen?.visibleFrame else { return }
        widget.isMovableByWindowBackground = s.widgetPlacement == "Custom"
        if s.widgetPlacement == "Top" || s.widgetPlacement == "Bottom" {
            let y = s.widgetPlacement == "Top" ? usable.maxY - widget.frame.height - 4 : usable.minY + 5
            widget.setFrameOrigin(NSPoint(x: usable.midX - widget.frame.width / 2, y: y))
            return
        }
        if s.prefs.object(forKey: "widgetPositionX") != nil {
            widget.setFrameOrigin(WidgetPlacement.origin(fraction: positionPreview(), size: widget.frame.size, in: usable))
        } else if !usable.contains(NSPoint(x: widget.frame.midX, y: widget.frame.midY)) {
            widget.setFrameOrigin(NSPoint(x: usable.maxX - widget.frame.width - 18, y: usable.maxY - widget.frame.height - 18))
        }
    }
    static let widgetFadeDuration = 0.30
    private static let focusLossFadeDuration = 0.25

    func setWidgetDensity(_ value: WidgetDensity) {
        s.widgetDensity = value
        widgetWidthTarget = nil
        layoutWidget(animated: false)
        fitWidget()
    }

    func setFullscreenWidgetHidden(_ hidden: Bool) {
        s.hideWidgetInFullscreen = hidden
        updateFullscreenWidgetOption()
    }

    private func updateFullscreenWidgetOption() {
        widget.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle,
                                     s.hideWidgetInFullscreen ? .fullScreenNone : .fullScreenAuxiliary]
    }

    private var entryVisibility: EntryVisibility {
        EntryVisibility(pinned: s.pinWidget, hasEntries: !s.widgetRings.isEmpty,
                        editorInUse: s.scrub != nil || s.composerEditing || timerMenuOwner != nil, hasDraft: s.hasDraft,
                        pointerInside: pointerInsideWidget, alertVisible: displayed != nil || alertPreviewActive)
    }

    private func updateIdleHide(delayOverride: Double? = nil) {
        guard s.showWidget, statusDismissal == nil, statusOpening == nil,
              s.idleHideSeconds > 0, entryVisibility.mayIdleHide else {
            idleHideTimer?.invalidate()
            idleHideTimer = nil
            return
        }
        guard idleHideTimer == nil else { return }
        let clock = Timer(timeInterval: delayOverride ?? Double(s.idleHideSeconds), repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.idleHideTimer === fired else { return }
                self.idleHideTimer = nil
                guard self.s.showWidget, self.entryVisibility.mayIdleHide else { return }
                self.dismissTransientWidget()
            }
        }
        idleHideTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func noteWidgetHover(_ entered: Bool) {
        guard !testing else { return }
        pointerInsideWidget = entered && s.showWidget
        updateIdleHide()
    }

    func setTimerMenuVisibility(_ showing: Bool, for id: UUID) {
        if showing {
            timerMenuOwner = id
        } else {
            guard timerMenuOwner == id else { return }
            timerMenuOwner = nil
        }
        noteEntryInteraction()
    }

    func noteEntryInteraction() {
        endSavedPreview()
        idleHideTimer?.invalidate()
        idleHideTimer = nil
        updateIdleHide()
    }

    private var statusComposerCloseMotion: Animation {
        .spring(response: 0.40, dampingFraction: 0.80, blendDuration: 0)
    }

    private func cancelStatusOpening() {
        statusOpening?.invalidate()
        statusOpening = nil
    }

    private func cancelStatusDismissal() {
        statusDismissal?.invalidate()
        statusDismissal = nil
    }

    private func beginStatusDismissal(discardComposer: Bool = false) {
        guard motionEnabled else {
            dismissTransientWidget(discardComposer: discardComposer)
            return
        }
        guard statusDismissal == nil else { return }
        composerReveal?.invalidate()
        composerReveal = nil
        cancelStretchFocus()
        withAnimation(.linear(duration: EntryMotion.statusPanelExit)) {
            s.statusExitProgress = 1
        }
        // Keep the native window steady while the two pieces animate. Remove
        // it once the trailing close glyph is gone, not in a second fade.
        let close = Timer(timeInterval: EntryMotion.statusPanelExit + 0.02, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusDismissal === timer else { return }
                self.statusDismissal = nil
                guard self.s.showWidget && !self.s.pinWidget else { return }
                self.discardComposerAfterHide = discardComposer
                self.setWidget(false, animated: false)
            }
        }
        statusDismissal = close
        updateIdleHide()
        RunLoop.main.add(close, forMode: .common)
    }

    private func dismissTransientWidget(discardComposer: Bool = false, lostKeyFocus: Bool = false) {
        guard s.showWidget else { return }
        cancelStatusDismissal()
        composerReveal?.invalidate()
        composerReveal = nil
        discardComposerAfterHide = discardComposerAfterHide || discardComposer
        withAnimation(motionEnabled ? .easeInOut(duration: EntryMotion.statusCollapse) : nil) {
            s.statusEntryCondensed = true
        }
        setWidget(false, lostKeyFocus: lostKeyFocus)
    }

    private func finalizeWidgetHide() {
        endSavedPreview()
        widget.orderOut(nil)
        widget.alphaValue = 0
        hideWidgetTimer = nil
        s.statusExitProgress = 0
        s.statusControlVisible = true
        if discardComposerAfterHide {
            resetOutgoingEditor()
        } else if !s.pinWidget && s.composerOpen && !s.hasDraft {
            // The editor is transient; scheduled timers are not a draft and keep running.
            setComposer(false)
        }
    }

    private func resetOutgoingEditor() {
        discardComposerAfterHide = false
        setComposer(false)
    }

    func setWidgetPinned(_ pinned: Bool) {
        if pinned { endSavedPreview() }
        if pinned && statusDismissal != nil {
            cancelStatusDismissal()
            withAnimation(motionEnabled ? statusComposerCloseMotion : nil) {
                s.statusEntryCondensed = false
                s.statusExitProgress = 0
                s.statusControlVisible = true
                s.composerControlsVisible = true
            }
        }
        s.pinWidget = pinned
        setWidget(pinned)
        updateIdleHide()
    }

    func setWidget(_ show: Bool, animated: Bool = true, lostKeyFocus: Bool = false) {
        guard s.showWidget != show else { return }
        cancelStatusOpening()
        cancelStatusDismissal()
        hideWidgetTimer?.invalidate()
        hideWidgetTimer = nil
        if show {
            endSavedPreview()
            if discardComposerAfterHide { resetOutgoingEditor() }
        } else {
            savedPreviewTimer?.invalidate()
            savedPreviewTimer = nil
        }
        s.showWidget = show
        widget.ignoresMouseEvents = !show || displayed != nil
        if show {
            if !widget.isVisible { s.statusEntryCondensed = false }
            else if s.statusEntryCondensed {
                withAnimation(motionEnabled ? .easeOut(duration: 0.19) : nil) {
                    s.statusEntryCondensed = false
                    s.statusControlVisible = true
                    if s.composerOpen { s.composerControlsVisible = true }
                }
            }
            fitWidget()
            layoutWidget(animated: false)
            if !widget.isVisible {
                widget.alphaValue = 0
                widget.orderFrontRegardless()
            }
        } else {
            cancelStretchFocus()
            if s.scrub != nil { endComposerDrag() }
            timerMenuOwner = nil
            pointerInsideWidget = false
            widgetPointerDown = nil
            hoverExit?.cancel()
            s.hoverEntry = nil
            if widget.isKeyWindow { widget.resignKey() }
        }
        updateWidgetOpacity(occluded: displayed != nil || alertPreviewActive, animated: animated, lostKeyFocus: lostKeyFocus)
        updateIdleHide()
        guard !show else { return }
        if motionEnabled && animated {
            let duration = lostKeyFocus ? Self.focusLossFadeDuration : Self.widgetFadeDuration
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.s.showWidget else { return }
                    self.finalizeWidgetHide()
                }
            }
            hideWidgetTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            finalizeWidgetHide()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard widget != nil else { return false }
        if let settings = windows["Tockpin Settings"], settings.isVisible || settings.isMiniaturized {
            presentSettings(settings)
        } else if let activeWindow = windows.values.first(where: { $0.isKeyWindow && $0.isVisible }) {
            activeWindow.orderFront(nil)
        } else if displayed == nil && s.showWidget {
            widget.orderFrontRegardless()
        }
        return false
    }

    private func toggleFromStatusItem() {
        guard displayed == nil && !alertPreviewActive else { return }
        endSavedPreview()
        // The native menu-bar creation entry animates its isCreating state.
        let transition: Animation? = motionEnabled ? .spring(response: 0.32, dampingFraction: 0.60, blendDuration: 0) : nil
        if s.showWidget {
            if statusOpening != nil {
                if s.pinWidget {
                    cancelStatusOpening()
                    s.statusControlVisible = true
                } else {
                    dismissTransientWidget()
                }
            } else if statusDismissal != nil {
                cancelStatusDismissal()
                withAnimation(.easeOut(duration: 0.19)) {
                    s.statusExitProgress = 0
                    s.statusEntryCondensed = false
                    s.statusControlVisible = true
                    s.composerControlsVisible = true
                }
                if !widget.isKeyWindow { widget.makeKeyAndOrderFront(nil) }
                noteEntryInteraction()
            } else if s.pinWidget && s.composerOpen {
                toggleComposer(transition: transition, fromStatusItem: true)
            } else if !s.composerOpen {
                revealStatusComposer(transition: transition)
            } else {
                beginStatusDismissal()
            }
            return
        }

        let coldReveal = !widget.isVisible && transition != nil && !s.composerOpen
        if coldReveal {
            s.statusControlVisible = false
            s.statusEntryCondensed = false
        }
        setWidget(true, animated: !(coldReveal && !s.pinWidget && s.widgetRings.isEmpty))
        if !s.composerOpen { revealStatusComposer(transition: transition) }
        else if !s.pinWidget { widget.makeKeyAndOrderFront(nil) }
        if !coldReveal { s.statusControlVisible = true }
    }

    private func revealStatusComposer(transition: Animation?) {
        guard !widget.isKeyWindow else {
            toggleComposer(transition: transition, fromStatusItem: true)
            return
        }
        // Acquire panel focus before opening the editor, without focusing its field.
        widget.makeKeyAndOrderFront(nil)
        guard transition != nil else {
            toggleComposer(transition: nil, fromStatusItem: true)
            return
        }
        let reveal = Timer(timeInterval: EntryMotion.statusKeyLead, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusOpening === timer else { return }
                self.statusOpening = nil
                guard self.s.showWidget && !self.s.composerOpen else { return }
                guard self.displayed == nil && !self.alertPreviewActive else {
                    self.s.statusControlVisible = true
                    self.updateIdleHide()
                    return
                }
                self.toggleComposer(transition: transition, fromStatusItem: true)
            }
        }
        statusOpening = reveal
        updateIdleHide()
        RunLoop.main.add(reveal, forMode: .common)
    }

    private func toggleFromWidgetShortcut() {
        guard displayed == nil && !alertPreviewActive else { return }
        if s.showWidget && s.composerOpen {
            toggleFromStatusItem()
            return
        }
        // The pointer entry stages its controls, but a global keyboard invocation
        // must accept typed duration immediately, including if pointer opening is queued.
        showComposer(editing: false)
        focusComposerText(duration: true)
    }

    func toggleComposer(transition: Animation?, fromStatusItem: Bool = false) {
        noteEntryInteraction()
        if s.composerOpen && !s.pinWidget {
            if s.showWidget { beginStatusDismissal(discardComposer: true) }
            return
        }
        if composerClosing {
            composerReveal?.invalidate()
            composerReveal = nil
            composerClosing = false
            withAnimation(.easeOut(duration: 0.10)) { s.composerControlsVisible = true }
            if let id = composerRelease?.id { releaseComposerSpace(id) }
            return
        }
        if s.composerOpen {
            cancelStretchFocus()
            composerReveal?.invalidate()
            guard transition != nil, let envelope = reserveComposerReleaseSpace() else {
                setComposer(false)
                if entryVisibility.mayHideEmptyTray && s.showWidget { dismissTransientWidget() }
                return
            }
            if fromStatusItem {
                // The pinned host stays visible; the reference collapses the editor in one spring.
                withAnimation(statusComposerCloseMotion, completionCriteria: .removed) {
                    setComposer(false, keepTransitionSpace: true, revealControls: false)
                } completion: {
                    guard self.composerRelease?.id == envelope else { return }
                    self.s.composerControlsVisible = true
                    self.releaseComposerSpace(envelope)
                }
                return
            }
            composerClosing = true
            withAnimation(.easeOut(duration: 0.08)) { s.composerControlsVisible = false }
            afterComposerStage(EntryMotion.closeContentLead) { desktop in
                guard desktop.composerClosing else { return }
                withAnimation(.easeInOut(duration: 0.19), completionCriteria: .removed) {
                    desktop.setComposer(false, keepTransitionSpace: true, revealControls: false)
                } completion: {
                    if desktop.composerRelease?.id == envelope {
                        desktop.s.composerControlsVisible = true
                        desktop.releaseComposerSpace(envelope)
                        if desktop.entryVisibility.mayHideEmptyTray && desktop.s.showWidget { desktop.dismissTransientWidget() }
                    }
                }
            }
            return
        }
        guard let transition, let envelope = reserveComposerReleaseSpace() else {
            withAnimation(transition) {
                if fromStatusItem { s.statusControlVisible = true }
                showComposer(editing: false)
            }
            return
        }
        if fromStatusItem && !s.pinWidget && s.widgetRings.isEmpty {
            beginMeasuredStatusOpening(envelope: envelope)
            return
        }
        composerReveal?.invalidate()
        s.composerControlsVisible = false
        s.statusShellOpening = fromStatusItem
        withAnimation(transition, completionCriteria: .removed) {
            showComposer(editing: false)
        } completion: {
            self.releaseComposerSpace(envelope)
        }
        let contentLead = fromStatusItem ? EntryMotion.statusContentLead : EntryMotion.openContentLead
        let contentAnimation: Animation = fromStatusItem
            ? .spring(response: 0.60, dampingFraction: 0.70, blendDuration: 0)
            : .easeOut(duration: 0.13)
        afterComposerStage(contentLead) { desktop in
            guard desktop.s.showWidget && desktop.s.composerOpen else { return }
            withAnimation(contentAnimation) {
                desktop.s.composerControlsVisible = true
                // The original uses the same elementsAppeared transition for this control.
                if fromStatusItem { desktop.s.statusControlVisible = true }
            }
        }
    }
    private func beginMeasuredStatusOpening(envelope: UUID) {
        composerReveal?.invalidate()
        statusOpeningFrames?.invalidate()
        s.measuredStatusOpening = true
        s.statusOpenProgress = 0
        s.statusControlVisible = false
        s.composerControlsVisible = false
        showComposer(editing: false)
        // Render from monotonic time in the common run-loop modes, including
        // while the panel becomes key. No queued SwiftUI animation is needed
        // to turn the first visible shell frame into the rest of the reveal.
        let began = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusOpeningFrames === timer, self.s.showWidget, self.s.composerOpen else {
                    timer.invalidate()
                    return
                }
                let seconds = ProcessInfo.processInfo.systemUptime - began
                self.s.statusOpenProgress = CGFloat(min(1, seconds / EntryMotion.statusOpenDuration))
                if seconds >= 0.12 && self.statusDismissal == nil && !self.s.composerControlsVisible {
                    self.s.statusControlVisible = true
                    self.s.composerControlsVisible = true
                }
                guard self.s.statusOpenProgress == 1 else { return }
                timer.invalidate()
                self.statusOpeningFrames = nil
                if self.s.statusControlVisible && self.s.composerControlsVisible {
                    self.s.measuredStatusOpening = false
                }
                if self.statusDismissal == nil { self.releaseComposerSpace(envelope) }
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        statusOpeningFrames = clock
    }

    private func afterComposerStage(_ delay: TimeInterval, _ action: @escaping @MainActor (Desktop) -> Void) {
        let stage = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.composerReveal = nil
                action(self)
            }
        }
        composerReveal = stage
        RunLoop.main.add(stage, forMode: .common)
    }
    func showComposer(editing: Bool = true) {
        if statusOpening != nil {
            cancelStatusOpening()
            s.statusControlVisible = true
        }
        setWidget(true)
        if !s.composerOpen { s.mode = s.defaultMode }
        s.composerEditing = editing
        setComposer(true)
        if editing { focusComposerText() }
        else { widget.orderFrontRegardless() }
    }
    func openPresetTitle() {
        guard s.composerOpen, !s.composerEditing, s.scrub == nil else { return }
        playQuickEntryConfirmation()
        let spring: Animation? = motionEnabled ? .interpolatingSpring(mass: 1, stiffness: 180, damping: 12) : nil
        withAnimation(spring) { focusComposerText(afterPresetExpansion: spring != nil) }
    }
    func focusComposerText(duration: Bool = false, afterPresetExpansion: Bool = false) {
        guard s.composerOpen else { return }
        pendingPresetFocus = nil
        cancelStretchFocus()
        composerReveal?.invalidate()
        let abandonedClose = composerClosing ? composerRelease?.id : nil
        composerClosing = false
        s.composerControlsVisible = true
        s.statusControlVisible = true
        s.composerEditing = true
        widget.makeKeyAndOrderFront(nil)
        s.composerField = afterPresetExpansion ? nil : (duration ? .duration : .title)
        if afterPresetExpansion {
            let request = UUID()
            pendingPresetFocus = request
            afterComposerStage(0.10) { desktop in
                guard desktop.pendingPresetFocus == request else { return }
                desktop.pendingPresetFocus = nil
                guard desktop.s.composerOpen, desktop.s.composerEditing,
                      desktop.s.composerField == nil, desktop.widget.isKeyWindow,
                      !(desktop.widget.firstResponder is NSTextView) else { return }
                desktop.s.composerField = .title
            }
        }
        if let abandonedClose { releaseComposerSpace(abandonedClose) }
        refresh()
    }
    func startTimer(_ title: String, due: Date, transition: Animation?) {
        guard s.composerOpen, s.showWidget else { return }
        cancelStretchFocus()
        composerReveal?.invalidate()
        composerClosing = false

        let transient = !s.pinWidget
        // A successful transient save reveals the new ring and add control
        // before hiding the panel; the timer is already committed to disk.
        let saved: Bool
        if let transition, let releaseID = reserveComposerReleaseSpace() {
            var committed = false
            withAnimation(transition, completionCriteria: .removed) {
                if transient { s.showingSavedPreview = true }
                committed = s.create(title, due: due)
            } completion: {
                self.releaseComposerSpace(releaseID)
            }
            saved = committed
        } else {
            saved = withAnimation(transition) {
                if transient { s.showingSavedPreview = true }
                return s.create(title, due: due)
            }
        }
        if saved {
            confirmEntryHaptic()
            if transient { scheduleSavedPreviewHide() }
        } else {
            endSavedPreview()
            s.composerControlsVisible = true
        }
    }

    private func scheduleSavedPreviewHide() {
        savedPreviewTimer?.invalidate()
        let timer = Timer(timeInterval: TransientSavePreview.visibleTime, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.savedPreviewTimer === fired else { return }
                self.savedPreviewTimer = nil
                guard TransientSavePreview.shouldDismiss(visible: self.s.showWidget, pinned: self.s.pinWidget,
                                                          editorOpen: self.s.composerOpen, menuOpen: self.timerMenuOwner != nil) else {
                    self.endSavedPreview()
                    return
                }
                self.dismissTransientWidget()
            }
        }
        savedPreviewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func endSavedPreview() {
        savedPreviewTimer?.invalidate()
        savedPreviewTimer = nil
        if s.showingSavedPreview { s.showingSavedPreview = false }
    }

    func confirmEntryHaptic() {
        guard !testing, s.audioHaptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
    func committedStretchFeedback() {
        guard s.scrub != nil else { return }
        playQuickEntryConfirmation()
    }
    private func playQuickEntryConfirmation() {
        guard !testing, s.dragSounds || s.audioHaptics else { return }
        let hasCollapseSound = !s.dragSounds || cues.playStretchCollapse()
        if hasCollapseSound && s.audioHaptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    func durationAdjusted() {
        guard !testing, s.scrub != nil, s.dragSounds || s.audioHaptics else { return }
        cues.playDetent(step: s.draftMinutes, audible: s.dragSounds) { [weak self] in
            guard let self, self.s.audioHaptics else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    func highlightDurationEditor(isStillFocused: @escaping () -> Bool) {
        // FocusState commits at the end of the current layout transaction.
        DispatchQueue.main.async { [weak self] in
            guard let self, isStillFocused(), self.s.composerEditing,
                  let editor = self.widget.firstResponder as? NSTextView,
                  editor.isFieldEditor, editor.string == self.s.draftTime else { return }
            editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        }
    }
    func setComposer(_ expanded: Bool, keepTransitionSpace: Bool = false, revealControls: Bool = true) {
        s.composerOpen = expanded
        if !expanded {
            pendingPresetFocus = nil
            statusOpeningFrames?.invalidate()
            statusOpeningFrames = nil
            s.statusShellOpening = false
            s.measuredStatusOpening = false
            s.statusOpenProgress = 1
            cancelStretchFocus()
            composerReveal?.invalidate()
            composerClosing = false
            if revealControls { s.composerControlsVisible = true }
            if !keepTransitionSpace { composerRelease = nil }
            endComposerDrag(); s.composerEditing = false; s.composerField = nil
            s.draftTime = "1"; s.draftTitle = ""; s.draftMinutes = 1; s.invalidTime = false
        }
        refresh()
    }
    func adjustComposerWidth() { layoutWidget() }
    func freezeScrubAnchor() {
        cancelStretchFocus()
        if !testing && (s.dragSounds || s.audioHaptics) { cues.beginDrag(audible: s.dragSounds) }
        s.scrubCenterX = widget.frame.midX
        noteEntryInteraction()
    }
    func endComposerDrag() {
        cues.endDrag()
        s.endScrub()
    }

    func settleComposerStretch(reservation: UUID) {
        let motion = Animation.interpolatingSpring(mass: 1, stiffness: ComposerRelease.stiffness,
                                                  damping: ComposerRelease.damping)
        composerReveal?.invalidate()
        pendingStretchFocus = reservation
        s.stretchReleasing = true
        withAnimation(motion) {
            endComposerDrag()
            s.composerField = nil
            s.composerEditing = true
        }
        widget.makeKeyAndOrderFront(nil)

        afterComposerStage(ComposerRelease.editorHandoff) { desktop in
            guard desktop.canContinueStretchRelease(reservation) else { return }
            desktop.pendingStretchFocus = nil
            desktop.s.stretchReleasing = false
            // Do not move the caret if the user already clicked or began typing.
            if desktop.widget.isKeyWindow && desktop.s.composerField == nil &&
               !(desktop.widget.firstResponder is NSTextView) {
                desktop.s.composerField = .title
            }
            desktop.releaseComposerSpace(reservation)
        }
    }

    private func canContinueStretchRelease(_ reservation: UUID) -> Bool {
        guard pendingStretchFocus == reservation else { return false }
        if composerRelease?.id == reservation, s.showWidget, s.composerOpen { return true }
        cancelStretchFocus()
        return false
    }

    private func cancelStretchFocus() {
        guard let reservation = pendingStretchFocus else { return }
        pendingStretchFocus = nil
        s.stretchReleasing = false
        composerReveal?.invalidate()
        composerReveal = nil
        releaseComposerSpace(reservation)
    }

    func closeQuickEntry() {
        guard s.showWidget else { return }
        if !s.pinWidget {
            // Dismiss only the transient editor. Existing reminders keep running.
            dismissTransientWidget(discardComposer: true)
        } else if s.composerOpen && !composerClosing {
            toggleComposer(transition: motionEnabled ? .spring(response: 0.35, dampingFraction: 0.83) : nil)
        }
    }
    // Hold the AppKit window still while its SwiftUI content animates into the editor.
    // Reserving the envelope up front also leaves room for spring overshoot.
    func reserveComposerReleaseSpace() -> UUID? {
        guard motionEnabled, widget.isVisible else { return nil }
        let editorWidth = QuickGeometry.panelWidth(composer: QuickGeometry.maxEditor, entryWidths: s.entryWidths) * s.widgetDensity.scale
        let id = UUID()
        composerRelease = (id, max(widget.frame.width, s.widgetWidth * s.widgetDensity.scale, editorWidth) + 32)
        layoutWidget(animated: false)
        return id
    }
    func releaseComposerSpace(_ id: UUID) {
        guard composerRelease?.id == id else { return }
        composerRelease = nil
        layoutWidget(animated: false)
    }
    func hover(_ id: UUID, entered: Bool) {
        if entered {
            hoverExit?.cancel()
            guard s.hoverEntry != id else { return }
            s.hoverEntry = id
            layoutWidget(animated: false)
        } else if s.hoverEntry == id {
            hoverExit?.cancel()
            hoverExit = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                guard let self, self.s.hoverEntry == id else { return }
                self.s.hoverEntry = nil
                self.layoutWidget(animated: false)
            }
        }
    }
    private func layoutWidget(animated: Bool = true) {
        guard let widget else { return }
        let frame = widget.frame
        let screen = widget.screen ?? NSScreen.main
        let scale = s.widgetDensity.scale
        let panelHeight = QuickGeometry.height * scale
        let desiredWidth = max(s.widgetWidth * scale, composerRelease?.width ?? 0)
        let widthWithPadding = min(desiredWidth, screen?.visibleFrame.width ?? desiredWidth)
        guard widgetWidthTarget != widthWithPadding || abs(frame.height - panelHeight) > 0.5 else { return }
        widgetWidthTarget = widthWithPadding
        let next = QuickGeometry.resized(frame, to: widthWithPadding, within: screen?.visibleFrame, centerX: s.scrubCenterX, targetHeight: panelHeight)
        guard frame != next else { return }
        if animated && motionEnabled && widget.isVisible && s.scrub == nil && composerRelease == nil {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                widget.animator().setFrame(next, display: true)
            }
        } else { widget.setFrame(next, display: s.scrubProgress == nil) }
    }
    private func updateWidgetOpacity(occluded: Bool, animated: Bool = true, lostKeyFocus: Bool = false) {
        guard let widget else { return }
        let alpha = occluded || !s.showWidget ? 0.0 : s.opacity
        widget.ignoresMouseEvents = occluded || !s.showWidget
        guard widgetOpacityTarget != alpha else { return }
        widgetOpacityTarget = alpha
        if motionEnabled && animated && widget.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                let focusDismissal = alpha == 0 && lostKeyFocus
                context.duration = focusDismissal ? Self.focusLossFadeDuration : Self.widgetFadeDuration
                context.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : (focusDismissal ? .easeIn : .easeInEaseOut))
                widget.animator().alphaValue = alpha
            }
        } else { widget.alphaValue = alpha }
    }
    @objc private func menuClick(_ sender: Any?) {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() }
        else { toggleFromStatusItem() }
    }
    private func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Widget", action: #selector(menuEntry), keyEquivalent: "").target = self
        menu.addItem(withTitle: "History", action: #selector(menuHistory), keyEquivalent: "h").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        let cancel = menu.addItem(withTitle: "Cancel Last Reminder", action: #selector(cancelLastReminder), keyEquivalent: "")
        cancel.target = self
        cancel.isEnabled = s.timeline.lastCancellableReminder != nil
        menu.autoenablesItems = false
        menu.addItem(.separator())
        let pin = menu.addItem(withTitle: "Always on Desktop", action: #selector(menuToggle), keyEquivalent: "")
        pin.target = self
        pin.state = s.pinWidget ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Tockpin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        return menu
    }

    private func showMenu() {
        bar.menu = statusMenu()
        defer { bar.menu = nil }
        bar.button?.performClick(nil)
    }
    @objc func cancelLastReminder() {
        guard let row = s.timeline.lastCancellableReminder else { return }
        s.finish(row, cancel: true)
    }
    @objc func menuToggle() { setWidgetPinned(!s.pinWidget) }
    @objc func menuEntry() { showComposer() }
    @objc func menuHistory() { history() }
    @objc func menuSettings() { settings() }
    @objc func quickMenu(_ item: NSMenuItem) { quick(item.tag) }
    func quick(_ minutes: Int) {
        let due = Date().addingTimeInterval(Double(minutes) * 60)
        // A global preset is a reminder, not a save of the current editor.
        // Do not reveal a hidden panel, interrupt a drag, or consume a draft.
        let preview = TransientSavePreview.mayPreviewShortcut(
            visible: s.showWidget, pinned: s.pinWidget, editorOpen: s.composerOpen,
            menuOpen: timerMenuOwner != nil, transitionInProgress: statusOpening != nil || statusDismissal != nil
        )
        guard s.create("", due: due, kind: .reminder, keepComposer: true) else { return }
        if preview {
            s.showingSavedPreview = true
            scheduleSavedPreviewHide()
        }
    }

    @discardableResult
    private func window<V: View>(_ title: String, size: NSSize = NSSize(width: 550, height: 440),
                                 view: V, present: Bool = true) -> NSWindow {
        let w: NSWindow
        if let previous = windows[title] { w = previous }
        else {
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = title; w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: view)
            w.center()
            if !testing { w.setFrameAutosaveName(title) }
            windows[title] = w
        }
        if present { NSApp.activate(); w.makeKeyAndOrderFront(nil) }
        return w
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Tockpin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"),
                                    ("Copy", #selector(NSText.copy(_:)), "c"),
                                    ("Paste", #selector(NSText.paste(_:)), "v"),
                                    ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func presentSettings(_ window: NSWindow) {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        // A status item menu can finish tracking after its action. Reassert focus
        // once that event unwinds, but never revive a window closed since opening.
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !window.isMiniaturized,
                  NSApp.activationPolicy() == .regular, !window.isKeyWindow else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    func history() {
        s.showHistory = true
        window("History", size: NSSize(width: 680, height: 560), view: Records(s: s))
        if let history = windows["History"] {
            history.styleMask.insert(.fullSizeContentView)
            history.titleVisibility = .hidden
            history.titlebarAppearsTransparent = true
            history.contentMinSize = NSSize(width: 470, height: 355)
        }
    }
    func settings() {
        let settings = window("Tockpin Settings", size: NSSize(width: 550, height: 256),
                              view: Preferences(s: s, app: self), present: false)
        settings.title = "Settings"
        settings.styleMask.insert(.fullSizeContentView)
        settings.titleVisibility = .hidden
        settings.titlebarAppearsTransparent = true
        settings.contentMinSize = NSSize(width: 550, height: 256)
        settings.collectionBehavior.insert(.moveToActiveSpace)
        if settingsCloseObserver == nil {
            settingsCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: settings, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stopShortcutRecording()
                    self?.setFocusPreview(false)
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        presentSettings(settings)
        fitSettingsPage(s.settingsTab)
        checkNotificationStatus()
    }
    func fitSettingsPage(_ tab: Int) {
        guard let window = windows["Tockpin Settings"], window.isVisible else { return }
        let heights: [CGFloat] = [256, 550, 630, 472, 540, 574, 396]
        let target = heights.indices.contains(tab) ? heights[tab] : heights[0]
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
        let frame = window.frame
        let height = min(target, visible.map { $0.height - 24 } ?? target)
        guard abs(height - frame.height) > 1 else { return }
        let top = max((visible?.minY ?? (frame.maxY - height)) + height, frame.maxY)
        // One layout pass at the end of the tab transaction. AppKit's
        // animated setFrame blocks while SwiftUI repeatedly relays out the page.
        window.setFrame(NSRect(x: frame.minX, y: top - height, width: frame.width, height: height),
                        display: false, animate: false)
    }
    func showWelcome() { window("Welcome to Tockpin", size: NSSize(width: 560, height: 390), view: WelcomeView(s: s, app: self)) }
    func finishWelcome() {
        s.prefs.set(true, forKey: "hasCompletedOnboarding")
        windows["Welcome to Tockpin"]?.close()
    }
    func openSystemSettings(reminders: Bool) {
        let path = reminders ? "com.apple.preference.security?Privacy_Reminders" : "com.apple.Notifications-Settings.extension"
        if let url = URL(string: "x-apple.systempreferences:" + path) { NSWorkspace.shared.open(url) }
    }
    func checkNotificationStatus() {
        guard let service = systemNotifications else { return }
        Task { @MainActor in s.notificationStatus = await service.statusLabel() }
    }
    func requestNotifications() {
        guard let service = systemNotifications else { return }
        Task { @MainActor in
            do { try await service.authorize(); s.notificationNote = "Notification permission granted." }
            catch { s.notificationNote = error.localizedDescription }
            s.notificationStatus = await service.statusLabel()
        }
    }
    private func selectedAlertSound(for kind: Kind) -> AlertSoundChoice {
        AlertSoundChoice(kind: kind, enabled: s.sound, alternate: s.alternateAlertSound, taskEnabled: s.taskAlertSound)
    }
    func previewSelectedNotification() {
        if s.fullScreen { previewFullscreenAlert(); return }
        guard let service = systemNotifications else { return }
        Task { @MainActor in
            do {
                try await service.deliver(id: UUID(), title: "This is a test notification from Tockpin", kind: .reminder,
                                          sound: selectedAlertSound(for: .reminder), interactive: false)
                s.notificationNote = "Test notification sent successfully."
            } catch { s.notificationNote = error.localizedDescription }
        }
    }
    func setFocusPreview(_ playing: Bool) {
        guard s.focusSoundPreview != playing else { return }
        s.focusSoundPreview = playing
        refresh()
    }
    func previewCue(_ cue: CuePlayer.Cue) {
        if cue == .dragTick { cues.previewDrag(); return }
        cues.selectAlternateAlert(s.alternateAlertSound)
        cues.play(cue)
    }

    func setAlertDimming(_ value: Double) {
        s.alertDim = value
        overlays.forEach { ($0.contentView as? AlertSurface)?.setDimming(value) }
    }

    func previewFullscreenAlert() {
        guard displayed == nil, !alertPreviewActive else { return }
        alertPreviewActive = true
        s.alertClock = AlertCountdown(deadline: s.autoClose ? Date().addingTimeInterval(AlertCountdown.duration) : nil)
        updateWidgetOpacity(occluded: true)
        updateIdleHide()
        let preview = Entry(title: "This is a test notification from Tockpin", kind: .reminder, dueAt: Date(), alerted: true)
        present(preview, preview: true)
        if !testing && selectedAlertSound(for: .reminder) != .silent {
            previewCue(.reminder)
        }
        let clock = Timer(timeInterval: s.autoClose ? AlertCountdown.duration : 12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissAlertPreview() }
        }
        alertPreviewTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func dismissAlertPreview() {
        guard alertPreviewActive else { return }
        alertPreviewActive = false
        alertPreviewTimer?.invalidate()
        alertPreviewTimer = nil
        clearOverlays(animated: motionEnabled)
        refresh()
    }

    func setFullScreenAlert(_ fullScreen: Bool) {
        if fullScreen {
            s.fullScreen = true
            refresh()
            return
        }
        guard let systemNotifications else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await systemNotifications.authorize()
                s.error = nil
                regularAttempted.formIntersection(regularPosted.union(regularDeliveries.keys))
                s.fullScreen = false
                refresh()
            } catch {
                s.error = error.localizedDescription
            }
        }
    }

    private func handleNotification(_ id: UUID, action: SystemNotifications.Action) {
        if case .open = action { showComposer(editing: false); return }
        guard let row = s.timeline.pending.first(where: { $0.id == id }) else { return }
        switch action {
        case .open: break
        case .complete: s.finish(row)
        case .snooze(let minutes): s.extend(row, by: minutes)
        }
    }

    private func refreshRegularAlerts() {
        guard let systemNotifications else { return }
        let pending = s.timeline.pending
        let activeIDs = Set(pending.map(\.id))
        // Prune only timers that ended or were rescheduled. Previously posted alerts can
        // remain in Notification Center when the presentation mode changes.
        for id in regularAttempted.subtracting(activeIDs) {
            regularDeliveries.removeValue(forKey: id)?.cancel()
            regularAttempted.remove(id)
            regularPosted.remove(id)
            systemNotifications.remove(id)
        }
        guard !s.fullScreen else { return }
        for row in pending where regularAttempted.insert(row.id).inserted {
            regularDeliveries[row.id] = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.regularDeliveries[row.id] = nil }
                do {
                    try await systemNotifications.deliver(id: row.id, title: row.title, kind: row.kind,
                                                          sound: self.selectedAlertSound(for: row.kind))
                    if !self.s.timeline.pending.contains(where: { $0.id == row.id }) {
                        systemNotifications.remove(row.id)
                    } else if !Task.isCancelled {
                        self.regularPosted.insert(row.id)
                    }
                } catch is CancellationError {
                    // Timer state changed while the request was pending.
                } catch {
                    self.s.error = error.localizedDescription
                }
            }
        }
    }

    private func bounceWidgetIfVisible() {
        guard motionEnabled && s.widgetBounce && s.showWidget && displayed == nil else { return }
        bounceJob?.cancel()
        withAnimation(.easeOut(duration: 0.10)) { s.widgetBounceScale = 1.06 }
        bounceJob = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(0.10)) } catch { return }
            guard let self else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { self.s.widgetBounceScale = 1 }
        }
    }

    private func scheduleCountdownTick() {
        let now = Date()
        let entry = s.timeline.statusEntry.flatMap { $0.alerted ? nil : $0 }
        let next = entry.map { StatusCountdown.next(now: now, dueAt: $0.dueAt) }
            ?? (delay: 10, atDeadline: false)
        let target = now.addingTimeInterval(next.delay)
        // Keep any already scheduled earlier refresh that cannot cross a new deadline.
        if let timer, timer.isValid,
           timer.fireDate.addingTimeInterval(next.atDeadline ? timer.tolerance : 0) <= target { return }
        timer?.invalidate()
        let clock = Timer(fire: target, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                self.s.tick()
                // A persistence error can bypass TimerState's onChange callback.
                self.scheduleCountdownTick()
            }
        }
        clock.tolerance = next.atDeadline ? 0 : min(0.1, next.delay * 0.1)
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func updateTrayLabel(_ stamp: String, entryID: UUID?, button: NSStatusBarButton) {
        let sameEntry = entryID != nil && trayEntryID == entryID
        trayEntryID = entryID
        guard trayLabel != stamp else {
            if !sameEntry, let trayFormatClock {
                trayFormatClock.invalidate()
                self.trayFormatClock = nil
                button.image = TrayDisplay.image(stamp)
            }
            return
        }
        let previous = trayLabel
        trayLabel = stamp
        trayFormatClock?.invalidate()
        trayFormatClock = nil
        button.setAccessibilityLabel(stamp.isEmpty ? "Tockpin" : "Tockpin, \(stamp)")
        guard motionEnabled, sameEntry, StatusCountdown.crossesFinalMinute(from: previous, to: stamp) else {
            button.image = TrayDisplay.image(stamp)
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak button] clock in
            MainActor.assumeIsolated {
                guard let self, let button, self.trayFormatClock === clock,
                      self.trayLabel == stamp, self.trayEntryID == entryID else {
                    clock.invalidate()
                    return
                }
                let fraction = (ProcessInfo.processInfo.systemUptime - began) / StatusCountdown.formatTransitionDuration
                if fraction >= 1 {
                    clock.invalidate()
                    self.trayFormatClock = nil
                    button.image = TrayDisplay.image(stamp)
                } else {
                    button.image = TrayDisplay.image(stamp, previous: previous, progress: fraction)
                }
            }
        }
        trayFormatClock = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func refresh() {
        scheduleCountdownTick()
        if !testing {
            cues.selectAlternateAlert(s.alternateAlertSound)
            let timedTask = s.timeline.active.contains { $0.kind == .task && !$0.alerted }
            cues.updateFocus(s.focusSoundPreview || (s.focusMode && s.focusSoundsEnabled && timedTask) ? s.focusTrack : .off)
        }
        let dueDates = Dictionary(uniqueKeysWithValues: s.timeline.pending.map { ($0.id, $0.dueAt) })
        let newlyDue = dueDates.contains { knownDueDates[$0.key] != $0.value }
        knownDueDates = dueDates
        if newlyDue {
            if s.fullScreen { bounceAfterAlert = true }
            else { bounceWidgetIfVisible() }
        }
        let hasEntries = !s.activeWidgetRings.isEmpty
        let becameEmpty = trayHadEntries && !hasEntries
        trayHadEntries = hasEntries
        if becameEmpty && s.showWidget && !s.composerOpen && entryVisibility.mayHideEmptyTray {
            dismissTransientWidget()
        }
        if let b = bar?.button {
            let row = s.timeline.statusEntry
            let stamp = row.map { $0.alerted ? "Due" : StatusCountdown.label(now: s.now, dueAt: $0.dueAt) } ?? ""
            updateTrayLabel(stamp, entryID: row?.id, button: b)
            b.toolTip = row?.title ?? "Tockpin"
        }
        layoutWidget()
        refreshRegularAlerts()
        let pendingDates = Dictionary(s.timeline.pending.map { ($0.id, $0.dueAt) }, uniquingKeysWith: { _, newest in newest })
        dismissedOverlays = dismissedOverlays.filter { pendingDates[$0.key] == $0.value }
        let candidate = s.fullScreen ? s.timeline.pending.first(where: {
            dismissedOverlays[$0.id] != $0.dueAt &&
            (!regularAttempted.contains($0.id) || (!regularPosted.contains($0.id) && regularDeliveries[$0.id] == nil))
        }) : nil
        if alertPreviewActive {
            guard candidate != nil else { updateIdleHide(); return }
            alertPreviewActive = false
            alertPreviewTimer?.invalidate()
            alertPreviewTimer = nil
        }
        updateWidgetOpacity(occluded: candidate != nil)
        updateIdleHide()
        guard candidate?.id != displayed else { return }
        closingAlarm?.cancel(); closingAlarm = nil
        guard let row = candidate else { clearOverlays(animated: motionEnabled); return }
        displayed = row.id
        resetAlertCountdown(for: row)
        if s.sound && !testing && (row.kind == .reminder || s.taskAlertSound) { cues.play(row.kind == .reminder ? .reminder : .task) }
        present(row)
    }

    private func resetAlertCountdown(for row: Entry) {
        s.alertClock = AlertCountdown(deadline: s.autoClose ? Date().addingTimeInterval(AlertCountdown.duration) : nil)
        scheduleAlertCountdown(for: row)
    }

    private func scheduleAlertCountdown(for row: Entry) {
        closingAlarm?.cancel()
        closingAlarm = nil
        guard !testing, let deadline = s.alertClock.deadline else { return }
        closingAlarm = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) } catch { return }
            guard let self, self.displayed == row.id, self.s.alertClock.deadline == deadline else { return }
            self.timeoutOverlay(row)
        }
    }

    private func alarmMenuChanged(_ open: Bool, for row: Entry) {
        guard displayed == row.id else { return }
        if open { s.alertClock.pause(at: Date()) }
        else { s.alertClock.resume(at: Date()) }
        scheduleAlertCountdown(for: row)
    }

    private func timeoutOverlay(_ row: Entry) {
        switch row.kind {
        case .reminder:
            // Retire the local alert without marking a linked Apple reminder
            // complete when the user never acknowledged it.
            s.finish(row, mirrorToReminders: false)
        case .task:
            // Hiding the alert is not an explicit user confirmation of work done.
            dismissedOverlays[row.id] = row.dueAt
            refresh()
        }
    }
    private func clearOverlays(animated: Bool = false) {
        closingAlarm?.cancel(); closingAlarm = nil
        let retiring = overlays
        retiring.forEach { ($0.contentView as? AlertSurface)?.cancelReveal() }
        overlays.removeAll()
        displayed = nil
        s.alertClock = AlertCountdown()
        guard !retiring.isEmpty else { return }
        if animated {
            retiring.forEach { $0.ignoresMouseEvents = true; $0.resignKey() }
            for panel in retiring {
                let finish: @MainActor () -> Void = { [weak self] in
                    panel.orderOut(nil); panel.close()
                    if let self, self.displayed == nil, self.bounceAfterAlert {
                        self.bounceAfterAlert = false
                        self.bounceWidgetIfVisible()
                    }
                }
                if let surface = panel.contentView as? AlertSurface { surface.withdraw(completion: finish) }
                else { finish() }
            }
        } else {
            retiring.forEach { $0.orderOut(nil); $0.close() }
        }
    }
    private func present(_ row: Entry, preview: Bool = false) {
        let dismiss: (() -> Void)? = preview ? { [weak self] in self?.dismissAlertPreview() } : nil
        func makeContent(for surface: AlertSurface) -> AlarmView {
            AlarmView(s: s, row: row, dismissPreview: dismiss,
                      menuChanged: { [weak self] open in self?.alarmMenuChanged(open, for: row) },
                      presentation: surface.presentation)
        }
        if !overlays.isEmpty, overlays.allSatisfy({ $0.contentView is AlertSurface }) {
            for panel in overlays {
                if let surface = panel.contentView as? AlertSurface {
                    surface.setAlert(makeContent(for: surface))
                }
            }
            return
        }
        let animate = motionEnabled
        for screen in NSScreen.screens {
            let rect = screen.frame
            let p = KeyPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false, screen: nil)
            p.isReleasedWhenClosed = false
            p.title = "Tockpin Alert"
            p.setFrame(rect, display: false); p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.hidesOnDeactivate = false
            p.isOpaque = false; p.backgroundColor = .clear
            p.hasShadow = false
            let surface = AlertSurface(frame: NSRect(origin: .zero, size: rect.size))
            surface.setDimming(s.alertDim)
            surface.setAlert(makeContent(for: surface))
            surface.prepare(animated: animate)
            p.contentView = surface
            p.orderFrontRegardless(); overlays.append(p)
            surface.begin(animated: animate)
        }
        if !testing { overlays.first?.makeKey() }
    }
    private func setupKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, ref in
            guard let event, let ref else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let r = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard r == noErr else { return r }
            let owner = Unmanaged<Desktop>.fromOpaque(ref).takeUnretainedValue()
            let action = Int(key.id)
            Task { @MainActor in
                if action == 0 { owner.toggleFromWidgetShortcut() }
                else if (1...4).contains(action) { owner.quick(owner.s.fastReminderMinutes[action - 1]) }
                else if action == 5 { owner.history() }
                else if action == 6 { owner.settings() }
                else if action == 7 { owner.cancelLastReminder() }
            }
            return noErr
        }, 1, &spec, ptr, &handler)
        guard status == noErr else { s.error = "Global shortcuts could not be registered."; return }
        if let data = s.prefs.data(forKey: "customShortcuts"),
           let stored = try? JSONDecoder().decode([Int: ShortcutBinding].self, from: data) {
            s.recordedShortcuts = stored.filter { (0...7).contains($0.key) }
        }
        for id in 0...7 {
            let binding = shortcut(id)
            if let ref = registerShortcut(binding, id: id) { ownHotkeys[id] = ref }
            else { s.shortcutNote = "A shortcut is already in use. Choose a different combination." }
        }
    }

    struct ShortcutBinding: Codable, Equatable {
        let code: UInt32
        let flags: UInt32
        let label: String
        func matches(_ other: Self) -> Bool { code == other.code && flags == other.flags }
    }

    private func defaultShortcut(_ id: Int) -> ShortcutBinding {
        let codes = [kVK_Space, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_H, kVK_ANSI_Comma, kVK_Delete]
        let keys = ["Space", "1", "2", "3", "4", "H", ",", "⌫"]
        return ShortcutBinding(code: UInt32(codes[id]), flags: UInt32(controlKey | optionKey), label: "⌃⌥" + keys[id])
    }
    func shortcut(_ id: Int) -> ShortcutBinding { s.recordedShortcuts[id] ?? defaultShortcut(id) }
    private func registerShortcut(_ binding: ShortcutBinding, id: Int) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(binding.code, binding.flags, EventHotKeyID(signature: 0x44544D50, id: UInt32(id)),
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }
    private func replaceShortcut(_ binding: ShortcutBinding, id: Int, reset: Bool = false) {
        if (0...7).contains(where: { $0 != id && shortcut($0).matches(binding) }) {
            s.shortcutNote = "That shortcut is already assigned in Tockpin."
            return
        }
        let previous = shortcut(id)
        if let ref = ownHotkeys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        guard let new = registerShortcut(binding, id: id) else {
            ownHotkeys[id] = registerShortcut(previous, id: id)
            s.shortcutNote = "macOS couldn’t register that shortcut. Try a combination that isn’t already in use."
            return
        }
        ownHotkeys[id] = new
        if reset { s.recordedShortcuts.removeValue(forKey: id) }
        else { s.recordedShortcuts[id] = binding }
        s.prefs.set(try? JSONEncoder().encode(s.recordedShortcuts), forKey: "customShortcuts")
        s.shortcutNote = nil
    }
    func resetShortcut(_ id: Int) {
        stopShortcutRecording()
        replaceShortcut(defaultShortcut(id), id: id, reset: true)
    }
    func stopShortcutRecording() {
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        shortcutMonitor = nil
        s?.recordingShortcut = nil
    }
    func recordShortcut(_ id: Int) {
        stopShortcutRecording()
        s.recordingShortcut = id
        s.shortcutNote = nil
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.s.recordingShortcut == id, event.window === self.windows["Tockpin Settings"] else { return false }
                if event.keyCode == UInt16(kVK_Escape) { self.stopShortcutRecording(); return true }
                let flags = event.modifierFlags
                guard flags.contains(.command) || flags.contains(.control) else {
                    self.s.shortcutNote = "Use Command or Control. Add Option or Shift if you like."
                    return true
                }
                let parts: [(NSEvent.ModifierFlags, Int, String)] = [(.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
                    (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
                var mask: UInt32 = 0
                var label = ""
                for (flag, value, symbol) in parts where flags.contains(flag) { mask |= UInt32(value); label += symbol }
                let names = [kVK_Space: "Space", kVK_Delete: "⌫", kVK_Return: "↩", kVK_Tab: "⇥",
                             kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
                let key = names[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers?.uppercased() ?? "")
                let binding = ShortcutBinding(code: UInt32(event.keyCode), flags: mask, label: label + (key.isEmpty ? "Key \(event.keyCode)" : key))
                self.stopShortcutRecording()
                self.replaceShortcut(binding, id: id)
                return true
            }
            return handled ? nil : event
        }
    }
    private func showVisualFixture() {
        s.focusMode = true
        s.fullTaskText = true
        s.animateWidget = true
        s.mode = .reminder
        s.create("Example reminder", due: Date().addingTimeInterval(241))
        s.mode = .task
        s.create("Review draft", due: Date().addingTimeInterval(1081))
        s.mode = .reminder
        setWidget(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
            try? FileManager.default.removeItem(at: self.s.url.deletingLastPathComponent())
            NSApp.terminate(nil)
        }
    }

    private func runMotionSmoke() {
        func check(_ value: Bool, _ description: String) {
            print("\(value ? "PASS" : "FAIL") \(description)")
            smokeFailed = smokeFailed || !value
        }
        func handle(in view: NSView) -> ScrubHandle.TrackingView? {
            if let target = view as? ScrubHandle.TrackingView { return target }
            return view.subviews.lazy.compactMap { handle(in: $0) }.first
        }
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        guard motionEnabled, let host = widget.contentView else {
            print("Motion probe requires an active display with Reduce Motion off.")
            exit(2)
        }
        s.pinWidget = false
        check(!widget.isVisible && widget.alphaValue < 0.01, "unpinned widget is fully out after the fade")
        toggleFromStatusItem()
        let entryFrame = widget.frame
        check(widget.isVisible && !s.pinWidget, "primary click shows the native host without pinning")
        if statusOpening != nil {
            check(!s.composerOpen && !s.statusControlVisible, "a non-key host gets focus before editor reveal")
            spin(0.09)
        }
        check(s.composerOpen && !s.statusControlVisible && !s.composerControlsVisible,
              "editor reveal stages the shell before either control")
        spin(0.13)
        check(s.statusControlVisible && s.composerControlsVisible, "close control and capsule text share the menu-bar reveal stage")
        spin(0.40)
        check(widget.alphaValue > 0.95 && abs(widget.frame.minY - entryFrame.minY) < 1, "menu-bar reveal fades to full alpha without vertical drift")
        toggleFromStatusItem()
        spin(0.07)
        check(widget.isVisible && s.showWidget && s.statusExitProgress == 1 && statusDismissal != nil,
              "the menu-bar shell and close control contract inside the still-visible host")
        toggleFromStatusItem()
        spin(0.44)
        check(widget.isVisible && widget.alphaValue > 0.95 && s.statusExitProgress == 0 && statusDismissal == nil,
              "reopening during contraction cancels the hide and restores both controls")
        toggleFromStatusItem()
        spin(0.39)
        check(!widget.isVisible && !s.showWidget && widget.ignoresMouseEvents && hideWidgetTimer == nil,
              "the native window is removed after the contraction without a second fade")
        toggleFromStatusItem()
        spin(0.55)
        check(widget.isVisible && widget.alphaValue > 0.95 && s.statusExitProgress == 0,
              "a fresh open after the exit replays the shell and controls")
        let existing = s.timeline.active.count
        s.create("Existing timer during close", due: Date().addingTimeInterval(180), keepComposer: true)
        if s.showWidget { dismissTransientWidget() }
        spin(0.42)
        check(!s.composerOpen && s.timeline.active.count == existing + 1,
              "closing an unused editor leaves existing timers running, not a stale composer")
        if let row = s.timeline.active.first(where: { $0.title == "Existing timer during close" }) { s.finish(row) }
        toggleFromStatusItem()
        spin(0.84)
        let activeBeforeTransientSave = s.activeWidgetRings.count
        startTimer("Transient motion test", due: Date().addingTimeInterval(120), transition: nil)
        check(s.showWidget && !s.composerOpen && s.widgetRings.count == activeBeforeTransientSave + 1 &&
              s.showingSavedPreview && s.showsEntryControl,
              "transient save reveals the new ring and add control")
        spin(0.24)
        check(widget.isVisible && s.showingSavedPreview, "confirmation stays visible briefly after save")
        spin(0.76)
        check(!widget.isVisible && !s.composerOpen && !s.showingSavedPreview &&
              s.activeWidgetRings.count == activeBeforeTransientSave + 1,
              "confirmation hides without stopping the running reminder")
        if let row = s.timeline.active.first(where: { $0.title == "Transient motion test" }) { s.finish(row) }
        toggleFromStatusItem()
        if statusOpening != nil { spin(0.09) }
        idleHideTimer?.invalidate(); idleHideTimer = nil
        s.idleHideSeconds = 5
        updateIdleHide(delayOverride: 0.05)
        spin(0.43)
        check(!widget.isVisible && !s.composerOpen, "idle entry hides and leaves no orphan add button")
        toggleFromStatusItem()
        if statusOpening != nil { spin(0.09) }
        focusComposerText()
        s.draftTitle = "Keep this draft"
        updateIdleHide(delayOverride: 0.03)
        spin(0.13)
        check(widget.isVisible && s.draftTitle == "Keep this draft", "idle expiry never discards an active draft")
        setComposer(false)
        setWidgetPinned(true)
        spin(0.20)
        let samples: [[Double]] = [[10, 12, 14], [30, 60, 140], [10, 160, 85], [20, 120, 0]]
        for offsets in samples {
            setWidget(true)
            toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
            let widthAtOpen = widget.frame.width
            check(s.composerOpen && !s.composerControlsVisible && widget.frame.width == widthAtOpen,
                  "open shows the shell before the controls while the native panel holds its width")
            spin(0.22)
            check(s.composerControlsVisible, "quick-entry controls appear after the shell")
            spin(0.80)
            check(composerRelease == nil && abs(widget.frame.width - s.widgetWidth) < 1,
                  "opening settles to final width")
            host.layoutSubtreeIfNeeded()
            guard let knob = handle(in: host) else { check(false, "native grip mounted before test"); continue }
            let start = widget.convertPoint(toScreen: knob.convert(NSPoint(x: knob.bounds.midX, y: knob.bounds.midY), to: nil))
            func event(_ kind: NSEvent.EventType, at offset: Double) -> NSEvent? {
                NSEvent.mouseEvent(with: kind, location: widget.convertPoint(fromScreen: NSPoint(x: start.x + offset, y: start.y)),
                                  modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                  windowNumber: widget.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            }
            guard let down = event(.leftMouseDown, at: 0), let last = offsets.last else {
                check(false, "can create test down event"); continue
            }
            knob.mouseDown(with: down)
            for offset in offsets {
                if let drag = event(.leftMouseDragged, at: offset) { knob.mouseDragged(with: drag); spin(0.025) }
            }
            guard let up = event(.leftMouseUp, at: last) else { check(false, "can create test release event"); continue }
            knob.mouseUp(with: up)
            if last == 0 {
                spin(0.32)
                check(s.draftMinutes == 1 && !s.composerEditing && s.scrubProgress == nil,
                      "reversing to the origin does not enter the editor")
                setComposer(false)
                spin(0.45)
                continue
            }
            let held = composerRelease
            let afterRelease = widget.frame
            spin(0.045)
            check(held != nil && widget.frame == afterRelease, "AppKit window held steady at release: \(offsets)")
            check(s.composerEditing && s.composerField == nil &&
                  s.draftMinutes == 1 + Int(last / DurationScrub.pointsPerMinute),
                  "release shows editor immediately without stealing text focus: \(offsets)")
            spin(0.57)
            check(s.composerEditing && s.composerField == .title && widget.firstResponder is NSTextView,
                  "title editor gains keyboard focus after the release: \(offsets)")
            spin(1.0)
            check(composerRelease == nil && abs(widget.frame.width - s.widgetWidth) < 1, "release space returns to final editor width")
            if last == 85 {
                let deadline = Date().addingTimeInterval(120)
                startTimer("Motion test", due: deadline, transition: .spring(response: 0.35, dampingFraction: 0.83))
                let widthAtSubmit = widget.frame.width
                spin(0.05)
                check(!s.composerOpen && s.widgetRings.count == 1 && !s.showsEntryControl &&
                      composerRelease != nil && widget.frame.width == widthAtSubmit,
                      "submit swaps editor for a single ring while the native panel holds its width")
                spin(1.0)
                check(composerRelease == nil && abs(widget.frame.width - s.widgetWidth) < 1,
                      "submit settles straight to the final ring layout")
                if let row = s.widgetRings.first { s.finish(row) }
            }
            setComposer(false)
            spin(0.45)
        }
        toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
        spin(1.0)
        toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
        let closeWidth = widget.frame.width
        spin(0.025)
        check(s.composerOpen && !s.composerControlsVisible && widget.frame.width == closeWidth,
              "closing hides the controls before collapsing the shell")
        spin(0.75)
        check(!s.composerOpen && composerRelease == nil && abs(widget.frame.width - s.widgetWidth) < 1,
              "closing settles to idle without leaving a second resize")
        s.mode = .reminder
        s.create("تذكير تجريبي طويل لاختبار تنبيه ملء الشاشة", due: Date().addingTimeInterval(-1))
        s.tick()
        if let surface = overlays.first?.contentView as? AlertSurface {
            check(surface.presentationBegan && !surface.contentRevealBegan, "alert backdrop begins before the independently animated title and buttons")
            spin(0.78)
            check(surface.contentRevealBegan && abs(surface.backdrop.alphaValue - AlertSurface.backdropAlpha) < 0.02 && surface.content.alphaValue > 0.95,
                  "alert background and Arabic content reach the final visible state")
            clearOverlays(animated: true)
            spin(0.08)
            check(surface.exitPhase == 1, "alert starts by retiring the text")
            spin(0.26)
            check(surface.exitPhase == 2, "alert backdrop starts fading while the text is still moving")
            spin(0.62)
            check(surface.exitPhase == 4, "alert removes the panel when the backdrop fade ends")
        } else { check(false, "native motion alert surface is mounted") }
        clearOverlays()
        try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent())
        exit(smokeFailed ? 1 : 0)
    }

    private func runSmoke() {
        func check(_ value: @autoclosure () -> Bool, _ description: String) {
            print("\(value() ? "PASS" : "FAIL") \(description)")
            if !value() { smokeFailed = true }
        }
        func render(_ name: String) {
            guard let dir = ProcessInfo.processInfo.environment["TOCKPIN_SMOKE_PREVIEW"] else { return }
            guard let view = widget.contentView else { return }
            widget.appearance = NSAppearance(named: .darkAqua)
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(name + "-native.png"))
            }
        }
        check(!widget.hasShadow && !widget.isOpaque, "transparent widget has no extra AppKit shadow")
        let gripBounds = EntryGripMark().path(in: CGRect(x: 0, y: 0, width: 25, height: 34)).boundingRect
        check(NSImage(systemSymbolName: "plus", accessibilityDescription: nil) != nil &&
              QuickGeometry.button == 42 && QuickGeometry.statusControlRadius == 16,
              "creation control uses the system plus in its 42-point plate")
        check(abs(gripBounds.width - 9) < 0.1 && abs(gripBounds.height - 10.7) < 0.1,
              "grip uses three centred rounded strokes")
        check(bar.button?.image != nil, "menu bar status item initialized")
        check(NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).contains {
            $0.action == #selector(NSText.paste(_:)) && $0.keyEquivalent == "v"
        } == true, "the Edit menu routes Command-V to the active text field")
        let expectedSetupOrigin = URL(string: "https://example.workers.dev")
        check(RemoteConnection.setupOrigin(" https://example.workers.dev/mcp\n") == expectedSetupOrigin &&
              RemoteConnection.setupOrigin("example.workers.dev/setup/") == expectedSetupOrigin &&
              RemoteConnection.setupOrigin("http://example.workers.dev") == nil &&
              RemoteConnection.setupOrigin("https://example.workers.dev/authorize?state=anything") == nil,
              "self-hosted accepts safe endpoint formats but never OAuth links or HTTP")
        let testSetupKey = String(repeating: "a1", count: 32)
        check(RemoteConnection.setupKey("  " + testSetupKey + "\n") == testSetupKey &&
              RemoteConnection.setupKey("not-a-worker-setup-secret") == nil,
              "self-hosted validates the expected setup secret and trims clipboard whitespace")
        check(TrayDisplay.matchesNativeClockTypography,
              "menu bar timer matches native menu bar digit height and type traits")
        check(TrayDisplay.iconDiameter == 13.6 && TrayDisplay.image("2:40").size.height == TrayDisplay.image("40s").size.height,
              "menu bar timer keeps the icon and vertical alignment in both formats")
        let welcomeView = NSHostingView(rootView: WelcomeView(s: s, app: self))
        let historyView = NSHostingView(rootView: Records(s: s))
        let preferencesView = NSHostingView(rootView: Preferences(s: s, app: self))
        check(welcomeView.fittingSize.width >= 520, "first-run guide mounts")
        check(historyView.fittingSize.width >= 470, "searchable History mounts")
        for tab in 0...6 {
            s.settingsTab = tab
            preferencesView.layoutSubtreeIfNeeded()
            check(preferencesView.fittingSize.width >= 550, "Settings tab \(tab + 1) mounts")
        }
        s.settingsTab = 0
        settings()
        check(NSApp.activationPolicy() == .regular && windows["Tockpin Settings"]?.isVisible == true,
              "opening Settings shows its window and promotes to a Dock app")
        windows["Tockpin Settings"]?.close()
        check(NSApp.activationPolicy() == .accessory && bar.button != nil,
              "closing Settings removes the Dock entry without quitting the status item")
        check(shortcut(0).label == "⌃⌥Space" && !shortcut(1).matches(shortcut(2)), "global and fast shortcut defaults are distinct")
        check(!NSScreen.screens.isEmpty, "connected display")
        check(!widget.isVisible && !s.composerOpen, "cold start shows the status icon only")
        s.widgetDensity = .medium
        setFullscreenWidgetHidden(true)
        check(widget.collectionBehavior.contains(.fullScreenNone), "fullscreen hide setting changes native window behavior")
        setFullscreenWidgetHidden(false)
        check(widget.collectionBehavior.contains(.fullScreenAuxiliary), "fullscreen hide can be disabled")
        let pinItem = statusMenu().items.first { $0.title == "Always on Desktop" }
        check(pinItem?.state == (s.pinWidget ? .on : .off) &&
              statusMenu().items.filter { !$0.isSeparatorItem }.map(\.title) == ["Open Widget", "History", "Settings…", "Cancel Last Reminder", "Always on Desktop", "Quit Tockpin"],
              "status menu exposes settings, history, saved pin and quit")
        s.pinWidget = true
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        check(!widget.isVisible && s.pinWidget, "reopen without status click leaves widget hidden and preserves pin")
        s.pinWidget = false
        toggleFromStatusItem()
        check(widget.isVisible && s.composerOpen && !s.pinWidget, "primary click reveals unpinned quick entry without enabling pin")
        toggleFromStatusItem()
        check(!widget.isVisible && !s.pinWidget, "second primary click hides unpinned quick entry")
        _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        check(!widget.isVisible && !s.pinWidget, "finder reopen does not override explicit status interaction")
        toggleFromWidgetShortcut()
        check(widget.isVisible && s.composerOpen && s.composerEditing && s.composerField == .duration,
              "global shortcut opens directly into duration entry")
        toggleFromWidgetShortcut()
        check(!widget.isVisible && !s.pinWidget, "repeating the shortcut hides a transient editor")
        setComposer(false)
        setWidgetPinned(true)
        toggleFromStatusItem()
        check(widget.isVisible && s.composerOpen && s.pinWidget, "pinned primary click expands quick entry")
        toggleFromStatusItem()
        check(widget.isVisible && !s.composerOpen && s.pinWidget, "pinned primary click collapses quick entry without hiding the widget")
        check(!windows.values.contains(where: { $0.isVisible }), "entry actions do not open settings or history")
        setWidgetPinned(false)
        toggleFromStatusItem()
        let itemCount = s.timeline.active.count
        startTimer("Transient test", due: Date().addingTimeInterval(120), transition: nil)
        check(s.showWidget && widget.isVisible && s.timeline.active.count == itemCount + 1 &&
              s.showingSavedPreview && !s.composerOpen,
              "menu-bar-only save confirms the new timer without keeping the editor open")
        toggleFromStatusItem()
        closeQuickEntry()
        check(!s.showWidget && !widget.isVisible && !s.composerOpen && s.timeline.active.count == itemCount + 1,
              "Escape closes a transient editor even when it is showing an existing timer")
        if let last = s.timeline.active.first(where: { $0.title == "Transient test" }) { s.finish(last, cancel: true) }
        setWidgetPinned(true)
        setWidget(true); check(widget.isVisible, "widget shows")
        let collapsed = widget.frame.width
        setComposer(true)
        let expanded = widget.frame.width
        if #available(macOS 26.0, *), s.glassStyle == "Liquid Glass" {
            func clearGlasses(in view: NSView) -> [NSGlassEffectView] {
                let own = (view as? NSGlassEffectView).map { [$0] } ?? []
                return own + view.subviews.flatMap { clearGlasses(in: $0) }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.20))
            let glasses = widget.contentView.map { clearGlasses(in: $0) } ?? []
            check(glasses.count == 2 && glasses.allSatisfy { $0.style == .clear },
                  "button and entry use native Clear desktop glass")
            let expectedTint = widget.isKeyWindow ? 0.44 : 0.34
            let expectedCoat = widget.isKeyWindow ? 0.35 : 0.25
            check(!glasses.isEmpty && glasses.allSatisfy {
                ($0.tintColor?.alphaComponent).map { abs($0 - expectedTint) < 0.01 } ?? false
            }, "clear glass tint follows the panel focus")
            check(!glasses.isEmpty && glasses.allSatisfy {
                guard let layered = $0.superview as? ClearDesktopGlass.PanelGlass, layered.hasSeparateTintLayer, let alpha = layered.tintCoatAlpha else { return false }
                return abs(alpha - expectedCoat) < 0.01
            }, "clear glass and tint are sibling layers in native stacking order")
        }
        render("idle-1min")
        if ProcessInfo.processInfo.environment["TOCKPIN_SMOKE_PREVIEW"] != nil {
            let previousStyle = s.glassStyle
            s.glassStyle = "Frozen Blur"
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            render("frozen-1min")
            if #available(macOS 26.0, *) {
                s.glassStyle = "Liquid Glass"
                RunLoop.current.run(until: Date().addingTimeInterval(0.12))
                render("glass-1min")
            }
            s.glassStyle = previousStyle
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        }
        check(s.composerWidth == 140 && expanded - collapsed == 150, "reference dimensions for the one-minute composer")
        s.scrub = DurationScrub(startX: 0, startY: 0, startMinutes: 1); s.draftMinutes = 70; refresh()
        check(abs(s.composerWidth - 252.65) < 0.01, "reference width at seventy minutes")
        s.draftTime = "70"; render("drag-70min")
        s.scrub = nil
        func trackingView(in view: NSView) -> ScrubHandle.TrackingView? {
            if let handle = view as? ScrubHandle.TrackingView { return handle }
            return view.subviews.lazy.compactMap { trackingView(in: $0) }.first
        }
        if let host = widget.contentView {
            s.draftMinutes = 1; s.draftTime = "1"; refresh()
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            host.layoutSubtreeIfNeeded()
            if let handle = trackingView(in: host) {
                let press = widget.convertPoint(toScreen: handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil))
                var captured = true
                for (type, offset) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseDragged, 9.0), (.leftMouseDragged, 27.0), (.leftMouseDragged, 42.0), (.leftMouseUp, 27.0)] {
                    let point = widget.convertPoint(fromScreen: NSPoint(x: press.x + offset, y: press.y))
                    guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: widget.windowNumber, context: nil,
                                                        eventNumber: 1, clickCount: 1, pressure: 1) else {
                        captured = false; break
                    }
                    switch type {
                    case .leftMouseDown: handle.mouseDown(with: event)
                    case .leftMouseDragged:
                        handle.mouseDragged(with: event)
                        if offset == 9 { check(s.scrubProgress == nil, "native grip ignores movement below the stretch threshold") }
                    case .leftMouseUp: handle.mouseUp(with: event)
                    default: break
                    }
                }
                check(captured && s.draftMinutes == 5 && s.composerEditing && s.scrub == nil,
                      "native drag capture survives resize and reverses on release into title entry")
            } else { check(false, "quick-entry grip is mounted in the live AppKit panel") }
        }
        s.composerEditing = false
        s.draftMinutes = 54; refresh()
        check(expanded > collapsed && widget.frame.width > expanded + 80, "composer opens and grows with a long drag")
        s.composerEditing = true; s.draftTime = "76"; refresh()
        render("editing-76min")
        check(abs(s.composerWidth - 208.3) < 0.01 && widget.frame.width < expanded + 100, "composer width includes the two-digit time field")
        setComposer(false)
        check(abs(widget.frame.width - collapsed) < 1, "composer returns to idle width")
        setWidget(false); check(!widget.isVisible, "widget hides")
        s.create("Tockpin smoke", due: Date().addingTimeInterval(-2)); s.tick()
        if let row = s.timeline.pending.first {
            check(overlays.count == NSScreen.screens.count && !overlays.isEmpty, "one alert per detected display")
            check(overlays.allSatisfy { $0.isVisible }, "alert windows visible")
            s.extend(row, by: 7)
            check(overlays.isEmpty && s.timeline.pending.isEmpty, "snooze closes overlays and reschedules")
            s.finish(row)
            check(s.timeline.history.first?.title == "Tockpin smoke", "task moves into history")
            let persisted = try? Timeline.load(from: s.url)
            check(persisted?.history.first?.id == row.id, "history is persisted")
        } else { check(false, "overdue entry reconciled") }
        s.mode = .task
        s.create("QA unfinished task", due: Date().addingTimeInterval(-3))
        s.tick()
        if let task = s.timeline.pending.first(where: { $0.kind == .task }) {
            timeoutOverlay(task)
            check(overlays.isEmpty && s.timeline.active.contains { $0.id == task.id },
                  "auto-dismiss hides a task alert without completing the task")
            s.extend(task, by: 1)
            check(!s.timeline.pending.contains { $0.id == task.id }, "task can be rescheduled after auto-dismiss")
        } else { check(false, "task timeout fixture") }
        s.mode = .reminder
        s.autoClose = true
        s.create("QA queue one", due: Date().addingTimeInterval(-9))
        s.create("QA queue two", due: Date().addingTimeInterval(-8))
        s.tick()
        let surface = overlays.first?.contentView as? AlertSurface
        check(surface?.backdrop.material == .hudWindow && surface?.backdrop.maskImage != nil &&
              surface?.content.superview === surface, "only the backdrop is masked; the title and actions stay fully legible")
        if let dir = ProcessInfo.processInfo.environment["TOCKPIN_SMOKE_PREVIEW"], let host = surface?.content,
           let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.layoutSubtreeIfNeeded()
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent("alert-foreground.png"))
        }
        let originalOverlay = overlays.first
        if let first = s.timeline.pending.first, first.title == "QA queue one" {
            check(!s.widgetRings.contains { $0.id == first.id }, "expired reminder exits the countdown tray")
            check(s.alertClock.deadline != nil, "full screen close indicator has the same dismissal deadline")
            alarmMenuChanged(true, for: first)
            check(s.alertClock.deadline == nil && s.alertClock.pausedSeconds != nil, "snooze chooser pauses automatic dismissal")
            alarmMenuChanged(false, for: first)
            check(s.alertClock.deadline != nil, "dismissal resumes after the chooser closes")
            s.finish(first)
            check(originalOverlay != nil && overlays.first === originalOverlay &&
                  s.timeline.pending.first?.title == "QA queue two", "queued alert replaces its content without recreating the backdrop")
            if let second = s.timeline.pending.first {
                s.extend(second, by: 7)
                check(overlays.isEmpty && s.timeline.pending.isEmpty &&
                      s.timeline.active.filter { $0.id == second.id }.count == 1,
                      "snoozing a queued alert keeps exactly one timer")
            } else { check(false, "second queued fixture") }
        } else { check(false, "first queued fixture") }
        setWidgetPinned(false)
        for prior in s.timeline.active { s.finish(prior) }
        s.mode = .reminder
        s.create("Last reminder lifecycle", due: Date().addingTimeInterval(120))
        if let row = s.widgetRings.first {
            setWidget(true)
            s.finish(row)
            check(!widget.isVisible && !s.showWidget, "finishing the last reminder hides an unpinned tray instead of leaving plus")
        } else { check(false, "last reminder fixture") }
        setWidget(true)
        s.create("Last reminder expires", due: Date().addingTimeInterval(-2))
        s.tick()
        if let due = s.timeline.pending.first {
            check(!widget.isVisible && !s.showWidget && displayed == due.id,
                  "last reminder expiring opens its alert and removes the empty tray before dismissal")
            s.finish(due)
            check(!widget.isVisible && overlays.isEmpty, "dismissing the last alert does not resurrect an orphan plus")
        } else { check(false, "last reminder expiry fixture") }
        let ledgerBeforePreview = s.timeline.rows
        previewFullscreenAlert()
        check(overlays.first != nil && s.timeline.rows == ledgerBeforePreview,
              "notifications preview renders without creating a timer")
        dismissAlertPreview()
        check(s.timeline.rows == ledgerBeforePreview && overlays.isEmpty, "preview closes without changing history")
        setWidgetPinned(true)
        setWidgetDensity(.large)
        check(abs(widget.frame.height - QuickGeometry.height * WidgetDensity.large.scale) < 1, "widget size updates the native panel")
        setWidgetDensity(.medium)
        s.mode = .reminder
        s.create("Hover check", due: Date().addingTimeInterval(90))
        if let row = s.widgetRings.first(where: { !s.showsTaskCard($0) }) {
            let initial = widget.frame.midX
            hover(row.id, entered: true)
            check(s.selectedHoverRow?.id == row.id && abs(widget.frame.midX - initial) <= 1, "hover expands label area without jumping on an unclamped display")
            s.hoverEntry = nil
        } else { check(false, "active hover fixture") }
        s.focusMode = true
        s.fullTaskText = true
        s.mode = .task
        s.create("Tockpin inline task", due: Date().addingTimeInterval(480))
        if let task = s.widgetRings.first(where: { $0.kind == .task }) {
            check(s.showsTaskCard(task) && s.entryWidths.contains(s.taskCardWidth(task)),
                  "focus task has a wide title-and-duration capsule in the mixed tray")
            hover(task.id, entered: true)
            check(s.selectedHoverRow == nil, "inline task does not duplicate its title in a hover tooltip")
            s.fullTaskText = false
            refresh()
            check(!s.showsTaskCard(task) && !s.entryWidths.contains(s.taskCardWidth(task)),
                  "disabled full task name returns to the compact timer rings")
        } else { check(false, "inline task fixture") }
        try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent())
        check(Glyph.allCases.allSatisfy(\.hasAsset), "all Hugeicons Stroke Rounded glyphs load from the bundle")
        let soft = CuePlayer.render(.dragTick, variant: 0)
        let high = CuePlayer.render(.dragTick, variant: 3)
        check(soft != high && (NSSound(data: soft)?.duration ?? 0) > 0.06 &&
              (NSSound(data: high)?.duration ?? 0) < 0.08, "native player decodes distinct short synthesized drag clicks")
        exit(smokeFailed ? 1 : 0)
    }
}

@main struct Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--visual-fixture") {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let active = NSRunningApplication.runningApplications(withBundleIdentifier: "com.amrrady.desktempo")
            guard !active.contains(where: { $0.processIdentifier != currentPID && !$0.isTerminated }) else {
                print("Visual fixture not opened: Tockpin is already running.")
                return
            }
        }
        let app = NSApplication.shared
        let desktop = Desktop()
        app.delegate = desktop
        withExtendedLifetime(desktop) { app.run() }
    }
}
