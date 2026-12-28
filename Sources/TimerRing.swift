import SwiftUI

/// One running timer in the tray: a countdown ring, or a card with the title for the focused task.
struct TimerRing: View {
    @ObservedObject var s: TimerState
    var app: Desktop
    @ObservedObject var ui: ComposerUI
    let row: Entry
    let transition: Animation?

    private static let timerExtensions = [1, 5, 10, 15, 20, 30]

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
                    ZStack {
                        Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                        Circle().trim(from: 0, to: reading.fraction)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(transition == nil || row.alerted ? nil : .linear(duration: 0.3),
                                       value: reading.fraction)
                        Text(reading.compactLabel)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.70)
                            .padding(.horizontal, 3)
                            .transition(.identity)
                    }
                    .frame(width: QuickGeometry.ringDiameter, height: QuickGeometry.ringDiameter)
                    .frame(width: QuickGeometry.ring, height: QuickGeometry.ring)
                    .contentShape(Circle())
                    .modifier(Surface(style: s.glassStyle))
                }
            }.buttonStyle(EntryPressFeedback(enabled: transition != nil))
                .accessibilityLabel(row.alerted ? "\(row.title), due" : "\(row.title), \(reading.secondsRemaining) seconds remaining")
                .accessibilityHint("Opens the add-time menu")
                .popover(isPresented: Binding(get: { ui.timerActions == row.id && s.showWidget },
                    set: { showing in
                        if !showing && ui.timerActions == row.id {
                            ui.timerActions = nil
                            app.setTimerMenuVisibility(false, for: row.id)
                        }
                    }),
                    arrowEdge: app.timerMenuEdge()) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Self.timerExtensions, id: \.self) { minutes in
                            if minutes != Self.timerExtensions.first { Divider() }
                            Button {
                                ui.timerActions = nil
                                app.setTimerMenuVisibility(false, for: row.id)
                                withAnimation(transition) { s.extend(row, by: minutes) }
                            } label: {
                                Text("+\(minutes) min")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .onDisappear {
                        if ui.timerActions == row.id { ui.timerActions = nil }
                        app.setTimerMenuVisibility(false, for: row.id)
                    }
                }
            if hovered {
                Button { withAnimation(transition) { s.finish(row, cancel: true) } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 14, height: 14)
                        .background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .offset(x: 5, y: -5)
                .accessibilityLabel("Cancel timer")
                .transition(transition == nil ? .identity : .scale(scale: 0.80).combined(with: .opacity))
            }
        }
            .onHover { inside in app.hover(row.id, entered: inside) }
            .animation(transition == nil ? nil : .easeInOut(duration: 0.20), value: hovered)
            .contextMenu {
                ForEach(Self.timerExtensions, id: \.self) { m in Button("Add \(m) minutes") { s.extend(row, by: m) } }
                Divider()
                Button("Done") { s.finish(row) }
                Button("Cancel", role: .destructive) { s.finish(row, cancel: true) }
            }
    }

    private var taskCard: some View {
        HStack(spacing: QuickGeometry.taskCardSpacing) {
            Text(row.title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(s.taskCardCaption(row))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, QuickGeometry.taskBadgeHorizontal)
                .padding(.vertical, 3)
                .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(.leading, QuickGeometry.taskCardLeading)
        .padding(.trailing, QuickGeometry.taskCardTrailing)
        .padding(.vertical, 6)
        .frame(width: s.taskCardWidth(row), height: QuickGeometry.taskCardHeight)
        .contentShape(RoundedRectangle(cornerRadius: QuickGeometry.statusControlRadius, style: .continuous))
        .modifier(QuickEntrySurface(style: s.glassStyle, taskCard: true))
    }
}
