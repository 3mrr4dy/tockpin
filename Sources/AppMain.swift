import AppKit
import SwiftUI
import EventKit
import Carbon
import ServiceManagement
import UserNotifications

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
