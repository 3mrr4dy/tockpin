import AppKit
import SwiftUI

/// The sheet that adds or changes an automatic reminder.
struct EventEditor: View {
    @ObservedObject var draft: EventDraft
    @ObservedObject var reminders: EventReminders
    let s: TimerState
    let launchAtLogin: Bool
    let loginError: String?
    /// The tallest the choices may be before they scroll.
    let room: CGFloat
    @Environment(\.dismiss) private var dismiss
    private enum Field { case title, time }
    @FocusState private var focus: Field?

    static let loginNote = "Tockpin has to launch at login for this."

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(draft.original == nil ? "New Reminder" : "Edit Reminder").font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader).padding(.horizontal, 20).padding(.bottom, 16)
            AtMost(height: room) {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) { choices }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                    }.onChange(of: draft.showsMore) { _, shows in
                        if shows { DispatchQueue.main.async { scroll.scrollTo("more", anchor: .bottom) } }
                    }
                }
            }
            HStack(spacing: 8) {
                if draft.couldNotSave, let error = reminders.error {
                    Text(error).foregroundStyle(.red).font(.caption).fixedSize(horizontal: false, vertical: true)
                } else { SettingsHint(draft.missing ?? "") }
                Spacer(minLength: 8)
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let row = draft.row else { return }
                    if reminders.save(row) { dismiss() } else { draft.couldNotSave = true }
                }.keyboardShortcut(.defaultAction).disabled(draft.row == nil)
            }.padding(.horizontal, 20).padding(.top, 14)
        }
        .font(.system(size: 13))
        .padding(.vertical, 20).frame(width: 420)
        .tint(Color.tockpinBlue)
        .onAppear { draft.settleTitleSide(); focus = .title; draft.offeredLogin = !launchAtLogin }
        .onChange(of: focus) { old, _ in if old == .title { draft.settleTitleSide() } }
        .onChange(of: draft.waits) { _, waits in if waits { focus = .time } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in draft.findRunningApps() }
    }

    @ViewBuilder private var choices: some View {
        Text("What should it say?").padding(.bottom, 7).accessibilityHidden(true)
        TextField("What should it say?", text: Binding(get: { draft.title }, set: { typed in
            draft.title = EntryText.oneLine(typed)
            correctEditor(.title, showing: typed)
        }), prompt: Text("Review messages"))
            .multilineTextAlignment(draft.titleOnRight ? .trailing : .leading)
            .modifier(EventField(editing: focus == .title))
            .focused($focus, equals: .title)
            .padding(.bottom, 12)
        SettingsRow("When") {
            Picker("When", selection: $draft.when) {
                ForEach(EventDraft.When.groups, id: \.self) { group in
                    if group != EventDraft.When.groups.first { Divider() }
                    ForEach(group, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }.labelsHidden().fixedSize()
        }
        event
        SettingsRule()
        SettingsRow("Alert") {
            ChoiceStrip("Alert", $draft.waits, [("Right away", false), ("After", true)], width: 180)
        }
        if draft.waits {
            SettingsRow("How long after", height: 36) {
                TextField("How long after, in minutes", text: Binding(get: { draft.time }, set: { typed in
                    let time = EntryText.time(typed)
                    if Due.allowsPartial(time), !time.contains(":") { draft.time = time }
                    correctEditor(.time, showing: typed)
                }))
                .multilineTextAlignment(.center).monospacedDigit()
                .modifier(EventField(editing: focus == .time)).frame(width: 76)
                .focused($focus, equals: .time)
                if draft.time.allSatisfy(\.isNumber) { Text("min").accessibilityHidden(true) }
            }.padding(.bottom, 8)
        }
        SettingsRule()
        SettingsRow("How often") {
            ChoiceStrip("How often", Binding(get: { draft.frequency }, set: draft.pick),
                        [("Every time", .everyTime), ("Once a day", .oncePerDay)], width: 180)
        }
        DisclosureGroup(isExpanded: $draft.showsMore) { more } label: {
            Text("More options").contentShape(Rectangle()).onTapGesture { draft.showsMore.toggle() }
        }.padding(.top, 4).id("more")
    }

    /// What the chosen event needs, or needs explaining.
    @ViewBuilder private var event: some View {
        switch draft.when {
        case .opensApp, .quitsApp:
            SettingsRow("App", height: 30) { chooser }
            note(draft.appNote ?? (draft.when == .opensApp ? "Counts when the app starts, not when you switch to it."
                                                          : "Closing a window doesn’t count while the app stays open."))
        case .startsUp:
            if draft.offeredLogin || !launchAtLogin {
                SettingsRow("Launch at login", height: 30) {
                    SettingsSwitch("Launch at login", Binding(get: { launchAtLogin }, set: s.setLaunchAtLogin))
                }
                note(launchAtLogin ? Self.loginNote : loginError ?? Self.loginNote)
            }
        case .wakes:
            SettingsHint("If it wakes up locked, it counts from when you unlock it.").padding(.bottom, 14)
        case .comesBack:
            SettingsRow("Break of at least", height: 30) { AwayPicker("Break of at least", $draft.breakLength, EventDraft.awayLengths) }
            note("Away from the keyboard and mouse, or the Mac asleep or locked.")
        case .unlocks, .connectsDisplay, .plugsIn: EmptyView()
        }
    }
    private func note(_ text: String) -> some View { SettingsHint(text).padding(.top, 5).padding(.bottom, 14) }

    @ViewBuilder private var more: some View {
        SettingsRow("Days", height: 40) { DayStrip(days: $draft.days) }
        SettingsRow("Only between", height: 40) {
            if draft.limitsHours {
                HourField(label: "From", minutes: $draft.hours.from)
                Text("and").accessibilityHidden(true)
                HourField(label: "To", minutes: $draft.hours.to).padding(.trailing, 4)
            }
            SettingsSwitch("Only between", $draft.limitsHours)
        }
        if draft.limitsHours && draft.hours.to < draft.hours.from { SettingsHint("Ends the next day.").frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8) }
        if draft.offersAway {
            SettingsRow("Away for at least", height: 40) { AwayPicker("Away for at least", $draft.awayLength, [nil] + EventDraft.awayLengths) }
        }
        if draft.waits {
            SettingsRow("Start as", height: 40) {
                ChoiceStrip("Start as", $draft.kind, Kind.allCases.map { ($0.rawValue, $0) }, width: 156)
            }
        }
        if draft.offersCancel {
            SettingsRow("Cancel it if I quit the app first", height: 40) {
                SettingsSwitch("Cancel it if I quit the app first", $draft.cancelsOnQuit)
            }
        }
    }

    /// SwiftUI keeps showing what was typed when the binding stores something else.
    private func correctEditor(_ field: Field, showing typed: String) {
        DispatchQueue.main.async {
            let text = field == .time ? draft.time : draft.title
            guard focus == field, let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                  !editor.hasMarkedText(), editor.string == typed else { return }
            if field == .title {
                let rightToLeft = EntryText.readsRightToLeft(text)
                if rightToLeft != (editor.alignment == .right) { editor.alignment = rightToLeft ? .right : .left }
            }
            guard editor.string != text else { return }
            let afterCaret = (editor.string as NSString).length - NSMaxRange(editor.selectedRange())
            editor.string = text
            editor.setSelectedRange(NSRange(location: max(0, (text as NSString).length - afterCaret), length: 0))
        }
    }

    private var chooser: some View {
        Menu {
            ForEach(draft.running, id: \.processIdentifier) { app in
                Button { draft.choose(id: app.bundleIdentifier, name: app.localizedName ?? "") } label: {
                    if let icon = EventIcon.sized(app.icon, 16) { Image(nsImage: icon) }
                    Text(app.localizedName ?? "")
                }
            }
            Divider()
            Button("Choose Another App…") { draft.browse() }
        } label: {
            if let app = draft.app {
                if let icon = EventIcon.app(app.id, size: 16) { Image(nsImage: icon) }
                Text(app.name)
            } else { Text("Choose an App") }
        }.fixedSize().accessibilityLabel("App").accessibilityValue(draft.app?.name ?? "None")
    }
}

