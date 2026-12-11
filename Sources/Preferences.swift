import AppKit
import SwiftUI
import Combine
import ServiceManagement
import AVKit

private let preferencesAccent = Color(red: 41 / 255.0, green: 112 / 255.0, blue: 251 / 255.0)

private final class PreferencesUI: ObservableObject {
    @Published var choosingPosition = false
    @Published var showPrivacy = false
    @Published var hoveredTab: Int?
    @Published var hoveredTrack: CuePlayer.FocusTrack?
}

@MainActor
private final class PreferenceUpdates: ObservableObject {
    private var subscription: AnyCancellable?
    init(_ state: TimerState) {
        func changes<Value>(_ input: Published<Value>.Publisher) -> AnyPublisher<Void, Never> {
            input.dropFirst().map { _ in () }.eraseToAnyPublisher()
        }
        // Clock, ledger, widget animation and hover are deliberately not
        // observed by Settings. A countdown must not redraw these tabs.
        let sources = [
            changes(state.$settingsTab), changes(state.$error), changes(state.$launchAtLogin),
            changes(state.$sync), changes(state.$remindersDenied), changes(state.$pinWidget),
            changes(state.$hideWidgetInFullscreen), changes(state.$defaultMode),
            changes(state.$glassStyle), changes(state.$settingsPreferredDisplay), changes(state.$widgetPlacement),
            changes(state.$widgetDensity), changes(state.$audioHaptics), changes(state.$dragSounds),
            changes(state.$animateWidget), changes(state.$widgetBounce), changes(state.$fullScreen),
            changes(state.$sound), changes(state.$alternateAlertSound), changes(state.$autoClose),
            changes(state.$alertDim), changes(state.$notificationStatus), changes(state.$notificationNote),
            changes(state.$focusTrack), changes(state.$focusSoundPreview), changes(state.$focusSoundsEnabled),
            changes(state.$focusMode), changes(state.$fullTaskText), changes(state.$taskAlertSound),
            changes(state.$recordedShortcuts), changes(state.$recordingShortcut), changes(state.$shortcutNote),
            changes(state.$fastReminderMinutes)
        ]
        subscription = Publishers.MergeMany(sources)
            .debounce(for: .milliseconds(0), scheduler: RunLoop.main)
            .sink { [weak self] in self?.objectWillChange.send() }
    }
}

struct Preferences: View {
    @StateObject private var ui = PreferencesUI()
    @StateObject private var updates: PreferenceUpdates
    @Environment(\.colorScheme) private var scheme
    let s: TimerState
    let app: Desktop

    init(s: TimerState, app: Desktop) {
        self.s = s
        self.app = app
        _updates = StateObject(wrappedValue: PreferenceUpdates(s))
    }

    private func setting<Value>(_ keyPath: ReferenceWritableKeyPath<TimerState, Value>) -> Binding<Value> {
        Binding(get: { s[keyPath: keyPath] }, set: { s[keyPath: keyPath] = $0 })
    }

    private var canvas: Color {
        scheme == .dark ? Color(red: 32 / 255.0, green: 32 / 255.0, blue: 32 / 255.0) : Color(nsColor: .windowBackgroundColor)
    }

    private var header: Color { scheme == .dark ? Color(white: 41 / 255.0) : Color(nsColor: .controlBackgroundColor) }

