import Accessibility
import SwiftUI

/// A timer's title on one line of text, laid out in the direction its first word reads.
struct TimerTitle: View {
    private let title: String
    init(_ title: String) { self.title = EntryText.oneLine(title) }
    var body: some View {
        Text(title).environment(\.layoutDirection, EntryText.readsRightToLeft(title) ? .rightToLeft : .leftToRight)
    }
}

struct WidgetCanvas: View {
    @StateObject private var updates: WidgetUpdates
    private let s: TimerState
    private let app: Desktop

    init(s: TimerState, app: Desktop) {
        self.s = s; self.app = app
        _updates = StateObject(wrappedValue: WidgetUpdates(s) { [weak app] in app?.widget?.isVisible == true })
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = s.widgetDensity.scale
            Composer(updates: updates, s: s, app: app)
                .frame(width: geometry.size.width / scale, height: geometry.size.height / scale, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }
}

final class ComposerUI: ObservableObject {
    @Published var timerActions: UUID?
    @Published var closeHovered = false
    /// Why the last attempt to start a timer failed.
    @Published var failure: String?
    /// The field last typed in, until its focus moves on.
    weak var typedField: AnyObject?
}

/// The whole tray: the add button, the running timers and the entry pill, with a hint below.
struct Composer: View {
    @StateObject private var ui = ComposerUI()
    @ObservedObject var updates: WidgetUpdates
    let s: TimerState
    let app: Desktop
    @FocusState private var focus: Focus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    enum Focus: Hashable { case label, time }
    private var transition: Animation? {
        s.animateWidget && !reduceMotion ? .spring(response: 0.35, dampingFraction: 0.83) : nil
    }
    /// The line under the entry. `short` is for the narrow, unopened entry; `detail` is the tooltip.
    private var hint: (text: String, short: String, detail: String)? {
        if let failure = ui.failure {
            return ("Couldn’t save, so the timer didn’t start.", "Couldn’t save. Timer not started.", failure)
        }
        guard s.invalidTime else { return nil }
        let typed = s.draftTime.trimmingCharacters(in: .whitespaces)
        if s.elapsedClockTime {
            let passed = "\(typed) has already passed today."
            return (passed, passed, passed)
        }
        if let hours = typed.lowercased().firstMatch(of: /^([0-9.]+)\s*h/), let count = Double(hours.1), count >= 24 {
            let limit = "The longest timer is 24 hours."
            return (limit, limit, limit)
        }
        let examples = "Enter minutes, 1h 15m, or a time like 14:30."
        return (examples, "Try 25, 1h 15m or 14:30.", examples)
    }
    private func hintLine(_ text: String) -> some View {
        Text(text).font(.caption2).lineLimit(1).truncationMode(.tail)
    }
    var body: some View {
        VStack(spacing: 4) {
            glassRow
            .scaleEffect(s.widgetBounceScale)
            .fixedSize(horizontal: true, vertical: false)
            .onHover { app.noteWidgetHover($0) }
            .animation(transition, value: s.widgetRings.map(\.id))
            .animation(transition, value: s.widgetOverflow)
            .frame(height: 38)
            if let row = s.selectedHoverRow {
                HStack(spacing: 7) {
                    TimerTitle(row.title).font(.system(size: 11, weight: .medium))
                        .lineLimit(1).truncationMode(.tail)
                    Text("·").foregroundStyle(.secondary)
                    Text(row.dueAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        // The secondary style nearly vanishes on this material over a dark desktop.
                        .foregroundStyle(Color.primary.opacity(0.75)).fixedSize()
                }
                .padding(.horizontal, 8).frame(width: s.hoverWidth(row), height: 22)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                .offset(x: s.hoverOffset(row)).allowsHitTesting(false)
                .transition(.opacity)
            } else if let hint {
                ViewThatFits(in: .horizontal) { hintLine(hint.text); hintLine(hint.short) }
                    .padding(.horizontal, 6).modifier(Surface(style: s.glassStyle))
                    .help(hint.detail)
            }
        }
        .allowsHitTesting(s.showWidget)
        .padding(.top, 23).padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: s.composerField) { _, suggested in
            focus = suggested.map { $0 == .title ? .label : .time }
        }
        .onChange(of: focus) { _, newFocus in
            if newFocus == .time { selectTime() } else { ui.typedField = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { change in
            guard let editor = change.object as? NSTextView, editor === app.widget.firstResponder else { return }
            ui.typedField = editor.delegate
        }
        .onChange(of: s.composerOpen) { _, open in
            if !open { focus = nil; ui.failure = nil }
        }
        .onChange(of: s.draftTime) { _, _ in
            s.invalidTime = false; ui.failure = nil
            if s.composerEditing { app.adjustComposerWidth() }
        }
        .onChange(of: s.draftTitle) { _, _ in ui.failure = nil }
        .onExitCommand { app.closeQuickEntry() }
        .onKeyPress { press in
            guard s.composerOpen && (!s.composerEditing || (s.composerField == nil && focus == nil)) else { return .ignored }
            app.noteEntryInteraction()
            if press.key == .upArrow { s.mode = .reminder; return .handled }
            if press.key == .downArrow { s.mode = .task; return .handled }
            if press.key == .return { submit(); return .handled }
            guard press.modifiers.intersection([.command, .control]).isEmpty,
                  !press.characters.isEmpty, press.characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return .ignored }
            withAnimation(transition) {
                s.draftTitle = press.characters
                app.focusComposerText()
            }
            return .handled
        }
    }

    @ViewBuilder private var glassRow: some View {
        if #available(macOS 26.0, *), s.glassStyle == "Liquid Glass", !reduceTransparency {
            controlRow.foregroundStyle(.white)
        } else {
            controlRow
        }
    }

