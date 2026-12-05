import AppKit
import SwiftUI

enum AssistantClient: String, CaseIterable, Identifiable {
    case chatGPT, claude, gemini, other

    var id: Self { self }
    var title: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .other: "Other"
        }
    }
    var symbol: String {
        switch self {
        case .chatGPT: "bubble.left.and.bubble.right"
        case .claude: "sun.max"
        case .gemini: "sparkle"
        case .other: "link"
        }
    }
    var badge: NSImage? {
        Bundle.main.url(forResource: rawValue, withExtension: "png", subdirectory: "AssistantBadges")
            .flatMap { NSImage(contentsOf: $0) }
    }
    var destination: URL? {
        switch self {
        case .chatGPT: URL(string: "https://chatgpt.com/plugins")
        case .claude: URL(string: "https://claude.ai/settings/connectors")
        case .gemini: URL(string: "https://gemini.google.com/apps")
        case .other: nil
        }
    }
    var summary: String {
        switch self {
        case .chatGPT: "Custom plugin"
        case .claude: "Custom connector"
        case .gemini: "Custom app, where available"
        case .other: "Copy the MCP link for another client"
        }
    }
    var steps: [String] {
        switch self {
        case .chatGPT:
            ["In ChatGPT on the web, open Plugins and choose Add custom MCP server.",
             "Paste the link as the MCP server URL, choose OAuth, and continue to authorize Tockpin."]
        case .claude:
            ["In Claude, open Customize → Connectors and add a custom connector.",
             "Paste the link as the remote MCP server URL, then connect and authorize Tockpin."]
        case .gemini:
            ["In Gemini on the web, go to Settings → Connected Apps → Custom apps.",
             "Add the MCP server URL, then follow Gemini’s authorization prompts."]
        case .other:
            ["Add a remote MCP server in your assistant. Choose Streamable HTTP with OAuth.",
             "Paste the MCP server URL below, then finish authorization in your assistant."]
        }
    }
    var note: String {
        switch self {
        case .chatGPT: "Your ChatGPT account or workspace must allow custom MCP plugins."
        case .claude: "Some Claude workspaces require an administrator to add custom connectors."
        case .gemini: "Google currently limits custom apps to eligible personal accounts in the US. If Custom apps isn’t shown, try another client."
        case .other: "Your client needs to support remote MCP over HTTPS, OAuth, and S256 PKCE."
        }
    }
}

struct AssistantSetupGuide: View {
    let assistant: AssistantClient
    @ObservedObject var connection: RemoteConnection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var state = AssistantGuideState()
    let setUpMac: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Connect to \(assistant.title)", systemImage: assistant.symbol).font(.title2.weight(.semibold))
            if let endpoint = connection.assistantEndpoint {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(assistant.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                            Text(step).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text(assistant.note).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(endpoint.absoluteString).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button(state.copied ? "Copied" : "Copy MCP Link") {
                        NSPasteboard.general.clearContents()
                        state.copied = NSPasteboard.general.setString(endpoint.absoluteString, forType: .string)
                    }
                }
                .padding(10)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                if connection.status != "Connected" {
                    Label("This Mac is not online yet. Your assistant won’t be able to run timers until it connects.",
                          systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Text("Connect this Mac to a Tockpin server first. Then come back here to copy the MCP link and finish in your assistant.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if connection.assistantEndpoint == nil {
                    Button("Set Up This Mac") { dismiss(); setUpMac() }.buttonStyle(.borderedProminent)
                } else if let destination = assistant.destination {
                    Button("Open \(assistant.title)") { openURL(destination) }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(23)
        .frame(width: 445)
    }
}

private final class AssistantGuideState: ObservableObject {
    @Published var copied = false
}