    private let tabs = [("General", "gearshape", 61.0), ("Widget", "plus.circle", 56.0),
                        ("Notifications", "app.badge", 88.0), ("Focus", "scope", 50.0),
                        ("Assistants", "link", 70.0), ("Shortcuts", "keyboard", 70.0), ("About", "info.circle", 53.0)]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text("Settings").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
                    .padding(.leading, 83)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
                tabStrip
            }.background(header)
            rule
            selectedPage.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let error = s.error {
                Text(error).foregroundStyle(.red).font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
        }
        .frame(minWidth: 550, minHeight: 256)
        .background(canvas)
        .ignoresSafeArea(.container, edges: .top)
        .tint(preferencesAccent)
        .sheet(isPresented: $ui.choosingPosition) { PositionChooser(app: app) }
        .alert("Privacy", isPresented: $ui.showPrivacy) { Button("OK") {} } message: {
            Text("Tockpin stores timers and history on this Mac. Apple Reminders only receives timer data when you enable sync. Local sounds stay on this Mac.")
        }
        .onChange(of: s.settingsTab) { _, tab in
            if tab != 5, s.recordingShortcut != nil { app.stopShortcutRecording() }
            if tab != 3, s.focusSoundPreview { app.setFocusPreview(false) }
            app.fitSettingsPage(tab)
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(tabs.indices, id: \.self) { index in
                let selected = index == s.settingsTab
                Button {
                    guard !selected else { return }
                    s.settingsTab = index
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tabs[index].1).font(.system(size: 16, weight: .medium))
                        Text(tabs[index].0).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(selected ? preferencesAccent : Color.secondary)
                    .frame(width: tabs[index].2, height: 43)
                    .background {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(selected ? preferencesAccent.opacity(0.10) :
                                  Color.primary.opacity(ui.hoveredTab == index ? 0.065 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .onHover { over in
                    if over { ui.hoveredTab = index }
                    else if ui.hoveredTab == index { ui.hoveredTab = nil }
                }
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var selectedPage: some View {
        switch s.settingsTab {
        case 1: widget
        case 2: notifications
        case 3: focus
        case 4: RemoteSettings(connection: app.remoteConnection, hosted: app.hostedMac)
        case 5: shortcuts
        case 6: about
        default: general
        }
    }

    private func settingsPage<Content: View>(top: CGFloat = 22, @ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 35)
                .padding(.top, top)
                .padding(.bottom, 24)
        }
        .font(.system(size: 13))
        .toggleStyle(.switch)
    }

    private var rule: some View {
        Rectangle().fill(Color.primary.opacity(0.075)).frame(height: 1)
    }

    private func settingsRow<Content: View>(_ title: String, height: CGFloat = 48,
                                            @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(title == "Widget" ? .semibold : .regular)
            Spacer(minLength: 8)
            content()
        }.frame(minHeight: height)
    }

    private func hint(_ value: String) -> some View {
        Text(value).font(.system(size: 12)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func switchControl(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value)
            .toggleStyle(ReferenceSettingsSwitch())
            .accessibilityLabel(title)
    }

    private func choiceStrip<Value: Hashable>(_ label: String, _ selection: Binding<Value>,
                                              _ choices: [(String, Value)], width: CGFloat) -> some View {
        HStack(spacing: 1) {
            ForEach(choices.indices, id: \.self) { index in
                let choice = choices[index]
                let selected = selection.wrappedValue == choice.1
                Button { selection.wrappedValue = choice.1 } label: {
                    Text(choice.0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background(selected ? preferencesAccent : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(width: width)
         .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
         .accessibilityElement(children: .contain)
         .accessibilityLabel(label)
    }

    private var syncValue: Binding<Bool> {
        Binding(get: { s.sync }, set: {
            if $0 { s.enableSync() } else { s.sync = false; s.remindersDenied = false }
        })
    }

    private var general: some View {
        settingsPage(top: 20) {
            settingsRow("Launch at Login") {
                switchControl("Launch at Login", Binding(get: { s.launchAtLogin }, set: { value in
                    do {
                        if value { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        s.launchAtLogin = value
                    } catch { s.error = "Couldn’t change Launch at Login: " + error.localizedDescription }
                }))
            }
            rule
            settingsRow("Sync with Apple Reminders", height: 44) {
                switchControl("Sync with Apple Reminders", syncValue)
            }
            hint("Synchronizing with Apple Reminders will allow you to send reminders to your Apple Watch, iPhone, or iPad.")
                .frame(maxWidth: 324, alignment: .leading)
            if s.remindersDenied {
                Text("Access to Apple Reminders Denied").font(.system(size: 13, weight: .semibold)).padding(.top, 12)
                hint("Enable Tockpin in System Settings → Privacy & Security → Reminders, then try syncing again.")
                Button("Open System Settings") { app.openSystemSettings(reminders: true) }.padding(.top, 5)
            }
        }
    }

    private var widgetEffects: [(String, String)] {
        var effects = [("Frozen Blur", "Frozen Blur")]
        if #available(macOS 26, *) { effects.append(("Liquid Glass", "Liquid Glass")) }
        if s.glassStyle == "Regular" { effects.append(("Regular", "Regular")) }
        return effects
    }

    private var widget: some View {
        settingsPage(top: 10) {
            settingsRow("Widget", height: 34) {
                Text("Hide in fullscreen")
                Toggle("Hide in fullscreen", isOn: Binding(get: { s.hideWidgetInFullscreen }, set: app.setFullscreenWidgetHidden))
                    .toggleStyle(ReferenceSettingsCheckbox()).accessibilityLabel("Hide in fullscreen")
            }
            settingsRow("Always on Desktop", height: 46) {
                switchControl("Always on Desktop", Binding(get: { s.pinWidget }, set: app.setWidgetPinned))
            }
            rule
            settingsRow("Default Type") {
                choiceStrip("Default Type", setting(\.defaultMode), Kind.allCases.map { ($0.rawValue, $0) }, width: 156)
            }
            rule
            settingsRow("Widget Effect") {
                choiceStrip("Widget Effect", setting(\.glassStyle), widgetEffects, width: widgetEffects.count == 3 ? 232 : 190)
            }
            rule
            settingsRow("Monitor") {
                Picker("Monitor", selection: Binding(get: { s.settingsPreferredDisplay },
                                                    set: app.selectWidgetDisplay)) {
                    Text("Current Display").tag(UInt32(0))
                    ForEach(app.displays) { display in Text(display.name).tag(display.id) }
                }.labelsHidden().frame(maxWidth: 164)
            }
            rule
            settingsRow("Position") {
                if s.widgetPlacement == "Custom" {
                    Button { ui.choosingPosition = true } label: { Image(systemName: "scope") }
                        .buttonStyle(.borderless).accessibilityLabel("Adjust custom position")
                }
                choiceStrip("Position", Binding(get: { s.widgetPlacement }, set: {
                    app.applyPlacement($0)
                    if $0 == "Custom" { ui.choosingPosition = true }
                }), [("Top", "Top"), ("Bottom", "Bottom"), ("Custom", "Custom")], width: 204)
            }
            rule
            settingsRow("Size", height: 40) {
                Text("Small").font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(WidgetDensity.allCases.firstIndex(of: s.widgetDensity) ?? 1) },
                    set: { app.setWidgetDensity(WidgetDensity.allCases[max(0, min(2, Int($0.rounded())))]) }),
                    in: 0...2, step: 1
                ).frame(width: 134).accessibilityLabel("Widget Size")
                Text("Large").font(.caption2).foregroundStyle(.secondary)
            }
            rule
            settingsRow("Audio-Haptic Experiences") {
                switchControl("Audio-Haptic Experiences", Binding(
                    get: { s.audioHaptics || s.dragSounds }, set: { s.audioHaptics = $0; s.dragSounds = $0 }))
            }
            hint("Adds tactile feedback on supported trackpads and sound while stretching the widget.")
            DisclosureGroup("Advanced") {
                settingsRow("Animate widget") { switchControl("Animate widget", setting(\.animateWidget)) }
                settingsRow("Bounce on completion") { switchControl("Bounce on completion", setting(\.widgetBounce)) }.disabled(!s.animateWidget)
                settingsRow("Regular widget effect") {
                    Button("Use Regular") { s.glassStyle = "Regular" }
                }
            }.padding(.top, 18)
        }
    }

    private var notifications: some View {
        settingsPage(top: 28) {
            VStack(spacing: 15) {
                NotificationLaptop(blurred: s.fullScreen).frame(width: 220, height: 138)
                    .accessibilityHidden(true)
                HStack(spacing: 9) {
                    Text("Notifications style").font(.system(size: 16, weight: .semibold))
                    Button { app.previewSelectedNotification() } label: {
                        Image(systemName: "eye.circle.fill").font(.system(size: 16))
                            .foregroundStyle(preferencesAccent)
                    }.buttonStyle(.plain).accessibilityLabel("Show Test Notification")
                }.padding(.top, 6)
                choiceStrip("Notifications style", Binding(get: { s.fullScreen }, set: app.setFullScreenAlert),
                            [("Blur Screen", true), ("Regular", false)], width: 180)
                Text(s.fullScreen
                     ? "Experience a sleek, consistent notification display that works even when Focus mode is enabled and notifications are restricted."
                     : "This is the standard macOS notification. It may not show if Focus mode is currently activated.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 390).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity).padding(.bottom, 17)
            rule
            settingsRow("Play notification sound") { switchControl("Play notification sound", setting(\.sound)) }
            if s.hasAvailableSounds {
                rule
                settingsRow("Custom sound") {
                    Picker("Custom sound", selection: setting(\.alternateAlertSound)) {
                        Text("Pong").tag(false); Text("Notification").tag(true)
                    }.labelsHidden().disabled(!s.sound)
                    Button { app.previewCue(.reminder) } label: { Image(systemName: "play.circle") }
                        .buttonStyle(.borderless).accessibilityLabel("Preview reminder sound")
                }
            }
            rule
            settingsRow("Auto-close after 10 sec") { switchControl("Auto-close after 10 sec", setting(\.autoClose)) }.disabled(!s.fullScreen)
            rule
            settingsRow("Desktop dimming") {
                Slider(value: Binding(get: { s.alertDim }, set: app.setAlertDimming), in: 0.04...0.50)
                    .frame(width: 144).accessibilityLabel("Desktop dimming")
            }.disabled(!s.fullScreen)
            rule
            settingsRow("Notifications") { Text(s.notificationStatus).foregroundStyle(.secondary) }
            HStack {
                Button("Allow Notifications") { app.requestNotifications() }
                Button("Open System Settings") { app.openSystemSettings(reminders: false) }
                Spacer(minLength: 4)
                Button("Show Test Notification") { app.previewSelectedNotification() }
            }
            if let note = s.notificationNote { hint(note).padding(.top, 8) }
        }
    }

    private let tracks: [(CuePlayer.FocusTrack, String, String)] =
        [(.ticking, "Ticking", "clock"), (.heartbeat, "Heart Beat", "heart"),
         (.binaural, "Binaural", "record.circle"), (.relax, "Relax Beat", "waveform")]

    private func soundTile(_ track: CuePlayer.FocusTrack, name: String, icon: String) -> some View {
        let selected = s.focusTrack == track
        let playing = selected && s.focusSoundPreview
        let plate = RoundedRectangle(cornerRadius: 8)
        return Button {
            if !selected { app.setFocusPreview(false); s.focusTrack = track }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium))
                Text(name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(selected ? preferencesAccent : .secondary)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(selected ? preferencesAccent.opacity(0.085) : .clear, in: plate)
            .overlay { plate.strokeBorder(selected ? preferencesAccent.opacity(0.8) : Color.primary.opacity(0.065)) }
            .contentShape(plate)
        }.buttonStyle(.plain)
         .accessibilityAddTraits(selected ? .isSelected : [])
         .overlay(alignment: .topTrailing) {
             Button {
                 if !selected { s.focusTrack = track }
                 app.setFocusPreview(!playing)
             } label: {
                 Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                     .foregroundStyle(preferencesAccent).font(.system(size: 14))
             }.buttonStyle(.plain).padding(6)
              .opacity(ui.hoveredTrack == track || playing ? 1 : 0)
              .accessibilityLabel(playing ? "Stop \(name) preview" : "Preview \(name)")
         }
         .onHover { over in
             if over { ui.hoveredTrack = track }
             else if ui.hoveredTrack == track { ui.hoveredTrack = nil }
         }
    }

    private var focus: some View {
        settingsPage(top: 26) {
            Text("Focus Mode").font(.system(size: 23, weight: .bold)).accessibilityAddTraits(.isHeader)
            hint("Background sounds for focused work.").padding(.top, 7).padding(.bottom, 14)
            if s.hasAvailableSounds {
                settingsRow("Sounds", height: 42) { switchControl("Sounds", setting(\.focusSoundsEnabled)) }.disabled(!s.focusMode)
                hint("Stay concentrated with background sounds. Choose the noise or rhythm that helps you enter the flow state.")
                    .padding(.bottom, 14)
                HStack(spacing: 8) {
                    ForEach(tracks.indices, id: \.self) { index in
                        let data = tracks[index]
                        soundTile(data.0, name: data.1, icon: data.2)
                    }
                }.disabled(!s.focusMode)
            }
            rule.padding(.top, 24)
            settingsRow("Display full text in the widget") {
                switchControl("Display full text in the widget", setting(\.fullTaskText))
            }.disabled(!s.focusMode)
            rule
            settingsRow("ADHD task sound") {
                Button { app.previewCue(.task) } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.borderless).accessibilityLabel("Preview task sound")
                switchControl("ADHD task sound", setting(\.taskAlertSound))
            }.disabled(!s.sound)
            DisclosureGroup("Advanced") {
                settingsRow("Focus Mode") { switchControl("Focus Mode", setting(\.focusMode)) }
            }.padding(.top, 12)
        }
    }

    private func recorder(_ id: Int, name: String) -> some View {
        HStack(spacing: 6) {
            Button {
                if s.recordingShortcut == id { app.stopShortcutRecording() } else { app.recordShortcut(id) }
            } label: {
                Text(s.recordingShortcut == id ? "Press Shortcut…" :
                     (s.recordedShortcuts[id] == nil ? "Record Shortcut" : app.shortcut(id).label))
                    .foregroundStyle(s.recordingShortcut == id ? preferencesAccent : .secondary)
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

    private var shortcuts: some View {
        settingsPage(top: 28) {
            Text("General Shortcuts").font(.system(size: 14, weight: .semibold))
            hint("Click the button to start recording the shortcut.").padding(.top, 4).padding(.bottom, 7)
            settingsRow("Open Widget") { recorder(0, name: "Open Widget") }
            rule
            settingsRow("Cancel Last Reminder") { recorder(7, name: "Cancel Last Reminder") }
            Text("Fast Shortcuts").font(.system(size: 14, weight: .semibold)).padding(.top, 21)
            hint("Shortcuts for quickly creating reminders with a selected time.").padding(.top, 4).padding(.bottom, 7)
            ForEach(s.fastReminderMinutes.indices, id: \.self) { index in
                let minutes = s.fastReminderMinutes[index]
                HStack(spacing: 8) {
                    FastReminderField(minutes: minutes, index: index) { s.setFastReminderMinutes($0, index: index) }
                    Text("min timer")
                    Spacer()
                    recorder(index + 1, name: "\(minutes) minute timer")
                }.frame(height: 47)
                rule
            }
            if let note = s.shortcutNote { Text(note).foregroundStyle(.orange).padding(.vertical, 9) }
            DisclosureGroup("More Shortcuts") {
                settingsRow("Open History") { recorder(5, name: "Open History") }
                settingsRow("Open Settings") { recorder(6, name: "Open Settings") }
                hint("In the editor: Tab to switch fields, ↑/↓ to change type, Return to start, Esc to close.")
            }.padding(.top, 17)
        }
    }

    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development" }
    private var about: some View {
        settingsPage(top: 22) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 111, height: 111)
                    .shadow(color: .orange.opacity(0.18), radius: 22)
                Text("Tockpin").font(.system(size: 23, weight: .bold))
                Text("Version \(version)").font(.system(size: 15)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.bottom, 20)
            rule
            Text("A little timer that stays in sight.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                .padding(.vertical, 23)
            rule
            HStack {
                Spacer()
                Button("Privacy") { ui.showPrivacy = true }
                Button("Welcome Guide") { app.showWelcome() }
            }.padding(.top, 18)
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
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(editing ? preferencesAccent : Color.primary.opacity(0.08)) }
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

private struct ReferenceSettingsCheckbox: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(configuration.isOn ? preferencesAccent : Color.primary.opacity(0.13))
                .frame(width: 16, height: 16)
                .overlay {
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct ReferenceSettingsSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? preferencesAccent : Color.primary.opacity(0.13))
                .frame(width: 54, height: 24)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? Color(red: 0.79, green: 0.91, blue: 1) : Color(white: 0.87))
                        .frame(width: 32, height: 20)
                        .padding(.horizontal, 2)
                }.contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct NotificationLaptop: View {
    let blurred: Bool
    var body: some View {
        GeometryReader { view in
            let w = view.size.width, h = view.size.height
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [Color.primary.opacity(0.03), Color.clear],
                                         startPoint: .bottom, endPoint: .top))
                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.16), lineWidth: 3) }
                    .frame(width: w * 0.84, height: h * 0.91)
                if blurred {
                    VStack(spacing: 5) {
                        Capsule().fill(Color.primary.opacity(0.10)).frame(width: 17, height: 4)
                        Capsule().fill(Color.primary.opacity(0.25)).frame(width: 70, height: 7)
                        Capsule().fill(Color.primary.opacity(0.12)).frame(width: 15, height: 4)
                    }.offset(y: h * 0.35)
                } else {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(.green.opacity(0.65)).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 2) {
                            Capsule().fill(Color.primary.opacity(0.32)).frame(width: 23, height: 2)
                            Capsule().fill(Color.primary.opacity(0.16)).frame(width: 17, height: 2)
                        }
                    }.padding(4).background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
                     .offset(x: w * 0.27, y: 11)
                }
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.primary.opacity(0.16))
                    .frame(width: w, height: 7).offset(y: h * 0.91 - 1)
            }.frame(width: w, height: h)
        }
    }
}

