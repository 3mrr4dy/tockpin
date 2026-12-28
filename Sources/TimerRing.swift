import SwiftUI

/// The face shared by a running timer and the "+N" at the end of the tray.
struct RingFace: View {
    let label: String
    var fraction = 0.0
    var animation: Animation?
    let style: String

    var body: some View {
        // Primary follows the tray: white on desktop glass, readable in both appearances otherwise.
        ZStack {
            Circle().stroke(.primary.opacity(0.2), lineWidth: 3)
            Circle().trim(from: 0, to: fraction)
                .stroke(.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(animation, value: fraction)
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(1).minimumScaleFactor(0.70)
                .padding(.horizontal, 3)
                .transition(.identity)
        }
        .frame(width: QuickGeometry.ringDiameter, height: QuickGeometry.ringDiameter)
        .frame(width: QuickGeometry.ring, height: QuickGeometry.ring)
        .contentShape(Circle())
        .modifier(Surface(style: style))
    }
}

/// One running timer in the tray: a countdown ring, or a card with the title for the focused task.
struct TimerRing: View {
    @ObservedObject var updates: WidgetUpdates
    let s: TimerState
    let app: Desktop
    @ObservedObject var ui: ComposerUI
    let row: Entry
    /// The ring's place in the tray; Command and this number open its menu.
    let number: Int
    let transition: Animation?

    var body: some View {
        let reading = RingReading(createdAt: row.createdAt, dueAt: row.dueAt, now: s.now, isDue: row.alerted)
        let hovered = s.hoverEntry == row.id
        return ZStack(alignment: .topTrailing) {
            Button {
                app.setTimerMenuVisibility(true, for: row.id)
                ui.timerActions = row.id
            } label: {
                if s.showsTaskCard(row) {
                    taskCard
                } else {
                    RingFace(label: reading.compactLabel, fraction: reading.fraction,
                             animation: transition == nil || row.alerted ? nil : .linear(duration: 0.3),
                             style: s.glassStyle)
                }
            }.buttonStyle(EntryPressFeedback(enabled: transition != nil))
                .keyboardShortcut(KeyEquivalent(Character(String(number))), modifiers: .command)
                .accessibilityLabel("\(row.kind.rawValue): \(row.title)")
                .accessibilityValue(reading.spoken)
                .accessibilityHint("Opens a menu to \(row.finishLabel.lowercased()) it or add time")
                .accessibilityAction(named: row.finishLabel) { finish() }
                .accessibilityActions {
                    if row.kind == .task { Button("Cancel") { withAnimation(transition) { s.finish(row, cancel: true) } } }
                }
                .popover(isPresented: Binding(get: { ui.timerActions == row.id && s.showWidget },
                    set: { showing in if !showing { closeMenu() } }),
                    arrowEdge: app.timerMenuEdge()) {
                    TimerMenu(row: row, finish: {
                        closeMenu(keepKeyboard: true)
                        finish()
                    }, extend: { minutes in
                        closeMenu(keepKeyboard: true)
                        withAnimation(transition) { s.extend(row, by: minutes) }
                    }, dismiss: { closeMenu(keepKeyboard: true) })
                    .onDisappear { closeMenu() }
                }
            if hovered {
                Button { withAnimation(transition) { s.finish(row, cancel: true) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 14, height: 14)
                        .background(.regularMaterial, in: Circle())
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .offset(x: 10, y: -10)
                .accessibilityLabel("Cancel \(row.title)")
                .transition(transition == nil ? .identity : .scale(scale: 0.80).combined(with: .opacity))
            }
        }
        .onHover { inside in app.hover(row.id, entered: inside) }
        .animation(transition == nil ? nil : .easeInOut(duration: 0.20), value: hovered)
        .contextMenu {
            ForEach(TimerMenu.extensions, id: \.self) { m in Button("Add \(m) minutes") { s.extend(row, by: m) } }
            Divider()
            Button("Done") { s.finish(row) }
            Button("Cancel", role: .destructive) { s.finish(row, cancel: true) }
        }
    }

    /// A choice or Escape gives the keyboard back to the tray. A click elsewhere leaves it there,
    /// and the tray then goes away as it does when it loses focus itself.
    private func closeMenu(keepKeyboard: Bool = false) {
        let wasOpen = app.timerMenuOwner == row.id
        if ui.timerActions == row.id { ui.timerActions = nil }
        app.setTimerMenuVisibility(false, for: row.id)
        guard wasOpen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard s.showWidget, app.timerMenuOwner == nil, !app.widget.isKeyWindow else { return }
            if keepKeyboard { app.widget.makeKey() } else { app.widgetLostFocus() }
        }
    }
    private func finish() {
        withAnimation(transition) { s.finish(row, cancel: row.kind == .reminder) }
    }

