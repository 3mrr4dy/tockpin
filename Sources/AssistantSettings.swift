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
                    HostedCard(hosted: hosted)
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
        .onAppear { if !hosted.available { form.showSelfHosted = true } }
    }
}

private final class HostedCardUI: ObservableObject {
    @Published var copied = false
}

/// The default path, using the Tockpin service: pick the assistant, paste the copied link there,
/// and approve on this Mac. No account, server or key.
private struct HostedCard: View {
    @ObservedObject var hosted: HostedMac
    @StateObject private var ui = HostedCardUI()
    @Environment(\.openURL) private var openURL

    var body: some View {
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
                    Button(ui.copied ? "Copied" : "Copy Link Again") {
                        ui.copied = hosted.copyLink()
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
        .onChange(of: hosted.waiting) { _, _ in ui.copied = false }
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