private final class PositionChooserUI: ObservableObject {
    @Published var screen: UInt32 = 0
    @Published var point = CGPoint(x: 0.5, y: 0.93)
}

private struct PositionChooser: View {
    @StateObject private var ui = PositionChooserUI()
    @Environment(\.dismiss) private var dismiss
    let app: Desktop
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Position").font(.title2.weight(.semibold))
            Picker("Display", selection: $ui.screen) {
                Text("Current Display").tag(UInt32(0))
                ForEach(app.displays, id: \.id) { display in Text(display.name).tag(display.id) }
            }
            Text("Drag the widget to where you want it to appear.").foregroundStyle(.secondary)
            GeometryReader { geometry in
                let w = max(1, geometry.size.width - 68), h = max(1, geometry.size.height - 32)
                RoundedRectangle(cornerRadius: 13).fill(.quaternary)
                    .overlay(alignment: .top) { Capsule().fill(.tertiary).frame(width: 30, height: 3).padding(.top, 5) }
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 6) { RoundedIcon(.add, size: 11); Text("5:00").font(.caption.monospacedDigit()) }
                            .frame(width: 68, height: 32).background(.regularMaterial, in: Capsule())
                            .offset(x: ui.point.x * w, y: (1 - ui.point.y) * h)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        ui.point = CGPoint(x: min(1, max(0, (event.location.x - 34) / w)),
                                        y: 1 - min(1, max(0, (event.location.y - 16) / h)))
                    })
                    .accessibilityLabel("Widget position preview")
            }.frame(height: 178)
            HStack {
                Button("Top") { ui.point = CGPoint(x: 0.5, y: 1) }
                Button("Bottom") { ui.point = CGPoint(x: 0.5, y: 0) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Done") { app.savePlacement(screen: ui.screen, point: ui.point); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 420)
         .onAppear { ui.point = app.positionPreview(); ui.screen = app.preferredScreenID }
    }
}

