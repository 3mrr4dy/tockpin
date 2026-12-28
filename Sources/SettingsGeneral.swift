import AppKit
import ServiceManagement
import SwiftUI

extension TimerState {
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = SMAppService.mainApp.status == .enabled
            if on, !launchAtLogin { error = "Allow Tockpin in System Settings → General → Login Items to launch it at login." }
        } catch { self.error = "Couldn’t change Launch at login: " + error.localizedDescription }
    }
}

extension Preferences {
    private var syncValue: Binding<Bool> {
        Binding(get: { s.sync }, set: {
            if $0 { s.enableSync() } else { s.sync = false; s.remindersDenied = false }
        })
    }

    var general: some View {
        SettingsPage(top: 20) {
            SettingsRow("Launch at login") {
                SettingsSwitch("Launch at login", Binding(get: { s.launchAtLogin }, set: s.setLaunchAtLogin))
            }
            SettingsRule()
            SettingsRow("Sync with Apple Reminders", height: 44) {
                SettingsSwitch("Sync with Apple Reminders", syncValue)
            }
            SettingsHint("Adds your timers to Apple Reminders, so your iPhone, iPad or Apple Watch can remind you too.")
                .frame(maxWidth: 324, alignment: .leading)
            if s.remindersDenied {
                Text("Tockpin can’t use Apple Reminders").font(.system(size: 13, weight: .semibold)).padding(.top, 12)
                SettingsHint("Turn on Tockpin in System Settings → Privacy & Security → Reminders, then turn on sync again.")
                Button("Open System Settings") { app.openSystemSettings(reminders: true) }.padding(.top, 5)
            }
        }
    }

    private static let project = URL(string: "https://github.com/3mrr4dy/tockpin")!
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development" }
    var about: some View {
        SettingsPage(top: 22) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 111, height: 111)
                    .shadow(color: .orange.opacity(0.18), radius: 22)
                Text("Tockpin").font(.system(size: 23, weight: .bold))
                Text("Version \(version)").font(.system(size: 15)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.bottom, 20)
            SettingsRule()
            Text("A little timer that stays in sight.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .padding(.vertical, 23)
            SettingsRule()
            UpdateRow(updates: app.updates).toggleStyle(SettingsSwitchStyle())
            SettingsRule()
            HStack {
                Link("GitHub", destination: Self.project)
                Link("Report a Problem", destination: Self.project.appendingPathComponent("issues")).padding(.leading, 6)
                Spacer()
                Button("Privacy") { ui.showPrivacy = true }
                Button("Welcome Guide") { app.showWelcome() }
            }.padding(.top, 18)
        }
    }
}
