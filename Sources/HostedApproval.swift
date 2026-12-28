import Foundation
import CryptoKit
import SwiftUI

struct HostedConsent: Codable, Identifiable {
    var audience: String
    var id: String
    var client: String
    var challenge: String
    var scopes: [String]
    var expiresAt: Int64
    var key: String

    private static let allowedScopes: [String: String] = [
        "timers:read": "See active timers",
        "timers:create": "Start a reminder",
        "timers:cancel": "Cancel a reminder you select"
    ]

    var permissionLabels: [String] { scopes.compactMap { Self.allowedScopes[$0] } }

    func isValid(audience: String, client: String, localKey: String, now: Int64) -> Bool {
        self.audience == audience && self.client == client && key == localKey &&
        id.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil &&
        challenge.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil &&
        expiresAt > now && expiresAt - now <= 120_000 && !scopes.isEmpty &&
        scopes == Array(Set(scopes)).sorted() && permissionLabels.count == scopes.count
    }

    func transcript() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "tockpin.hosted.approve.v1", audience, id, client, challenge, scopes, expiresAt, key
        ], options: [.withoutEscapingSlashes])
    }
}

struct HostedApprovalProof: Codable {
    let id: String
    let key: String
    let proof: String
}

struct HostedApprovalKey {
    private let key: P256.Signing.PrivateKey
    init() { key = .init() } // in-memory test identity only; live build uses Keychain
    init(raw: Data) throws { key = try P256.Signing.PrivateKey(rawRepresentation: raw) }
    var raw: Data { key.rawRepresentation }
    var publicHex: String { key.publicKey.x963Representation.hex }

    func approve(_ consent: HostedConsent, audience: String, client: String, now: Int64) throws -> HostedApprovalProof {
        guard consent.isValid(audience: audience, client: client, localKey: publicHex, now: now) else {
            throw URLError(.userAuthenticationRequired)
        }
        let signature = try key.signature(for: consent.transcript()).rawRepresentation.hex
        return .init(id: consent.id, key: publicHex, proof: signature)
    }
}

private extension Data {
    var hex: String { map { String(format: "%02x", Int($0)) }.joined() }
}

struct HostedApprovalView: View {
    let consent: HostedConsent
    let onDecision: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            Label("Connect \(consent.client) to this Mac", systemImage: "link.circle.fill")
                .font(.title2.weight(.semibold))
            Text("Allow \(consent.client) to use these Tockpin controls on this Mac?")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 11) {
                ForEach(consent.permissionLabels, id: \.self) { permission in
                    Label(permission, systemImage: "checkmark.circle")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 11))
            Text("Approve only if you just added Tockpin in \(consent.client) yourself.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("No Tockpin account required. Your timer history stays on this Mac.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Decline") { onDecision(false) }
                    .keyboardShortcut(.cancelAction)
                Button("Approve") { onDecision(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 358, alignment: .leading)
        .padding(22)
    }
}
