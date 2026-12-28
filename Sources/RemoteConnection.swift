import AppKit
import Combine

private struct PairedServer: Codable {
    let origin: URL
    let token: String
}

enum ServerLink {
    case notConnected, connecting, connected, reconnecting, offline, takenOver, removed, pairingFailed, keychainLocked, keychainLeft

    var label: String {
        switch self {
        case .notConnected: "Not connected"
        case .connecting: "Connecting…"
        case .connected: "Connected to server"
        case .reconnecting: "Can’t reach your server. Trying again…"
        case .offline: "This Mac is offline. It reconnects by itself."
        case .takenOver: "Another copy of Tockpin is using this connection. Quit it, then try again here."
        case .removed: "Your server no longer accepts this Mac. Disconnect, then connect again."
        case .pairingFailed: "Couldn’t connect. Make a new link or check the server address."
        case .keychainLocked: "Your saved connection needs permission. macOS asks again after an update."
        case .keychainLeft: "Keychain didn’t delete the saved key. Try Disconnect again, or remove this Mac on your server."
        }
    }
}

@MainActor final class RemoteConnection: ObservableObject {
    @Published private(set) var origin: URL?
    @Published private(set) var status = ServerLink.notConnected
    @Published private(set) var busy = false
    @Published private(set) var pairingError: String?

    private static let service = "com.amrrady.tockpin.remote-mcp"
    /// Names the current Keychain entry: missing before the first one with a name of its own, empty after Disconnect.
    private static let accountPreference = "SelfHostedKeychainAccount"
    private var account: String { UserDefaults.standard.string(forKey: Self.accountPreference) ?? "paired-server" }
    private let session = URLSession.withoutRedirects()
    private let relay = RelaySocket()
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

    private func store(_ server: PairedServer) throws {
        let old = account, new = "server." + UUID().uuidString
        try SavedSecret.add(JSONEncoder().encode(server), service: Self.service, account: new)
        UserDefaults.standard.set(new, forKey: Self.accountPreference)
        if !old.isEmpty { _ = SavedSecret.delete(service: Self.service, account: old) }
    }

    func start(_ apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply) {
        self.apply = apply
        restore(interactive: false)
    }

    /// At launch this never waits for a Keychain dialog, which would hold up every timer until it's answered.
    func restore(interactive: Bool) {
        guard !busy, origin == nil, !account.isEmpty else { return }
        do {
            guard let data = try SavedSecret.read(service: Self.service, account: account, interactive: interactive),
                  let stored = try? JSONDecoder().decode(PairedServer.self, from: data),
                  Self.serverOrigin(stored.origin.absoluteString) != nil, Self.isSecret(stored.token)
            else { status = .notConnected; return }
            if interactive { try? store(stored) }
            connect(stored)
        } catch { status = .keychainLocked }
    }

    func stop() { relay.stop() }

    func retryNow() { relay.retryNow() }

    func disconnect() {
        stop()
        guard SavedSecret.delete(service: Self.service, account: account) else { status = .keychainLeft; return }
        UserDefaults.standard.set("", forKey: Self.accountPreference)
        origin = nil
        status = .notConnected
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
                case 404: pairingError = "This server is out of date. Redeploy it from the latest Tockpin release."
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
        var accepted = false
        busy = true // A page can open this link again while the question is on screen.
        defer { if !accepted { busy = false } }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Pair Tockpin with this server?"
        alert.informativeText = "\(server.absoluteString) can start and cancel reminders on this Mac and see active timers. Only pair an installation you control."
            + (origin.map { "\n\nThis replaces your connection to \($0.host ?? $0.absoluteString)." } ?? "")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Pair")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        accepted = true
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
                if self.origin == nil { self.status = .pairingFailed }
                let failed = NSAlert()
                failed.messageText = "Couldn’t pair with this server"
                failed.informativeText = "The link may have expired. Make a new one on your server’s setup page, then try again."
                failed.runModal()
            }
        }
    }

    private func connect(_ server: PairedServer) {
        guard let apply, var url = URLComponents(url: server.origin.appendingPathComponent("device/socket"),
                                                 resolvingAgainstBaseURL: false) else { return }
        url.scheme = "wss"
        guard let endpoint = url.url else { return }
        origin = server.origin
        status = .connecting
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.setValue("Bearer \(server.token)", forHTTPHeaderField: "Authorization")
        relay.start(request, apply: apply) { [weak self] event in
            switch event {
            case .opened: self?.status = .connected
            case .answering: break
            case .waiting(let online): self?.status = online ? .reconnecting : .offline
            case .takenOver: self?.status = .takenOver
            case .rejected: self?.status = .removed
            }
        }
    }
}
