import AppKit
import SwiftUI

final class AlertPresentation: ObservableObject {
    @Published var contentVisible = false
}

// Anchor a wide feathered ellipse below the visible screen. Its opaque core
// spans the lower third edge to edge, and only the upper fade is curved.
@MainActor private final class AlertShadeView: NSView {
    var dimming = 0.18 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > 0, bounds.height > 0,
              let ctx = NSGraphicsContext.current?.cgContext,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return }

        let density = { (alpha: CGFloat) in min(0.98, alpha * 1.10) }
        let amount = CGFloat(dimming)
        let dark = NSColor(srgbRed: 0.091, green: 0.094, blue: 0.105, alpha: density(min(0.97, 0.72 + amount)))
        let lower = NSColor(srgbRed: 0.080, green: 0.082, blue: 0.090, alpha: density(min(0.88, 0.54 + amount)))
        let middle = NSColor(srgbRed: 0.061, green: 0.063, blue: 0.071, alpha: density(0.28 + amount * 0.90))
        let upper = NSColor(srgbRed: 0.045, green: 0.045, blue: 0.052, alpha: density(0.16 + amount * 0.65))
        let edge = NSColor(srgbRed: 0.020, green: 0.020, blue: 0.025, alpha: density(0.07 + amount * 0.27))
        let colors = [dark, dark, lower, middle, upper, edge].map { $0.cgColor } as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.60, 0.66, 0.73, 0.86, 1]) else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: bounds.midX, y: bounds.minY - bounds.height * 0.48)
        ctx.scaleBy(x: bounds.width * 1.80, y: bounds.height * 1.50)
        ctx.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

// The backdrop and the controls are siblings so the desktop blur never masks the content.
@MainActor final class AlertSurface: NSView {
    let backdrop: NSVisualEffectView
    let content = NSView(frame: .zero)
    private let shade = AlertShadeView(frame: .zero)
    static let backdropAlpha: CGFloat = 0.30
    private(set) var presentationBegan = false
    let presentation = AlertPresentation()
    var contentRevealBegan: Bool { presentation.contentVisible }
    private var revealTimer: Timer?
    private(set) var exitPhase = 0

    private func afterExit(_ delay: Double, _ action: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func withdraw(completion: @escaping @MainActor () -> Void) {
        cancelReveal()
        exitPhase = 1
        NSAnimationContext.runAnimationGroup { context in
            context.duration = EntryMotion.alertTextExit
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            content.animator().alphaValue = 0
            if let host = content.subviews.first {
                host.animator().setFrameOrigin(NSPoint(x: host.frame.minX,
                                                       y: host.frame.minY - EntryMotion.alertTextExitOffset))
            }
        }
        afterExit(EntryMotion.alertBackdropDelay) {
            self.exitPhase = 2
            NSAnimationContext.runAnimationGroup { context in
                context.duration = EntryMotion.alertBackdropExit
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.shade.animator().alphaValue = 0
                self.backdrop.animator().alphaValue = 0
            }
            self.afterExit(EntryMotion.alertBackdropExit) {
                self.exitPhase = 4
                completion()
            }
        }
    }

    override init(frame: NSRect) {
        backdrop = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
        super.init(frame: frame)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.appearance = NSAppearance(named: .darkAqua)
        for view in [backdrop, shade, content] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
        shade.wantsLayer = true
        backdrop.maskImage = NSImage(size: NSSize(width: 4, height: 120), flipped: false) { frame in
            let gradient = NSGradient(starting: NSColor.black, ending: .clear)
            gradient?.draw(from: NSPoint(x: frame.midX, y: frame.minY),
                           to: NSPoint(x: frame.midX, y: frame.maxY),
                           options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
            return true
        }
    }

    required init?(coder: NSCoder) { return nil }

    func setDimming(_ amount: Double) {
        shade.dimming = amount
    }

    func setAlert(_ view: AlarmView) {
        content.subviews.forEach { $0.removeFromSuperview() }
        let host = AlertHost(rootView: view)
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)
    }

    func prepare(animated: Bool) {
        let alpha: CGFloat = animated ? 0 : 1
        backdrop.alphaValue = animated ? 0 : Self.backdropAlpha
        shade.alphaValue = alpha
        content.alphaValue = 1
        presentation.contentVisible = !animated
    }

    func begin(animated: Bool) {
        presentationBegan = true
        guard animated else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.70
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            backdrop.animator().alphaValue = Self.backdropAlpha
            shade.animator().alphaValue = 1
        }
        let clock = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.revealTimer = nil
                withAnimation(.interpolatingSpring(mass: 1, stiffness: 180, damping: 18, initialVelocity: 0)) {
                    self.presentation.contentVisible = true
                }
            }
        }
        revealTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func cancelReveal() {
        revealTimer?.invalidate()
        revealTimer = nil
    }
}