private final class WelcomeViewUI: ObservableObject {
    @Published var step = 0
}

struct WelcomeView: View {
    @StateObject private var ui = WelcomeViewUI()
    @ObservedObject var s: TimerState
    let app: Desktop
    private let pages = [
        ("Welcome to Tockpin", "Keep short reminders and timed tasks close, without switching apps.", "clock"),
        ("Stretch to Set the Time", "Drag the edge of the widget to choose minutes. Add a title if you want, then press Return.", "arrow.left.and.right"),
        ("Keep It Close", "Open the widget from the menu bar or use your Open Widget shortcut. Pin it only if you want it to stay visible.", "menubar.rectangle"),
        ("Allow Notifications", "Give Tockpin permission to show regular macOS banners when a timer ends. You can skip this and use Blur Screen instead.", "bell")
    ]

    var body: some View {
        VStack(spacing: 14) {
            if (0...1).contains(ui.step), let local = localVideo(step: ui.step) {
                WelcomeClip(url: local).id(local).frame(height: 134).clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: pages[ui.step].2).font(.system(size: 38, weight: .light))
                    .foregroundStyle(Color.accentColor).frame(height: 80)
            }
            Text(pages[ui.step].0).font(.title2.bold())
            Text(pages[ui.step].1).multilineTextAlignment(.center)
                .foregroundStyle(.secondary).frame(maxWidth: 400)
            if ui.step == 3 {
                Button("Allow Notifications") { app.requestNotifications() }
                if let status = s.notificationNote { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Skip") { app.finishWelcome() }
                Spacer()
                if ui.step > 0 { Button("Back") { ui.step -= 1 } }
                Button(ui.step == pages.count - 1 ? "Get Started" : "Continue") {
                    if ui.step == pages.count - 1 { app.finishWelcome() } else { ui.step += 1 }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(minWidth: 520, minHeight: 315)
    }
    private func localVideo(step inputStep: Int) -> URL? {
        guard let folder = s.prefs.string(forKey: "localSoundsDirectory") else { return nil }
        let root = URL(fileURLWithPath: folder, isDirectory: true).deletingLastPathComponent()
        let video = root.appendingPathComponent("videos", isDirectory: true)
            .appendingPathComponent(inputStep == 0 ? "onboarding_video.mov" : "onboarding_task_reminder.mov")
        return FileManager.default.isReadableFile(atPath: video.path) ? video : nil
    }
}

private struct WelcomeClip: NSViewRepresentable {
    let url: URL
    final class Coordinator {
        var player: AVQueuePlayer?
        var loop: AVPlayerLooper?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        let player = AVQueuePlayer()
        player.isMuted = true
        context.coordinator.player = player
        context.coordinator.loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        view.player = player; view.controlsStyle = .none; player.play()
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.player?.pause(); coordinator.loop?.disableLooping(); view.player = nil
    }
}