/// The quick timers' field, for a sheet.
private struct EventField: ViewModifier {
    let editing: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).padding(.horizontal, 9).frame(height: 27)
            .background(Color.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(editing ? Color.tockpinBlue : Color.primary.opacity(0.08)) }
    }
}

/// How long the person was gone, in minutes. Nil is any length.
private struct AwayPicker<Value: Hashable>: View {
    let label: String
    @Binding var length: Value
    let lengths: [Value]
    init(_ label: String, _ length: Binding<Value>, _ lengths: [Value]) {
        self.label = label
        _length = length
        self.lengths = lengths
    }

    var body: some View {
        Picker(label, selection: $length) {
            // A length from elsewhere stays in the list, or the menu would show nothing.
            ForEach(lengths.contains(length) ? lengths : lengths + [length], id: \.self) { length in
                Text((length as? Int).map { $0 % 60 == 0 ? "\($0 / 60) h" : "\($0) min" } ?? "Any length").tag(length)
            }
        }.labelsHidden().fixedSize()
    }
}

/// The days of the week in the person's order, each on or off.
private struct DayStrip: View {
    @Binding var days: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                let day = (calendar.firstWeekday - 1 + offset) % 7 + 1, on = days.contains(day)
                Button { if on { days.remove(day) } else { days.insert(day) } } label: {
                    Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
                        .foregroundStyle(on ? .primary : .secondary)
                        .frame(width: 26, height: 24)
                        .background(on ? Color.tockpinBlue.opacity(0.30) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Days")
    }
}

/// A time of day in minutes after midnight, written the way the Mac writes times.
private struct HourField: View {
    let label: String
    @Binding var minutes: Int

    var body: some View {
        // Any day without a clock change will do.
        let calendar = Calendar.current, day = Date(timeIntervalSinceReferenceDate: 0)
        DatePicker(label, selection: Binding(get: {
            calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: day) ?? day
        }, set: {
            let parts = calendar.dateComponents([.hour, .minute], from: $0)
            minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }), displayedComponents: .hourAndMinute)
            .datePickerStyle(.field).labelsHidden().fixedSize()
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.08)).allowsHitTesting(false) }
    }
}

/// As tall as its content, up to a limit. For a scrolling view, which otherwise takes all it's given.
private struct AtMost: Layout {
    let height: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: ideal.width, height: min(ideal.height, height))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
