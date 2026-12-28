import AppKit
import SwiftUI

/// The floating widget panel: showing, hiding, sizing and fading it.
extension Desktop {
    func makeWidget() {
        let host = NSHostingView(rootView: WidgetCanvas(s: s, app: self))
        host.sizingOptions = []
        widget = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 70, height: QuickGeometry.height), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        widget.title = "Tockpin Quick Entry"
        widget.contentView = host
        widget.isOpaque = false; widget.backgroundColor = .clear; widget.hasShadow = false
        widget.level = .floating; widget.hidesOnDeactivate = false; widget.isMovableByWindowBackground = true
        updateFullscreenWidgetOption()
        if !testing { widget.setFrameAutosaveName("Tockpin.Widget") }
        if !widget.setFrameUsingName("Tockpin.Widget"), let frame = NSScreen.main?.visibleFrame {
            widget.setFrameOrigin(NSPoint(x: frame.midX - 35, y: frame.maxY - 72))
        }
        position.fit()
    }

    static let widgetFadeDuration = 0.30
    private static let focusLossFadeDuration = 0.25

    func setWidgetDensity(_ value: WidgetDensity) {
        s.widgetDensity = value
        widgetWidthTarget = nil
        layoutWidget(animated: false)
        position.fit()
    }

    func setFullscreenWidgetHidden(_ hidden: Bool) {
        s.hideWidgetInFullscreen = hidden
        updateFullscreenWidgetOption()
    }

    private func updateFullscreenWidgetOption() {
        widget.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle,
                                     s.hideWidgetInFullscreen ? .fullScreenNone : .fullScreenAuxiliary]
    }

    var entryVisibility: EntryVisibility {
        EntryVisibility(pinned: s.pinWidget, hasEntries: !s.widgetRings.isEmpty,
                        editorInUse: s.scrub != nil || s.composerEditing || timerMenuOwner != nil, hasDraft: s.hasDraft,
                        pointerInside: pointerInsideWidget, alertVisible: alerts.isShowing)
    }

    func updateIdleHide(delayOverride: Double? = nil) {
        guard s.showWidget, statusDismissal == nil, statusOpening == nil,
              s.idleHideSeconds > 0, entryVisibility.mayIdleHide else {
            idleHideTimer?.invalidate()
            idleHideTimer = nil
            return
        }
        guard idleHideTimer == nil else { return }
        let clock = Timer(timeInterval: delayOverride ?? Double(s.idleHideSeconds), repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.idleHideTimer === fired else { return }
                self.idleHideTimer = nil
                guard self.s.showWidget, self.entryVisibility.mayIdleHide else { return }
                self.dismissTransientWidget()
            }
        }
        idleHideTimer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func noteWidgetHover(_ entered: Bool) {
        guard !testing else { return }
        pointerInsideWidget = entered && s.showWidget
        updateIdleHide()
    }

    func setTimerMenuVisibility(_ showing: Bool, for id: UUID) {
        if showing {
            timerMenuOwner = id
        } else {
            guard timerMenuOwner == id else { return }
            timerMenuOwner = nil
        }
        noteEntryInteraction()
    }

    func noteEntryInteraction() {
        endSavedPreview()
        idleHideTimer?.invalidate()
        idleHideTimer = nil
        updateIdleHide()
    }

    func dismissTransientWidget(discardComposer: Bool = false, lostKeyFocus: Bool = false) {
        guard s.showWidget else { return }
        cancelStatusDismissal()
        composerReveal?.invalidate()
        composerReveal = nil
        discardComposerAfterHide = discardComposerAfterHide || discardComposer
        withAnimation(motionEnabled ? .easeInOut(duration: EntryMotion.statusCollapse) : nil) {
            s.statusEntryCondensed = true
        }
        setWidget(false, lostKeyFocus: lostKeyFocus)
    }

    private func finalizeWidgetHide() {
        endSavedPreview()
        widget.orderOut(nil)
        widget.alphaValue = 0
        hideWidgetTimer = nil
        s.statusExitProgress = 0
        s.statusControlVisible = true
        if discardComposerAfterHide {
            resetOutgoingEditor()
        } else if !s.pinWidget && s.composerOpen && !s.hasDraft {
            // The editor is transient; scheduled timers are not a draft and keep running.
            setComposer(false)
        }
    }

    private func resetOutgoingEditor() {
        discardComposerAfterHide = false
        setComposer(false)
    }

    func widgetLostFocus() {
        guard s.collapseOnFocusLoss, s.showWidget, timerMenuOwner == nil, statusDismissal == nil,
              s.scrub == nil, !alerts.isShowing else { return }
        s.composerEditing = false
        s.composerField = nil
        if !s.pinWidget {
            // Losing key focus dismisses the unpinned host even while
            // a separate countdown is running. Keep unsaved input.
            dismissTransientWidget(discardComposer: !s.hasDraft, lostKeyFocus: true)
        } else if s.composerOpen && !s.hasDraft {
            setComposer(false)
        }
    }

    func setWidgetPinned(_ pinned: Bool) {
        if pinned { endSavedPreview() }
        if pinned && statusDismissal != nil {
            cancelStatusDismissal()
            withAnimation(motionEnabled ? statusComposerCloseMotion : nil) {
                s.statusEntryCondensed = false
                s.statusExitProgress = 0
                s.statusControlVisible = true
                s.composerControlsVisible = true
            }
        }
        s.pinWidget = pinned
        setWidget(pinned)
        updateIdleHide()
    }

    func setWidget(_ show: Bool, animated: Bool = true, lostKeyFocus: Bool = false) {
        guard s.showWidget != show else { return }
        cancelStatusOpening()
        cancelStatusDismissal()
        hideWidgetTimer?.invalidate()
        hideWidgetTimer = nil
        if show {
            endSavedPreview()
            if discardComposerAfterHide { resetOutgoingEditor() }
        } else {
            savedPreviewTimer?.invalidate()
            savedPreviewTimer = nil
        }
        s.showWidget = show
        widget.ignoresMouseEvents = !show || displayed != nil
        if show {
            if !widget.isVisible { s.statusEntryCondensed = false }
            else if s.statusEntryCondensed {
                withAnimation(motionEnabled ? .easeOut(duration: 0.19) : nil) {
                    s.statusEntryCondensed = false
                    s.statusControlVisible = true
                    if s.composerOpen { s.composerControlsVisible = true }
                }
            }
            if s.composerOpen {
                s.now = Date()
                scheduleTick()
            }
            position.fit()
            layoutWidget(animated: false)
            if !widget.isVisible {
                widget.alphaValue = 0
                widget.orderFrontRegardless()
            }
        } else {
            cancelStretchFocus()
            if s.scrub != nil { endComposerDrag() }
            timerMenuOwner = nil
            pointerInsideWidget = false
            position.cancelTracking()
            hoverExit?.cancel()
            s.hoverEntry = nil
            if widget.isKeyWindow { widget.resignKey() }
        }
        updateWidgetOpacity(occluded: alerts.isShowing, animated: animated, lostKeyFocus: lostKeyFocus)
        updateIdleHide()
        guard !show else { return }
        if motionEnabled && animated {
            let duration = lostKeyFocus ? Self.focusLossFadeDuration : Self.widgetFadeDuration
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.s.showWidget else { return }
                    self.finalizeWidgetHide()
                }
            }
            hideWidgetTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else {
            finalizeWidgetHide()
        }
    }

    func scheduleSavedPreviewHide() {
        savedPreviewTimer?.invalidate()
        let timer = Timer(timeInterval: TransientSavePreview.visibleTime, repeats: false) { [weak self] fired in
            MainActor.assumeIsolated {
                guard let self, self.savedPreviewTimer === fired else { return }
                self.savedPreviewTimer = nil
                guard TransientSavePreview.shouldDismiss(visible: self.s.showWidget, pinned: self.s.pinWidget,
                                                          editorOpen: self.s.composerOpen, menuOpen: self.timerMenuOwner != nil) else {
                    self.endSavedPreview()
                    return
                }
                self.dismissTransientWidget()
            }
        }
        savedPreviewTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func endSavedPreview() {
        savedPreviewTimer?.invalidate()
        savedPreviewTimer = nil
        if s.showingSavedPreview { s.showingSavedPreview = false }
    }

    func hover(_ id: UUID, entered: Bool) {
        if entered {
            hoverExit?.cancel()
            guard s.hoverEntry != id else { return }
            s.hoverEntry = id
            layoutWidget(animated: false)
        } else if s.hoverEntry == id {
            hoverExit?.cancel()
            hoverExit = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
                guard let self, self.s.hoverEntry == id else { return }
                self.s.hoverEntry = nil
                self.layoutWidget(animated: false)
            }
        }
    }
    func layoutWidget(animated: Bool = true) {
        guard let widget else { return }
        let frame = widget.frame
        let screen = widget.screen ?? NSScreen.main
        let scale = s.widgetDensity.scale
        let panelHeight = QuickGeometry.height * scale
        let desiredWidth = max(s.widgetWidth * scale, composerRelease?.width ?? 0)
        let widthWithPadding = min(desiredWidth, screen?.visibleFrame.width ?? desiredWidth)
        guard widgetWidthTarget != widthWithPadding || abs(frame.height - panelHeight) > 0.5 else { return }
        widgetWidthTarget = widthWithPadding
        let next = QuickGeometry.resized(frame, to: widthWithPadding, within: screen?.visibleFrame, centerX: s.scrubCenterX, targetHeight: panelHeight)
        guard frame != next else { return }
        if animated && motionEnabled && widget.isVisible && s.scrub == nil && composerRelease == nil {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                widget.animator().setFrame(next, display: true)
            }
        } else { widget.setFrame(next, display: s.scrubProgress == nil) }
    }
    func updateWidgetOpacity(occluded: Bool, animated: Bool = true, lostKeyFocus: Bool = false) {
        guard let widget else { return }
        let alpha = occluded || !s.showWidget ? 0.0 : s.opacity
        widget.ignoresMouseEvents = occluded || !s.showWidget
        guard widgetOpacityTarget != alpha else { return }
        widgetOpacityTarget = alpha
        if motionEnabled && animated && widget.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                let focusDismissal = alpha == 0 && lostKeyFocus
                context.duration = focusDismissal ? Self.focusLossFadeDuration : Self.widgetFadeDuration
                context.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : (focusDismissal ? .easeIn : .easeInEaseOut))
                widget.animator().alphaValue = alpha
            }
        } else { widget.alphaValue = alpha }
    }

    func bounceWidgetIfVisible() {
        guard motionEnabled && s.widgetBounce && s.showWidget && displayed == nil else { return }
        bounceJob?.cancel()
        withAnimation(.easeOut(duration: 0.10)) { s.widgetBounceScale = 1.06 }
        bounceJob = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(0.10)) } catch { return }
            guard let self else { return }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { self.s.widgetBounceScale = 1 }
        }
    }
}
