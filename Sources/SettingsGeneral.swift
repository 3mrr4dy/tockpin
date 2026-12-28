import AppKit
import ServiceManagement
import SwiftUI

extension Preferences {
    private var syncValue: Binding<Bool> {
        Binding(get: { s.sync }, set: {
            if $0 { s.enableSync() } else { s.sync = false; s.remindersDenied = false }
        })
    }

    var general: some View {
        SettingsPage(top: 20) {
            SettingsRow("Launch at Login") {
                SettingsSwitch("Launch at Login", Binding(get: { s.launchAtLogin }, set: { value in
                    do {
                        if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        s.launchAtLogin = value
                    } catch { s.error = "Couldn’t change Launch at Login: " + error.localizedDescription }
                }))
            }
            SettingsRule()
            SettingsRow("Sync with Apple Reminders", height: 44) {
                SettingsSwitch("Sync with Apple Reminders", syncValue)
            }
            SettingsHint("Synchronizing with Apple Reminders will allow you to send reminders to your Apple Watch, iPhone, or iPad.")
                .frame(maxWidth: 324, alignment: .leading)
            if s.remindersDenied {
                Text("Access to Apple Reminders Denied").font(.system(size: 13, weight: .semibold)).padding(.top, 12)
                SettingsHint("Enable Tockpin in System Settings → Privacy & Security → Reminders, then try syncing again.")
                Button("Open System Settings") { app.openSystemSettings(reminders: true) }.padding(.top, 5)
            }
        }
    }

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
            HStack {
                Spacer()
                Button("Privacy") { ui.showPrivacy = true }
                Button("Welcome Guide") { app.showWelcome() }
            }.padding(.top, 18)
        }
    }
}
