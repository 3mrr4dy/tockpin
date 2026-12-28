import AppKit
import SwiftUI

final class SelfHostedForm: ObservableObject {
    @Published var entered = ""
    @Published var setupKey = ""
    @Published var showSetup = false
    @Published var showSelfHosted = false
    @Published var showDeploy = false
    @Published var copiedKey = false
    @Published var assistant: AssistantClient?
    @Published var copiedEndpoint = false
}

/// Everything under Advanced: pair this Mac with the user's own server, then give an assistant its link.
struct SelfHostedSettings: View {
    @ObservedObject var connection: RemoteConnection
    @ObservedObject var form: SelfHostedForm
    let hostedAvailable: Bool

    private var address: URL? { RemoteConnection.setupOrigin(form.entered) }
    private var key: String? { RemoteConnection.setupKey(form.setupKey) }

    private var formHelp: String? {
        if address == nil { return "Enter your server’s HTTPS address or MCP URL." }
        if key == nil { return "Enter the 64-character SETUP_SECRET from this server, not a Cloudflare API token." }
        return nil
    }

    private func paste(_ keyPath: ReferenceWritableKeyPath<SelfHostedForm, String>) {
        if let text = NSPasteboard.general.string(forType: .string) {
            form[keyPath: keyPath] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var ready: Bool { connection.status == .connected }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if hostedAvailable {
                Text("Run your own Cloudflare Worker instead of the Tockpin service. Connect this Mac to it first, then set up your assistant with its link.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("This Mac").font(.headline)
                    Label(connection.status.label, systemImage: ready ? "checkmark.circle.fill" : "circle")
                        .font(.subheadline)
                        .foregroundStyle(ready ? Color.green : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if ready {
                        Text(hostedAvailable ? "Now set up your assistant below." : "Now set up your assistant above.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if connection.status == .keychainLocked {
                    Button("Restore Connection") { connection.restore(interactive: true) }
                }
                if connection.origin == nil && !form.showSetup {
                    Button("Connect to My Server…") { form.showSetup = true }
                        .buttonStyle(.bordered)
                }
                if connection.busy { ProgressView().controlSize(.small) }
            }
            if let origin = connection.origin {
                Text(origin.host ?? origin.absoluteString).font(.subheadline)
                    .foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button(form.copiedEndpoint ? "Copied" : "Copy MCP Link") {
                        guard let endpoint = connection.assistantEndpoint else { return }
                        NSPasteboard.general.clearContents()
                        form.copiedEndpoint = NSPasteboard.general.setString(endpoint.absoluteString, forType: .string)
                    }
                    if connection.status == .reconnecting || connection.status == .takenOver {
                        Button("Try Now") { connection.retryNow() }
                    }
                    Button("Disconnect") { connection.disconnect() }
                        .disabled(connection.busy)
                }
            } else if form.showSetup {
                Divider()
                HStack {
                    TextField("Server address", text: $form.entered, prompt: Text("https://your-server.workers.dev/mcp"))
                    Button("Paste") { paste(\.entered) }.accessibilityLabel("Paste server address")
                }
                HStack {
                    SecureField("Setup key", text: $form.setupKey, prompt: Text("Server setup secret"))
                        .onSubmit { pair() }
                    Button("Paste") { paste(\.setupKey) }.accessibilityLabel("Paste setup key")
                }
                if let formHelp {
                    Text(formHelp).font(.callout).foregroundStyle(.secondary)
                }
                if let error = connection.pairingError {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                Button("Connect This Mac") { pair() }
                    .buttonStyle(.borderedProminent)
                    .disabled(address == nil || key == nil || connection.busy)
                DisclosureGroup("Setting up a new server?", isExpanded: $form.showDeploy) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Create a setup key here. Use it as the SETUP_SECRET when deploying your Worker.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button(form.copiedKey ? "Key Copied" : "Generate & Copy Setup Key") { makeSetupKey() }
                            .disabled(connection.busy)
                    }
                    .padding(.top, 6)
                }
                .font(.callout)
            }
            if hostedAvailable {
                AssistantList(form: form)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
    }

    private func makeSetupKey() {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let pointer = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, pointer)
        }
        guard status == errSecSuccess else { return }
        let key = bytes.map { String(format: "%02x", Int($0)) }.joined()
        form.setupKey = key
        // Keep the key off this person's other devices and out of clipboard histories.
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        form.copiedKey = NSPasteboard.general.setString(key, forType: .string)
        NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
    }

    private func pair() {
        guard let address, let key, !connection.busy else { return }
        Task {
            guard await connection.pair(address, with: key) else { return }
            form.setupKey = ""
            if NSPasteboard.general.string(forType: .string) == key { NSPasteboard.general.clearContents() }
        }
    }
}

struct AssistantList: View {
    @ObservedObject var form: SelfHostedForm

    var body: some View {
        VStack(spacing: 0) {
            ForEach(AssistantClient.allCases) { assistant in
                if assistant != .chatGPT { Divider().padding(.leading, 54) }
                assistantRow(assistant)
            }
        }
        .background(.quaternary.opacity(0.48), in: RoundedRectangle(cornerRadius: 12))
    }

    private func assistantRow(_ assistant: AssistantClient) -> some View {
        HStack(spacing: 12) {
            Group {
                if let badge = assistant.badge {
                    Image(nsImage: badge).resizable().scaledToFit().frame(width: 20, height: 20)
                } else {
                    Image(systemName: assistant.symbol).font(.system(size: 15, weight: .medium))
                }
            }
            .frame(width: 32, height: 32)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(assistant.title).font(.body.weight(.semibold))
                Text(assistant.summary)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(assistant == .other ? "MCP Link…" : "Set Up…") { form.assistant = assistant }
                .accessibilityLabel("Set up \(assistant.title)")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
    }
}
