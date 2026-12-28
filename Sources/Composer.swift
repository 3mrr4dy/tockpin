import AppKit
import SwiftUI

/// How the quick-entry editor opens, closes and stretches inside the widget.
extension Desktop {
    var statusComposerCloseMotion: Animation {
        .spring(response: 0.40, dampingFraction: 0.80, blendDuration: 0)
    }

    func cancelStatusOpening() {
        statusOpening?.invalidate()
        statusOpening = nil
    }

    func cancelStatusDismissal() {
        statusDismissal?.invalidate()
        statusDismissal = nil
    }

    /// Brings the panel back when something needs it while it is contracting.
    func cancelStatusExit(_ motion: Animation? = .easeOut(duration: 0.19)) {
        guard statusDismissal != nil else { return }
        cancelStatusDismissal()
        withAnimation(motion) {
            s.statusExitProgress = 0
            s.statusEntryCondensed = false
            s.statusControlVisible = true
            s.composerControlsVisible = true
        }
    }

    /// Ends an opening that was cut short, so the entry is never left half drawn.
    func settleStatusOpening() {
        statusOpeningFrames?.invalidate()
        statusOpeningFrames = nil
        s.statusShellOpening = false
        s.measuredStatusOpening = false
        s.statusOpenProgress = 1
        s.statusControlVisible = true
        s.composerControlsVisible = true
    }

