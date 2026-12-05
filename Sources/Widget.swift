import AppKit
import SwiftUI

struct Surface: ViewModifier {
    let style: String
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *), style == "Liquid Glass" {
            content.background {
                ClearDesktopGlass(radius: 17).allowsHitTesting(false)
            }
        } else {
            content
                .background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.65).allowsHitTesting(false) }
        }
    }
}

// The drag profile keeps the rounded ends while the long edges bend inward.
struct ComposerShell: Shape {
    var pinch: CGFloat
    var radius: CGFloat = 15
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(pinch, radius) }
        set { pinch = newValue.first; radius = newValue.second }
    }
    func path(in rect: CGRect) -> Path {
        let x0 = rect.minX, x1 = rect.maxX, y0 = rect.minY, y1 = rect.maxY
        let r = min(max(0, radius), rect.width / 2, rect.height / 2)
        let controlInset = 2 * min(pinch, rect.height / 6)
        var p = Path()
        p.move(to: CGPoint(x: x0 + r, y: y0))
        p.addQuadCurve(to: CGPoint(x: x1 - r, y: y0),
                       control: CGPoint(x: rect.midX, y: y0 + controlInset))
        p.addArc(center: CGPoint(x: x1 - r, y: y0 + r), radius: r,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: x1, y: y1 - r))
        p.addArc(center: CGPoint(x: x1 - r, y: y1 - r), radius: r,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addQuadCurve(to: CGPoint(x: x0 + r, y: y1),
                       control: CGPoint(x: rect.midX, y: y1 - controlInset))
        p.addArc(center: CGPoint(x: x0 + r, y: y1 - r), radius: r,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: x0, y: y0 + r))
        p.addArc(center: CGPoint(x: x0 + r, y: y0 + r), radius: r,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// Ask the window compositor for real desktop glass, rather than tinting a SwiftUI material.
@available(macOS 26.0, *)
struct ClearDesktopGlass: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> PanelGlass {
        let container = PanelGlass(frame: .zero)
        container.setGlassRadius(radius)
        return container
    }

    func updateNSView(_ container: PanelGlass, context: Context) {
        container.setGlassRadius(radius)
    }

    /// Native glass and the paint layer are siblings. Treating the paint as glass
    /// content interferes with AppKit's treatment of foreground content.
    final class PanelGlass: NSView {
        let effect = NSGlassEffectView(frame: .zero)
        private let tintCoat = NSView(frame: .zero)

        var tintCoatAlpha: CGFloat? { tintCoat.layer?.backgroundColor?.alpha }
        var hasSeparateTintLayer: Bool {
            effect.contentView == nil && tintCoat.superview === self &&
                subviews.first === effect && subviews.last === tintCoat
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            effect.style = .clear
            for view in [effect, tintCoat] {
                view.frame = bounds
                view.autoresizingMask = [.width, .height]
            }
            tintCoat.wantsLayer = true
            tintCoat.layer?.cornerCurve = .continuous
            addSubview(tintCoat)
            addSubview(effect, positioned: .below, relativeTo: tintCoat)
            adjustTint()
        }
        required init?(coder: NSCoder) { nil }

        func setGlassRadius(_ radius: CGFloat) {
            if effect.cornerRadius != radius { effect.cornerRadius = radius }
            tintCoat.layer?.cornerRadius = radius
        }

        override func layout() {
            super.layout()
            // Resize the native effect and independent tint to the same actual layout bounds.
            // Relying on autoresize deltas alone can leave the coat stale during a SwiftUI resize.
            effect.frame = bounds
            tintCoat.frame = bounds
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(windowFocusChanged(_:)),
                                   name: NSWindow.didBecomeKeyNotification, object: window)
                center.addObserver(self, selector: #selector(windowFocusChanged(_:)),
                                   name: NSWindow.didResignKeyNotification, object: window)
            }
            adjustTint()
        }

        @objc private func windowFocusChanged(_ notification: Notification) {
            adjustTint()
        }

        private func adjustTint() {
            let active = window?.isKeyWindow == true
            effect.tintColor = NSColor.black.withAlphaComponent(active ? 0.44 : 0.34)
            tintCoat.layer?.backgroundColor = NSColor.black.withAlphaComponent(active ? 0.35 : 0.25).cgColor
        }
    }
}

