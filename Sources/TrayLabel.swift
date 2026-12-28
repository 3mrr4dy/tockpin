import AppKit

/// The countdown next to the menu-bar icon, its change from minutes to seconds, and the missed-reminder mark.
@MainActor final class TrayLabel {
    private var stamp = ""
    private var missed = 0
    private var entryID: UUID?
    private var formatClock: Timer?

    func show(_ stamp: String, entryID: UUID?, missed: Int = 0, on button: NSStatusBarButton, animated: Bool) {
        let sameEntry = entryID != nil && self.entryID == entryID
        self.entryID = entryID
        if self.missed != missed {
            self.missed = missed
            button.setAccessibilityLabel(MenuContent.iconLabel(stamp: stamp, missed: missed))
            // A running change of format draws the mark with its next frame.
            if self.stamp == stamp && formatClock == nil { button.image = TrayDisplay.image(stamp, marked: missed > 0) }
        }
        guard self.stamp != stamp else {
            if !sameEntry, formatClock != nil {
                stopFormatClock()
                button.image = TrayDisplay.image(stamp, marked: self.missed > 0)
            }
            return
        }
        let previous = self.stamp
        self.stamp = stamp
        stopFormatClock()
        button.setAccessibilityLabel(MenuContent.iconLabel(stamp: stamp, missed: missed))
        guard animated, sameEntry, StatusCountdown.crossesFinalMinute(from: previous, to: stamp) else {
            button.image = TrayDisplay.image(stamp, marked: self.missed > 0)
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak button] clock in
            MainActor.assumeIsolated {
                guard let self, let button, self.formatClock === clock else {
                    clock.invalidate()
                    return
                }
                let fraction = (ProcessInfo.processInfo.systemUptime - began) / StatusCountdown.formatTransitionDuration
                if fraction >= 1 {
                    self.stopFormatClock()
                    button.image = TrayDisplay.image(stamp, marked: self.missed > 0)
                } else {
                    button.image = TrayDisplay.image(stamp, previous: previous, progress: fraction, marked: self.missed > 0)
                }
            }
        }
        formatClock = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func stopFormatClock() {
        formatClock?.invalidate()
        formatClock = nil
    }
}
