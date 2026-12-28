import AppKit
import SwiftUI

private final class WelcomeViewUI: ObservableObject {
    @Published var step: Int
    init(step: Int) { self.step = step }
}

struct WelcomeView: View {
    private enum Step: Int { case home, time, alert, start }

    @StateObject private var ui: WelcomeViewUI
    @ObservedObject var s: TimerState
    let app: Desktop

    init(s: TimerState, app: Desktop, step: Int = 0) {
        self.s = s
        self.app = app
        _ui = StateObject(wrappedValue: WelcomeViewUI(step: step))
    }

    private var step: Step { Step(rawValue: ui.step) ?? .home }

    var body: some View {
        VStack(spacing: 14) {
            picture.foregroundStyle(Color.accentColor).frame(height: 80).accessibilityHidden(true)
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            explain(text)
            if step == .alert { alertChoices }
            if step == .start {
                explain("Right-click the menu bar icon for history and settings.")
            }
            Spacer(minLength: 0)
            HStack {
                Button(step == .start ? "Finish Without a Timer" : "Skip") { app.finishWelcome() }
                Spacer()
                if ui.step > 0 { Button("Back") { ui.step -= 1 } }
                Button(step == .start ? "Start 1-Minute Timer" : "Continue") {
                    if step == .start { startFirstTimer() } else { ui.step += 1 }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(minWidth: 520, minHeight: 315)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard (note.object as? NSWindow)?.title == "Welcome to Tockpin" else { return }
            // Closing the window is an answer too. The window is kept, so the next visit starts at the first page.
            s.prefs.set(true, forKey: "hasCompletedOnboarding")
            ui.step = 0
        }
    }

    @ViewBuilder private var picture: some View {
        switch step {
        case .home: Image(nsImage: TrayDisplay.image("")).resizable().scaledToFit().frame(width: 56, height: 56)
        case .time: symbol("arrow.left.and.right")
        case .alert: NotificationLaptop(blurred: s.fullScreen).frame(width: 128, height: 80)
        case .start: symbol("timer")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 38, weight: .light))
    }

    private var title: String {
        switch step {
        case .home: "Welcome to Tockpin"
        case .time: "Set a time"
        case .alert: "When a timer ends"
        case .start: "Start your first timer"
        }
    }

    private var text: String {
        switch step {
        case .home: "Tockpin lives in the menu bar, at the top of your screen. To set a timer, click this icon there or press \(app.shortcut(0).label) in any app."
        case .time: "Drag the edge of the widget for more minutes, or click it and type a time like 25 or 14:30. Add a title if you like, then press Return."
        case .alert: AlertStyle.explanation(fullScreen: s.fullScreen)
        case .start: "It runs for one minute. Watch it count down in the menu bar, then see what happens when it ends."
        }
    }

    private func explain(_ text: String) -> some View {
        Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 400)
    }

    private var alertChoices: some View {
        VStack(spacing: 12) {
            AlertStylePicker(s: s, app: app)
            if let error = s.error {
                Text(error).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 400)
            }
            HStack(spacing: 10) {
                Text("Launch at login")
                SettingsSwitch("Launch at login", Binding(get: { s.launchAtLogin }, set: s.setLaunchAtLogin))
            }
        }
    }

    private func startFirstTimer() {
        app.finishWelcome()
        app.showComposer(editing: false)
        s.create("Your first timer", due: Date().addingTimeInterval(60), kind: .reminder, keepComposer: true)
    }
}
