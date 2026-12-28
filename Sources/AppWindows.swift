import AppKit
import SwiftUI

/// Settings, History and the first-run guide.
@MainActor final class AppWindows {
    private static let settingsID = "Tockpin Settings"
    private static let welcomeID = "Welcome to Tockpin"
    private unowned let app: Desktop
    private let s: TimerState
    private let remembersFrames: Bool
    private(set) var all: [String: NSWindow] = [:]
    private var settingsCloseObserver: NSObjectProtocol?

    init(app: Desktop, state: TimerState, remembersFrames: Bool) {
        self.app = app
        s = state
        self.remembersFrames = remembersFrames
    }

    var settings: NSWindow? { all[Self.settingsID] }

    @discardableResult
    func window<V: View>(_ title: String, size: NSSize, view: V, present: Bool = true) -> NSWindow {
        let w: NSWindow
        if let previous = all[title] { w = previous }
        else {
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.title = title; w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: view)
            w.center()
            if remembersFrames { w.setFrameAutosaveName(title) }
            all[title] = w
        }
        if present {
            if w.isMiniaturized { w.deminiaturize(nil) }
            NSApp.activate()
            w.makeKeyAndOrderFront(nil)
        }
        return w
    }

    /// Brings an already open window forward. Returns false when there is none.
    func reopen() -> Bool {
        if let settings, settings.isVisible || settings.isMiniaturized {
            presentSettings(settings)
        } else if let open = all.values.first(where: { $0.isKeyWindow && $0.isVisible }) ?? all.values.first(where: { $0.isVisible || $0.isMiniaturized }) {
            // The welcome window can sit behind another app or in the Dock, with no other sign of Tockpin.
            if open.isMiniaturized { open.deminiaturize(nil) }
            open.makeKeyAndOrderFront(nil)
        } else { return false }
        return true
    }

    func showHistory() {
        let history = window("History", size: NSSize(width: 680, height: 560), view: Records(s: s))
        history.styleMask.insert(.fullSizeContentView)
        history.titleVisibility = .hidden
        history.titlebarAppearsTransparent = true
        history.contentMinSize = NSSize(width: 470, height: 355)
    }

    func showSettings() {
        let settings = window(Self.settingsID, size: NSSize(width: 550, height: 256),
                              view: Preferences(s: s, app: app), present: false)
        settings.title = "Settings"
        settings.styleMask.insert(.fullSizeContentView)
        settings.titleVisibility = .hidden
        settings.titlebarAppearsTransparent = true
        settings.contentMinSize = NSSize(width: 550, height: 256)
        settings.collectionBehavior.insert(.moveToActiveSpace)
        if settingsCloseObserver == nil {
            settingsCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: settings, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.app.stopShortcutRecording()
                    self?.app.setFocusPreview(false)
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        presentSettings(settings)
        fitSettingsPage(s.settingsTab)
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

    func fitSettingsPage(_ tab: Int, onlyGrowing: Bool = false) {
        guard let window = settings, window.isVisible else { return }
        // The list of automatic reminders is as tall as it needs to be, up to the tallest pages.
        let rows = app.eventReminders.rows
        let notes = rows.filter { EventSettings.Note($0, launchAtLogin: s.launchAtLogin) != nil }.count
        let events = rows.isEmpty ? CGFloat(262 + 57 * EventSettings.examples.count) : min(570, max(290, CGFloat(224 + 61 * rows.count + 30 * notes)))
        let heights: [CGFloat] = [256, 550, 630, 520, 540, 574, 540, events]
        let target = heights.indices.contains(tab) ? heights[tab] : heights[0]
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
        let frame = window.frame
        let height = min(target, visible.map { $0.height - 24 } ?? target)
        guard onlyGrowing ? height - frame.height > 1 : abs(height - frame.height) > 1 else { return }
        let top = max((visible?.minY ?? (frame.maxY - height)) + height, frame.maxY)
        // One layout pass at the end of the tab transaction. AppKit's
        // animated setFrame blocks while SwiftUI repeatedly relays out the page.
        window.setFrame(NSRect(x: frame.minX, y: top - height, width: frame.width, height: height),
                        display: false, animate: false)
    }

    func showWelcome() { window(Self.welcomeID, size: NSSize(width: 560, height: 390), view: WelcomeView(s: s, app: app)) }
    func closeWelcome() { all[Self.welcomeID]?.close() }

    /// The app has no visible menu bar of its own, but text fields need its Edit shortcuts.
    static func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Tockpin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        main.addItem(fileItem)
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
}
