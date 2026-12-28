import Foundation
import Network

private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

extension URLSession {
    /// Requests carry a secret in a header, so a redirect is never followed.
    static func withoutRedirects() -> URLSession {
        URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
    }
}

extension Int {
    /// The server knows this token is no good, so trying again can't help.
    var refusesToken: Bool { self == 401 || self == 403 }
}

/// Waits longer after each failed try, and at random within each step, so Macs that lost the
/// server at the same moment don't all come back at the same moment.
struct RelayBackoff {
    static let longest = 120.0
    private static let first = 4.0
    private var ceiling = RelayBackoff.first

    mutating func next(_ random: Double = .random(in: 0...1)) -> Double {
        defer { ceiling = min(Self.longest, ceiling * 2) }
        return 1 + (ceiling - 1) * random
    }

    mutating func reset() { ceiling = Self.first }
}

/// Keeps one WebSocket to a Tockpin server open and answers each command that arrives.
/// The hosted service and a self-hosted server speak the same protocol.
@MainActor final class RelaySocket {
    enum Event: Equatable { case opened, answering, waiting(online: Bool), takenOver, rejected }
    private enum End { case dropped(steady: Bool), takenOver, rejected }

    /// Why the server closes a connection when the same key connects again (DeviceRoom in device-room.mjs).
    private static let takenOver = Data("Device reconnected".utf8)

    /// A connection that drops sooner than this doesn't count as recovered, so the waits keep growing.
    private static let steadySeconds = 60.0
    private static let checkSeconds = 240.0

    private let session = URLSession.withoutRedirects()
    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var checks: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var monitor: NWPathMonitor?
    private var online = true
    private var wokenByNetwork = false
    private var yielded = false
    private var report: (Event) -> Void = { _ in }

    func start(_ request: URLRequest, apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply,
               report: @escaping (Event) -> Void) {
        stop()
        self.report = report
        watchNetwork()
        loop = Task { [weak self] in
            var backoff = RelayBackoff()
            while let self, !Task.isCancelled {
                let end = await self.run(request, apply: apply)
                guard !Task.isCancelled else { return }
                switch end {
                case .rejected:
                    self.stop()
                    report(.rejected)
                    return
                case .takenOver:
                    // Coming back by itself would cut off the other copy, which would do the same, forever.
                    self.yielded = true
                    report(.takenOver)
                    while self.yielded, !Task.isCancelled { await self.rest(24 * 60 * 60) }
                    backoff.reset()
                    continue
                case .dropped(let steady): if steady { backoff.reset() }
                }
                report(.waiting(online: self.online))
                await self.rest(backoff.next())
                if self.wokenByNetwork, !Task.isCancelled {
                    backoff.reset()
                    await self.rest(.random(in: 0.5...2))
                }
            }
        }
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
        online = true
        yielded = false
        report = { _ in }
        loop?.cancel()
        loop = nil
        nap?.cancel()
        closeSocket()
    }

    func retryNow() {
        yielded = false
        nap?.cancel()
    }

    private func closeSocket() {
        checks?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func rest(_ seconds: Double) async {
        wokenByNetwork = false
        let nap = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        self.nap = nap
        await nap.value
        if self.nap == nap { self.nap = nil }
    }

    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let online = path.status != .unsatisfied
            MainActor.assumeIsolated {
                guard let self, let monitor, self.monitor === monitor else { return }
                self.networkChanged(online: online)
            }
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func networkChanged(online: Bool) {
        let changed = online != self.online
        self.online = online
        guard !yielded else { return }
        if let nap {
            guard changed else { return }
            report(.waiting(online: online))
            if online { wokenByNetwork = true; nap.cancel() }
        } else if !online {
            closeSocket()
        } else {
            // A new Wi-Fi network or VPN can leave the old socket open but dead.
            Task { await checkSocket() }
        }
    }

    private func run(_ request: URLRequest, apply: (RemoteReminderCommand) -> RemoteReminderReply) async -> End {
        let ws = session.webSocketTask(with: request)
        ws.maximumMessageSize = 24 * 1024
        socket = ws
        ws.resume()
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            if socket === ws { closeSocket() }
        }
        guard await Self.answers(ws, within: 15) else {
            return (ws.response as? HTTPURLResponse)?.statusCode.refusesToken == true ? .rejected : .dropped(steady: false)
        }
        guard !Task.isCancelled else { return .dropped(steady: false) }
        let opened = Date()
        report(.opened)
        checks = Task { [weak self] in
            while (try? await Task.sleep(for: .seconds(Self.checkSeconds))) != nil { await self?.checkSocket() }
        }
        do {
            while !Task.isCancelled {
                let frame = try await ws.receive()
                guard !Task.isCancelled else { break }
                guard case .string(let text) = frame,
                      let command = try? JSONDecoder().decode(RemoteReminderCommand.self, from: Data(text.utf8)) else { continue }
                let reply = apply(command)
                report(.answering)
                try await ws.send(.string(String(decoding: JSONEncoder().encode(reply), as: UTF8.self)))
            }
        } catch {}
        if ws.closeCode == .normalClosure, ws.closeReason == Self.takenOver { return .takenOver }
        return .dropped(steady: Date().timeIntervalSince(opened) >= Self.steadySeconds)
    }

    /// Closing a dead socket ends its pending receive, which starts a reconnect.
    private func checkSocket() async {
        guard let ws = socket, !(await Self.answers(ws, within: 15)), socket === ws else { return }
        closeSocket()
    }

    /// The pong handler can run late, twice or never, so the first answer or the timeout decides.
    private static func answers(_ ws: URLSessionWebSocketTask, within seconds: Double) async -> Bool {
        await withCheckedContinuation { done in
            let answer = FirstAnswer(done)
            ws.sendPing { error in answer.give(error == nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { answer.give(false) }
        }
    }
}

private final class FirstAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Bool, Never>?

    init(_ waiting: CheckedContinuation<Bool, Never>) { self.waiting = waiting }

    func give(_ value: Bool) {
        lock.lock()
        let first = waiting
        waiting = nil
        lock.unlock()
        first?.resume(returning: value)
    }
}
