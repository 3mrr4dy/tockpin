import Foundation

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

/// Keeps one WebSocket to a Tockpin server open and answers each command that arrives.
/// The hosted service and a self-hosted server speak the same protocol.
@MainActor final class RelaySocket {
    enum Event { case opened, answering, lost }

    private let session = URLSession.withoutRedirects()
    private var loop: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?

    func start(_ request: URLRequest, firstRetry: Int, apply: @escaping (RemoteReminderCommand) -> RemoteReminderReply,
               report: @escaping (Event) -> Void) {
        stop()
        loop = Task { [weak self] in
            var delay = firstRetry
            while let self, !Task.isCancelled {
                if await self.run(request, apply: apply, report: report) { delay = firstRetry }
                guard !Task.isCancelled else { return }
                report(.lost)
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(30, delay * 2)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func run(_ request: URLRequest, apply: (RemoteReminderCommand) -> RemoteReminderReply,
                     report: (Event) -> Void) async -> Bool {
        let ws = session.webSocketTask(with: request)
        ws.maximumMessageSize = 24 * 1024
        socket = ws
        ws.resume()
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            if socket === ws { socket = nil }
        }
        var opened = false
        do {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                ws.sendPing { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
            }
            guard !Task.isCancelled else { return false }
            opened = true
            report(.opened)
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
        return opened
    }
}
