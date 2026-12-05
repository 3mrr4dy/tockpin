import AppKit
import AVFoundation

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

/// All access to the native graph and its gesture state happens on this queue.
private final class DragAudioSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.amrrady.tockpin.drag-audio", qos: .userInteractive)
    private var samples: [URL] = []
    private var graph: NativeDragAudio?
    private var attempted = false
    private var reportedFailure = false
    private var generation = 0
    private var active = false
    private var gate = DragCueGate()

    func configure(_ samples: [URL]) {
        queue.async {
            self.generation &+= 1
            self.active = false
            self.graph = nil
            self.samples = samples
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
            for sample in samples {
                if let candidate = NativeDragAudio(url: sample) { graph = candidate; break }
            }
        }
        return graph
    }

    private func play(_ step: Int) -> Bool {
        guard nativePath()?.play(rate: DragCueProfile(step: step).rate) == true else {
            if !reportedFailure {
                NSLog("Tockpin: could not play the configured drag sample with its native graph.")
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

@MainActor final class CuePlayer {
    enum Cue: Hashable { case dragTick, task, reminder }
    enum FocusTrack: String, CaseIterable {
        case off = "Off", binaural = "Binaural", heartbeat = "Heartbeat", relax = "Relax", ticking = "Ticking"
        var file: String? {
            switch self {
            case .off: return nil
            case .binaural: return "binaural.m4a"
            case .heartbeat: return "heart_beat.m4a"
            case .relax: return "relax_music.m4a"
            case .ticking: return "ticking.m4a"
            }
        }
    }
    private var directory: URL?
    private var stockDirectory: URL?
    private var hasNativeDetent = false
    private var useBuiltInOnly = false

    nonisolated static var bundledSounds: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("SoundPack", isDirectory: true)
    }
    private static let builtInNames = [
        "drag-sound.aiff": "detent.wav", "Pong.aiff": "reminder.wav", "notification.mp3": "notification.wav",
        "Funky.m4a": "task.wav", "binaural.m4a": "focus-binaural.wav", "heart_beat.m4a": "focus-heartbeat.wav",
        "relax_music.m4a": "focus-relax.wav", "ticking.m4a": "focus-ticking.wav"
    ]

    private func candidates(_ file: String, fallback: String? = nil) -> [URL] {
        let user = useBuiltInOnly ? nil : directory?.appendingPathComponent(file)
        let builtIn = (fallback ?? Self.builtInNames[file]).flatMap { stockDirectory?.appendingPathComponent($0) }
        return [user, builtIn].compactMap { $0 }.filter { FileManager.default.isReadableFile(atPath: $0.path) }
    }

    private var lastLoop: FocusTrack = .off
    private var loop: NSSound?
    private var loopFades: [ObjectIdentifier: Timer] = [:]
    private var useAlternate = false
    private var sounds: [Cue: NSSound] = [:]
    private var gate = DragCueGate()
    private var stretchCollapseSounds: [(url: URL, voice: NSSound?)] = []
    private var stretchCollapseFallback: AVAudioPlayer?
    private let nativeDrag = DragAudioSession()
    private var tickVoices: [Int: [NSSound]] = [:]

    func configure(directory: URL?, stock: URL? = CuePlayer.bundledSounds, builtInOnly: Bool = false) {
        self.directory = directory
        self.stockDirectory = stock
        self.useBuiltInOnly = builtInOnly
        stretchCollapseSounds.forEach { $0.voice?.stop() }
        stretchCollapseFallback?.stop()
        stretchCollapseFallback = nil
        stretchCollapseSounds = candidates("Pong.aiff", fallback: "release.wav").map {
            ($0, NSSound(contentsOf: $0, byReference: false))
        }
        let detent = candidates("drag-sound.aiff")
        hasNativeDetent = !detent.isEmpty
        nativeDrag.configure(detent)
        gate = DragCueGate()
        sounds.values.forEach { $0.stop() }
        tickVoices.values.flatMap { $0 }.forEach { $0.stop() }
        sounds.removeAll(); tickVoices.removeAll()
        loopFades.values.forEach { $0.invalidate() }; loopFades.removeAll()
        loop?.stop(); loop = nil; lastLoop = .off
    }
    private func fileSound(_ file: String, fallback: String? = nil) -> NSSound? {
        for url in candidates(file, fallback: fallback) {
            if let sound = NSSound(contentsOf: url, byReference: false) { return sound }
        }
        return nil
    }
    func verifyLocalSounds() -> Bool {
        let names = ["drag-sound.aiff", "Pong.aiff", "Funky.m4a", "notification.mp3"] +
            FocusTrack.allCases.compactMap(\.file)
        guard let stepSample = candidates("drag-sound.aiff").lazy.compactMap({ try? StepSample(file: $0) }).first else { return false }
        let bass = stepSample.render(DragCueProfile(step: 2))
        let bright = stepSample.render(DragCueProfile(step: 99))
        guard bass != bright, let a = NSSound(data: bass), let b = NSSound(data: bright),
              a.duration > b.duration, b.duration > 0.020 else { return false }
        return names.allSatisfy { fileSound($0).map { $0.duration > 0 } ?? false }
    }
    func selectAlternateAlert(_ alternate: Bool) {
        guard useAlternate != alternate else { return }
        useAlternate = alternate
        sounds.removeValue(forKey: .reminder)?.stop()
    }
    private func fade(_ sound: NSSound, to target: Float, stop: Bool) {
        let id = ObjectIdentifier(sound)
        loopFades[id]?.invalidate()
        let start = sound.volume
        let origin = ProcessInfo.processInfo.systemUptime
        let clock = Timer(timeInterval: 0.02, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                let f = Float(min(1, (ProcessInfo.processInfo.systemUptime - origin) / 0.30))
                sound.volume = start + (target - start) * f
                if f >= 1 { timer.invalidate(); self?.loopFades.removeValue(forKey: id); if stop { sound.stop() } }
            }
        }
        loopFades[id] = clock
        RunLoop.main.add(clock, forMode: .common)
    }
    func updateFocus(_ track: FocusTrack) {
        guard lastLoop != track else { return }
        lastLoop = track
        if let old = loop { fade(old, to: 0, stop: true) }
        loop = nil
        guard let file = track.file, let sound = fileSound(file) else { return }
        sound.loops = true
        sound.volume = 0
        if sound.play() {
            loop = sound
            fade(sound, to: 0.32, stop: false)
        }
    }

    func beginDrag(audible: Bool = true) {
        gate = DragCueGate()
        if hasNativeDetent { nativeDrag.begin(audible: audible) }
    }

    func endDrag() { nativeDrag.end() }

    func playDetent(step: Int, audible: Bool, onPlayed: @escaping @MainActor @Sendable () -> Void = {}) {
        if audible, hasNativeDetent {
            nativeDrag.detent(step) {
                DispatchQueue.main.async { onPlayed() }
            }
            return
        }
        let time = ProcessInfo.processInfo.systemUptime
        guard gate.allows(step: step, at: time),
              !audible || playStandaloneStep(step) else { return }
        gate.didPlay(step: step, at: time)
        onPlayed()
    }

    /// The release cue is distinct from the variable-rate detent and the alarm voice.
    @discardableResult
    func playStretchCollapse() -> Bool {
        stretchCollapseFallback?.stop()
        stretchCollapseFallback = nil
        for (url, voice) in stretchCollapseSounds {
            if let voice {
                if voice.isPlaying { voice.stop() }
                if voice.play() { return true }
            }
            // Retry the exact same asset with an independent decoder/output path
            // before falling back to the built-in release sound.
            if let player = try? AVAudioPlayer(contentsOf: url), player.play() {
                stretchCollapseFallback = player
                return true
            }
        }
        NSLog("Tockpin: release cue could not start on the current audio output.")
        return false
    }

    func previewDrag() {
        if hasNativeDetent { nativeDrag.preview() }
        else { _ = playStandaloneStep(20) }
    }

    func verifyNativePlayback() -> Bool { nativeDrag.verifyPlayback() }

    private func playStandaloneStep(_ step: Int) -> Bool {
        // Builds without a reference pack keep their own original click.
        let variant = min(3, max(0, (step - 1) / 25))
        let voices = tickVoices[variant] ?? []
        if let voice = voices.first(where: { !$0.isPlaying }) { return voice.play() }
        guard voices.count < 3, let voice = NSSound(data: Self.render(.dragTick, variant: variant)) else { return false }
        tickVoices[variant] = voices + [voice]
        return voice.play()
    }

    func play(_ cue: Cue, step: Int = 1) {
        if cue == .dragTick { playDetent(step: step, audible: true); return }
        let name = cue == .task ? "Funky.m4a" : (useAlternate ? "notification.mp3" : "Pong.aiff")
        let sound = sounds[cue] ?? fileSound(name) ?? NSSound(data: Self.render(cue))
        guard let sound else { return }
        sounds[cue] = sound
        if sound.isPlaying { sound.stop() }
        sound.play()
    }

    // Original synthesized cues; no samples from the reference application.
    static func render(_ cue: Cue, variant: Int = 0) -> Data {
        let rate = 32_000
        let duration: Double
        switch cue { case .dragTick: duration = 0.066; case .task: duration = 0.85; case .reminder: duration = 1.695 }
        let count = Int(Double(rate) * duration)
        var out = Data()
        func string(_ s: String) { out.append(contentsOf: s.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { out.append(contentsOf: $0) }
        }
        string("RIFF"); number(UInt32(36 + count * 2)); string("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(UInt32(rate)); number(UInt32(rate * 2))
        number(UInt16(2)); number(UInt16(16)); string("data"); number(UInt32(count * 2))
        let tau = 2 * Double.pi
        func pluck(_ t: Double, _ freq: Double, _ amplitude: Double, _ decay: Double, attack: Double = 0.002, partial: Double = 0.16) -> Double {
            guard t >= 0 else { return 0 }
            let env = min(1, t / attack) * exp(-t / decay)
            return amplitude * env * (sin(tau * freq * t) + partial * sin(tau * 2.02 * freq * t) + partial * 0.3 * sin(tau * 3.16 * freq * t))
        }
        let shift = 1 + 0.045 * Double(min(3, max(0, variant)))
        var noise: UInt32 = 0x128ab1ac
        var previousNoise = 0.0
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let sample: Double
            switch cue {
            case .dragTick:
                noise = noise &* 1664525 &+ 1013904223
                let raw = Double(noise >> 9) / 4_194_304 - 1
                let transient = (raw - previousNoise) * 0.075 * min(1, t / 0.00035) * exp(-t / 0.0021)
                previousNoise = raw
                sample = transient
                    + pluck(t, 560 * shift, 0.18, 0.0095, attack: 0.0008, partial: 0.31)
                    + pluck(t, 940 * shift, 0.09, 0.0049, attack: 0.00065, partial: 0.16)
                    + pluck(t, 272 * shift, 0.055, 0.013, attack: 0.0019)
            case .task:
                sample = pluck(t, 262, 0.14, 0.033, attack: 0.008) + pluck(t - 0.075, 661, 0.28, 0.043, attack: 0.003)
            case .reminder:
                sample = pluck(t - 0.32, 159, 0.18, 0.112, attack: 0.018, partial: 0.30)
                    + pluck(t - 0.405, 318, 0.18, 0.095, attack: 0.015, partial: 0.23)
                    + pluck(t - 0.480, 402, 0.15, 0.092, attack: 0.012, partial: 0.26)
            }
            number(Int16(clamping: Int(sample * 32_767)))
        }
        return out
    }
}


/// Offline varispeed and filters avoid opening an audio device until a click plays.
private struct StepSample {
    let source: [[Float]]
    let rate: Int
    init(file: URL) throws {
        let audio = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard audio.length > 1, audio.length < 480_000,
              let pcm = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try audio.read(into: pcm)
        guard let data = pcm.floatChannelData, pcm.frameLength > 1 else { throw CocoaError(.fileReadCorruptFile) }
        rate = Int(pcm.format.sampleRate)
        source = (0..<min(2, Int(pcm.format.channelCount))).map { channel in
            Array(UnsafeBufferPointer(start: data[channel], count: Int(pcm.frameLength)))
        }
    }

    func render(_ profile: DragCueProfile) -> Data {
        guard let first = source.first else { return Data() }
        let count = max(1, Int(Double(first.count - 1) / Double(profile.rate)))
        let channels = source.count
        var out = Data()
        func tag(_ value: String) { out.append(contentsOf: value.utf8) }
        func little<T: FixedWidthInteger>(_ value: T) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { out.append(contentsOf: $0) }
        }
        let bytes = count * channels * 2
        tag("RIFF"); little(UInt32(36 + bytes)); tag("WAVE"); tag("fmt ")
        little(UInt32(16)); little(UInt16(1)); little(UInt16(channels)); little(UInt32(rate))
        little(UInt32(rate * channels * 2)); little(UInt16(channels * 2)); little(UInt16(16))
        tag("data"); little(UInt32(bytes))
        let low = Float(1 - exp(-2 * Double.pi * DragCueProfile.cutoff / Double(rate)))
        let high = Float(exp(-2 * Double.pi * DragCueProfile.cutoff / Double(rate)))
        var lowMemory = Array(repeating: Float.zero, count: channels)
        var highMemory = lowMemory, lastLow = lowMemory
        for frame in 0..<count {
            let index = Float(frame) * profile.rate
            let i = min(first.count - 2, Int(index))
            let blend = index - Float(i)
            let edge = min(1, Float(frame) / 12, Float(count - frame - 1) / 25)
            for channel in source.indices {
                let input = source[channel][i] * (1 - blend) + source[channel][i + 1] * blend
                lowMemory[channel] += low * (input - lowMemory[channel])
                highMemory[channel] = high * (highMemory[channel] + lowMemory[channel] - lastLow[channel])
                lastLow[channel] = lowMemory[channel]
                let value = min(1, max(-1, highMemory[channel] * edge * DragCueProfile.mixerGain))
                little(Int16((value * 32_767).rounded()))
            }
        }
        return out
    }
}
