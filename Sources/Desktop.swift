import AppKit
import SwiftUI
import EventKit
import Carbon
import ServiceManagement
import UserNotifications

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
    var s: TimerState!
    private let cues = CuePlayer()
    private var systemNotifications: SystemNotifications?
    private var regularDeliveries: [UUID: Task<Void, Never>] = [:]
    private var regularAttempted = Set<UUID>()
    private var regularPosted = Set<UUID>()
    var bar: NSStatusItem!
    var widget: KeyPanel!
    var overlays: [KeyPanel] = []
    var displayed: UUID?
    private var closingAlarm: Task<Void, Never>?
    private var dismissedOverlays: [UUID: Date] = [:]
    var hideWidgetTimer: Timer?
    var statusDismissal: Timer?
    var statusOpening: Timer?
    private var statusOpeningFrames: Timer?
    var idleHideTimer: Timer?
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
    var composerRelease: (id: UUID, width: CGFloat)?
    private var discardComposerAfterHide = false
    private var composerReveal: Timer?
    private var pendingStretchFocus: UUID?
    private var pendingPresetFocus: UUID?
    private var composerClosing = false
    private var widgetOpacityTarget: CGFloat?
    var motionEnabled: Bool {
        (!testing || motionProbe || visualProbe) && s.animateWidget && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    var windows: [String: NSWindow] = [:]
    var timer: Timer?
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
    var smokeFailed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installEditMenu()
        let url = testing ? FileManager.default.temporaryDirectory.appendingPathComponent("Tockpin-QA-\(UUID())/ledger.json") :
            URL.applicationSupportDirectory.appendingPathComponent("Tockpin/ledger.json")
        s = TimerState(url: url, prefs: testing ? UserDefaults(suiteName: "com.amrrady.tockpin.qa")! : .standard)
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
        if !testing { widget.setFrameAutosaveName("Tockpin.Widget") }
        if !widget.setFrameUsingName("Tockpin.Widget"), let frame = NSScreen.main?.visibleFrame {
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

    func updateIdleHide(delayOverride: Double? = nil) {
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

    func dismissTransientWidget(discardComposer: Bool = false, lostKeyFocus: Bool = false) {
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

    func toggleFromStatusItem() {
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

    func toggleFromWidgetShortcut() {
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
    func statusMenu() -> NSMenu {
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
    func window<V: View>(_ title: String, size: NSSize = NSSize(width: 550, height: 440),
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

    func dismissAlertPreview() {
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

    func refresh() {
        scheduleCountdownTick()
        if !testing {
            cues.selectAlternateAlert(s.alternateAlertSound)
            let timedTask = s.timeline.active.contains { $0.kind == .task && !$0.alerted }
            cues.updateFocus(s.focusSoundPreview || (s.focusMode && s.focusSoundsEnabled && timedTask) ? s.focusTrack : .off)
        }
        // Each of these walks and sorts every stored row, history included, so read them once per refresh.
        let pending = s.timeline.pending
        let dueDates = Dictionary(pending.map { ($0.id, $0.dueAt) }, uniquingKeysWith: { _, newest in newest })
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
        dismissedOverlays = dismissedOverlays.filter { dueDates[$0.key] == $0.value }
        let candidate = s.fullScreen ? pending.first(where: {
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

    func alarmMenuChanged(_ open: Bool, for row: Entry) {
        guard displayed == row.id else { return }
        if open { s.alertClock.pause(at: Date()) }
        else { s.alertClock.resume(at: Date()) }
        scheduleAlertCountdown(for: row)
    }

    func timeoutOverlay(_ row: Entry) {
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
    func clearOverlays(animated: Bool = false) {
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
}
