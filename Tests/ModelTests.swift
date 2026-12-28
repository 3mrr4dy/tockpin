import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main struct Tests {
    static func main() throws {
        let relaxed = EntryMotion.stretchShape(0)
        let pulled = EntryMotion.stretchShape(2)
        check(relaxed.bend == 0 && relaxed.radius == 14 && pulled.bend == 5.6 && pulled.radius == 18, "stretch deformation grows and clamps without distorting its rest state")
        let scrub = DurationScrub(startX: 600, startY: 500, startMinutes: 20)
        check(!DurationScrub.canBegin(dx: 9, dy: 0) && DurationScrub.canBegin(dx: 10, dy: 0), "drag recognizes once movement reaches ten points")
        check(!DurationScrub.canBegin(dx: 6, dy: 7) && DurationScrub.canBegin(dx: 6, dy: 8),
              "a diagonal drag uses the same movement threshold")
        check(DurationScrub.canBegin(dx: 0, dy: 40) && DurationScrub.canBegin(dx: -25, dy: 0) &&
              !scrub.commits(scrub.sample(x: 600)) && !scrub.commits(scrub.sample(x: 575)),
              "vertical or leftward movement is not interpreted as a click or a changed duration")
        check(scrub.quantize(scrub.sample(x: 624)) == 24, "screen-space horizontal drag")
        check(scrub.sample(x: 475) == 20 && scrub.sample(x: 1500) == 99, "stretch returns to its starting value and clamps at maximum")
        let initialDrag = scrub.sample(x: 610)
        let inBetween = scrub.sample(x: 610.5)
        check(scrub.quantize(initialDrag) == scrub.quantize(inBetween) &&
              QuickGeometry.composerWidth(progress: initialDrag, editing: false) <
              QuickGeometry.composerWidth(progress: inBetween, editing: false),
              "composer stretches continuously between minute detents")
        check(!scrub.commits(scrub.sample(x: 605)) && !scrub.commits(scrub.sample(x: 600)) &&
              scrub.commits(scrub.sample(x: 610)), "only a changed minute commits a dragged edit")
        check(DurationScrub.etaOpacity(15) == 0 && DurationScrub.etaOpacity(17.5) > 0 &&
              DurationScrub.etaOpacity(21) == 1, "due-time cue fades continuously with stretch")
        check(FastReminderPresets.restore(nil) == [5, 10, 15, 25], "existing shortcuts keep their default durations")
        check(FastReminderPresets.restore([2, -1, 999, 1000, 77]) == [2, 10, 999, 25],
              "saved shortcut durations validate independently within 1 to 999")
        check(FastReminderPresets.restore([12]) == [12, 10, 15, 25], "partial saved presets keep unaffected defaults")
        check(AlertSoundChoice(kind: .reminder, enabled: false, alternate: true, taskEnabled: true).systemResourceName == nil,
              "sound off is silent even if a custom reminder tone is selected")
        check(AlertSoundChoice(kind: .reminder, enabled: true, alternate: false, taskEnabled: false).systemResourceName == "TockpinAlertPong.wav",
              "regular reminder uses selected Pong resource")
        check(AlertSoundChoice(kind: .reminder, enabled: true, alternate: true, taskEnabled: false).systemResourceName == "TockpinAlertNotification.wav",
              "regular reminder uses selected alternate resource")
        check(AlertSoundChoice(kind: .task, enabled: true, alternate: true, taskEnabled: false).systemResourceName == nil &&
              AlertSoundChoice(kind: .task, enabled: true, alternate: false, taskEnabled: true).systemResourceName == "TockpinAlertTask.wav",
              "task completion tone follows the separate setting")
        check(TransientSavePreview.visibleTime == 0.6 &&
              TransientSavePreview.shouldDismiss(visible: true, pinned: false, editorOpen: false, menuOpen: false),
              "transient save confirmation hides after the measured hold")
        for flags in 0..<32 {
            let ready = TransientSavePreview.mayPreviewShortcut(
                visible: flags & 1 != 0, pinned: flags & 2 != 0, editorOpen: flags & 4 != 0,
                menuOpen: flags & 8 != 0, transitionInProgress: flags & 16 != 0
            )
            check(ready == (flags == 1), "quick shortcut previews only a settled, visible compact widget: \(flags)")
        }
        check(!TransientSavePreview.shouldDismiss(visible: true, pinned: true, editorOpen: false, menuOpen: false) &&
              !TransientSavePreview.shouldDismiss(visible: true, pinned: false, editorOpen: true, menuOpen: false) &&
              !TransientSavePreview.shouldDismiss(visible: true, pinned: false, editorOpen: false, menuOpen: true),
              "pending save confirmation cannot hide a pinned widget, reopened editor, or active timer menu")
        let receivedAt = Date(timeIntervalSince1970: 20_001)
        let remoteID = UUID()
        let remote = RemoteReminderCommand(version: 1, id: remoteID, type: "create_reminder",
                                           issuedAtMs: 20_000_000, expiresAtMs: 20_005_000, title: "راجع البيلد", minutes: 20)
        var remoteTimeline = Timeline()
        let (remoteReply, changedByRemote) = remoteTimeline.applyRemoteReminder(remote, at: receivedAt)
        check(changedByRemote && remoteReply.status == "saved" && remoteReply.dueAtMs == 21_200_000 &&
              remoteTimeline.active.first?.kind == .reminder && remoteTimeline.active.first?.title == "راجع البيلد",
              "remote reminder uses the same model and intended deadline")
        let (replay, replayChanged) = remoteTimeline.applyRemoteReminder(remote, at: receivedAt)
        check(replay.status == "saved" && !replayChanged && remoteTimeline.rows.count == 1,
              "same delivered command cannot create another reminder")
        let (expired, expiredChanged) = remoteTimeline.applyRemoteReminder(remote, at: Date(timeIntervalSince1970: 20_005))
        check(expired.status == "rejected" && !expiredChanged, "expired command cannot change local data")
        let listing = RemoteReminderCommand(version: 1, id: UUID(), type: "list_active_timers",
                                            issuedAtMs: 20_000_000, expiresAtMs: 20_005_000, title: nil, minutes: nil)
        let ping = RemoteReminderCommand(version: 1, id: UUID(), type: "get_mac_status",
                                         issuedAtMs: 20_000_000, expiresAtMs: 20_005_000, title: nil, minutes: nil)
        let (pingReply, pingChanged) = remoteTimeline.applyRemoteReminder(ping, at: receivedAt)
        check(pingReply.status == "online" && pingReply.timers == nil && !pingChanged,
              "remote status is read-only and discloses no timer information")
        let liveList = remoteTimeline.applyRemoteReminder(listing, at: receivedAt).0
        check(liveList.timers?.first?.id == remoteID.uuidString.lowercased(),
              "remote list carries a stable identifier for cancellation")
        let cancel = RemoteReminderCommand(version: 1, id: UUID(), type: "cancel_reminder",
                                           issuedAtMs: 20_000_000, expiresAtMs: 20_005_000, title: nil, minutes: nil,
                                           reminderId: remoteID)
        let (cancelReply, cancelChanged) = remoteTimeline.applyRemoteReminder(cancel, at: receivedAt)
        check(cancelReply.status == "cancelled" && cancelChanged && remoteTimeline.history.first?.cancelled == true,
              "remote cancellation saves a local history entry and removes the reminder from active timers")
        let (_, duplicateCancelChanged) = remoteTimeline.applyRemoteReminder(cancel, at: receivedAt)
        check(!duplicateCancelChanged, "remote cancellation cannot rewrite completed reminders")
        var withTask = Timeline()
        let task = withTask.add("Local task", .task, due: receivedAt.addingTimeInterval(600))
        var wrongTarget = cancel
        wrongTarget.reminderId = task.id
        let (taskReply, taskChanged) = withTask.applyRemoteReminder(wrongTarget, at: receivedAt)
        check(taskReply.status == "rejected" && !taskChanged && withTask.active.count == 1,
              "remote cancellation cannot end tasks")
        let (listReply, listChanged) = remoteTimeline.applyRemoteReminder(listing, at: receivedAt)
        check(listReply.status == "listed" && listReply.timers?.isEmpty == true && !listChanged,
              "remote listing excludes completed entries and never changes local data")

        let deadline = Date(timeIntervalSince1970: 10_000)
        for (remaining, label) in [(3600.0, "60:00"), (3599, "59:59"), (160, "2:40"),
                                   (61, "1:01"), (60, "1:00"), (59.75, "1:00"),
                                   (59, "59s"), (42, "42s"), (58, "58s"), (0.25, "1s"),
                                   (0, "0s"), (-1, "0s")] {
            check(StatusCountdown.label(now: deadline - remaining, dueAt: deadline) == label,
                  "menu bar countdown shows \(label) with \(remaining) seconds remaining")
        }
        let formatStart = StatusCountdown.formatTransition(progress: 0)
        let formatSwap = StatusCountdown.formatTransition(progress: 0.4)
        let formatEnd = StatusCountdown.formatTransition(progress: 1)
        check(StatusCountdown.crossesFinalMinute(from: "1:00", to: "59s") &&
              !StatusCountdown.crossesFinalMinute(from: "59s", to: "58s") &&
              !StatusCountdown.crossesFinalMinute(from: "2:40", to: "2:39") &&
              !StatusCountdown.crossesFinalMinute(from: "1:00", to: "Due"),
              "only the switch from minutes to seconds requests a transition")
        check(formatStart.usesPrevious && formatStart.alpha == 1 && formatStart.widthProgress == 0 &&
              !formatSwap.usesPrevious && formatSwap.alpha == 0 && formatSwap.widthProgress == 0 &&
              !formatEnd.usesPrevious && formatEnd.alpha == 1 && formatEnd.widthProgress == 1,
              "format transition fades out before swapping text and eases to the shorter width")
        let secondBoundary = StatusCountdown.next(now: deadline - 680.25, dueAt: deadline)
        check(secondBoundary.delay == 0.25 && !secondBoundary.atDeadline, "long timers also update on the next whole second")
        let nextDeadline = StatusCountdown.next(now: deadline - 0.25, dueAt: deadline)
        check(nextDeadline.delay == 0.25 && nextDeadline.atDeadline,
              "notification deadline takes precedence over display refresh")
        let clockStart = Date(timeIntervalSince1970: 100)
        var countdown = AlertCountdown(deadline: clockStart + 10)
        check(countdown.fraction(at: clockStart + 4) == 0.6, "alert ring reflects its dismissal deadline")
        countdown.pause(at: clockStart + 4)
        check(countdown.fraction(at: clockStart + 14) == 0.6, "snooze chooser retains the remaining interval")
        countdown.resume(at: clockStart + 14)
        check(countdown.fraction(at: clockStart + 20) == 0 && countdown.deadline == clockStart + 20,
              "resuming uses the remaining duration rather than restarting the clock")
        let alert = AlertGeometry(size: CGSize(width: 1440, height: 930))
        let narrow = AlertGeometry(size: CGSize(width: 320, height: 580))
        check(!alert.stacked && alert.actionHeight == 54 && alert.secondaryWidth > alert.primaryWidth &&
              narrow.stacked, "alert actions share a height and stack on a narrow display")
        check(EntryMotion.statusContentLead == 0.10 && EntryMotion.statusKeyLead == 0.07,
              "menu-bar opening stages key acquisition, shell, then controls")
        let openingShell = EntryMotion.statusOpenPose(0, part: .shell)
        let openingText = EntryMotion.statusOpenPose(0, part: .detail)
        let openingClose = EntryMotion.statusOpenPose(0, part: .control)
        let openingPeak = EntryMotion.statusOpenPose(CGFloat(0.20 / EntryMotion.statusOpenDuration), part: .shell)
        let openSettled = EntryMotion.statusOpenPose(1, part: .shell)
        check(openingShell.width == 0.22 && openingShell.alpha > 0 && openingText.alpha == 0 && openingClose.alpha == 0,
              "recorded menu-bar open reveals the small bare shell before its text and close button")
        check(openingPeak.width > 1.08 && openSettled.width == 1 && openSettled.x == 0,
              "recorded opening overshoots slightly before settling at the unscaled layout")
        let openPose = EntryMotion.statusExitPose(0, control: false)
        let middleShell = EntryMotion.statusExitPose(0.45, control: false)
        let middleClose = EntryMotion.statusExitPose(0.45, control: true)
        let finalClose = EntryMotion.statusExitPose(1, control: true)
        check(openPose.width == 1 && openPose.alpha == 1 && openPose.x == 0,
              "menu-bar close begins at the stable open appearance")
        check(middleShell.width < middleClose.width && middleShell.alpha < middleClose.alpha && middleClose.x > 0,
              "shell contracts first while the close control tracks inward")
        check(finalClose.alpha == 0 && EntryMotion.statusPanelExit == 0.32,
              "one short contraction ends without a second visible panel fade")
        let transient = EntryVisibility(pinned: false, hasEntries: false, editorInUse: false, hasDraft: false,
                                        pointerInside: false, alertVisible: false)
        check(transient.mayIdleHide && transient.mayHideEmptyTray, "empty transient entry can hide")
        var engaged = transient; engaged.pointerInside = true
        check(!engaged.mayIdleHide && engaged.mayHideEmptyTray, "hover pauses idle hiding without keeping a spent tray")
        engaged = transient; engaged.pinned = true
        check(!engaged.mayIdleHide && !engaged.mayHideEmptyTray, "desktop pin is not treated as a transient entry")
        engaged = transient; engaged.hasEntries = true
        check(!engaged.mayIdleHide && !engaged.mayHideEmptyTray, "active timer does not idle out")
        engaged = transient; engaged.hasDraft = true
        check(!engaged.mayIdleHide && !engaged.mayHideEmptyTray, "draft protects even an empty tray")
        engaged = transient; engaged.editorInUse = true
        check(!engaged.mayIdleHide, "drag and title focus postpone idle hiding")
        check(abs(DragCueProfile(step: 2).rate - 0.9030612) < 0.00001 &&
              abs(DragCueProfile(step: 50).rate - 1.05) < 0.00001 &&
              abs(DragCueProfile(step: 99).rate - 1.2) < 0.00001, "detent pitch follows the original formula")
        check(DragCueProfile.cutoff == 200 && DragCueProfile.mixerGain == 2, "original EQ and mixer parameters")
        let screen = CGRect(x: -1500, y: 20, width: 1440, height: 900)
        let widget = CGSize(width: 210, height: 86)
        let anchor = CGPoint(x: 0.4, y: 0.9)
        let origin = WidgetPlacement.origin(fraction: anchor, size: widget, in: screen)
        let recoveredAnchor = WidgetPlacement.fraction(origin: origin, size: widget, in: screen)
        let initialPanel = CGRect(origin: origin, size: widget)
        let click = CGPoint(x: origin.x + 12, y: origin.y + 12)
        let drop = CGPoint(x: click.x + 32, y: click.y - 4)
        check(!WidgetPlacement.isUserMove(from: initialPanel, to: initialPanel, pointerFrom: click, pointerTo: click),
              "a widget click must not overwrite its persisted position")
        check(WidgetPlacement.isUserMove(from: initialPanel, to: initialPanel.offsetBy(dx: 32, dy: -4), pointerFrom: click, pointerTo: drop),
              "a real background drag is eligible to persist placement")
        check(!WidgetPlacement.isUserMove(from: initialPanel, to: initialPanel.insetBy(dx: -16, dy: 0), pointerFrom: click, pointerTo: drop),
              "resizing the editor is not a persisted window drag")
        check(abs(recoveredAnchor.x - anchor.x) < 0.0001 && abs(recoveredAnchor.y - anchor.y) < 0.0001, "position round-trips on a display with a negative origin")
        var ticks = DragCueGate()
        check(!ticks.allows(step: 1, at: 10) && ticks.allows(step: 2, at: 10), "no tick at the starting minute")
        ticks.didPlay(step: 2, at: 10)
        check(!ticks.allows(step: 3, at: 11), "same two-minute detent stays silent")
        check(!ticks.allows(step: 4, at: 10.054) && ticks.allows(step: 4, at: 10.056), "55 ms minimum between ticks")
        ticks.didPlay(step: 4, at: 11)
        check(ticks.allows(step: 3, at: 11.060), "reverse crossing uses the same bucket and interval rules")
        check(ComposerRelease.crossfade < 0.20 && ComposerRelease.editorHandoff >= 0.50,
              "release crossfades the editor before the delayed keyboard handoff")
        let leftDisplay = CGRect(x: -1280, y: 0, width: 1280, height: 800)
        let old = CGRect(x: -1240, y: 728, width: 56, height: 66)
        let new = QuickGeometry.resized(old, to: 420, within: leftDisplay)
        check(new.minX == leftDisplay.minX && new.maxY == leftDisplay.maxY, "widget expansion stays on the active display")
        let edgeWide = QuickGeometry.resized(old, to: 420, within: leftDisplay, centerX: old.midX)
        let edgeBack = QuickGeometry.resized(edgeWide, to: old.width, within: leftDisplay, centerX: old.midX)
        check(edgeBack.midX == old.midX, "reversing an edge-clamped drag restores its original horizontal anchor")
        check(QuickGeometry.panelWidth(composer: 141, ringCount: 2) == 295, "widget layout includes both timer rings")
        check(QuickGeometry.panelWidth(composer: nil, entryWidths: [34], control: false) == 48 &&
              QuickGeometry.entryOffset(index: 0, widths: [34], composer: nil, control: false) == 0,
              "single pinned timer has no reserved plus slot and stays centred")
        let mixed = [QuickGeometry.ring, QuickGeometry.maxTaskCardWidth]
        check(QuickGeometry.panelWidth(composer: nil, entryWidths: mixed) == 284,
              "mixed tray reserves space for the task title capsule")
        check(QuickGeometry.entryOffset(index: 1, widths: mixed, composer: nil) -
              QuickGeometry.entryOffset(index: 0, widths: mixed, composer: nil) == 114,
              "ring and inline task remain separated in the mixed tray")
        let offset = QuickGeometry.ringOffset(index: 0, visibleCount: 1, composer: nil)
        let hoverFrame = QuickGeometry.widthWithHover(100, card: 152, offset: offset)
        check(offset > 0 && hoverFrame >= 152 + 2 * offset, "hover label gets space without shifting the timer row")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 7200)!
        func check(_ c: @autoclosure () -> Bool, _ text: String) {
            guard c() else { fatalError(text) }
            print("PASS \(text)")
        }
        let half = RingReading(createdAt: now, dueAt: now + 120, now: now + 60, isDue: false)
        let nearExpiry = RingReading(createdAt: now, dueAt: now + 60, now: now + 11, isDue: false)
        let long = RingReading(createdAt: now, dueAt: now + 36 * 60, now: now + 10, isDue: false)
        check(nearExpiry.compactLabel == "1" && nearExpiry.label == "0:49",
              "compact ring keeps ceiling minutes while the precise time retains seconds")
        check(long.compactLabel == "36", "compact ring keeps a whole minute count")
        let justOverMinute = RingReading(createdAt: now, dueAt: now + 120, now: now + 59.75, isDue: false)
        check(justOverMinute.compactValue == 2 && half.compactValue == 1 && nearExpiry.compactValue == 1,
              "compact label stays in minutes on both sides of the 60-second boundary")
        let overdue = RingReading(createdAt: now, dueAt: now + 60, now: now + 80, isDue: true)
        check(overdue.compactValue == nil && overdue.compactLabel == "!",
              "the existing overdue symbol has no compact numeric value")
        check(RingReading(createdAt: now, dueAt: now + 60, now: now - 0.4, isDue: false).label == "1:00", "a new timer cannot show an extra second while waiting for the next tick")
        check(RingReading(createdAt: now, dueAt: now + 60, now: now + 1.1, isDue: false).label == "0:59", "a one-minute timer counts visually after the first second")
        check(RingReading(createdAt: now, dueAt: now + 60, now: now + 59.75, isDue: false).label == "0:01", "countdown never shows zero before expiry")
        check(RingReading(createdAt: now, dueAt: now + 60, now: now + 65, isDue: false).label == "0:00", "elapsed countdown cannot show negative time")
        check(RingReading(createdAt: now, dueAt: now + 90, now: now + 91, isDue: true).label == "!", "overdue task has no misleading countdown")
        check(["", "1", "999", "9:", "09:3", "09:30"].allSatisfy(DurationInput.allowsPartial), "duration field accepts partial numeric and clock edits")
        check(["abc", "12x", "1000", ":20", "12:300", "9:30:12"].allSatisfy { !DurationInput.allowsPartial($0) }, "duration field rejects unrelated or oversize typing")
        check(Due.parse("5", now: now, calendar: cal) == now + 300, "relative timing")
        check(Due.parse("2pm", now: now, calendar: cal).map { cal.component(.hour, from: $0) } == 14, "12-hour clock")
        check(Due.parse("13:45", now: now, calendar: cal).map { cal.component(.minute, from: $0) } == 45, "24-hour clock")
        let next = Due.parse("13:45", now: now, calendar: cal)!
        check(Due.resolve("13:45", now: next + 1, calendar: cal) == .elapsed, "elapsed clock times do not silently move to tomorrow")
        check(Due.parse("24:00", now: now, calendar: cal) == nil && Due.parse("0") == nil && Due.parse("abc") == nil, "reject malformed durations")
        var t = Timeline()
        let b = t.add("  Check the kettle ", .reminder, due: now + 60, now: now)
        let a = t.add("", .task, due: now + 30, now: now)
        check(t.active.map(\.id) == [a.id, b.id] && a.title == "Tockpin Timer" && b.title == "Check the kettle", "chronological, trimmed, and default titles")
        let newest = t.add("Last added", .reminder, due: now + 270, now: now + 1)
        check(t.lastCancellableReminder?.id == newest.id, "undo targets the newest running reminder, not a task or next deadline")
        var undo = t
        undo.finish(newest.id, cancelled: true, now: now + 2)
        check(undo.lastCancellableReminder?.id == b.id && undo.active.contains(a), "undo leaves tasks and other reminders untouched")
        t.rows.removeLast()
        check(!t.reconcile(at: now + 29), "no early notification")
        var statusSelection = t
        statusSelection.reconcile(at: now + 30)
        check(statusSelection.statusEntry?.id == b.id, "an overdue task does not hide the next running countdown in the menu bar")
        statusSelection.reconcile(at: now + 60)
        check(statusSelection.statusEntry?.id == a.id, "an overdue task is shown when no countdown remains")
        check(t.reconcile(at: now + 60) && t.pending.map(\.id) == [a.id, b.id], "catch-up after sleep or restart")
        check(!t.reconcile(at: now + 61), "no duplicate state transition")
        t.extend(a.id, seconds: 420, now: now + 90)
        check(t.active.last?.dueAt == now + 510 && t.pending.map(\.id) == [b.id], "snooze an overdue timer")
        t.extend(a.id, seconds: 60, now: now + 100)
        check(t.active.last?.dueAt == now + 570, "extend running timer from deadline")
        t.setSyncID(b.id, "sample-id")
        t.finish(b.id, now: now + 105)
        t.finish(a.id, cancelled: true, now: now + 120)
        check(t.active.isEmpty && t.history.map(\.id) == [a.id, b.id], "finished and cancelled history")
        check(t.records(history: true, kind: .reminder, query: "  KETTLE ").map(\.id) == [b.id], "history combines kind and trimmed case-insensitive search")
        var cleaning = t
        let live = cleaning.add("Still running", .reminder, due: now + 400, now: now)
        cleaning.removeHistory(live.id)
        cleaning.removeHistory(b.id)
        check(cleaning.history.map(\.id) == [a.id] && cleaning.active == [live], "delete one history item cannot remove a live timer")
        cleaning.removeHistory()
        check(cleaning.history.isEmpty && cleaning.active == [live], "clear history preserves active timers")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("Tockpin-model-\(UUID())/test.json")
        defer { try? FileManager.default.removeItem(at: temp.deletingLastPathComponent()) }
        let empty = try Timeline.load(from: temp)
        check(empty.rows.isEmpty, "fresh storage")
        try t.save(to: temp)
        let read = try Timeline.load(from: temp)
        check(read.rows == t.rows && read.history.last?.reminderID == "sample-id", "persist timers and reminder linkage")
        try runConnectTests()
    }
}