    private var controlRow: some View {
        HStack(spacing: 10) {
                if s.showsEntryControl {
                Button {
                    app.toggleComposer(transition: transition)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .medium))
                        .rotationEffect(.degrees(s.composerOpen ? 45 : 0))
                        .foregroundStyle(.primary.opacity(0.95))
                        .frame(width: QuickGeometry.button, height: 36)
                        .contentShape(RoundedRectangle(cornerRadius: QuickGeometry.statusControlRadius, style: .continuous))
                        .modifier(QuickEntrySurface(style: s.glassStyle, compact: true))
                }.buttonStyle(EntryPressFeedback(enabled: transition != nil))
                    .onHover { ui.closeHovered = $0 }
                    .scaleEffect(ui.closeHovered && transition != nil ? 1.02 : 1)
                    .animation(transition == nil ? nil : .easeOut(duration: 0.12), value: ui.closeHovered)
                    .scaleEffect(s.measuredStatusOpening ? 1 : (s.statusControlVisible ? (s.statusEntryCondensed ? 0.73 : 1) : (s.statusShellOpening ? 0.18 : 0.56)))
                    .opacity(s.measuredStatusOpening || s.statusControlVisible ? 1 : 0)
                    .modifier(StatusClipOpen(progress: s.statusOpenProgress, part: .control))
                    .modifier(StatusClipExit(progress: s.statusExitProgress, control: true))
                    .allowsHitTesting(s.statusControlVisible && s.statusExitProgress == 0)
                    .accessibilityHidden(!s.statusControlVisible)
                    .accessibilityLabel(s.composerOpen ? "Close quick entry" : "New timer")
                    .contextMenu {
                        ForEach(s.fastReminderMinutes.indices, id: \.self) { index in
                            let minutes = s.fastReminderMinutes[index]
                            Button("\(minutes) min") { app.quick(minutes) }
                        }
                        Divider()
                        Button("History") { app.history() }
                        Button("Settings…") { app.settings() }
                        Button("Hide Widget") { app.setWidget(false) }
                    }
                }

                ForEach(Array(s.widgetRings.enumerated()), id: \.element.id) { index, row in
                    TimerRing(updates: updates, s: s, app: app, ui: ui, row: row, number: index + 1, transition: transition)
                        .transition(.scale(scale: 0.90).combined(with: .opacity))
                }
                if s.widgetOverflow > 0 {
                    Button { app.history(); s.showHistory = false } label: {
                        RingFace(label: "+\(s.widgetOverflow)", style: s.glassStyle)
                    }
                    .buttonStyle(EntryPressFeedback(enabled: transition != nil))
                    .help("Show all timers")
                    .accessibilityLabel("\(s.widgetOverflow) more timer\(s.widgetOverflow == 1 ? "" : "s")")
                    .accessibilityHint("Shows all timers")
                    .transition(.scale(scale: 0.90).combined(with: .opacity))
                }
                if s.composerOpen {
                    QuickEntry(updates: updates, s: s, app: app, focus: $focus, transition: transition, submit: submit)
                        .modifier(StatusClipOpen(progress: s.statusOpenProgress, part: .shell))
                        .scaleEffect(x: s.statusEntryCondensed ? 0.50 : 1, y: s.statusEntryCondensed ? 0.67 : 1)
                        .opacity(s.statusEntryCondensed ? 0.28 : 1)
                        .modifier(StatusClipExit(progress: s.statusExitProgress, control: false))
                        .allowsHitTesting(s.statusExitProgress == 0)
                        .transition(.asymmetric(
                        insertion: .modifier(active: EntryShellMotion(width: s.statusShellOpening ? 0.21 : 0.56,
                                                                  height: s.statusShellOpening ? 0.46 : 1,
                                                                  alpha: s.statusShellOpening ? 0.14 : 0.22, anchor: .center),
                                             identity: EntryShellMotion(width: 1, height: 1, alpha: 1, anchor: .center)),
                        removal: .modifier(active: EntryShellMotion(width: 0.38, height: 0.55, alpha: 0.04, anchor: .trailing),
                                           identity: EntryShellMotion(width: 1, height: 1, alpha: 1, anchor: .trailing))
                    ))
                }
            }
    }

    /// On a busy Mac this arrives after the first digit, and selecting that would let the next one replace it.
    private func selectTime() {
        app.highlightDurationEditor {
            guard focus == .time else { return false }
            let field = (app.widget.firstResponder as? NSTextView)?.delegate
            return !stressFix || field == nil || field !== ui.typedField
        }
    }

    private func submit() {
        let timing = Due.resolve(s.draftTime.isEmpty ? "1" : s.draftTime)
        guard let deadline = timing.date else {
            s.elapsedClockTime = timing == .elapsed
            s.invalidTime = true
            announceHint()
            if s.composerEditing {
                // The time is what needs fixing, so select it.
                focus = .time
                ui.typedField = nil
                selectTime()
            }
            return
        }
        app.startTimer(s.draftTitle, due: deadline, transition: transition)
        // A saved timer closes the entry pill.
        guard s.composerOpen else { return }
        ui.failure = s.error ?? "Couldn’t save this timer."
        announceHint()
    }
    private func announceHint() {
        if let hint { AccessibilityNotification.Announcement(hint.text).post() }
    }
}
