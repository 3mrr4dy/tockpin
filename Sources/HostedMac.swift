import AppKit
import Combine
import CryptoKit
import LocalAuthentication
import Security

// The hosted service is the default way to connect an assistant. A release names it with the
// TockpinHostedOrigin key in Info.plist; a private pilot build can still bundle HostedPilotConfig.plist
// with an invite. With neither, only the self-hosted option is shown.
private struct HostedConfig: Decodable {
    let origin: URL
    let pilotInvite: String?

    private enum CodingKeys: CodingKey { case origin, pilotInvite }

    init(origin: URL, pilotInvite: String?) {
        self.origin = origin
        self.pilotInvite = pilotInvite
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? values.decode(String.self, forKey: .origin), let url = URL(string: text) {
            origin = url
        } else {
            origin = try values.decode(URL.self, forKey: .origin)
        }
        pilotInvite = try values.decodeIfPresent(String.self, forKey: .pilotInvite)
    }

    @MainActor static func bundled() -> Self? {
        if let file = Bundle.main.url(forResource: "HostedPilotConfig", withExtension: "plist"),
           let data = try? Data(contentsOf: file), let config = try? PropertyListDecoder().decode(Self.self, from:data),
           RemoteConnection.serverOrigin(config.origin.absoluteString) == config.origin,
           config.pilotInvite?.matchesHostedHex ?? true {
            return config
        }
        guard let text = Bundle.main.object(forInfoDictionaryKey: "TockpinHostedOrigin") as? String,
              let origin = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              RemoteConnection.serverOrigin(origin.absoluteString) == origin else { return nil }
        return HostedConfig(origin: origin, pilotInvite: nil)
    }
}

private extension String {
    var matchesHostedHex: Bool { utf8.count == 64 && utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
}
private extension Data {
    var hostedHex: String { map { String(format:"%02x",Int($0)) }.joined() }
}
private func hostedHash(_ value: String) -> String { Data(SHA256.hash(data:Data(value.utf8))).hostedHex }
private func hostedSecret() throws -> String {
    var buffer = [UInt8](repeating:0,count:32)
    let result = buffer.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault,$0.count,$0.baseAddress!) }
    guard result == errSecSuccess else { throw URLError(.cannotCreateFile) }
    return Data(buffer).hostedHex
}

@MainActor final class HostedMac: ObservableObject {
    struct Saved: Codable {
        let origin: URL
        let id: String
        let token: String
        var client: String? = nil
    }
    /// Assistants the hosted service can name in a consent. The name is signed with the approval.
    static let assistants: Set<String> = ["ChatGPT", "Claude"]
    private struct Pending {
        let id: String
        let poll: String
        let key: HostedApprovalKey
    }
    private struct Poll: Decodable { let consent: HostedConsent }
    private struct LinkState: Decodable { let assistantConnected: Bool }

    @Published private(set) var status = "Not connected"
    @Published private(set) var present: HostedConsent?
    @Published private(set) var paired = false
    @Published private(set) var waiting = false
    @Published private(set) var canRestoreSavedLink = false
    /// The assistant being connected right now, while `waiting`.
    @Published private(set) var assistant: AssistantClient?
    var available: Bool { config != nil }
    /// The one link every assistant adds. Which Mac it reaches is decided by the browser hand-off and the approval.
    var link: URL? { config?.origin.appendingPathComponent("mcp") }
    private lazy var config = HostedConfig.bundled()
    var onConsent: (() -> Void)?
    private var pending: Pending?
    private var pairingAttempt: UUID?
    private var connected: Saved?
    private var storedAccount: String?
    private var storedLinkIsTemporary = false
    private static let accountPreference = "HostedPairingKeychainAccount"
    private static let skipLegacyPreference = "HostedPairingSkipLegacy"
    private var apply: ((RemoteReminderCommand) -> RemoteReminderReply)?
    private let relay = RelaySocket()
    private var handshake: Task<Void, Never>?
    private let session = URLSession.withoutRedirects()

    private func keychain(_ account: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.amrrady.tockpin.hosted-pilot",kSecAttrAccount as String:account]
    }

    private func retrieve(_ account: String, interactive: Bool) throws -> Data? {
        var query = keychain(account)
        let context = LAContext()
        context.interactionNotAllowed = !interactive
        query[kSecUseAuthenticationContext as String] = context
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let result = SecItemCopyMatching(query as CFDictionary,&item)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess, let data = item as? Data else { throw URLError(.userAuthenticationRequired) }
        return data
    }

