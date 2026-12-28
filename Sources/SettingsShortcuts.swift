import SwiftUI

extension Preferences {
    private func recorder(_ id: Int, name: String) -> some View {
        HStack(spacing: 6) {
            Button {
                if s.recordingShortcut == id { app.stopShortcutRecording() } else { app.recordShortcut(id) }
            } label: {
                Text(s.recordingShortcut == id ? "Press Shortcut…" :
                     (s.recordedShortcuts[id] == nil ? "Record Shortcut" : app.shortcut(id).label))
                    .foregroundStyle(s.recordingShortcut == id ? Color.tockpinBlue : .secondary)
                    .frame(width: 130, height: 25)
                    .background(Color.black.opacity(0.11), in: Capsule())
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.055)) }
                    .contentShape(Capsule())
            }.buttonStyle(.plain)
             .help("Current shortcut: \(app.shortcut(id).label)")
             .accessibilityLabel("Record \(name) Shortcut")
            if s.recordedShortcuts[id] != nil {
                Button("Reset") { app.resetShortcut(id) }.buttonStyle(.borderless)
            }
        }
    }

    var shortcuts: some View {
        SettingsPage(top: 28) {
            Text("General Shortcuts").font(.system(size: 14, weight: .semibold))
            SettingsHint("Click the button to start recording the shortcut.").padding(.top, 4).padding(.bottom, 7)
            SettingsRow("Open Widget") { recorder(0, name: "Open Widget") }
            SettingsRule()
            SettingsRow("Cancel Last Reminder") { recorder(7, name: "Cancel Last Reminder") }
            Text("Fast Shortcuts").font(.system(size: 14, weight: .semibold)).padding(.top, 21)
            SettingsHint("Shortcuts for quickly creating reminders with a selected time.").padding(.top, 4).padding(.bottom, 7)
            ForEach(s.fastReminderMinutes.indices, id: \.self) { index in
                let minutes = s.fastReminderMinutes[index]
                HStack(spacing: 8) {
                    FastReminderField(minutes: minutes, index: index) { s.setFastReminderMinutes($0, index: index) }
                    Text("min timer")
                    Spacer()
                    recorder(index + 1, name: "\(minutes) minute timer")
                }.frame(height: 47)
                SettingsRule()
            }
            if let note = s.shortcutNote { Text(note).foregroundStyle(.orange).padding(.vertical, 9) }
            DisclosureGroup("More Shortcuts") {
                SettingsRow("Open History") { recorder(5, name: "Open History") }
                SettingsRow("Open Settings") { recorder(6, name: "Open Settings") }
                SettingsHint("In the editor: Tab to switch fields, ↑/↓ to change type, Return to start, Esc to close.")
            }.padding(.top, 17)
        }
    }
}

private struct FastReminderField: View {
    let minutes: Int
    let index: Int
    let commit: (Int) -> Void
    @StateObject private var input = FastReminderFieldState()
    @FocusState private var editing: Bool

    var body: some View {
        TextField("Minutes", text: Binding(get: { editing ? input.draft : String(minutes) }, set: {
            input.draft = String($0.filter { $0.isASCII && $0.isNumber }.prefix(3))
        }))
        .textFieldStyle(.plain)
        .multilineTextAlignment(.center)
        .monospacedDigit()
        .focused($editing)
        .frame(width: 60, height: 25)
        .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(editing ? Color.tockpinBlue : Color.primary.opacity(0.08)) }
        .accessibilityLabel("Fast shortcut \(index + 1) duration in minutes")
        .help("Set the reminder duration from 1 to 999 minutes")
        .onSubmit { save() }
        .onChange(of: editing) { _, value in
            if value { input.draft = String(minutes) } else { save() }
        }
    }

    private func save() {
        guard let value = Int(input.draft), FastReminderPresets.isValid(value) else {
            input.draft = String(minutes)
            return
        }
        commit(value)
        input.draft = String(value)
    }
}

private final class FastReminderFieldState: ObservableObject { @Published var draft = "" }
