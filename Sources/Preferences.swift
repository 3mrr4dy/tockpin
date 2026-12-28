import SwiftUI
import Combine

final class PreferencesUI: ObservableObject {
    @Published var choosingPosition = false
    @Published var showPrivacy = false
    @Published var triedBanner = false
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
    @StateObject var ui = PreferencesUI()
    @StateObject private var updates: PreferenceUpdates
    @Environment(\.colorScheme) private var scheme
    let s: TimerState
    let app: Desktop

    init(s: TimerState, app: Desktop) {
        self.s = s
        self.app = app
        _updates = StateObject(wrappedValue: PreferenceUpdates(s))
    }

    func setting<Value>(_ keyPath: ReferenceWritableKeyPath<TimerState, Value>) -> Binding<Value> {
        Binding(get: { s[keyPath: keyPath] }, set: { s[keyPath: keyPath] = $0 })
    }

    private var canvas: Color {
        scheme == .dark ? Color(red: 32 / 255.0, green: 32 / 255.0, blue: 32 / 255.0) : Color(nsColor: .windowBackgroundColor)
    }

    private var header: Color { scheme == .dark ? Color(white: 41 / 255.0) : Color(nsColor: .controlBackgroundColor) }

    private let tabs = [("General", "gearshape", 61.0), ("Widget", "plus.circle", 56.0),
                        ("Notifications", "app.badge", 88.0), ("Focus", "scope", 50.0),
                        ("Assistants", "link", 70.0), ("Shortcuts", "keyboard", 70.0), ("About", "info.circle", 53.0),
                        ("Automatic", "bolt", 70.0)]

    /// Tabs keep their numbers, so a hidden or a newer one doesn't move the others.
    private var shownTabs: [Int] { [0, 1, 2, 3, 7, 4, 5, 6].filter { $0 != 4 || Features.assistants } }

    private var privacyText: String {
        "Your timers and history are stored on this Mac. Apple Reminders gets your timers only if you turn on sync. " +
        (Features.assistants ? "If you connect an assistant, it can see running timers and start or cancel reminders, and those requests pass through the Tockpin service or your own server. " : "") +
        "Once a day Tockpin asks GitHub whether a newer version is out; you can turn that off in About."
    }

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
            SettingsRule()
            selectedPage.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let error = s.error { SettingsError(text: error) { s.error = nil } }
        }
        .frame(minWidth: 550, minHeight: 256)
        .background(canvas)
        .ignoresSafeArea(.container, edges: .top)
        .tint(Color.tockpinBlue)
        .sheet(isPresented: $ui.choosingPosition) { PositionChooser(app: app) }
        .alert("Privacy", isPresented: $ui.showPrivacy) { Button("OK") {} } message: {
            Text(privacyText)
        }
        .onChange(of: s.settingsTab) { _, tab in
            if tab != 5, s.recordingShortcut != nil { app.stopShortcutRecording() }
            if tab != 3, s.focusSoundPreview { app.setFocusPreview(false) }
            app.fitSettingsPage(tab)
        }
    }

    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(shownTabs, id: \.self) { index in
                let selected = index == s.settingsTab
                Button {
                    guard !selected else { return }
                    s.settingsTab = index
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tabs[index].1).font(.system(size: 16, weight: .medium)).frame(height: 18)
                        Text(tabs[index].0).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(selected ? Color.tockpinBlue : Color.secondary)
                    .frame(width: tabs[index].2, height: 43)
                    .background {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(selected ? Color.tockpinBlue.opacity(0.10) :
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
        case 4 where Features.assistants: AssistantSettings(connection: app.remoteConnection, hosted: app.hostedMac)
        case 5: shortcuts
        case 6: about
        case 7: EventSettings(reminders: app.eventReminders, s: s, app: app, launchAtLogin: s.launchAtLogin, loginError: s.error)
        default: general
        }
    }
}

/// A message along the bottom of a page.
struct SettingsError: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        SettingsRule()
        HStack(spacing: 10) {
            Text(text).foregroundStyle(.red).font(.caption)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain).help("Dismiss").accessibilityLabel("Dismiss message")
        }.padding(.horizontal, 35).padding(.vertical, 10)
    }
}
