import AppKit
import Combine
import SwiftUI
import EventKit
import Carbon
import ServiceManagement
import UserNotifications

// In-app QA: visual fixture, motion smoke and UI smoke checks, run by launch flags.
extension Desktop {
    /// `--visual-fixture --scene=NAME [--dark] [--settings-tab=N]` opens one screen with sample data, for screenshots.
    func showVisualFixture() {
        func argument(_ name: String) -> String? {
            CommandLine.arguments.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) }
        }
        NSApp.appearance = NSAppearance(named: CommandLine.arguments.contains("--dark") ? .darkAqua : .aqua)
        s.focusMode = true
        s.fullTaskText = true
        s.animateWidget = true
        s.pinWidget = false
        s.mode = .reminder
        var backdrop: NSWindow?
        let scene = argument("scene") ?? (argument("settings-tab") == nil ? "widget" : "settings")
        switch scene {
        case "welcome":
            showWelcome()
        case "composer", "drag", "editor", "invalid":
            showComposer(editing: false)
            if scene == "drag" {
                s.scrub = DurationScrub(startX: 0, startY: 0, startMinutes: 1)
                s.scrubProgress = 45; s.draftMinutes = 45; s.draftTime = "45"
                adjustComposerWidth()
            } else if scene != "composer" {
                focusComposerText()
                s.draftTitle = "Call the landlord"
                s.draftTime = scene == "invalid" ? "0" : "25"
                // Changing the time clears the hint, so set it once that has settled.
                if scene == "invalid" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.s.invalidTime = true } }
                adjustComposerWidth()
            }
        case "timers", "timer-menu", "late", "save-failed":
            showWidgetFixture(scene)
        case let name where name.hasPrefix("entry-"): showWidgetFixture(name)
        case "alert", "alert-task":
            s.create("Take the bread out of the oven", due: Date().addingTimeInterval(-1),
                     kind: scene == "alert" ? .reminder : .task)
            s.tick()
        case "history", "upcoming":
            let samples: [(String, Kind, Bool)] = [("Call the landlord", .reminder, false), ("Review the draft", .task, false),
                                                    ("Stretch", .reminder, true), ("Reply to Sara", .reminder, false)]
            for (title, kind, cancelled) in samples {
                s.create(title, due: Date().addingTimeInterval(900), kind: kind)
                if scene == "history", let row = s.timeline.active.first { s.finish(row, cancel: cancelled) }
            }
            history()
            s.showHistory = scene == "history"
        case "menu":
            s.error = SystemNotifications.DeliveryError.alertsDisabled.localizedDescription
            missed.add(Entry(title: "Take the bread out of the oven", kind: .reminder, dueAt: Date().addingTimeInterval(-540)))
            s.create("Call the landlord", due: Date().addingTimeInterval(245), kind: .reminder)
            s.create("Review the draft", due: Date().addingTimeInterval(1500), kind: .task)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showStatusMenu() }
        case "missed", "missed-list", "missed-before":
            // The same moment with and without the mark, then the list a click opens.
            s.create("Review the draft", due: Date().addingTimeInterval(1500), kind: .task)
            if scene != "missed-before" {
                for (title, minutes) in [("Water the plants", 25.0), ("Take the bread out of the oven", 9.0)].prefix(scene == "missed" ? 1 : 2) {
                    let row = Entry(title: title, kind: .reminder, dueAt: Date().addingTimeInterval(-minutes * 60))
                    s.change { $0.add(row); $0.finish(row.id) }
                    missed.add(row)
                }
            }
            if scene == "missed-list" { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { _ = self.showMissedReminders() } }
        case "settings":
            s.settingsTab = argument("settings-tab").flatMap { Int($0) } ?? 0
            settings()
        case "readme-widget", "readme-drag", "readme-alert", "readme-menu":
            // A plain page in place of the desktop, over the Dock when the alert is.
            let page = NSWindow(contentRect: NSScreen.screens[0].frame, styleMask: .borderless, backing: .buffered, defer: false)
            page.isReleasedWhenClosed = false
            page.backgroundColor = NSColor(white: 0.82, alpha: 1)
            if scene == "readme-alert" { page.level = NSWindow.Level(rawValue: 21) }
            page.orderFrontRegardless()
            backdrop = page
            if scene == "readme-drag" {
                showComposer(editing: false)
                // Once the opening motion has settled, as for a person.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    self.s.scrub = DurationScrub(startX: 0, startY: 0, startMinutes: 1)
                    self.s.scrubProgress = 45; self.s.draftMinutes = 45; self.s.draftTime = "45"
                    self.adjustComposerWidth()
                }
            } else if scene == "readme-alert" {
                s.create("Take the bread out", due: Date().addingTimeInterval(-1), kind: .reminder)
                s.tick()
            } else {
                let samples: [(String, Kind, Double, Double)] = [("Take the bread out", .reminder, 8, 12),
                                                                 ("Write the intro", .task, 5, 20), ("Call Sara", .reminder, 15, 45)]
                for (title, kind, gone, left) in samples {
                    s.change { $0.add(Entry(title: title, kind: kind, createdAt: Date().addingTimeInterval(-gone * 60),
                                            dueAt: Date().addingTimeInterval(left * 60 - 5))) }
                }
                if scene == "readme-widget" {
                    setWidget(true)
                } else {
                    missed.add(Entry(title: "Water the plants", kind: .reminder, dueAt: Date().addingTimeInterval(-1500)))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.showStatusMenu() }
                }
            }
        case let name where showConnectFixture(name) || showEventsFixture(name): break
        default:
            s.create("Example reminder", due: Date().addingTimeInterval(241), kind: .reminder)
            s.create("Review draft", due: Date().addingTimeInterval(1081), kind: .task)
            setWidget(true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
            backdrop?.close() // and until then this holds on to it
            try? FileManager.default.removeItem(at: self.s.url.deletingLastPathComponent())
            NSApp.terminate(nil)
        }
    }

    func runMotionSmoke() {
        func check(_ value: Bool, _ description: String) {
            print("\(value ? "PASS" : "FAIL") \(description)")
            smokeFailed = smokeFailed || !value
        }
        func handle(in view: NSView) -> ScrubHandle.TrackingView? {
            if let target = view as? ScrubHandle.TrackingView { return target }
            return view.subviews.lazy.compactMap { handle(in: $0) }.first
        }
        func spin(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// Runs the app until `done`, however slow the machine is, and fails if it never happens.
        func wait(_ done: () -> Bool) -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + 5
            while !done() {
                guard ProcessInfo.processInfo.systemUptime < end else { return false }
                spin(0.01)
            }
            return true
        }
        func hidden() -> Bool { !widget.isVisible && !s.showWidget }
        func drawn() -> Bool {
            widget.isVisible && s.showWidget && s.composerOpen && statusDismissal == nil && composerRelease == nil &&
                s.statusOpenProgress == 1 && s.statusExitProgress == 0 && !s.measuredStatusOpening && !s.statusEntryCondensed &&
                s.statusControlVisible && s.composerControlsVisible && widget.alphaValue > 0.95
        }
        func settledWidth() -> Bool { composerRelease == nil && abs(widget.frame.width - s.widgetWidth) < 1 }
        // The order in which the entry's parts change, so a check doesn't depend on when it looks.
        var stages: [String] = []
        let recorders = [
            s.$composerOpen.removeDuplicates().dropFirst().sink { stages.append($0 ? "open" : "closed") },
            s.$statusOpenProgress.removeDuplicates().dropFirst().sink { if $0 > 0 && $0 < 1 && stages.last != "shell" { stages.append("shell") } },
            s.$statusControlVisible.removeDuplicates().dropFirst().sink { stages.append($0 ? "control shown" : "control hidden") },
            s.$composerControlsVisible.removeDuplicates().dropFirst().sink { stages.append($0 ? "content shown" : "content hidden") }
        ]
        func ordered(_ expected: [String]) -> Bool {
            let found = expected.map { stages.firstIndex(of: $0) }
            return !found.contains(nil) && zip(found, found.dropFirst()).allSatisfy { $0! < $1! }
        }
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
            updateIdleHide(delayOverride: 0)
            check(idleHideTimer == nil, "the idle clock waits until the editor has opened")
        }
        check(wait { s.composerOpen && s.statusControlVisible && s.composerControlsVisible } &&
              ordered(["content hidden", "open", "shell", "control shown"]) && ordered(["shell", "content shown"]),
              "editor reveal stages the shell before either control")
        check(stages.firstIndex(of: "control shown").map { stages.dropFirst($0 + 1).first == "content shown" } == true,
              "close control and capsule text share the menu-bar reveal stage")
        if smokeFailed { print("     reveal order: \(stages)") }
        check(wait(drawn) && abs(widget.frame.minY - entryFrame.minY) < 1, "menu-bar reveal fades to full alpha without vertical drift")
        toggleFromStatusItem()
        check(widget.isVisible && s.showWidget && s.statusExitProgress == 1 && statusDismissal != nil,
              "the menu-bar shell and close control contract inside the still-visible host")
        toggleFromStatusItem()
        spin(0.44)
        check(widget.isVisible && widget.alphaValue > 0.95 && s.statusExitProgress == 0 && statusDismissal == nil,
              "reopening during contraction cancels the hide and restores both controls")
        toggleFromStatusItem()
        var fadedAgain = false
        check(wait { fadedAgain = fadedAgain || hideWidgetTimer != nil; return hidden() } &&
              widget.ignoresMouseEvents && !fadedAgain,
              "the native window is removed after the contraction without a second fade")
        toggleFromStatusItem()
        check(wait(drawn),
              "a fresh open after the exit replays the shell and controls")
        let existing = s.timeline.active.count
        s.create("Existing timer during close", due: Date().addingTimeInterval(180), keepComposer: true)
        if s.showWidget { dismissTransientWidget() }
        check(wait(hidden) && !s.composerOpen && s.timeline.active.count == existing + 1,
              "closing an unused editor leaves existing timers running, not a stale composer")
        if let row = s.timeline.active.first(where: { $0.title == "Existing timer during close" }) { s.finish(row) }
        toggleFromStatusItem()
        check(wait(drawn), "the editor opens again after closing over a running timer")
        let activeBeforeTransientSave = s.activeWidgetRings.count
        let savedAt = ProcessInfo.processInfo.systemUptime
        startTimer("Transient motion test", due: Date().addingTimeInterval(120), transition: nil)
        check(s.showWidget && !s.composerOpen && s.widgetRings.count == activeBeforeTransientSave + 1 &&
              s.showingSavedPreview && s.showsEntryControl,
              "transient save reveals the new ring and add control")
        var confirmed = true
        check(wait { if s.showWidget { confirmed = confirmed && widget.isVisible && s.showingSavedPreview }; return !s.showWidget } &&
              confirmed && ProcessInfo.processInfo.systemUptime - savedAt >= TransientSavePreview.visibleTime - 0.02,
              "confirmation stays visible briefly after save")
        check(wait(hidden) && !s.composerOpen && !s.showingSavedPreview &&
              s.activeWidgetRings.count == activeBeforeTransientSave + 1,
              "confirmation hides without stopping the running reminder")
        if let row = s.timeline.active.first(where: { $0.title == "Transient motion test" }) { s.finish(row) }
        toggleFromStatusItem()
        check(wait { s.composerOpen }, "the editor opens before the idle check")
        idleHideTimer?.invalidate(); idleHideTimer = nil
        s.idleHideSeconds = 5
        updateIdleHide(delayOverride: 0.05)
        check(wait(hidden) && !s.composerOpen, "idle entry hides and leaves no orphan add button")
        toggleFromStatusItem()
        check(wait { s.composerOpen }, "the editor opens before the draft check")
        focusComposerText()
        s.draftTitle = "Keep this draft"
        updateIdleHide(delayOverride: 0.03)
        spin(0.13)
        check(widget.isVisible && s.draftTitle == "Keep this draft", "idle expiry never discards an active draft")
        setComposer(false)
        dismissTransientWidget()
        _ = wait(hidden)

        for _ in 1...7 { toggleFromStatusItem(); spin(0.04) }
        check(wait(drawn), "seven quick menu-bar clicks end with the entry open and fully drawn")
        toggleFromStatusItem()
        check(wait(hidden), "the eighth click hides it")

        func finishTimer(_ title: String) -> Bool {
            guard let row = s.timeline.active.first(where: { $0.title == title }) else { return false }
            s.finish(row)
            return true
        }
        toggleFromStatusItem()
        _ = wait(drawn)
        focusComposerText()
        toggleFromStatusItem()
        startTimer("Saved while closing", due: Date().addingTimeInterval(120), transition: nil)
        spin(EntryMotion.statusPanelExit + 0.08)
        check(widget.isVisible && s.statusExitProgress == 0 && s.showingSavedPreview,
              "a timer saved while the panel closes still gets its confirmation")
        check(wait(hidden) && finishTimer("Saved while closing"), "a timer saved while the panel closes keeps running")

        toggleFromStatusItem()
        _ = wait { s.composerOpen }
        startTimer("Saved while opening", due: Date().addingTimeInterval(120), transition: nil)
        check(s.statusOpenProgress == 1 && !s.measuredStatusOpening && s.statusControlVisible && s.composerControlsVisible,
              "a timer saved while the panel opens leaves nothing half drawn")
        check(wait(hidden) && finishTimer("Saved while opening"), "a timer saved while the panel opens keeps running")

        toggleFromStatusItem()
        _ = wait(drawn)
        toggleFromStatusItem()
        closeQuickEntry()
        toggleFromStatusItem()
        check(wait(drawn), "reopening after Escape interrupts the exit shows the entry again")
        toggleFromStatusItem()
        showComposer(editing: false)
        spin(EntryMotion.statusPanelExit + 0.08)
        check(drawn(), "opening the entry from elsewhere cancels an exit already under way")
        toggleFromStatusItem()
        _ = wait(hidden)

        toggleFromStatusItem()
        _ = wait { s.composerOpen }
        s.draftTitle = "Half open"
        dismissTransientWidget()
        _ = wait(hidden)
        toggleFromStatusItem()
        check(wait(drawn) && s.draftTitle == "Half open", "a draft hidden mid-opening comes back whole")
        setComposer(false)
        setWidgetPinned(true)
        spin(0.20)
        let samples: [[Double]] = [[10, 12, 14], [30, 60, 140], [10, 160, 85], [20, 120, 0]]
        for offsets in samples {
            setWidget(true)
            stages = []
            toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
            let widthAtOpen = widget.frame.width
            check(s.composerOpen && !s.composerControlsVisible && widget.frame.width == widthAtOpen,
                  "open shows the shell before the controls while the native panel holds its width")
            check(wait { s.composerControlsVisible } && ordered(["content hidden", "open", "content shown"]),
                  "quick-entry controls appear after the shell")
            check(wait(settledWidth), "opening settles to final width")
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
            check(wait { s.composerField == .title && widget.firstResponder is NSTextView } && s.composerEditing,
                  "title editor gains keyboard focus after the release: \(offsets)")
            check(wait(settledWidth), "release space returns to final editor width")
            if last == 85 {
                let deadline = Date().addingTimeInterval(120)
                startTimer("Motion test", due: deadline, transition: .spring(response: 0.35, dampingFraction: 0.83))
                let widthAtSubmit = widget.frame.width
                spin(0.05)
                check(!s.composerOpen && s.widgetRings.count == 1 && !s.showsEntryControl &&
                      composerRelease != nil && widget.frame.width == widthAtSubmit,
                      "submit swaps editor for a single ring while the native panel holds its width")
                check(wait(settledWidth),
                      "submit settles straight to the final ring layout")
                if let row = s.widgetRings.first { s.finish(row) }
            }
            setComposer(false)
            spin(0.45)
        }
        toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
        _ = wait { s.composerControlsVisible && settledWidth() }
        stages = []
        toggleComposer(transition: .spring(response: 0.35, dampingFraction: 0.83))
        let closeWidth = widget.frame.width
        check(s.composerOpen && !s.composerControlsVisible && widget.frame.width == closeWidth,
              "closing hides the controls before collapsing the shell")
        check(wait { !s.composerOpen && settledWidth() } && ordered(["content hidden", "closed"]),
              "closing settles to idle without leaving a second resize")
        s.mode = .reminder
        s.create("تذكير تجريبي طويل لاختبار تنبيه ملء الشاشة", due: Date().addingTimeInterval(-1))
        s.tick()
        if let surface = overlays.first?.contentView as? AlertSurface {
            check(surface.presentationBegan && !surface.contentRevealBegan, "alert backdrop begins before the independently animated title and buttons")
            check(wait { surface.contentRevealBegan && abs(surface.backdrop.alphaValue - AlertSurface.backdropAlpha) < 0.02 && surface.content.alphaValue > 0.95 },
                  "alert background and Arabic content reach the final visible state")
            clearOverlays(animated: true)
            check(surface.exitPhase == 1, "alert starts by retiring the text")
            check(wait { surface.exitPhase != 1 } && surface.exitPhase == 2, "alert backdrop starts fading while the text is still moving")
            check(wait { surface.exitPhase != 2 } && surface.exitPhase == 4, "alert removes the panel when the backdrop fade ends")
        } else { check(false, "native motion alert surface is mounted") }
        clearOverlays()
        recorders.forEach { $0.cancel() }
        try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent())
        exit(smokeFailed ? 1 : 0)
    }

    func runSmoke() {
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
        check(Features.assistants == (Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") != nil) &&
              Features.assistants == hostedMac.available,
              "without assistants the app answers no tockpin links and has no service to call")
        let assistantView = NSHostingView(rootView: AssistantSettings(connection: remoteConnection, hosted: hostedMac))
        check(assistantView.fittingSize.width > 0, "the assistants page still mounts")
        for tab in 0...7 {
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
              statusMenu().items.filter { !$0.isSeparatorItem }.map(\.title) == ["Open Widget", "History", "Settings…", "Automatic Reminders…", "Cancel Last Reminder", "Always on Desktop", "Quit Tockpin"],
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
        check(s.composerWidth == 140 && expanded - collapsed == 150, "the one-minute composer keeps its width")
        s.scrub = DurationScrub(startX: 0, startY: 0, startMinutes: 1); s.draftMinutes = 70; refresh()
        check(abs(s.composerWidth - 252.65) < 0.01, "the composer stretches to its seventy-minute width")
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
        runAlertSmoke { check($0, $1) }
        runEventSmoke { check($0, $1) }
        runEventsPageSmoke { check($0, $1) }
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
        checkWidget { check($0, $1) }
        try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent())
        check(Glyph.allCases.allSatisfy(\.hasAsset), "all Hugeicons Stroke Rounded glyphs load from the bundle")
        let soft = CuePlayer.render(.dragTick, variant: 0)
        let high = CuePlayer.render(.dragTick, variant: 3)
        check(soft != high && (NSSound(data: soft)?.duration ?? 0) > 0.06 &&
              (NSSound(data: high)?.duration ?? 0) < 0.08, "native player decodes distinct short synthesized drag clicks")
        exit(smokeFailed ? 1 : 0)
    }
}
