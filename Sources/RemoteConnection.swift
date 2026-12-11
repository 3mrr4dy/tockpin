import AppKit
import Security
import SwiftUI

private struct PairedServer: Codable {
    let origin: URL
    let token: String
}

private final class NoRelayRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor final class RemoteConnection: ObservableObject {
    @Published private(set) var origin: URL?
    @Published private(set) var status = "Not connected"
    @Published private(set) var busy = false
    @Published private(set) var pairingError: String?

    private static let service = "com.amrrady.tockpin.remote-mcp"
    private static let account = "paired-server"
    private let session = URLSession(configuration: .ephemeral, delegate: NoRelayRedirects(), delegateQueue: nil)
    private var work: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var generation = UUID()
    private var apply: ((RemoteReminderCommand) -> RemoteReminderReply)?

    static func serverOrigin(_ string: String) -> URL? {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLComponents(string: text),
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil,
              url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil else { return nil }
        return url.url
    }

    static func setupOrigin(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              var url = URLComponents(string: text.contains("://") ? text : "https://" + text),
              ["", "/", "/mcp", "/mcp/", "/setup", "/setup/"].contains(url.percentEncodedPath)
        else { return nil }
        url.path = ""
        guard let normalized = url.url else { return nil }
        return serverOrigin(normalized.absoluteString)
    }

    static func setupKey(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return isSecret(value) ? value : nil
    }

    var assistantEndpoint: URL? { origin?.appendingPathComponent("mcp") }

    private static func isSecret(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Self.service, kSecAttrAccount as String: Self.account]
    }

    private func storedServer() -> PairedServer? {
        var q = key
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let stored = try? JSONDecoder().decode(PairedServer.self, from: data),
              Self.serverOrigin(stored.origin.absoluteString) != nil, Self.isSecret(stored.token) else { return nil }
        return stored
    }

    private func store(_ server: PairedServer) throws {
        let bytes = try JSONEncoder().encode(server)
        let values = [kSecValueData as String: bytes]
        var result = SecItemUpdate(key as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = bytes
            result = SecItemAdd(item as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw URLError(.cannotCreateFile) }
    }

    func start(_ apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply) {
        self.apply = apply
        if let server = storedServer() { connect(server) }
    }

    func stop() {
        generation = UUID()
        work?.cancel()
        work = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    func disconnect() {
        stop()
        let result = SecItemDelete(key as CFDictionary)
        if result == errSecSuccess || result == errSecItemNotFound {
            origin = nil
            status = "Not connected"
        } else {
            status = "Could not remove the saved connection. Unpair on the server."
        }
    }

    func pair(_ server: URL, with rawKey: String) async -> Bool {
        let secret = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, origin == nil, Self.serverOrigin(server.absoluteString) == server,
              Self.isSecret(secret) else {
            pairingError = "Enter the HTTPS server address and its setup key."
            return false
        }
        busy = true
        pairingError = nil
        defer { busy = false }
        do {
            var request = URLRequest(url: server.appendingPathComponent("device/pair"), timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else {
                switch http.statusCode {
                case 401, 403: pairingError = "That setup key doesn’t match this server."
                case 404: pairingError = "Update the server to use quick setup, or use browser setup."
                default: pairingError = "The server isn’t ready. Check its address and deployment."
                }
                return false
            }
            guard data.count <= 1024, let token = (try JSONDecoder().decode([String: String].self, from: data))["token"],
                  Self.isSecret(token) else { throw URLError(.badServerResponse) }
            let paired = PairedServer(origin: server, token: token)
            try store(paired)
            connect(paired)
            return true
        } catch {
            pairingError = "Couldn’t save the connection. Check the network and allow Tockpin to use Keychain."
            return false
        }
    }

    func accept(_ url: URL) {
        guard !busy, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "tockpin", parts.host == "pair", parts.path.isEmpty, parts.fragment == nil,
              let query = parts.queryItems, query.count == 2,
              let rawOrigin = query.first(where: { $0.name == "server" })?.value,
              let server = Self.serverOrigin(rawOrigin),
              let code = query.first(where: { $0.name == "code" })?.value, Self.isSecret(code) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Pair Tockpin with this server?"
        alert.informativeText = "\(server.absoluteString) can ask this Mac to create reminders and list active timers. Only pair an installation you control."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Pair")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        busy = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.busy = false }
            do {
                var request = URLRequest(url: server.appendingPathComponent("device/exchange"), timeoutInterval: 12)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONEncoder().encode(["code": code])
                let (data, response) = try await self.session.data(for: request)
                guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 1024,
                      let token = (try JSONDecoder().decode([String: String].self, from: data))["token"],
                      Self.isSecret(token) else { throw URLError(.userAuthenticationRequired) }
                let paired = PairedServer(origin: server, token: token)
                try self.store(paired)
                self.connect(paired)
            } catch {
                self.status = "Couldn't pair. Prepare a new link or check the server address."
            }
        }
    }

    private func connect(_ server: PairedServer) {
        stop()
        origin = server.origin
        status = "Connecting…"
        let id = generation
        work = Task { [weak self] in
            var delay = 1
            while !Task.isCancelled {
                guard let self, self.generation == id else { return }
                if await self.runConnection(server, id: id) { delay = 1 }
                guard self.generation == id, !Task.isCancelled else { return }
                self.status = "Disconnected. Reconnecting…"
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(30, delay * 2)
            }
        }
    }

    private func runConnection(_ server: PairedServer, id: UUID) async -> Bool {
        guard var url = URLComponents(url: server.origin.appendingPathComponent("device/socket"),
                                      resolvingAgainstBaseURL: false) else { return false }
        url.scheme = "wss"
        guard let endpoint = url.url else { return false }
        var req = URLRequest(url: endpoint, timeoutInterval: 12)
        req.setValue("Bearer \(server.token)", forHTTPHeaderField: "Authorization")
        let ws = session.webSocketTask(with: req)
        ws.maximumMessageSize = 24 * 1024
        socket = ws
        ws.resume()
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            if socket === ws { socket = nil }
        }
        var connected = false
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                ws.sendPing { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
            guard generation == id, !Task.isCancelled else { return false }
            connected = true
            status = "Connected"
            while generation == id && !Task.isCancelled {
                let frame = try await ws.receive()
                guard generation == id && !Task.isCancelled else { break }
                guard case .string(let text) = frame, let bytes = text.data(using: .utf8),
                      let command = try? JSONDecoder().decode(RemoteReminderCommand.self, from: bytes),
                      let reply = apply?(command) else { continue }
                let encoded = try JSONEncoder().encode(reply)
                try await ws.send(.string(String(decoding: encoded, as: UTF8.self)))
            }
        } catch {}
        return connected
    }
}