    private var taskCard: some View {
        HStack(spacing: QuickGeometry.taskCardSpacing) {
            TimerTitle(row.title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(s.taskCardCaption(row))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary.opacity(0.7))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, QuickGeometry.taskBadgeHorizontal)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(.leading, QuickGeometry.taskCardLeading)
        .padding(.trailing, QuickGeometry.taskCardTrailing)
        .padding(.vertical, 6)
        .frame(width: s.taskCardWidth(row), height: QuickGeometry.taskCardHeight)
        .contentShape(RoundedRectangle(cornerRadius: QuickGeometry.statusControlRadius, style: .continuous))
        .modifier(QuickEntrySurface(style: s.glassStyle, taskCard: true))
    }
}

private extension Entry {
    var finishLabel: String { kind == .task ? "Done" : "Stop" }
}

private final class TimerMenuChoice: ObservableObject {
    @Published var index: Int?
}

/// A ring's popover: which timer it is and when it ends, a way to finish it, and more time.
/// The arrow keys move through the choices and Return picks one.
private struct TimerMenu: View {
    static let extensions = [1, 5, 10, 15, 20, 30]
    @StateObject private var choice = TimerMenuChoice()
    @FocusState private var focused: Bool
    let row: Entry
    let finish: () -> Void
    let extend: (Int) -> Void
    let dismiss: () -> Void

    private var endTime: String {
        let time = row.dueAt.formatted(date: .omitted, time: .shortened)
        if row.alerted { return "Was due at \(time)" }
        if Calendar.current.isDateInToday(row.dueAt) { return "Ends at \(time)" }
        return "Ends " + row.dueAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                TimerTitle(row.title).fontWeight(.medium).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: EntryText.readsRightToLeft(row.title) ? .trailing : .leading)
                Text(endTime).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Divider()
            item(0, row.finishLabel, finish)
            ForEach(Array(Self.extensions.enumerated()), id: \.element) { index, minutes in
                Divider()
                item(index + 1, "+\(minutes) min") { extend(minutes) }
                    .accessibilityLabel("Add \(minutes) minute\(minutes == 1 ? "" : "s")")
            }
        }
        .buttonStyle(.plain)
        // The popover has its own background, so don't inherit the tray's white.
        .foregroundStyle(Color.primary)
        .frame(width: 150)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(keys: [.downArrow, .upArrow, .return, .space, .escape]) { press in
            switch press.key {
            case .downArrow: choice.index = min(Self.extensions.count, (choice.index ?? -1) + 1)
            case .upArrow: choice.index = max(0, (choice.index ?? Self.extensions.count + 1) - 1)
            case .escape: dismiss()
            default:
                guard let index = choice.index else { return .ignored }
                if index == 0 { finish() } else { extend(Self.extensions[index - 1]) }
            }
            return .handled
        }
    }

    private func item(_ index: Int, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(choice.index == index ? 0.085 : 0))
                        .padding(.horizontal, -6).padding(.vertical, -2)
                }
        }
    }
}
