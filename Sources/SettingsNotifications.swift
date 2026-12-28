import SwiftUI

extension Preferences {
    var notifications: some View {
        SettingsPage(top: 28) {
            VStack(spacing: 15) {
                NotificationLaptop(blurred: s.fullScreen).frame(width: 220, height: 138)
                    .accessibilityHidden(true)
                HStack(spacing: 9) {
                    Text("When a timer ends").font(.system(size: 16, weight: .semibold))
                    Button { app.previewSelectedNotification() } label: {
                        Image(systemName: "eye.circle.fill").font(.system(size: 16))
                            .foregroundStyle(Color.tockpinBlue)
                    }.buttonStyle(.plain).accessibilityLabel("Show test alert").help("Show test alert")
                }.padding(.top, 6)
                AlertStylePicker(s: s, app: app) { ui.triedBanner = true }
                Text(AlertStyle.explanation(fullScreen: s.fullScreen))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 390).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity).padding(.bottom, 17)
            SettingsRule()
            SettingsRow("Play a sound") { SettingsSwitch("Play a sound", setting(\.sound)) }
            if s.hasAvailableSounds {
                SettingsRule()
                SettingsRow("Sound") {
                    Picker("Sound", selection: setting(\.alternateAlertSound)) {
                        Text("Pong").tag(false); Text("Chime").tag(true)
                    }.labelsHidden().disabled(!s.sound)
                    Button { app.previewCue(.reminder) } label: { Image(systemName: "play.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Play this sound")
                }
            }
            if s.fullScreen {
                SettingsRule()
                SettingsRow("Close after 10 seconds") { SettingsSwitch("Close after 10 seconds", setting(\.autoClose)) }
                SettingsRule()
                SettingsRow("Screen dimming") {
                    Slider(value: Binding(get: { s.alertDim }, set: app.setAlertDimming), in: 0.04...0.50)
                        .frame(width: 144).accessibilityLabel("Screen dimming")
                }
            }
            if !s.fullScreen || ui.triedBanner {
                SettingsRule()
                SettingsRow("macOS notifications") { Text(s.notificationStatus).foregroundStyle(.secondary) }
                HStack {
                    Button("Allow Notifications") { app.requestNotifications() }
                    Button("Open System Settings") { app.openSystemSettings(reminders: false) }
                }
            }
            if let note = s.notificationNote { SettingsHint(note).padding(.top, 8) }
        }
    }
}

enum AlertStyle {
    static func explanation(fullScreen: Bool) -> String {
        fullScreen ? "Covers the screen so you can’t miss it, even during a Focus. Needs no permission."
            : "Shows a macOS banner in the corner. Needs your permission, and a Focus can hide it."
    }
}

struct AlertStylePicker: View {
    @ObservedObject var s: TimerState
    let app: Desktop
    var choseBanner: () -> Void = {}

    var body: some View {
        ChoiceStrip("When a timer ends", Binding(get: { s.fullScreen }, set: {
            s.error = nil
            if !$0 { choseBanner() }
            app.setFullScreenAlert($0)
        }), [("Full screen", true), ("Banner", false)], width: 180)
    }
}

struct NotificationLaptop: View {
    let blurred: Bool
    var body: some View {
        GeometryReader { view in
            let w = view.size.width, h = view.size.height
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color.primary.opacity(0.03), Color.clear],
                                         startPoint: .bottom, endPoint: .top))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.16), lineWidth: 3) }
                    .frame(width: w * 0.84, height: h * 0.91)
                if blurred {
                    VStack(spacing: 5) {
                        Capsule().fill(Color.primary.opacity(0.10)).frame(width: 17, height: 4)
                        Capsule().fill(Color.primary.opacity(0.25)).frame(width: 70, height: 7)
                        Capsule().fill(Color.primary.opacity(0.12)).frame(width: 15, height: 4)
                    }.offset(y: h * 0.35)
                } else {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(.green.opacity(0.65)).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Capsule().fill(Color.primary.opacity(0.32)).frame(width: 23, height: 2)
                            Capsule().fill(Color.primary.opacity(0.16)).frame(width: 17, height: 2)
                        }
                    }.padding(4).background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
                     .offset(x: w * 0.27, y: 11)
                }
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.16))
                    .frame(width: w, height: 7).offset(y: h * 0.91 - 1)
            }.frame(width: w, height: h)
        }
    }
}