private final class RemoteSettingsForm: ObservableObject {
    @Published var entered = ""
    @Published var setupKey = ""
    @Published var showSetup = false
    @Published var showSelfHosted = false
    @Published var showDeploy = false
    @Published var copiedKey = false
    @Published var assistant: AssistantClient?
    @Published var copiedEndpoint = false
    @Published var copiedHostedLink = false
}

struct RemoteSettings: View {
    @ObservedObject var connection: RemoteConnection
    @ObservedObject var hosted: HostedMac
    @StateObject private var form: RemoteSettingsForm

    init(connection: RemoteConnection, hosted: HostedMac, expanded: Bool = false) {
        self.connection = connection
        self.hosted = hosted
        _form = StateObject(wrappedValue: {
            let form = RemoteSettingsForm()
            form.showSetup = expanded
            form.showSelfHosted = expanded
            return form
        }())
    }
    @Environment(\.openURL) private var openURL

    private var address: URL? { RemoteConnection.setupOrigin(form.entered) }
    private var key: String? { RemoteConnection.setupKey(form.setupKey) }

    private var formHelp: String? {
        if address == nil { return "Enter your server’s HTTPS address or MCP URL." }
        if key == nil { return "Enter the 64-character SETUP_SECRET from this server, not a Cloudflare API token." }
        return nil
    }

