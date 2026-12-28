import AppKit
import SwiftUI

/// The side the title field starts from. Changing it on a field that is being edited ends the editing,
/// so it waits for the focus to leave; until then the text editor itself is aligned.
private final class TitleSide: ObservableObject {
    private var trailing = false
    func alignment(rightToLeft: Bool, editing: Bool) -> TextAlignment {
        if !editing { trailing = rightToLeft }
        return trailing ? .trailing : .leading
    }
}

/// The entry pill: a preset that stretches with its grip, or the duration and title fields.
struct QuickEntry: View {
    @ObservedObject var updates: WidgetUpdates
    let s: TimerState
    let app: Desktop
    let ui: ComposerUI
    var focus: FocusState<Composer.Focus?>.Binding
    let transition: Animation?
    let submit: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @StateObject private var titleSide = TitleSide()

    private var dueTime: String {
        Due.parse(s.draftTime, now: s.now)?.formatted(date: .omitted, time: .shortened) ?? ""
    }
    private var durationInWords: String {
        Int(s.draftTime).map { "\($0) minute\($0 == 1 ? "" : "s")" } ?? s.draftTime
    }
    private var stretchShape: (bend: CGFloat, radius: CGFloat) {
        guard s.scrub != nil, let progress = s.scrubProgress, !s.composerEditing else {
            return EntryMotion.stretchShape(0)
        }
        return EntryMotion.stretchShape((progress - 1) / 98)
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

    private var contentTransition: AnyTransition {
        if transition == nil { return .identity }
        if s.scrub != nil || s.stretchReleasing {
            return .opacity.animation(.easeOut(duration: ComposerRelease.crossfade))
        }
        return .opacity
    }

    private var minuteCaption: some View {
        Text("min").font(.system(size: 13, weight: .medium))
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if s.composerEditing {
                    HStack(spacing: 8) {
                        Button {
                            withAnimation(transition) { s.mode = s.mode == .reminder ? .task : .reminder }
                        } label: { modeGlyph.contentShape(Rectangle().inset(by: -5)) }
                            .buttonStyle(.plain)
                            .quickEntryCursor(.pointingHand)
                            .accessibilityLabel("Reminder or task")
                            .accessibilityValue(s.mode.rawValue)
                            .accessibilityHint("Switches to the other")
                        HStack(spacing: 3) {
                            TextField("1", text: Binding(get: { s.draftTime }, set: { candidate in
                                stressNote("set \(candidate)")
                                ui.timeTyped = true
                                let time = EntryText.time(candidate)
                                if Due.allowsPartial(time) { s.draftTime = time }
                                if s.draftTime != candidate { correctEditor(.time, showing: candidate) }
                            }))
                            .textFieldStyle(.plain).modifier(FieldOnGlass(style: s.glassStyle))
                            .focused(focus, equals: .time)
                            .onAppear { if s.composerField == .duration { focus.wrappedValue = .time } }
                            .frame(width: QuickGeometry.timeFieldWidth(for: s.draftTime))
                            .onSubmit(submit)
                            .font(.system(size: 13, weight: .medium))
                            .accessibilityLabel("Minutes, a duration or a clock time")
                            .accessibilityHint(dueTime.isEmpty ? "" : "Ends at \(dueTime)")
                            if focus.wrappedValue != .time, Int(s.draftTime) != nil {
                                Button { app.focusComposerText(duration: true) } label: { minuteCaption.contentShape(Rectangle().inset(by: -4)) }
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
                        .accessibilityLabel(durationInWords)
                        .accessibilityHint("Opens the title and duration fields")
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(.primary.opacity(s.composerEditing ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 11))
            .overlay(alignment: .top) {
                if focus.wrappedValue == .time, !dueTime.isEmpty {
                    Text(dueTime).font(.system(size: 10, weight: .semibold)).fixedSize()
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        .offset(y: -22).allowsHitTesting(false)
                }
            }
            if s.composerEditing {
                TextField(s.mode == .reminder ? "Reminder…" : "Task…", text: Binding(get: { s.draftTitle }, set: { typed in
                    s.draftTitle = EntryText.oneLine(typed)
                    correctEditor(.label, showing: typed)
                }))
                    .font(.system(size: 13, weight: .medium)).textFieldStyle(.plain)
                    .multilineTextAlignment(titleSide.alignment(rightToLeft: EntryText.readsRightToLeft(s.draftTitle),
                                                                editing: focus.wrappedValue == .label))
                    .lineLimit(1).truncationMode(.tail)
                    .modifier(FieldOnGlass(style: s.glassStyle))
                    .focused(focus, equals: .label)
                    .accessibilityLabel("Title")
                    .onAppear { if s.composerField == .title { focus.wrappedValue = .label } }
                    .onSubmit(submit)
                    .onKeyPress(.upArrow) { s.mode = .reminder; return .handled }
                    .onKeyPress(.downArrow) { s.mode = .task; return .handled }
                    .transition(contentTransition)
                Button(action: submit) {
                    RoundedIcon(.enter, size: 15)
                        .frame(width: 20, height: 30)
                        .contentShape(Rectangle().inset(by: -2))
                }.buttonStyle(.plain).opacity(s.draftTitle.isEmpty ? 0.22 : 0.72)
                    .quickEntryCursor(.pointingHand)
                    .accessibilityLabel("Start")
                    .transition(contentTransition)
            } else {
                Button {
                    withAnimation(transition) { app.focusComposerText() }
                } label: {
                    HStack(spacing: 3) {
                        let etaProgress = s.scrubProgress ?? Double(s.draftMinutes)
                        if etaProgress > 15 {
                            Text("·  " + dueTime)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(contrast == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary))
                                .lineLimit(1)
                                .opacity(DurationScrub.etaOpacity(etaProgress))
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Edit title")
                    .transition(contentTransition)
                EntryGripMark()
                    .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round))
                    .foregroundStyle(.primary.opacity(0.58))
                .frame(width: 25, height: 34)
                .contentShape(Rectangle())
                .accessibilityHidden(true)
                .overlay {
                    ScrubHandle(value: durationInWords, start: { point in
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
                .transition(contentTransition)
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

    /// SwiftUI keeps showing what was typed when the binding stores something else.
    private func correctEditor(_ field: Composer.Focus, showing typed: String) {
        DispatchQueue.main.async {
            stressNote("correct \(typed), focus \(String(describing: focus.wrappedValue)), editor \((app.widget.firstResponder as? NSTextView)?.string ?? "nil")")
            let text = field == .time ? s.draftTime : s.draftTitle
            guard focus.wrappedValue == field, let editor = app.widget.firstResponder as? NSTextView,
                  !editor.hasMarkedText(), editor.string == typed else { return }
            if field == .label {
                let rightToLeft = EntryText.readsRightToLeft(text)
                if rightToLeft != (editor.alignment == .right) { editor.alignment = rightToLeft ? .right : .left }
            }
            guard editor.string != text else { return }
            let afterCaret = (editor.string as NSString).length - NSMaxRange(editor.selectedRange())
            editor.string = text
            editor.setSelectedRange(NSRange(location: max(0, (text as NSString).length - afterCaret), length: 0))
        }
    }

    private func updateDuration(_ minutes: Int) {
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
}
