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
    private struct Reply {
        let status: Int
        let body: Data
        var ok: Bool { status == 200 && body.count <= 4096 }
        func value(_ name: String) -> String? { (try? JSONDecoder().decode([String:String].self,from:body))?[name] }
    }

    @Published private(set) var link = AssistantLink()
    @Published private(set) var present: HostedConsent?
    var assistant: AssistantClient? { AssistantClient.allCases.first { $0.title == link.client } }
    var available: Bool { config != nil }
    private lazy var config = HostedConfig.bundled()
    var onConsent: (() -> Void)?
    private var pending: Pending?
    private var attempt: UUID?
    private var connected: Saved?
    private var storedAccount: String?
    private static let accountPreference = "HostedPairingKeychainAccount"
    private static let skipLegacyPreference = "HostedPairingSkipLegacy"
    private var apply: ((RemoteReminderCommand) -> RemoteReminderReply)?
    private let relay = RelaySocket()
    private var handshake: Task<Void, Never>?
    private let session = URLSession.withoutRedirects()

    private func move(_ event: AssistantLink.Event) {
        var next = link
        next.handle(event)
        if next != link { link = next }
    }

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

    private func deleteStored() -> Bool {
        defer {
            storedAccount = nil
            UserDefaults.standard.removeObject(forKey:Self.accountPreference)
            UserDefaults.standard.set(true,forKey:Self.skipLegacyPreference)
        }
        return storedAccount.map { delete($0) } ?? true
    }

    private func delete(_ account: String) -> Bool {
        var query = keychain(account)
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        return [errSecSuccess,errSecItemNotFound].contains(SecItemDelete(query as CFDictionary))
    }

    func start(apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply) {
        self.apply = apply
        restore(interactive:false)
    }

    func restore(interactive: Bool) {
        guard let config, link.canBegin else { return }
        let prefs = UserDefaults.standard
        guard let account = prefs.string(forKey:Self.accountPreference) ??
            (prefs.bool(forKey:Self.skipLegacyPreference) ? nil : "pairing") else { return }
        do {
            guard let bytes = try retrieve(account,interactive:interactive) else { return move(.ended) }
            let saved = try JSONDecoder().decode(Saved.self,from:bytes)
            guard saved.origin == config.origin, saved.id.matchesHostedHex, saved.token.matchesHostedHex else { return }
            storedAccount = account
            connect(saved,fresh:false)
        } catch {
            storedAccount = account
            move(.failed(.keychainLocked))
        }
    }

    /// Every assistant adds the same address. Which Mac it reaches is decided by the browser hand-off and the approval.
    @discardableResult func copyLink() -> Bool {
        guard let address = config?.origin.appendingPathComponent("mcp") else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(address.absoluteString, forType: .string)
    }

    func begin(assistant chosen: AssistantClient = .chatGPT, openBrowser: (URL) -> Bool = { NSWorkspace.shared.open($0) }) async {
        guard let config, link.canBegin else { return }
        move(.begin(chosen.title))
        let attempt = UUID()
        self.attempt = attempt
        do {
            // A fresh approval key only protects this one request. Keeping it
            // in memory avoids touching an old Keychain ACL before browser setup.
            let key = HostedApprovalKey()
            let poll = try hostedSecret(), claim = try hostedSecret()
            let reply = try await post(config.origin.appendingPathComponent("pair/start"),token:config.pilotInvite,
                                       data:["key":key.publicHex,"claimHash":hostedHash(claim),"pollHash":hostedHash(poll)])
            guard self.attempt == attempt else { return }
            guard reply.ok, let id = reply.value("id"), id.matchesHostedHex,
                  var browser = URLComponents(url:config.origin.appendingPathComponent("pair"),resolvingAgainstBaseURL:false) else {
                return endRequest(.failed(reply.status == 429 ? .serviceBusy : .serviceUnreachable))
            }
            browser.queryItems = [URLQueryItem(name:"to",value:chosen == .claude ? "claude" : "chatgpt")]
            browser.fragment = id+"."+claim
            copyLink()
            guard let page = browser.url, openBrowser(page) else { return endRequest(.failed(.browser)) }
            let request = Pending(id:id,poll:poll,key:key)
            pending = request
            move(.browserOpened)
            await waitForConsent(request,origin:config.origin,attempt:attempt)
        } catch {
            if self.attempt == attempt { endRequest(.failed(.serviceUnreachable)) }
        }
    }

    private func waitForConsent(_ request: Pending,origin: URL,attempt: UUID) async {
        let deadline = Date().addingTimeInterval(600)
        while self.attempt == attempt, Date() < deadline {
            if let reply = try? await post(endpoint(origin,request.id,"poll"),token:request.poll,data:[String:String]()),
               reply.ok, let consent = try? JSONDecoder().decode(Poll.self,from:reply.body).consent,
               Self.assistants.contains(consent.client), self.attempt == attempt,
               consent.isValid(audience:origin.absoluteString,client:consent.client,localKey:request.key.publicHex,now:now) {
                present = consent
                move(.asked(consent.client))
                onConsent?()
                // The service forgets an unanswered request, so don't leave its buttons on screen.
                try? await Task.sleep(for:.milliseconds(max(0,consent.expiresAt-now)))
                if self.attempt == attempt, present != nil { endRequest(.failed(.expired)) }
                return
            }
            try? await Task.sleep(for:.seconds(3))
        }
        if self.attempt == attempt { endRequest(.failed(.expired)) }
    }

    private func endRequest(_ event: AssistantLink.Event) {
        attempt = nil
        pending = nil
        present = nil
        move(event)
    }

    func cancel() async {
        if present != nil { await decide(false) } else { endRequest(.ended) }
    }

    func decide(_ approved: Bool) async {
        guard let request = pending, let consent = present, let config else { return }
        present = nil
        move(.decided)
        do {
            var payload:[String:AnyCodableValue] = ["approve":.bool(approved)]
            if approved {
                payload["proof"] = .string(try request.key.approve(consent,audience:config.origin.absoluteString,client:consent.client,now:now).proof)
            }
            let reply = try await post(endpoint(config.origin,request.id,"decision"),token:request.poll,data:payload)
            guard reply.ok else { return endRequest(.failed(reply.status.refusesToken ? .expired : .notFinished)) }
            guard approved else { return endRequest(.failed(.declined)) }
            guard let token = reply.value("token"), token.matchesHostedHex else { return endRequest(.failed(.notFinished)) }
            let saved = Saved(origin:config.origin,id:request.id,token:token,client:consent.client)
            let replaced = storedAccount
            storedAccount = try? saveNew(saved)
            if storedAccount != nil, let replaced { _ = delete(replaced) }
            attempt = nil
            pending = nil
            connect(saved,fresh:true)
        } catch { endRequest(.failed(approved ? .notFinished : .declined)) }
    }

    func disconnect() async {
        guard let saved = connected, link.isPaired, link.phase != .disconnecting else { return }
        move(.disconnect)
        let reply = try? await post(endpoint(saved.origin,saved.id,"disconnect"),token:saved.token,data:[String:String]())
        guard let reply, reply.ok || reply.status.refusesToken else { return move(.disconnectFailed) }
        forget()
    }

    /// Without the server: its side stays until the assistant's own connection is removed.
    func removeHere() { forget(.leftOnServer) }

    func dismiss() {
        if link.phase == .removed { forget() } else { move(.ended) }
    }

    func retryNow() { relay.retryNow() }

    func checkAgain() {
        guard let saved = connected, link.phase == .unconfirmed else { return }
        move(.checkAgain)
        waitForAssistant(saved)
    }

    private func forget(_ problem: AssistantLink.Problem? = nil) {
        handshake?.cancel()
        relay.stop()
        connected = nil
        let deleted = deleteStored()
        move(.unlinked(problem ?? (deleted ? nil : .keychainLeft)))
    }

    private var now: Int64 { Int64(Date().timeIntervalSince1970*1000) }
    private func endpoint(_ origin: URL,_ id: String,_ action: String) -> URL {
        origin.appendingPathComponent("pair").appendingPathComponent(id).appendingPathComponent(action)
    }
    private func post<T: Encodable>(_ url: URL,token: String?,data: T) async throws -> Reply {
        var request = URLRequest(url:url,timeoutInterval:10)
        request.httpMethod = "POST"
        if let token { request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(data)
        let (bytes,response) = try await session.data(for:request)
        return Reply(status:(response as? HTTPURLResponse)?.statusCode ?? 0,body:bytes)
    }

    private func connect(_ saved: Saved,fresh: Bool) {
        guard let apply, let url = URL(string:endpoint(saved.origin,saved.id,"socket").absoluteString
            .replacingOccurrences(of:"https://",with:"wss://",options:.anchored)) else { return }
        connected = saved
        move(.linked(saved.client ?? "your assistant",fresh:fresh,saved:storedAccount != nil))
        var request = URLRequest(url:url,timeoutInterval:10)
        request.setValue("Bearer "+saved.token,forHTTPHeaderField:"Authorization")
        relay.start(request, apply: apply) { [weak self] event in
            guard let self else { return }
            switch event {
            case .opened:
                self.move(.opened)
                if !self.link.confirmed { self.waitForAssistant(saved) }
            case .answering:
                self.handshake?.cancel()
                self.move(.seen)
            case .waiting(let online):
                self.handshake?.cancel()
                self.move(.lost(online: online))
            case .rejected: self.rejected()
            }
        }
    }

    /// The service no longer knows this connection. The saved copy stays until the person
    /// dismisses the message or connects again, in case a filter on this network gave the refusal.
    private func rejected() {
        handshake?.cancel()
        relay.stop()
        move(.rejected)
        if link.phase == .problem(.expired) { forget(.expired) }
        else if link.phase == .removed { connected = nil }
    }

    private func waitForAssistant(_ saved: Saved) {
        handshake?.cancel()
        handshake = Task { [weak self] in
            for _ in 0..<60 {
                guard let self else { return }
                let reply = try? await self.post(self.endpoint(saved.origin,saved.id,"state"),
                                                 token:saved.token,data:[String:String]())
                guard !Task.isCancelled else { return }
                if let reply, reply.status.refusesToken { return self.rejected() }
                if let reply, reply.ok, let state = try? JSONDecoder().decode(LinkState.self,from:reply.body) {
                    if state.assistantConnected { return self.move(.seen) }
                    self.move(.notSeen)
                }
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
            }
            self?.move(.gaveUp)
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