    private func paste(_ keyPath: ReferenceWritableKeyPath<RemoteSettingsForm, String>) {
        if let text = NSPasteboard.general.string(forType: .string) {
            form[keyPath: keyPath] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
    private var ready: Bool { connection.status == "Connected" }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect an assistant").font(.title3.weight(.semibold))
                Text(hosted.available ? "Start and manage Tockpin reminders from ChatGPT or Claude."
                     : "Start and manage Tockpin reminders from your assistant.")
                    .foregroundStyle(.secondary)
            }
            if hosted.available {
                hostedCard
            } else {
                assistantList
            }
            DisclosureGroup(hosted.available ? "Advanced · use your own server" : "Self-hosted · use your own server",
                            isExpanded: $form.showSelfHosted) {
            VStack(alignment: .leading, spacing: 12) {
                if hosted.available {
                    Text("Run your own Cloudflare Worker instead of the Tockpin service. Connect this Mac to it first, then set up your assistant with its link.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("This Mac").font(.headline)
                        Label(ready ? "Connected to server" : connection.status, systemImage: ready ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline)
                            .foregroundStyle(ready ? Color.green : Color.secondary)
                        if ready {
                            Text(hosted.available ? "Now set up your assistant below." : "Now set up your assistant above.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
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
                    HStack {
                        Button("Connect This Mac") { pair() }
                            .buttonStyle(.borderedProminent)
                            .disabled(address == nil || key == nil || connection.busy)
                        Button("Browser setup") { if let address { openURL(address.appendingPathComponent("setup")) } }
                            .buttonStyle(.link)
                            .disabled(address == nil || connection.busy)
                    }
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
                if hosted.available {
                    assistantList
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            }
            .padding(14)
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
            Label("Optional. Your timer history stays on this Mac.", systemImage: "lock")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        }
        .sheet(item: $form.assistant) { assistant in
            AssistantSetupGuide(assistant: assistant, connection: connection) {
                form.showSelfHosted = true
                form.showSetup = true
            }
        }
        .sheet(item: Binding(get: { hosted.present }, set: { value in
            if value == nil, hosted.present != nil { Task { await hosted.decide(false) } }
        })) { consent in
            HostedApprovalView(consent: consent) { decision in Task { await hosted.decide(decision) } }
                .interactiveDismissDisabled()
        }
        .onChange(of: connection.origin) { _, _ in form.copiedEndpoint = false }
        .onAppear { if !hosted.available { form.showSelfHosted = true } }
    }

    /// The default path, using the Tockpin service: pick the assistant, paste the copied link there,
    /// and approve on this Mac. No account, server or key.
    private var hostedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if hosted.paired {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
                        .accessibilityHidden(true)
                    Text(hosted.status).font(.body.weight(.semibold))
                    Spacer()
                    Button("Disconnect") { Task { await hosted.disconnect() } }
                        .disabled(hosted.waiting)
                }
            } else if hosted.waiting, let assistant = hosted.assistant {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(hosted.status).font(.body.weight(.semibold))
                }
                Text("The Tockpin link is copied. In \(assistant.title), add a custom connector and paste it. When \(assistant.title) connects, approve the request here.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(form.copiedHostedLink ? "Copied" : "Copy Link Again") {
                        form.copiedHostedLink = hosted.copyLink()
                    }
                    if let destination = assistant.destination {
                        Button("Open \(assistant.title)") { openURL(destination) }
                    }
                    Spacer()
                    Button("Cancel") { hosted.cancelWaiting() }
                }
            } else {
                Text("No account or server needed.").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    connectButton(.chatGPT)
                    connectButton(.claude)
                    if hosted.canRestoreSavedLink {
                        Menu {
                            Button("Restore previous connection…") { hosted.restore(interactive: true) }
                        } label: { Image(systemName: "ellipsis").accessibilityLabel("More connection options") }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                }
                if !["Not connected", "Ready to connect"].contains(hosted.status) {
                    Label(hosted.status, systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.48), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: hosted.waiting) { _, _ in form.copiedHostedLink = false }
    }

    private func connectButton(_ assistant: AssistantClient) -> some View {
        Button {
            Task { await hosted.begin(assistant: assistant) }
        } label: {
            HStack(spacing: 7) {
                if let badge = assistant.badge {
                    Image(nsImage: badge).resizable().scaledToFit().frame(width: 16, height: 16)
                } else {
                    Image(systemName: assistant.symbol)
                }
                Text("Connect \(assistant.title)")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private var assistantList: some View {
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

    private func makeSetupKey() {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let pointer = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, pointer)
        }
        guard status == errSecSuccess else { return }
        let key = bytes.map { String(format: "%02x", Int($0)) }.joined()
        form.setupKey = key
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        form.copiedKey = true
    }

    private func pair() {
        guard let address, let key, !connection.busy else { return }
        Task { if await connection.pair(address, with: key) { form.setupKey = "" } }
    }
}
