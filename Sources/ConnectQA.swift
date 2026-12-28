import SwiftUI

// Screenshot scenes for the first run, settings messages and each state of the assistant connection.
extension Desktop {
    func showConnectFixture(_ scene: String) -> Bool {
        func links(_ histories: [[AssistantLink.Event]]) {
            let links = histories.map { $0.reduce(into: AssistantLink()) { $0.handle($1) } }
            let half = (links.count + 1) / 2
            appWindows.window("Assistant states", size: NSSize(width: 994, height: 640), view: HStack(alignment: .top, spacing: 10) {
                ForEach([0..<half, half..<links.count], id: \.self) { column in
                    VStack(spacing: 8) {
                        ForEach(column, id: \.self) { HostedCard(link: links[$0], hosted: self.hostedMac) }
                    }.frame(width: 480)
                }
            }.padding(12).frame(width: 994, height: 640, alignment: .top))
        }
        let approved: [AssistantLink.Event] = [.begin("Claude"), .browserOpened, .asked("Claude"), .decided,
                                               .linked("Claude", fresh: true, saved: true)]
        switch scene {
        case "welcome-1", "welcome-2", "welcome-3":
            appWindows.window("Welcome to Tockpin", size: NSSize(width: 560, height: 390),
                   view: WelcomeView(s: s, app: self, step: Int(scene.suffix(1)) ?? 0))
        case "settings-banner":
            s.fullScreen = false
            s.prefs.removeObject(forKey: "fullScreen") // Later scenes share these preferences.
            s.settingsTab = 2
            settings()
        case "settings-error":
            s.error = "Allow notifications in System Settings to get alerts as banners."
            s.settingsTab = 0
            settings()
        case "assistant-asking":
            links([[], [.begin("Claude")], [.begin("Claude"), .browserOpened]] +
                  AssistantLink.Problem.allCases.map { [.begin("Claude"), .failed($0)] })
        case "assistant-paired":
            links([approved, approved + [.notSeen], approved + [.seen], approved + [.gaveUp],
                   approved + [.lost(online: true)], approved + [.lost(online: false)],
                   approved + [.seen, .takenOver], approved + [.disconnect], approved + [.disconnect, .disconnectFailed], approved + [.seen, .rejected]])
        default: return false
        }
        return true
    }
}
