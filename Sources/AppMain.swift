import AppKit

@main struct Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--visual-fixture") {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let active = NSRunningApplication.runningApplications(withBundleIdentifier: "com.amrrady.tockpin")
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

/// Two open copies would alert twice, and each would save over the other's timers.
@MainActor struct OtherCopies {
    /// Only those in this login session: another person on this Mac has their own files.
    var find: @MainActor () -> [NSRunningApplication] = {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current && !$0.isTerminated }
    }
    var ask: @MainActor (URL?) -> Bool = { OtherCopies.offerToQuit($0) }
    var quit: @MainActor ([NSRunningApplication]) -> Void = { $0.forEach { $0.terminate() } }
    var sayItStays: @MainActor () -> Void = {
        let alert = NSAlert()
        alert.messageText = "The other copy of Tockpin didn’t quit"
        alert.informativeText = "Quit it from its menu-bar icon, then open this one again."
        alert.runModal()
    }
    /// How long a copy gets to quit.
    var patience = 5.0

    /// Returns whether this copy may run.
    func makeWay() -> Bool {
        // One that is quitting right now is no reason to ask.
        guard !wait(min(1, patience)) else { return true }
        guard ask(find().first?.bundleURL) else { return false }
        quit(find())
        guard !wait(patience) else { return true }
        sayItStays()
        return false
    }

    private func wait(_ seconds: Double) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !find().isEmpty {
            guard Date() < end else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        return true
    }

    private static func offerToQuit(_ other: URL?) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Another copy of Tockpin is open"
        let place = other.map { " It’s in \($0.deletingLastPathComponent().path)." } ?? ""
        alert.informativeText = "Only one can run at a time, or each reminder would alert twice.\(place) Your timers are kept."
        alert.addButton(withTitle: "Quit It and Continue")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
