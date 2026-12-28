import Foundation

/// Decodes every generated sound. With --native it also starts the drag click's audio graph, which needs an output device.
@main struct SoundFilesCheck {
    @MainActor static func main() {
        let player = CuePlayer()
        player.load(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        let broken = player.unplayableSounds()
        guard broken.isEmpty else { fatalError("Missing or invalid sounds: \(broken.joined(separator: ", "))") }
        print("PASS every bundled sound decodes")
        guard CommandLine.arguments.contains("--native") else { return }
        guard player.verifyNativePlayback() else { fatalError("The drag click's audio graph failed") }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        print("PASS the drag click's audio graph starts and plays")
    }
}
