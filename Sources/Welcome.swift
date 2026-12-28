import SwiftUI

private final class WelcomeViewUI: ObservableObject {
    @Published var step = 0
}

struct WelcomeView: View {
    @StateObject private var ui = WelcomeViewUI()
    @ObservedObject var s: TimerState
    let app: Desktop
    private let pages = [
        ("Welcome to Tockpin", "Keep short reminders and timed tasks close, without switching apps.", "clock"),
        ("Stretch to Set the Time", "Drag the edge of the widget to choose minutes. Add a title if you want, then press Return.", "arrow.left.and.right"),
        ("Keep It Close", "Open the widget from the menu bar or use your Open Widget shortcut. Pin it only if you want it to stay visible.", "menubar.rectangle"),
        ("Allow Notifications", "Give Tockpin permission to show regular macOS banners when a timer ends. You can skip this and use Blur Screen instead.", "bell")
    ]

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: pages[ui.step].2).font(.system(size: 38, weight: .light))
                .foregroundStyle(Color.accentColor).frame(height: 80)
            Text(pages[ui.step].0).font(.title2.bold())
            Text(pages[ui.step].1).multilineTextAlignment(.center)
                .foregroundStyle(.secondary).frame(maxWidth: 400)
            if ui.step == 3 {
                Button("Allow Notifications") { app.requestNotifications() }
                if let status = s.notificationNote { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Skip") { app.finishWelcome() }
                Spacer()
                if ui.step > 0 { Button("Back") { ui.step -= 1 } }
                Button(ui.step == pages.count - 1 ? "Get Started" : "Continue") {
                    if ui.step == pages.count - 1 { app.finishWelcome() } else { ui.step += 1 }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(minWidth: 520, minHeight: 315)
    }
}
