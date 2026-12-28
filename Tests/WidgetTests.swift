import Foundation

func runWidgetTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    check(["1h", "1h 15m", "1H 15M", "90s", "1.", "1.5h", "1h 15m 3s", "2p", "2pm", "2:30 pm", "2 am", "25 "].allSatisfy(DurationInput.allowsPartial),
          "duration field accepts durations and 12-hour times while they are typed")
    check(["h", "am", "1hm", "1..5h", "1.5h 2.5m", "soon", "2px", "10:30:00", "1h 15m 30s", "٥"].allSatisfy { !DurationInput.allowsPartial($0) },
          "duration field still rejects unrelated text")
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
