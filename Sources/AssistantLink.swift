import Foundation

/// The connection between this Mac and an assistant through the Tockpin service: where it stands,
/// what moves it on, and what the Assistants tab says and offers at each point.
struct AssistantLink: Equatable {
    enum Phase: Equatable {
        case notConnected
        case preparing, pasting, approving, saving
        case connecting, confirming, connected, unconfirmed
        case reconnecting, offline, takenOver
        case disconnecting, disconnectFailed
        case removed
        case problem(Problem)
    }

    enum Problem: CaseIterable {
        case serviceUnreachable, serviceBusy, browser, expired, declined, notFinished
        case keychainLocked, keychainLeft, leftOnServer
    }

    enum Event {
        // Asking
        case begin(String), browserOpened, asked(String), decided, ended, failed(Problem)
        // Approved: `fresh` was approved just now, otherwise it was saved earlier.
        case linked(String, fresh: Bool, saved: Bool)
        case opened, seen, notSeen, gaveUp, checkAgain, lost(online: Bool), takenOver, rejected
        // Leaving
        case disconnect, disconnectFailed, unlinked(Problem?)
    }

    enum Action { case connect, restore, dismiss, copyLink, openAssistant, cancel, checkAgain, retryNow, disconnect, removeHere }

    private(set) var phase = Phase.notConnected
    private(set) var client = "your assistant"
    /// The assistant has used this connection, so a reconnect needn't wait for it again.
    private(set) var confirmed = false
    private var fresh = false
    private var saved = true

    var isAsking: Bool { [.preparing, .pasting, .approving, .saving].contains(phase) }
    var isPaired: Bool {
        switch phase {
        case .connecting, .confirming, .connected, .unconfirmed, .reconnecting, .offline, .takenOver, .disconnecting, .disconnectFailed: true
        default: false
        }
    }
    var canBegin: Bool { !isAsking && !isPaired }

    mutating func handle(_ event: Event) {
        switch event {
        case .begin(let name) where canBegin:
            client = name
            phase = .preparing
        case .browserOpened where phase == .preparing: phase = .pasting
        case .asked(let name) where phase == .pasting:
            client = name
            phase = .approving
        case .decided where phase == .approving: phase = .saving
        case .ended where !isPaired: phase = .notConnected
        case .failed(let problem) where !isPaired: phase = .problem(problem)

        case .linked(let name, let fresh, let saved) where !isPaired:
            client = name
            confirmed = false
            self.fresh = fresh
            self.saved = saved
            phase = .connecting
        case .opened where isPaired && phase != .disconnecting: phase = confirmed ? .connected : .connecting
        case .seen where isPaired && phase != .disconnecting:
            confirmed = true
            phase = .connected
        case .notSeen where phase == .connecting: phase = .confirming
        case .gaveUp where phase == .connecting || phase == .confirming: phase = .unconfirmed
        case .checkAgain where phase == .unconfirmed: phase = .confirming
        case .lost(let online) where isPaired && phase != .disconnecting && phase != .disconnectFailed:
            phase = online ? .reconnecting : .offline
        case .takenOver where isPaired && phase != .disconnecting && phase != .disconnectFailed: phase = .takenOver
        case .rejected where isPaired && phase != .disconnecting:
            // The service drops an approval that the browser never finished.
            phase = fresh && !confirmed ? .problem(.expired) : .removed

        case .disconnect where isPaired: phase = .disconnecting
        case .disconnectFailed where phase == .disconnecting: phase = .disconnectFailed
        case .unlinked(let problem): phase = problem.map { .problem($0) } ?? .notConnected
        default: break
        }
    }

    private var clientFirst: String { client.prefix(1).uppercased() + client.dropFirst() }

    var headline: String {
        switch phase {
        case .notConnected: "Not connected"
        case .preparing: "Getting the link ready…"
        case .pasting: "Paste the link in \(client)"
        case .approving: "Approve \(client) on this Mac"
        case .saving, .connecting: "Connecting \(client)…"
        case .confirming: "Finish connecting in \(client)"
        case .connected: "Connected to \(client)"
        case .unconfirmed: "\(clientFirst) hasn’t finished connecting"
        case .reconnecting: "Reconnecting…"
        case .offline: "This Mac is offline"
        case .takenOver: "Tockpin is connected somewhere else"
        case .disconnecting: "Disconnecting…"
        case .disconnectFailed: "Couldn’t reach the Tockpin service"
        case .removed: "The connection to \(client) was removed"
        case .problem(let problem):
            switch problem {
            case .serviceUnreachable: "Couldn’t reach the Tockpin service"
            case .serviceBusy: "Too many tries from this network"
            case .browser: "Couldn’t open your browser"
            case .expired: "The request expired"
            case .declined: "You declined the request"
            case .notFinished: "Couldn’t finish connecting"
            case .keychainLocked: "Your saved connection needs permission"
            case .keychainLeft: "Disconnected"
            case .leftOnServer: "Removed from this Mac"
            }
        }
    }

    var detail: String? {
        switch phase {
        case .notConnected, .preparing, .approving, .saving, .connecting, .disconnecting: nil
        case .pasting: "The Tockpin link is copied. In \(client), add a custom connector and paste it. When \(client) connects, approve the request here."
        case .confirming: "This Mac is ready. Go back to \(client) to finish."
        case .connected: saved ? "Ask \(client) to set a reminder. Tockpin has to be open on this Mac."
            : "Keychain didn’t save this connection, so it ends when you quit Tockpin."
        case .unconfirmed: "Check that Tockpin is added in \(client), or disconnect and connect again."
        case .reconnecting: "\(clientFirst) can’t set timers on this Mac until it’s back. Tockpin keeps trying."
        case .offline: "Tockpin reconnects by itself when the internet is back."
        case .takenOver: "Another copy of Tockpin, on this Mac or another one, is using this connection. Quit it, then try again here."
        case .disconnectFailed: "Try again, or remove the connection from this Mac only. \(clientFirst) may still list Tockpin until you remove it there."
        case .removed: "\(clientFirst) can’t set timers on this Mac anymore. Connect again to use it."
        case .problem(let problem):
            switch problem {
            case .serviceUnreachable: "Check your internet connection, then connect again."
            case .serviceBusy: "Wait a minute, then connect again."
            case .browser: "Check your default browser, then connect again."
            case .expired, .notFinished: "Connect again to start a new one."
            case .declined: "Nothing was connected. You can connect again anytime."
            case .keychainLocked: "macOS asks again after an update. Restore the connection, or connect again."
            case .keychainLeft: "An old entry is still in Keychain. It no longer gives any access."
            case .leftOnServer: "The Tockpin service couldn’t be told. Remove Tockpin in \(client) too."
            }
        }
    }

    /// What the person can do next. Only the two short waits for one server answer offer nothing.
    var actions: [Action] {
        switch phase {
        case .notConnected: [.connect]
        case .preparing, .approving: [.cancel]
        case .pasting: [.copyLink, .openAssistant, .cancel]
        case .saving, .disconnecting: []
        case .connecting, .connected, .offline: [.disconnect]
        case .confirming: [.openAssistant, .disconnect]
        case .unconfirmed: [.checkAgain, .openAssistant, .disconnect]
        case .reconnecting, .takenOver: [.retryNow, .disconnect]
        case .disconnectFailed: [.disconnect, .removeHere]
        case .problem(.keychainLocked): [.restore, .connect, .dismiss]
        case .removed, .problem: [.connect, .dismiss]
        }
    }
}
