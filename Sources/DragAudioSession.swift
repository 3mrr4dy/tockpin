import Foundation

@_silgen_name("TockpinCreateDragAudio") private func makeDragAudio(_ input: UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
@_silgen_name("TockpinWarmDragAudio") private func warmDragAudio(_ graph: UnsafeMutableRawPointer) -> Bool
@_silgen_name("TockpinPlayDragAudio") private func playDragAudio(_ graph: UnsafeMutableRawPointer, _ rate: Float) -> Bool
@_silgen_name("TockpinPauseDragAudio") private func pauseDragAudio(_ graph: UnsafeMutableRawPointer)
@_silgen_name("TockpinReleaseDragAudio") private func releaseDragAudio(_ graph: UnsafeMutableRawPointer)

private final class NativeDragAudio {
    let graph: UnsafeMutableRawPointer
    init?(url: URL) {
        let value = url.withUnsafeFileSystemRepresentation { path in path.flatMap { makeDragAudio($0) } }
        guard let value else { return nil }
        graph = value
    }
    func warm() -> Bool { warmDragAudio(graph) }
    func play(rate: Float) -> Bool { playDragAudio(graph, rate) }
    func pause() { pauseDragAudio(graph) }
    deinit { releaseDragAudio(graph) }
}

/// Clicks while the grip is dragged. All access to the native graph and its gesture state happens on this queue.
final class DragAudioSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.amrrady.tockpin.drag-audio", qos: .userInteractive)
    private var sample: URL?
    private var graph: NativeDragAudio?
    private var attempted = false
    private var reportedFailure = false
    private var generation = 0
    private var active = false
    private var gate = DragCueGate()

    func configure(_ sample: URL?) {
        queue.async {
            self.generation &+= 1
            self.active = false
            self.graph = nil
            self.sample = sample
            self.attempted = false
            self.reportedFailure = false
            self.gate = DragCueGate()
        }
    }

    func begin(audible: Bool) {
        queue.async {
            self.generation &+= 1
            self.active = true
            self.gate = DragCueGate()
            if audible { _ = self.nativePath() }
        }
    }

    func end() {
        queue.async {
            guard self.active else { return }
            self.active = false
            self.pauseAfterTail()
        }
    }

    func detent(_ step: Int, onPlayed: @escaping @Sendable () -> Void) {
        queue.async {
            guard self.active else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard self.gate.allows(step: step, at: now), self.play(step) else { return }
            self.gate.didPlay(step: step, at: now)
            onPlayed()
        }
    }

    func preview() {
        queue.async {
            self.generation &+= 1
            _ = self.play(20)
            if !self.active { self.pauseAfterTail() }
        }
    }

    /// Synchronous only for the separate diagnostic, never for a UI gesture.
    func verifyPlayback() -> Bool {
        queue.sync {
            guard let graph = nativePath(), graph.warm() else { return false }
            return graph.play(rate: DragCueProfile(step: 20).rate)
        }
    }

    private func nativePath() -> NativeDragAudio? {
        if !attempted {
            attempted = true
            graph = sample.flatMap { NativeDragAudio(url: $0) }
        }
        return graph
    }

    private func play(_ step: Int) -> Bool {
        guard nativePath()?.play(rate: DragCueProfile(step: step).rate) == true else {
            if !reportedFailure {
                NSLog("Tockpin: could not play the drag click.")
                reportedFailure = true
            }
            return false
        }
        reportedFailure = false
        return true
    }

    private func pauseAfterTail() {
        guard graph != nil else { return }
        let released = generation
        queue.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, !self.active, self.generation == released else { return }
            self.graph?.pause()
        }
    }
}