    private func beginStatusDismissal(discardComposer: Bool = false) {
        guard motionEnabled else {
            dismissTransientWidget(discardComposer: discardComposer)
            return
        }
        guard statusDismissal == nil else { return }
        composerReveal?.invalidate()
        composerReveal = nil
        cancelStretchFocus()
        withAnimation(.linear(duration: EntryMotion.statusPanelExit)) {
            s.statusExitProgress = 1
        }
        // Keep the native window steady while the two pieces animate. Remove
        // it once the trailing close glyph is gone, not in a second fade.
        let close = Timer(timeInterval: EntryMotion.statusPanelExit + 0.02, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusDismissal === timer else { return }
                self.statusDismissal = nil
                guard self.s.showWidget && !self.s.pinWidget else { return }
                self.discardComposerAfterHide = discardComposer
                self.setWidget(false, animated: false)
            }
        }
        statusDismissal = close
        updateIdleHide()
        RunLoop.main.add(close, forMode: .common)
    }

    func toggleFromStatusItem() {
        guard !alerts.isShowing else { return }
        endSavedPreview()
        // The native menu-bar creation entry animates its isCreating state.
        let transition: Animation? = motionEnabled ? .spring(response: 0.32, dampingFraction: 0.60, blendDuration: 0) : nil
        if s.showWidget {
            if statusOpening != nil {
                if s.pinWidget {
                    cancelStatusOpening()
                    s.statusControlVisible = true
                } else {
                    dismissTransientWidget()
                }
            } else if statusDismissal != nil {
                cancelStatusExit()
                if !widget.isKeyWindow { widget.makeKeyAndOrderFront(nil) }
                noteEntryInteraction()
            } else if s.pinWidget && s.composerOpen {
                toggleComposer(transition: transition, fromStatusItem: true)
            } else if !s.composerOpen {
                revealStatusComposer(transition: transition)
            } else {
                beginStatusDismissal()
            }
            return
        }

        let coldReveal = !widget.isVisible && transition != nil && !s.composerOpen
        if coldReveal {
            s.statusControlVisible = false
            s.statusEntryCondensed = false
        }
        setWidget(true, animated: !(coldReveal && !s.pinWidget && s.widgetRings.isEmpty))
        if !s.composerOpen { revealStatusComposer(transition: transition) }
        else if !s.pinWidget { widget.makeKeyAndOrderFront(nil) }
        if !coldReveal { s.statusControlVisible = true }
    }

    private func revealStatusComposer(transition: Animation?) {
        guard !widget.isKeyWindow else {
            toggleComposer(transition: transition, fromStatusItem: true)
            return
        }
        // Acquire panel focus before opening the editor, without focusing its field.
        widget.makeKeyAndOrderFront(nil)
        guard transition != nil else {
            toggleComposer(transition: nil, fromStatusItem: true)
            return
        }
        let reveal = Timer(timeInterval: EntryMotion.statusKeyLead, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusOpening === timer else { return }
                self.statusOpening = nil
                guard self.s.showWidget && !self.s.composerOpen else { return }
                guard !self.alerts.isShowing else {
                    self.s.statusControlVisible = true
                    self.updateIdleHide()
                    return
                }
                self.toggleComposer(transition: transition, fromStatusItem: true)
            }
        }
        statusOpening = reveal
        updateIdleHide()
        RunLoop.main.add(reveal, forMode: .common)
    }

    func toggleFromWidgetShortcut() {
        guard !alerts.isShowing else { return }
        if s.showWidget && s.composerOpen {
            toggleFromStatusItem()
            return
        }
        // The pointer entry stages its controls, but a global keyboard invocation
        // must accept typed duration immediately, including if pointer opening is queued.
        showComposer(editing: false)
        focusComposerText(duration: true)
    }

    func toggleComposer(transition: Animation?, fromStatusItem: Bool = false) {
        noteEntryInteraction()
        if s.composerOpen && !s.pinWidget {
            if s.showWidget { beginStatusDismissal(discardComposer: true) }
            return
        }
        if composerClosing {
            composerReveal?.invalidate()
            composerReveal = nil
            composerClosing = false
            withAnimation(.easeOut(duration: 0.10)) { s.composerControlsVisible = true }
            if let id = composerRelease?.id { releaseComposerSpace(id) }
            return
        }
        if s.composerOpen {
            cancelStretchFocus()
            composerReveal?.invalidate()
            guard transition != nil, let envelope = reserveComposerReleaseSpace() else {
                setComposer(false)
                if entryVisibility.mayHideEmptyTray && s.showWidget { dismissTransientWidget() }
                return
            }
            if fromStatusItem {
                // The pinned host stays visible; the editor collapses in one spring.
                withAnimation(statusComposerCloseMotion, completionCriteria: .removed) {
                    setComposer(false, keepTransitionSpace: true, revealControls: false)
                } completion: {
                    guard self.composerRelease?.id == envelope else { return }
                    self.s.composerControlsVisible = true
                    self.releaseComposerSpace(envelope)
                }
                return
            }
            composerClosing = true
            withAnimation(.easeOut(duration: 0.08)) { s.composerControlsVisible = false }
            afterComposerStage(EntryMotion.closeContentLead) { desktop in
                guard desktop.composerClosing else { return }
                withAnimation(.easeInOut(duration: 0.19), completionCriteria: .removed) {
                    desktop.setComposer(false, keepTransitionSpace: true, revealControls: false)
                } completion: {
                    if desktop.composerRelease?.id == envelope {
                        desktop.s.composerControlsVisible = true
                        desktop.releaseComposerSpace(envelope)
                        if desktop.entryVisibility.mayHideEmptyTray && desktop.s.showWidget { desktop.dismissTransientWidget() }
                    }
                }
            }
            return
        }
        guard let transition, let envelope = reserveComposerReleaseSpace() else {
            withAnimation(transition) {
                if fromStatusItem { s.statusControlVisible = true }
                showComposer(editing: false)
            }
            return
        }
        if fromStatusItem && !s.pinWidget && s.widgetRings.isEmpty {
            beginMeasuredStatusOpening()
            return
        }
        composerReveal?.invalidate()
        s.composerControlsVisible = false
        s.statusShellOpening = fromStatusItem
        withAnimation(transition, completionCriteria: .removed) {
            showComposer(editing: false)
        } completion: {
            self.releaseComposerSpace(envelope)
        }
        let contentLead = fromStatusItem ? EntryMotion.statusContentLead : EntryMotion.openContentLead
        let contentAnimation: Animation = fromStatusItem
            ? .spring(response: 0.60, dampingFraction: 0.70, blendDuration: 0)
            : .easeOut(duration: 0.13)
        afterComposerStage(contentLead) { desktop in
            guard desktop.s.showWidget && desktop.s.composerOpen else { return }
            withAnimation(contentAnimation) {
                desktop.s.composerControlsVisible = true
                // The control arrives together with the content.
                if fromStatusItem { desktop.s.statusControlVisible = true }
            }
        }
    }
    private func beginMeasuredStatusOpening() {
        composerReveal?.invalidate()
        statusOpeningFrames?.invalidate()
        s.measuredStatusOpening = true
        s.statusOpenProgress = 0
        s.statusControlVisible = false
        s.composerControlsVisible = false
        showComposer(editing: false)
        // Mounting the editor can outlast the reveal on a busy Mac. Start counting
        // once it is on screen, or the shell and controls would appear all at once.
        let mounted = Timer(timeInterval: 1.0 / 60.0, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusOpeningFrames === timer else { return }
                self.runStatusOpeningFrames()
            }
        }
        RunLoop.main.add(mounted, forMode: .common)
        statusOpeningFrames = mounted
    }

    private func runStatusOpeningFrames() {
        // Render from monotonic time in the common run-loop modes, including
        // while the panel becomes key. No queued SwiftUI animation is needed
        // to turn the first visible shell frame into the rest of the reveal.
        let began = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.statusOpeningFrames === timer, self.s.showWidget, self.s.composerOpen else {
                    timer.invalidate()
                    return
                }
                let seconds = ProcessInfo.processInfo.systemUptime - began
                let progress = CGFloat(min(1, seconds / EntryMotion.statusOpenDuration))
                if self.s.statusOpenProgress != progress { self.s.statusOpenProgress = progress }
                if seconds >= 0.12 && self.statusDismissal == nil && !self.s.composerControlsVisible {
                    self.s.statusControlVisible = true
                    self.s.composerControlsVisible = true
                }
                // A second click may be closing the panel, and a third may bring it back.
                guard progress == 1, self.statusDismissal == nil else { return }
                self.settleStatusOpening()
                if let id = self.composerRelease?.id { self.releaseComposerSpace(id) }
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        statusOpeningFrames = clock
    }

    private func afterComposerStage(_ delay: TimeInterval, _ action: @escaping @MainActor (Desktop) -> Void) {
        let stage = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.composerReveal = nil
                action(self)
            }
        }
        composerReveal = stage
        RunLoop.main.add(stage, forMode: .common)
    }
    func showComposer(editing: Bool = true) {
        if statusOpening != nil {
            cancelStatusOpening()
            s.statusControlVisible = true
        }
        cancelStatusExit()
        setWidget(true)
        if !s.composerOpen { s.mode = s.defaultMode }
        s.composerEditing = editing
        setComposer(true)
        if editing { focusComposerText() }
        else { widget.orderFrontRegardless() }
    }
    func openPresetTitle() {
        guard s.composerOpen, !s.composerEditing, s.scrub == nil else { return }
        playQuickEntryConfirmation()
        let spring: Animation? = motionEnabled ? .interpolatingSpring(mass: 1, stiffness: 180, damping: 12) : nil
        withAnimation(spring) { focusComposerText(afterPresetExpansion: spring != nil) }
    }
    func focusComposerText(duration: Bool = false, afterPresetExpansion: Bool = false) {
        guard s.composerOpen else { return }
        cancelStatusExit()
        pendingPresetFocus = nil
        cancelStretchFocus()
        composerReveal?.invalidate()
        let abandonedClose = composerClosing ? composerRelease?.id : nil
        composerClosing = false
        s.composerControlsVisible = true
        s.statusControlVisible = true
        s.composerEditing = true
        widget.makeKeyAndOrderFront(nil)
        s.composerField = afterPresetExpansion ? nil : (duration ? .duration : .title)
        if afterPresetExpansion {
            let request = UUID()
            pendingPresetFocus = request
            afterComposerStage(0.10) { desktop in
                guard desktop.pendingPresetFocus == request else { return }
                desktop.pendingPresetFocus = nil
                guard desktop.s.composerOpen, desktop.s.composerEditing,
                      desktop.s.composerField == nil, desktop.widget.isKeyWindow,
                      !(desktop.widget.firstResponder is NSTextView) else { return }
                desktop.s.composerField = .title
            }
        }
        if let abandonedClose { releaseComposerSpace(abandonedClose) }
        refresh()
    }
    func startTimer(_ title: String, due: Date, transition: Animation?) {
        guard s.composerOpen, s.showWidget else { return }
        cancelStretchFocus()
        composerReveal?.invalidate()
        composerClosing = false
        // Return can arrive while the panel is still opening or already closing.
        cancelStatusExit()
        settleStatusOpening()

        let transient = !s.pinWidget
        // A successful transient save reveals the new ring and add control
        // before hiding the panel; the timer is already committed to disk.
        let saved: Bool
        if let transition, let releaseID = reserveComposerReleaseSpace() {
            var committed = false
            withAnimation(transition, completionCriteria: .removed) {
                if transient { s.showingSavedPreview = true }
                committed = s.create(title, due: due)
            } completion: {
                self.releaseComposerSpace(releaseID)
            }
            saved = committed
        } else {
            composerRelease = nil
            saved = withAnimation(transition) {
                if transient { s.showingSavedPreview = true }
                return s.create(title, due: due)
            }
        }
        if saved {
            confirmEntryHaptic()
            if transient { scheduleSavedPreviewHide() }
        } else {
            endSavedPreview()
            s.composerControlsVisible = true
        }
    }

    func confirmEntryHaptic() {
        guard !testing, s.audioHaptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }
    func committedStretchFeedback() {
        guard s.scrub != nil else { return }
        playQuickEntryConfirmation()
    }
    private func playQuickEntryConfirmation() {
        guard !testing, s.dragSounds || s.audioHaptics else { return }
        let hasCollapseSound = !s.dragSounds || cues.playStretchCollapse()
        if hasCollapseSound && s.audioHaptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    func durationAdjusted() {
        guard !testing, s.scrub != nil, s.dragSounds || s.audioHaptics else { return }
        cues.playDetent(step: s.draftMinutes, audible: s.dragSounds) { [weak self] in
            guard let self, self.s.audioHaptics else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
    func highlightDurationEditor(isStillFocused: @escaping () -> Bool) {
        // FocusState commits at the end of the current layout transaction.
        stressNote("highlight asked")
        DispatchQueue.main.async { [weak self] in
            stressNote("highlight runs, still \(isStillFocused()), editor \((self?.widget.firstResponder as? NSTextView)?.string ?? "nil")")
            guard let self, isStillFocused(), self.s.composerEditing,
                  let editor = self.widget.firstResponder as? NSTextView,
                  editor.isFieldEditor, editor.string == self.s.draftTime else { return }
            stressNote("highlight selects over \(editor.selectedRange())")
            editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        }
    }
    func setComposer(_ expanded: Bool, keepTransitionSpace: Bool = false, revealControls: Bool = true) {
        if expanded && !s.composerOpen { s.now = Date() }
        s.composerOpen = expanded
        if !expanded {
            pendingPresetFocus = nil
            statusOpeningFrames?.invalidate()
            statusOpeningFrames = nil
            s.statusShellOpening = false
            s.measuredStatusOpening = false
            s.statusOpenProgress = 1
            cancelStretchFocus()
            composerReveal?.invalidate()
            composerClosing = false
            if revealControls { s.composerControlsVisible = true }
            if !keepTransitionSpace { composerRelease = nil }
            endComposerDrag(); s.composerEditing = false; s.composerField = nil
            s.draftTime = "1"; s.draftTitle = ""; s.draftMinutes = 1; s.invalidTime = false
        }
        refresh()
    }
    func adjustComposerWidth() { layoutWidget() }
    func freezeScrubAnchor() {
        cancelStretchFocus()
        if !testing && (s.dragSounds || s.audioHaptics) { cues.beginDrag(audible: s.dragSounds) }
        s.scrubCenterX = widget.frame.midX
        noteEntryInteraction()
    }
    func endComposerDrag() {
        cues.endDrag()
        s.endScrub()
    }

    func settleComposerStretch(reservation: UUID) {
        let motion = Animation.interpolatingSpring(mass: 1, stiffness: ComposerRelease.stiffness,
                                                  damping: ComposerRelease.damping)
        composerReveal?.invalidate()
        pendingStretchFocus = reservation
        s.stretchReleasing = true
        withAnimation(motion) {
            endComposerDrag()
            s.composerField = nil
            s.composerEditing = true
        }
        widget.makeKeyAndOrderFront(nil)

        afterComposerStage(ComposerRelease.editorHandoff) { desktop in
            guard desktop.canContinueStretchRelease(reservation) else { return }
            desktop.pendingStretchFocus = nil
            desktop.s.stretchReleasing = false
            // Do not move the caret if the user already clicked or began typing.
            if desktop.widget.isKeyWindow && desktop.s.composerField == nil &&
               !(desktop.widget.firstResponder is NSTextView) {
                desktop.s.composerField = .title
            }
            desktop.releaseComposerSpace(reservation)
        }
    }

    private func canContinueStretchRelease(_ reservation: UUID) -> Bool {
        guard pendingStretchFocus == reservation else { return false }
        if composerRelease?.id == reservation, s.showWidget, s.composerOpen { return true }
        cancelStretchFocus()
        return false
    }

    func cancelStretchFocus() {
        guard let reservation = pendingStretchFocus else { return }
        pendingStretchFocus = nil
        s.stretchReleasing = false
        composerReveal?.invalidate()
        composerReveal = nil
        releaseComposerSpace(reservation)
    }

    func closeQuickEntry() {
        guard s.showWidget else { return }
        if !s.pinWidget {
            // Dismiss only the transient editor. Existing reminders keep running.
            dismissTransientWidget(discardComposer: true)
        } else if s.composerOpen && !composerClosing {
            toggleComposer(transition: motionEnabled ? .spring(response: 0.35, dampingFraction: 0.83) : nil)
        }
    }
    // Hold the AppKit window still while its SwiftUI content animates into the editor.
    // Reserving the envelope up front also leaves room for spring overshoot.
    func reserveComposerReleaseSpace() -> UUID? {
        guard motionEnabled, widget.isVisible else { return nil }
        let editorWidth = QuickGeometry.panelWidth(composer: QuickGeometry.maxEditor, entryWidths: s.entryWidths) * s.widgetDensity.scale
        let id = UUID()
        composerRelease = (id, max(widget.frame.width, s.widgetWidth * s.widgetDensity.scale, editorWidth) + 32)
        layoutWidget(animated: false)
        return id
    }
    func releaseComposerSpace(_ id: UUID) {
        guard composerRelease?.id == id else { return }
        composerRelease = nil
        layoutWidget(animated: false)
    }
}