/// One click answers, also while another app has the keyboard.
private final class AlertHost: NSHostingView<AlarmView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class AlarmPopoverState: ObservableObject {
    @Published var expanded = false
}

struct AlarmView: View {
    @ObservedObject var s: TimerState
    let row: Entry
    var dismissPreview: (() -> Void)? = nil
    var menuChanged: ((Bool) -> Void)? = nil
    @StateObject private var popup = AlarmPopoverState()
    @ObservedObject var presentation: AlertPresentation
    static let snoozeOptions = [1, 5, 7, 10, 15, 30]

    init(s: TimerState, row: Entry, dismissPreview: (() -> Void)? = nil,
         menuChanged: ((Bool) -> Void)? = nil, presentation: AlertPresentation) {
        self.s = s
        self.row = row
        self.dismissPreview = dismissPreview
        self.presentation = presentation
        self.menuChanged = menuChanged
    }

    var body: some View {
        GeometryReader { canvas in
            let metrics = AlertGeometry(size: canvas.size)
            let arrangement = metrics.stacked ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: metrics.gap))
            VStack(spacing: 0) {
                Text(row.kind == .task ? "TASK COMPLETED" : "REMINDER")
                    .font(.system(size: metrics.caption, weight: .semibold)).tracking(3.8)
                    .foregroundStyle(.white.opacity(0.76))
                    .padding(.bottom, 19)
                Text(row.title).font(.system(size: metrics.title, weight: .bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .minimumScaleFactor(0.52)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, metrics.titleToActions)
                arrangement {
                    Button {
                        // Return pressed for another app as the alert took the keyboard must not close it unseen.
                        guard presentation.contentVisible else { return }
                        if let dismissPreview { dismissPreview() } else { s.finish(row) }
                    } label: {
                        alertAction(row.kind == .task ? "Done" : "Close", primary: true, metrics: metrics)
                    }
                    .buttonStyle(AlarmButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
                    Button { popup.expanded.toggle() } label: {
                        alertAction(row.kind == .task ? "Extend Task" : "Snooze Reminder", primary: false, metrics: metrics)
                    }
                    .buttonStyle(AlarmButtonStyle(primary: false))
                    .accessibilityHint("Choose a snooze duration")
                    .popover(isPresented: $popup.expanded, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(row.kind == .task ? [1, 10] : Self.snoozeOptions, id: \.self) { minutes in
                                Button {
                                    snooze(minutes)
                                    popup.expanded = false
                                } label: {
                                    Text(minutes == 1 ? "1 minute" : "\(minutes) minutes")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 10).padding(.vertical, 4)
                                }.buttonStyle(.borderless)
                            }
                        }.padding(8).frame(width: 176)
                    }
                    .onChange(of: popup.expanded) { _, open in menuChanged?(open) }
                }
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: 950)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(y: presentation.contentVisible ? 0 : EntryMotion.alertTextEnterOffset)
            .opacity(presentation.contentVisible ? 1 : 0)
            .allowsHitTesting(presentation.contentVisible)
            .accessibilityHidden(!presentation.contentVisible)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("TockpinAlarm")
        .onExitCommand { if let dismissPreview { dismissPreview() } }
    }

    private func snooze(_ minutes: Int) {
        if let dismissPreview { dismissPreview() } else { s.extend(row, by: minutes) }
    }

    private func alertAction(_ title: String, primary: Bool, metrics: AlertGeometry) -> some View {
        HStack(spacing: primary ? 9 : 11) {
            if primary && row.kind == .reminder {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: s.alertClock.deadline == nil)) { context in
                    ZStack {
                        Circle().strokeBorder(.white.opacity(0.25), lineWidth: 2)
                        Circle().trim(from: 0, to: s.alertClock.fraction(at: context.date))
                            .stroke(.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            } else {
                RoundedIcon(primary ? .check : .timer, size: 22)
            }
            Text(title).lineLimit(1).minimumScaleFactor(0.75)
        }
        .font(.system(size: metrics.actionFont, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(width: primary ? metrics.primaryWidth : metrics.secondaryWidth, height: metrics.actionHeight)
    }
}

private struct AlarmButtonStyle: ButtonStyle {
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let top = primary ? Color(red: 0.34, green: 0.35, blue: 0.38) : Color(red: 0.14, green: 0.16, blue: 0.20)
        let bottom = primary ? Color(red: 0.26, green: 0.27, blue: 0.30) : Color(red: 0.10, green: 0.12, blue: 0.16)
        let border = primary ? Color.white.opacity(0.18) : Color(red: 0.56, green: 0.66, blue: 0.82).opacity(0.50)
        return configuration.label
            .background(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay { shape.strokeBorder(border, lineWidth: 1).allowsHitTesting(false) }
            .contentShape(shape)
            .brightness(configuration.isPressed ? -0.055 : 0)
    }
}

