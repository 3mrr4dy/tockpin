// Throwaway: logs which Mac events a menu-bar app with no permissions really receives.
import AppKit

func sysctlString(_ name: String) -> String {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return "errno \(errno)" }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "errno \(errno)" }
    return String(cString: bytes)
}
func session() -> String {
    guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return "session=nil" }
    let locked = d["CGSSessionScreenIsLocked"].map { "\($0)" } ?? "absent"
    return "locked=\(locked) onConsole=\(d["kCGSSessionOnConsoleKey"] ?? "absent") loginDone=\(d["kCGSessionLoginDoneKey"] ?? "absent")"
}
let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
if CommandLine.arguments.contains("--boot") {
    print("pid=\(getpid()) sandboxed=\(sandboxed) uuid=\(sysctlString("kern.bootsessionuuid"))"); exit(0)
}
if CommandLine.arguments.contains("--lock") {
    // Private call, used only to put the runner's screen in the locked state.
    typealias Lock = @convention(c) () -> Int32
    guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
          let sym = dlsym(lib, "SACLockScreenImmediate") else { print("lock call not found"); exit(1) }
    print("SACLockScreenImmediate -> \(unsafeBitCast(sym, to: Lock.self)())"); exit(0)
}

let tracksPolicy = CommandLine.arguments.contains("--policy")
let path = tracksPolicy ? "/tmp/event-probe-policy.log" : "/tmp/event-probe.log"
// Appending, because run.sh writes its marks to the same file.
let file = FileHandle(fileDescriptor: open(path, O_WRONLY | O_CREAT | O_APPEND, 0o644))
let clock = DateFormatter(); clock.dateFormat = "HH:mm:ss.SSS"
func log(_ s: String) { file.write("\(clock.string(from: Date())) \(s)\n".data(using: .utf8)!) }
func describe(_ a: NSRunningApplication) -> String {
    "id=\(a.bundleIdentifier ?? "NIL") name=\(a.localizedName ?? "NIL") pid=\(a.processIdentifier) policy=\(["regular", "accessory", "prohibited"][a.activationPolicy.rawValue]) finished=\(a.isFinishedLaunching)"
}

final class Probe: NSObject, NSApplicationDelegate {
    var watch: NSKeyValueObservation?
    var item: NSStatusItem?
    var policies: [NSKeyValueObservation] = []
    func track(_ a: NSRunningApplication) -> NSKeyValueObservation {
        a.observe(\.activationPolicy) { a, _ in log("KVO activationPolicy \(describe(a))") }
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: 20)
        log("START frontmost=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "nil") active=\(NSApp.isActive) \(ProcessInfo.processInfo.operatingSystemVersionString) uuid=\(sysctlString("kern.bootsessionuuid")) \(session())")
        let ws = NSWorkspace.shared
        for name in [NSWorkspace.willLaunchApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                log("\(name.rawValue) \(app.map(describe) ?? "no app in userInfo")")
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { _ in log("\(name.rawValue) \(session())") }
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked", "com.apple.screensaver.didstart",
                     "com.apple.screensaver.didstop", "com.apple.screensaver.willstop"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { _ in log("distributed \(name) \(session())") }
        }
        watch = ws.observe(\.runningApplications, options: [.old, .new]) { _, c in
            for a in c.newValue ?? [] where c.kind == .insertion { log("KVO runningApplications + \(describe(a))"); if tracksPolicy { self.policies.append(self.track(a)) } }
        }
        if tracksPolicy { policies = ws.runningApplications.map(track) }
        // The lock key can change with no notification.
        var last = session()
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            let now = session(); if now != last { log("session now \(now)"); last = now }
        }
    }
}
let app = NSApplication.shared
let probe = Probe()
app.delegate = probe
app.setActivationPolicy(.accessory)
app.run()
