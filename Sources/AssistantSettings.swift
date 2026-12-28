import AppKit
import SwiftUI

struct AssistantSettings: View {
    @ObservedObject var connection: RemoteConnection
    @ObservedObject var hosted: HostedMac
    @StateObject private var form = SelfHostedForm()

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
                    HostedCard(link: hosted.link, hosted: hosted)
                } else {
                    AssistantList(form: form)
                }
                DisclosureGroup(hosted.available ? "Advanced · use your own server" : "Self-hosted · use your own server",
                                isExpanded: $form.showSelfHosted) {
                    SelfHostedSettings(connection: connection, form: form, hostedAvailable: hosted.available)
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
        .onAppear { if !hosted.available || connection.status == .keychainLocked { form.showSelfHosted = true } }
    }
}

private final class HostedCardUI: ObservableObject {
    @Published var copied = false
}

/// The default path, using the Tockpin service: pick the assistant, paste the copied link there,
/// and approve on this Mac. No account, server or key.
struct HostedCard: View {
    let link: AssistantLink
    let hosted: HostedMac
    @StateObject private var ui = HostedCardUI()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if link.phase == .notConnected {
                Text("No account or server needed.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    marker.frame(width: 20).accessibilityHidden(true)
                    Text(link.headline).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                }
                if let detail = link.detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if link.actions.contains(.connect) {
                HStack(spacing: 10) {
                    connectButton(.chatGPT)
                    connectButton(.claude)
                }
            }
            let others = link.actions.filter { $0 != .connect }
            if !others.isEmpty {
                HStack {
                    ForEach(others, id: \.self) { action in
                        if action == others.last { Spacer() }
                        actionButton(action)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.48), in: RoundedRectangle(cornerRadius: 12))
        .onChange(of: link.phase) { _, _ in ui.copied = false }
    }

    @ViewBuilder private var marker: some View {
        switch link.phase {
        case .connected: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3)
        case .offline: Image(systemName: "wifi.slash").foregroundStyle(.secondary)
        case .unconfirmed, .takenOver, .disconnectFailed, .removed, .problem: Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
        default: ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder private func actionButton(_ action: AssistantLink.Action) -> some View {
        switch action {
        case .connect: EmptyView()
        case .restore: Button("Restore Connection") { hosted.restore(interactive: true) }
        case .dismiss: Button("Dismiss") { hosted.dismiss() }
        case .copyLink: Button(ui.copied ? "Copied" : "Copy Link Again") { ui.copied = hosted.copyLink() }
        case .openAssistant:
            if let assistant = AssistantClient.allCases.first(where: { $0.title == link.client }), let destination = assistant.destination {
                Button("Open \(assistant.title)") { openURL(destination) }
            }
        case .cancel: Button("Cancel") { Task { await hosted.cancel() } }
        case .checkAgain: Button("Check Again") { hosted.checkAgain() }
        case .retryNow: Button("Try Now") { hosted.retryNow() }
        case .disconnect:
            Button(link.phase == .disconnectFailed ? "Try Again" : "Disconnect") { Task { await hosted.disconnect() } }
        case .removeHere: Button("Remove from This Mac") { hosted.removeHere() }
        }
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
}
