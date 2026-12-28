import Foundation
import Network

func runConnectTests() throws {
    func check(_ condition: Bool, _ name: String) {
        guard condition else { fatalError("FAIL: " + name) }
        print("PASS: " + name)
    }
    func link(_ events: AssistantLink.Event...) -> AssistantLink {
        events.reduce(into: AssistantLink()) { $0.handle($1) }
    }
    let approved: [AssistantLink.Event] = [.begin("Claude"), .browserOpened, .asked("Claude"), .decided,
                                           .linked("Claude", fresh: true, saved: true)]
    func approvedLink(_ events: AssistantLink.Event...) -> AssistantLink {
        (approved + events).reduce(into: AssistantLink()) { $0.handle($1) }
    }

    check(approvedLink(.opened).phase == .connecting && approvedLink(.opened, .notSeen).phase == .confirming &&
          approvedLink(.opened, .notSeen, .seen).phase == .connected, "an approved assistant is connected once it uses the link")
    check(approvedLink(.opened, .seen, .lost(online: true), .opened).phase == .connected,
          "a reconnect doesn't wait again for an assistant that was already seen")
    check(approvedLink(.opened, .seen, .lost(online: false)).phase == .offline &&
          approvedLink(.opened, .seen, .lost(online: false), .lost(online: true)).phase == .reconnecting,
          "a Mac without internet reads differently from an unreachable service")
    check(approvedLink(.opened, .notSeen, .rejected).phase == .problem(.expired) &&
          approvedLink(.opened, .seen, .rejected).phase == .removed &&
          link(.linked("Claude", fresh: false, saved: true), .rejected).phase == .removed,
          "a refused token means removed, or expired when the browser never finished")
    check(approvedLink(.opened, .seen, .rejected, .lost(online: true), .opened, .seen).phase == .removed,
          "a removed link stays removed until the person acts")
    check(approvedLink(.opened, .seen, .rejected, .begin("ChatGPT")).phase == .preparing, "a removed link can be connected again")
    check(approvedLink(.lost(online: false), .disconnect, .lost(online: false), .disconnectFailed, .lost(online: false)).phase == .disconnectFailed,
          "the choice to remove an unreachable link stays on screen")
    check(approvedLink(.disconnect, .disconnectFailed, .unlinked(.leftOnServer)).phase == .problem(.leftOnServer),
          "a link can be removed without the server")
    check(approvedLink(.disconnect, .opened, .seen, .unlinked(nil)).phase == .notConnected, "late socket events don't undo a disconnect")
    check(link(.begin("Claude"), .ended, .browserOpened, .asked("Claude")).phase == .notConnected, "a cancelled request ignores late answers")
    check(approvedLink(.begin("ChatGPT")).client == "Claude", "a new request can't replace a working link")

    var everyLink = [link(), link(.begin("Claude")), link(.begin("Claude"), .browserOpened),
                     link(.begin("Claude"), .browserOpened, .asked("Claude")), approvedLink(), approvedLink(.notSeen),
                     approvedLink(.seen), approvedLink(.gaveUp), approvedLink(.lost(online: true)), approvedLink(.lost(online: false)),
                     approvedLink(.disconnect, .disconnectFailed), approvedLink(.seen, .rejected)]
    everyLink += AssistantLink.Problem.allCases.map { link(.failed($0)) }
    let exits: Set<AssistantLink.Action> = [.connect, .cancel, .disconnect]
    check(everyLink.allSatisfy { !$0.headline.isEmpty && !exits.isDisjoint(with: $0.actions) }, "every state says something and has a way out")

    var backoff = RelayBackoff()
    let longest = (0..<9).map { _ in backoff.next(1) }
    var early = RelayBackoff()
    check(longest == longest.sorted() && longest.last == RelayBackoff.longest && (0..<9).allSatisfy { _ in early.next(0) == 1 },
          "retries spread over a window that grows to two minutes")
    backoff.reset()
    check(backoff.next(1) == longest[0], "a steady connection starts the waits over")

    try MainActor.assumeIsolated { try runRelayTests(check) }
}

/// Runs the relay against a server on this machine, since the refusal code comes from URLSession's failed handshake.
@MainActor private func runRelayTests(_ check: (Bool, String) -> Void) throws {
    func wait(_ seconds: Double, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    func serve(_ parameters: NWParameters, _ accept: @escaping (NWConnection) -> Void) throws -> NWListener {
        let server = try NWListener(using: parameters)
        server.newConnectionHandler = { $0.start(queue: .main); accept($0) }
        server.start(queue: .main)
        wait(5) { (server.port?.rawValue ?? 0) != 0 }
        return server
    }
    func events(_ server: NWListener, for seconds: Double, until last: RelaySocket.Event?) -> [RelaySocket.Event] {
        var seen: [RelaySocket.Event] = []
        let relay = RelaySocket()
        let request = URLRequest(url: URL(string: "ws://127.0.0.1:\(server.port!.rawValue)")!, timeoutInterval: 2)
        relay.start(request, apply: { .rejecting($0.id) }, report: { seen.append($0) })
        wait(seconds) { last.map { seen.contains($0) } ?? false }
        relay.stop()
        server.cancel()
        return seen
    }
    func answering(_ status: String) throws -> NWListener {
        try serve(.tcp) { connection in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, _, _ in
                connection.send(content: Data("HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8),
                                completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
    check(events(try answering("401 Unauthorized"), for: 20, until: .rejected) == [.rejected], "a refused token stops the relay")
    check(events(try answering("503 Service Unavailable"), for: 20, until: .waiting(online: true)) == [.waiting(online: true)],
          "a server error keeps the relay trying")

    let sockets = NWParameters.tcp
    let options = NWProtocolWebSocket.Options()
    options.autoReplyPing = true
    sockets.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
    let idle = try serve(sockets) { connection in
        func receive() { connection.receiveMessage { _, _, _, error in if error == nil { receive() } } }
        receive()
    }
    check(events(idle, for: 5, until: nil) == [.opened], "an idle connection outlives the request timeout")
}
