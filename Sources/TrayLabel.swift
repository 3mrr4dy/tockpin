import AppKit

/// The countdown next to the menu-bar icon, and its change from minutes to seconds.
@MainActor final class TrayLabel {
    private var stamp = ""
    private var entryID: UUID?
    private var formatClock: Timer?

    func show(_ stamp: String, entryID: UUID?, on button: NSStatusBarButton, animated: Bool) {
        let sameEntry = entryID != nil && self.entryID == entryID
        self.entryID = entryID
        guard self.stamp != stamp else {
            if !sameEntry, formatClock != nil {
                stopFormatClock()
                button.image = TrayDisplay.image(stamp)
            }
            return
        }
        let previous = self.stamp
        self.stamp = stamp
        stopFormatClock()
        button.setAccessibilityLabel(stamp.isEmpty ? "Tockpin" : "Tockpin, \(stamp)")
        guard animated, sameEntry, StatusCountdown.crossesFinalMinute(from: previous, to: stamp) else {
            button.image = TrayDisplay.image(stamp)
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
                    button.image = TrayDisplay.image(stamp)
                } else {
                    button.image = TrayDisplay.image(stamp, previous: previous, progress: fraction)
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