    private func saveNew(_ saved: Saved) throws -> String {
        let account = "pairing." + saved.id
        var item = keychain(account)
        let context = LAContext()
        context.interactionNotAllowed = true
        item[kSecUseAuthenticationContext as String] = context
        item[kSecValueData as String] = try JSONEncoder().encode(saved)
        guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw URLError(.cannotCreateFile) }
        UserDefaults.standard.set(account, forKey:Self.accountPreference)
        UserDefaults.standard.set(true, forKey:Self.skipLegacyPreference)
        return account
    }

    func start(apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply) {
        self.apply = apply
        restore(interactive:false)
    }

    func restore(interactive: Bool) {
        guard let config, !paired, !waiting else { return }
        let prefs = UserDefaults.standard
        guard let account = prefs.string(forKey:Self.accountPreference) ??
            (prefs.bool(forKey:Self.skipLegacyPreference) ? nil : "pairing") else { return }
        do {
            guard let bytes = try retrieve(account,interactive:interactive) else {
                canRestoreSavedLink = false
                return
            }
            let saved = try JSONDecoder().decode(Saved.self,from:bytes)
            guard saved.origin == config.origin, saved.id.matchesHostedHex, saved.token.matchesHostedHex else { return }
            storedAccount = account
            canRestoreSavedLink = false
            connect(saved)
        } catch {
            canRestoreSavedLink = true
            status = interactive ? "Couldn’t restore the old link. You can connect again."
                : "Ready to connect"
        }
    }

    @discardableResult func copyLink() -> Bool {
        guard let link else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(link.absoluteString, forType: .string)
    }

    func begin(assistant chosen: AssistantClient = .chatGPT, openBrowser: (URL) -> Bool = { NSWorkspace.shared.open($0) }) async {
        guard !waiting, !paired, let config else { return }
        waiting = true
        assistant = chosen
        let attempt = UUID()
        pairingAttempt = attempt
        status = "Preparing secure connection…"
        do {
            // A fresh approval key only protects this one request. Keeping it
            // in memory avoids touching an old Keychain ACL before browser setup.
            let key = HostedApprovalKey()
            let poll = try hostedSecret(), claim = try hostedSecret()
            guard let result = try await post(config.origin.appendingPathComponent("pair/start"),token:config.pilotInvite,
                                              data:["key":key.publicHex,"claimHash":hostedHash(claim),"pollHash":hostedHash(poll)]),
                  let id = (try JSONDecoder().decode([String:String].self,from:result))["id"], id.matchesHostedHex,
                  var browser = URLComponents(url:config.origin.appendingPathComponent("pair"),resolvingAgainstBaseURL:false) else { throw URLError(.badServerResponse) }
            guard pairingAttempt == attempt else { return }
            browser.queryItems = [URLQueryItem(name:"to",value:chosen == .claude ? "claude" : "chatgpt")]
            browser.fragment = id+"."+claim
            status = "Opening \(chosen.title)…"
            copyLink()
            guard waiting, let link = browser.url, openBrowser(link) else { throw URLError(.cannotOpenFile) }
            pending = Pending(id:id,poll:poll,key:key)
            status = "Paste the link in \(chosen.title)"
            for _ in 0..<200 where waiting && pending?.id == id {
                if let data = try? await post(endpoint(config.origin,id,"poll"),token:poll,data:[String:String]()),
                   let consent = try? JSONDecoder().decode(Poll.self,from:data).consent,
                   Self.assistants.contains(consent.client),
                   consent.isValid(audience:config.origin.absoluteString,client:consent.client,localKey:key.publicHex,now:now) {
                    present = consent
                    status = "Approve the connection on this Mac."
                    onConsent?()
                    return
                }
                try await Task.sleep(for:.seconds(3))
            }
            if pending?.id == id { cancelWaiting(); status = "Connection expired. Try again." }
        } catch {
            guard pairingAttempt == attempt else { return }
            cancelWaiting()
            status = "Couldn’t open setup. Check your connection and try again."
        }
    }

    func cancelWaiting() {
        pairingAttempt = nil
        waiting = false
        assistant = nil
        pending = nil
        present = nil
        status = "Not connected"
    }

    func decide(_ approved: Bool) async {
        guard let request = pending, let consent = present, let config else { return }
        present = nil
        do {
            var payload:[String:AnyCodableValue] = ["approve":.bool(approved)]
            if approved {
                payload["proof"] = .string(try request.key.approve(consent,audience:config.origin.absoluteString,client:consent.client,now:now).proof)
            }
            guard let response = try await post(endpoint(config.origin,request.id,"decision"),token:request.poll,data:payload) else {
                throw URLError(.userAuthenticationRequired)
            }
            pending = nil
            waiting = false
            assistant = nil
            if approved {
                guard let token = (try JSONDecoder().decode([String:String].self,from:response))["token"], token.matchesHostedHex else {
                    throw URLError(.badServerResponse)
                }
                let saved = Saved(origin:config.origin,id:request.id,token:token,client:consent.client)
                storedAccount = try? saveNew(saved)
                storedLinkIsTemporary = storedAccount == nil
                canRestoreSavedLink = false
                connect(saved)
            } else { status = "Connection declined." }
        } catch { cancelWaiting(); status = "Couldn’t save this connection. Start again." }
    }

    func disconnect() async {
        guard !waiting, let saved = connected else { return }
        waiting = true
        defer { waiting = false }
        do {
            guard try await post(endpoint(saved.origin,saved.id,"disconnect"),token:saved.token,data:[String:String]()) != nil else {
                throw URLError(.badServerResponse)
            }
            handshake?.cancel()
            relay.stop()
            connected = nil
            paired = false
            let result = storedAccount.map { account in
                var query = keychain(account)
                let context = LAContext()
                context.interactionNotAllowed = true
                query[kSecUseAuthenticationContext as String] = context
                return SecItemDelete(query as CFDictionary)
            } ?? errSecSuccess
            storedAccount = nil
            storedLinkIsTemporary = false
            canRestoreSavedLink = false
            UserDefaults.standard.removeObject(forKey:Self.accountPreference)
            UserDefaults.standard.set(true,forKey:Self.skipLegacyPreference)
            status = result == errSecSuccess || result == errSecItemNotFound ? "Not connected" :
                "Access revoked. The old Keychain entry couldn’t be removed."
        } catch { status = "Couldn’t confirm disconnection. Try again." }
    }

    private func connectedStatus(_ saved: Saved) -> String {
        storedLinkIsTemporary ? "Connected for this session only" : "Connected to \(saved.client ?? "your assistant")"
    }
    private var now: Int64 { Int64(Date().timeIntervalSince1970*1000) }
    private func endpoint(_ origin: URL,_ id: String,_ action: String) -> URL {
        origin.appendingPathComponent("pair").appendingPathComponent(id).appendingPathComponent(action)
    }
    private func post<T: Encodable>(_ url: URL,token: String?,data: T) async throws -> Data? {
        var request = URLRequest(url:url,timeoutInterval:10)
        request.httpMethod = "POST"
        if let token { request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(data)
        let (bytes,response) = try await session.data(for:request)
        return (response as? HTTPURLResponse)?.statusCode == 200 && bytes.count <= 4096 ? bytes : nil
    }
    private func connect(_ saved: Saved) {
        connected = saved
        paired = true
        status = "Finish connecting in your browser."
        guard let apply, let url = URL(string:endpoint(saved.origin,saved.id,"socket").absoluteString
            .replacingOccurrences(of:"https://",with:"wss://",options:.anchored)) else { return }
        var request = URLRequest(url:url,timeoutInterval:10)
        request.setValue("Bearer "+saved.token,forHTTPHeaderField:"Authorization")
        relay.start(request, firstRetry: 2, apply: apply) { [weak self] event in
            guard let self else { return }
            switch event {
            case .opened:
                self.status = "Mac online · waiting for \(saved.client ?? "your assistant")"
                self.waitForAssistant(saved)
            case .answering: self.status = self.connectedStatus(saved)
            case .lost:
                self.handshake?.cancel()
                self.status = "Reconnecting…"
            }
        }
    }

    private func waitForAssistant(_ saved: Saved) {
        handshake?.cancel()
        handshake = Task { [weak self] in
            for attempt in 0..<60 {
                guard let self, !Task.isCancelled else { return }
                let bytes = try? await self.post(self.endpoint(saved.origin,saved.id,"state"),
                                                 token:saved.token,data:[String:String]())
                guard !Task.isCancelled else { return }
                if let bytes, let state = try? JSONDecoder().decode(LinkState.self,from:bytes), state.assistantConnected {
                    self.status = self.connectedStatus(saved)
                    return
                }
                if attempt == 59 { self.status = "\(saved.client ?? "Assistant") connection not confirmed" }
                else { try? await Task.sleep(for:.seconds(2)) }
            }
        }
    }
}

private enum AnyCodableValue: Encodable {
    case bool(Bool), string(String)
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try value.encode(b)
        case .string(let s): try value.encode(s)
        }
    }
}
