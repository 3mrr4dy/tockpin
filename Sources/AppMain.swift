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
    /// Only those in this login session: another person on this Mac has their own files. And only those that
    /// opened before this one, so that of two opening together one goes on and the other asks.
    var find: @MainActor () -> [NSRunningApplication] = {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current && !$0.isTerminated && OtherCopies.opened($0.processIdentifier, before: getpid()) }
    }
    var ask: @MainActor (URL?) -> Bool = { OtherCopies.offerToQuit($0) }
    var quit: @MainActor ([NSRunningApplication]) -> Void = { $0.forEach { $0.terminate() } }
    var sayItStays: @MainActor () -> Void = {
        let alert = NSAlert()
        alert.messageText = "The other copy of Tockpin didn’t quit"
        alert.informativeText = "Close any window it has open and quit it, or quit Tockpin in Activity Monitor. Then open this one again."
        OtherCopies.run(alert)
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

    /// Read from the system, which gives both copies the same answer.
    static func opened(_ a: pid_t, before b: pid_t) -> Bool {
        func start(_ pid: pid_t) -> (UInt64, UInt64, pid_t) {
            var info = proc_bsdinfo()
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
            return (info.pbi_start_tvsec, info.pbi_start_tvusec, pid)
        }
        return start(a) < start(b)
    }

    /// Unlike other questions, one of these must not keep a third copy, or the Mac, from quitting this one.
    @discardableResult static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        alert.window.preventsApplicationTerminationWhenModal = false
        return alert.runModal()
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
        return run(alert) == .alertFirstButtonReturn
    }
}
