// Throwaway: a small app for the probe to notice. LATE=1 in Info.plist turns it into a normal app after launch.
import AppKit
let app = NSApplication.shared
if Bundle.main.object(forInfoDictionaryKey: "LATE") != nil {
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { app.setActivationPolicy(.regular); app.activate(ignoringOtherApps: true) }
}
app.run()
