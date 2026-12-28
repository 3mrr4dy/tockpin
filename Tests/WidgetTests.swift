import Foundation

func runWidgetTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    check(QuickGeometry.editorWidth(for: "14:30") == 210 && QuickGeometry.editorWidth(for: "1h 15m 3s") > 210 &&
          QuickGeometry.editorWidth(for: "1h 15m 3s") <= QuickGeometry.maxEditor,
          "a long duration widens the editor within its reserved space")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func spoken(_ seconds: Double, due: Bool = false) -> String {
        RingReading(createdAt: now, dueAt: now + seconds, now: now, isDue: due).spoken
    }
    check(spoken(1) == "1 second left" && spoken(59) == "59 seconds left" && spoken(60) == "1 minute left" &&
          spoken(241) == "5 minutes left" && spoken(3600) == "1 hour left" && spoken(7500) == "2 hours 5 minutes left" &&
          spoken(0, due: true) == "due now",
          "VoiceOver hears the time left in words")
}