/// The reference is a native refracting surface with a thin rim, not an outlined SwiftUI pill.
struct QuickEntrySurface: ViewModifier {
    let style: String
    var pinch: CGFloat = 0
    var radius: CGFloat = 15
    var compact = false
    var taskCard = false
    var rubberRim = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var referenceRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.40), .white.opacity(0.10)],
                       startPoint: .top, endPoint: .bottom)
    }

    func body(content: Content) -> some View {
        let cornerRadius = compact || taskCard ? QuickGeometry.statusControlRadius : radius
        let shape = ComposerShell(pinch: pinch, radius: cornerRadius)
        let dark = scheme == .dark
        if #available(macOS 26.0, *), style == "Liquid Glass", !reduceTransparency {
            content.background {
                ClearDesktopGlass(radius: cornerRadius)
                    .modifier(StretchGlassMask(shape: shape))
                    .allowsHitTesting(false)
            }
            .overlay {
                if compact || taskCard {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(referenceRim, lineWidth: 1.5)
                        .allowsHitTesting(false)
                } else if rubberRim {
                    shape.stroke(referenceRim, lineWidth: 1.5)
                        .allowsHitTesting(false)
                } else {
                    EmptyView()
                }
            }
        } else {
            content.background {
                if reduceTransparency {
                    shape.fill(dark ? Color(white: 0.14) : Color(white: 0.93))
                } else {
                    shape.fill(style == "Regular" ? .regularMaterial : .ultraThinMaterial)
                    shape.fill(dark ? Color(white: 0.29).opacity(0.18) : .white.opacity(0.36))
                }
            }
            .overlay {
                shape.stroke(LinearGradient(colors: [
                    .white.opacity(dark ? 0.23 : 0.74),
                    .white.opacity(dark ? 0.12 : 0.30)
                ], startPoint: .top, endPoint: .bottom), lineWidth: 1.15)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct EntryGripMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for dx in [-4.5, 0, 4.5] {
            path.move(to: CGPoint(x: rect.midX + dx, y: rect.midY - 5.35))
            path.addLine(to: CGPoint(x: rect.midX + dx, y: rect.midY + 5.35))
        }
        return path
    }
}

private struct EntryShellMotion: ViewModifier {
    let width: CGFloat
    let height: CGFloat
    let alpha: Double
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content.scaleEffect(x: width, y: height, anchor: anchor).opacity(alpha)
    }
}

private struct StatusClipOpen: AnimatableModifier {
    var progress: CGFloat
    let part: EntryMotion.StatusOpenPart
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let pose = EntryMotion.statusOpenPose(progress, part: part)
        content.scaleEffect(x: pose.width, y: pose.height)
            .offset(x: pose.x, y: pose.y).opacity(pose.alpha)
    }
}

private struct StatusClipExit: AnimatableModifier {
    var progress: CGFloat
    let control: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let pose = EntryMotion.statusExitPose(progress, control: control)
        content.scaleEffect(x: pose.width, y: pose.height)
            .offset(x: pose.x).opacity(pose.alpha)
    }
}

private struct StretchGlassMask: ViewModifier {
    let shape: ComposerShell
    @ViewBuilder func body(content: Content) -> some View {
        if shape.pinch > 0 { content.clipShape(shape) } else { content }
    }
}

struct DialMark: Shape {
    let minutes: Int
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let angle = Double(max(1, minutes) % 60) * 2 * .pi / 60 - 2.2
        var p = Path(ellipseIn: rect.insetBy(dx: 1.1, dy: 1.1))
        p.move(to: c)
        p.addLine(to: CGPoint(x: c.x + cos(angle) * rect.width * 0.21,
                              y: c.y + sin(angle) * rect.height * 0.21))
        return p
    }
}

struct WidgetCanvas: View {
    @ObservedObject var s: TimerState
    var app: Desktop

