import Foundation
@main struct SoundFilesCheck {
    @MainActor static func main() {
        let player = CuePlayer()
        let assets = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        if CommandLine.arguments.contains("--built-in") {
            player.configure(directory: nil, stock: assets, builtInOnly: true)
        } else {
            player.configure(directory: assets, stock: nil)
        }
        guard player.verifyLocalSounds() else { fatalError("A local sound is missing or invalid") }
        if CommandLine.arguments.contains("--native") {
            guard player.verifyNativePlayback() else { fatalError("Native Apple audio graph failed") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            print("PASS native Apple audio graph initialized, started and accepted the local detent buffer")
        }
        print("PASS eight local sounds decode; processed slow and fast clicks have different waveforms and durations")
    }
}
