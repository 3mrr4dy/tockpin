import SwiftUI

// Screenshot scenes for the first run, settings messages and each state of the assistant connection.
extension Desktop {
    func showConnectFixture(_ scene: String) -> Bool {
        func links(_ histories: [[AssistantLink.Event]]) {
            let links = histories.map { $0.reduce(into: AssistantLink()) { $0.handle($1) } }
            window("Assistant states", size: NSSize(width: 1000, height: 560), view: LazyVGrid(
                columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 10
            ) {
                ForEach(links.indices, id: \.self) { HostedCard(link: links[$0], hosted: self.hostedMac) }
            }.padding(12).frame(maxHeight: .infinity, alignment: .top))
        }
        let approved: [AssistantLink.Event] = [.begin("Claude"), .browserOpened, .asked("Claude"), .decided,
                                               .linked("Claude", fresh: true, saved: true)]
        switch scene {
        case "welcome-1", "welcome-2", "welcome-3":
            window("Welcome to Tockpin", size: NSSize(width: 560, height: 390),
                   view: WelcomeView(s: s, app: self, step: Int(scene.suffix(1)) ?? 0))
        case "settings-banner":
            s.fullScreen = false
            s.settingsTab = 2
            settings()
        case "settings-error":
            s.error = "Allow notifications in System Settings to use regular alerts."
            s.settingsTab = 0
            settings()
        case "assistant-asking":
            links([[], [.begin("Claude")], [.begin("Claude"), .browserOpened]] +
                  AssistantLink.Problem.allCases.map { [.begin("Claude"), .failed($0)] })
        case "assistant-paired":
            links([approved, approved + [.notSeen], approved + [.seen], approved + [.gaveUp],
                   approved + [.lost(online: true)], approved + [.lost(online: false)],
                   approved + [.disconnect], approved + [.disconnect, .disconnectFailed], approved + [.seen, .rejected]])
        default: return false
        }
        return true
    }
}