    var body: some View {
        GeometryReader { geometry in
            let scale = s.widgetDensity.scale
            Composer(s: s, app: app)
                .frame(width: geometry.size.width / scale, height: geometry.size.height / scale, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }
}

private final class ComposerUI: ObservableObject {
    @Published var timerActions: UUID?
    @Published var closeHovered = false
}

struct Composer: View {
    @StateObject private var ui = ComposerUI()
    @ObservedObject var s: TimerState
    var app: Desktop
    @FocusState private var focus: Focus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Focus: Hashable { case label, time }
    private var dueTime: String {
        Due.parse(s.draftTime, now: s.now)?.formatted(date: .omitted, time: .shortened) ?? ""
    }
    private var stretchShape: (bend: CGFloat, radius: CGFloat) {
        guard s.scrub != nil, let progress = s.scrubProgress, !s.composerEditing else {
            return EntryMotion.stretchShape(0)
        }
        return EntryMotion.stretchShape((progress - 1) / 98)
    }
    var transition: Animation? {
        s.animateWidget && !reduceMotion ? .spring(response: 0.35, dampingFraction: 0.83) : nil
    }
    var body: some View {
        VStack(spacing: 4) {
            glassRow
            .scaleEffect(s.widgetBounceScale)
            .fixedSize(horizontal: true, vertical: false)
            .onHover { app.noteWidgetHover($0) }
            .animation(transition, value: s.widgetRings.map(\.id))
            .frame(height: 38)
            if let row = s.selectedHoverRow {
                HStack(spacing: 7) {
                    Text(row.title).font(.system(size: 11, weight: .medium))
                        .lineLimit(1).truncationMode(.tail)
                    Text("·").foregroundStyle(.secondary)
                    Text(row.dueAt.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(.secondary).fixedSize()
                }
                .padding(.horizontal, 8).frame(width: s.hoverWidth(row), height: 22)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.09), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                .offset(x: s.hoverOffset(row)).allowsHitTesting(false)
                .transition(.opacity)
            } else if s.invalidTime {
                Text(s.elapsedClockTime ? "The selected time has already passed. Please choose a new time." : "Enter 1–999 min or a time like 14:30.").font(.caption2)
                    .padding(.horizontal, 6).modifier(Surface(style: s.glassStyle))
            }
        }
        .allowsHitTesting(s.showWidget)
        .padding(.top, 23).padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: s.composerField) { _, suggested in
            focus = suggested.map { $0 == .title ? .label : .time }
        }
        .onChange(of: focus) { _, newFocus in
            if newFocus == .time { app.highlightDurationEditor { focus == .time } }
        }
        .onChange(of: s.composerOpen) { _, open in if !open { focus = nil } }
        .onChange(of: s.draftTime) { _, _ in s.invalidTime = false }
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
        if #available(macOS 26.0, *), s.glassStyle == "Liquid Glass" {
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

                ForEach(s.widgetRings) { row in
                    timer(row).transition(.scale(scale: 0.90).combined(with: .opacity))
                }
                if s.composerOpen {
                    compose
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

    @ViewBuilder private var modeGlyph: some View {
        if s.mode == .reminder {
            DialMark(minutes: s.draftMinutes)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: 17, height: 17)
        } else {
            RoundedIcon(.check, size: 17).foregroundStyle(.secondary)
        }
    }

    private var composerContentTransition: AnyTransition {
        if reduceMotion || !s.animateWidget { return .identity }
        if s.scrub != nil || s.stretchReleasing {
            return .opacity.animation(.easeOut(duration: ComposerRelease.crossfade))
        }
        return .opacity
    }

    private var minuteCaption: some View {
        Text("min").font(.system(size: 13, weight: .medium))
    }

    var compose: some View {
        HStack(spacing: 6) {
            Group {
                if s.composerEditing {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(transition) { s.mode = s.mode == .reminder ? .task : .reminder }
                        } label: { modeGlyph }
                            .buttonStyle(.plain)
                            .quickEntryCursor(.pointingHand)
                            .accessibilityLabel("Switch between Reminder and Task")
                        HStack(spacing: 3) {
                            TextField("1", text: Binding(get: { s.draftTime }, set: { candidate in
                                if DurationInput.allowsPartial(candidate) { s.draftTime = candidate }
                            }))
                            .textFieldStyle(.plain).focused($focus, equals: .time)
                            .onAppear { if s.composerField == .duration { focus = .time } }
                            .frame(width: s.draftTime.count > 3 ? 60 : CGFloat(max(1, s.draftTime.count)) * 9)
                            .onSubmit(submit)
                            .font(.system(size: 13, weight: .medium))
                            .accessibilityLabel("Minutes or clock time")
                            if focus != .time, Int(s.draftTime) != nil {
                                Button { app.focusComposerText(duration: true) } label: { minuteCaption }
                                    .buttonStyle(.plain)
                                    .quickEntryCursor(.iBeam)
                                    .accessibilityLabel("Edit minutes")
                            }
                        }.fixedSize()
                    }
                } else {
                    Button {
                        app.openPresetTitle()
                    } label: {
                        HStack(spacing: 8) {
                            modeGlyph
                            HStack(spacing: 3) {
                                Text(s.draftTime).font(.system(size: 13, weight: .medium))
                                if Int(s.draftTime) != nil { minuteCaption }
                            }
                        }.frame(minHeight: 30).contentShape(Rectangle()).fixedSize()
                    }.buttonStyle(.plain)
                        .quickEntryCursor(.pointingHand)
                        .accessibilityLabel("Edit reminder title")
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.primary.opacity(s.composerEditing ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 11))
            .overlay(alignment: .top) {
                if focus == .time, !dueTime.isEmpty {
                    Text(dueTime).font(.system(size: 10, weight: .semibold)).fixedSize()
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        .offset(y: -22).allowsHitTesting(false)
                }
            }
            if s.composerEditing {
                TextField(s.mode == .reminder ? "Reminder…" : "Task…", text: $s.draftTitle)
                    .font(.system(size: 13, weight: .medium)).textFieldStyle(.plain)
                    .focused($focus, equals: .label)
                    .onAppear { if s.composerField == .title { focus = .label } }
                    .onSubmit(submit)
                    .onKeyPress(.upArrow) { s.mode = .reminder; return .handled }
                    .onKeyPress(.downArrow) { s.mode = .task; return .handled }
                    .transition(composerContentTransition)
                Button(action: submit) {
                    RoundedIcon(.enter, size: 15)
                        .frame(width: 20)
                }.buttonStyle(.plain).opacity(s.draftTitle.isEmpty ? 0.22 : 0.72)
                    .quickEntryCursor(.pointingHand)
                    .accessibilityLabel("Start")
                    .transition(composerContentTransition)
            } else {
                Button {
                    withAnimation(transition) { app.focusComposerText() }
                } label: {
                    HStack(spacing: 3) {
                        let etaProgress = s.scrubProgress ?? Double(s.draftMinutes)
                        if etaProgress > 15 {
                            Text("·  " + dueTime)
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .opacity(DurationScrub.etaOpacity(etaProgress))
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Edit reminder title")
                    .transition(composerContentTransition)
                EntryGripMark()
                    .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round))
                    .foregroundStyle(.primary.opacity(0.58))
                .frame(width: 25, height: 34)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                .overlay {
                    ScrubHandle(start: { point in
                        app.freezeScrubAnchor()
                        s.scrub = DurationScrub(startX: point.x, startY: point.y, startMinutes: Int(s.draftTime) ?? 1)
                    }, move: { point in
                        guard let gesture = s.scrub else { return }
                        let progress = gesture.sample(x: point.x)
                        // A continuous silhouette tracks the mouse; only the label and ticks snap.
                        if s.scrubProgress != progress {
                            s.scrubProgress = progress
                            updateDuration(gesture.quantize(progress))
                        }
                    }, finish: { dragged in
                        if dragged, let gesture = s.scrub,
                           !gesture.commits(s.scrubProgress ?? Double(s.draftMinutes)) {
                            // A stretch pulled back to its origin is a cancelled edit.
                            withAnimation(transition == nil ? nil : .spring(response: 0.4, dampingFraction: 0.6, blendDuration: 0.5)) {
                                app.endComposerDrag()
                                app.adjustComposerWidth()
                            }
                            return
                        }
                        if dragged { app.committedStretchFeedback() }
                        if dragged, transition != nil, let releaseID = app.reserveComposerReleaseSpace() {
                            app.settleComposerStretch(reservation: releaseID)
                        } else {
                            withAnimation(transition) { app.endComposerDrag(); app.focusComposerText() }
                        }
                    }, adjust: { step in updateDuration(s.draftMinutes + step) })
                }
                .allowsHitTesting(!s.composerEditing)
                .transition(composerContentTransition)
            }
        }
        .padding(.leading, 3).padding(.trailing, 7)
        .frame(width: s.composerWidth, height: 38)
        .opacity(s.measuredStatusOpening || s.composerControlsVisible ? 1 : 0)
        .modifier(StatusClipOpen(progress: s.statusOpenProgress, part: .detail))
        .allowsHitTesting(s.composerControlsVisible)
        .modifier(QuickEntrySurface(style: s.glassStyle,
                                    pinch: stretchShape.bend, radius: stretchShape.radius, rubberRim: true))
        .animation(s.scrubProgress == nil ? transition : nil, value: s.draftMinutes)
    }
    private static let timerExtensions = [1, 5, 10, 15, 20, 30]

    func timer(_ row: Entry) -> some View {
        let reading = RingReading(createdAt: row.createdAt, dueAt: row.dueAt, now: s.now, isDue: row.alerted)
        let hovered = s.hoverEntry == row.id
        return ZStack(alignment: .topTrailing) {
            Button {
                app.setTimerMenuVisibility(true, for: row.id)
                ui.timerActions = row.id
            } label: {
                if s.showsTaskCard(row) {
                    inlineTask(row)
                } else {
                    ZStack {
                        Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                        Circle().trim(from: 0, to: reading.fraction)
                            .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion || !s.animateWidget || row.alerted ? nil : .linear(duration: 0.3),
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
    private func inlineTask(_ row: Entry) -> some View {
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

    func updateDuration(_ minutes: Int) {
        let n = min(99, max(1, minutes))
        if n != s.draftMinutes {
            s.draftMinutes = n
            s.draftTime = "\(n)"
            app.adjustComposerWidth()
            app.durationAdjusted()
        } else {
            app.adjustComposerWidth()
        }
    }
    func submit() {
        let timing = Due.resolve(s.draftTime.isEmpty ? "1" : s.draftTime)
        guard let deadline = timing.date else {
            s.elapsedClockTime = timing == .elapsed
            s.invalidTime = true
            return
        }
        app.startTimer(s.draftTitle, due: deadline, transition: transition)
    }
}


private struct EntryPressFeedback: ButtonStyle {
    let enabled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(enabled && configuration.isPressed ? 0.97 : 1)
            .animation(enabled ? .easeOut(duration: 0.09) : nil, value: configuration.isPressed)
    }
}
