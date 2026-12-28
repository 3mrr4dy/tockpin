import Foundation

func runWidgetTests() throws {
    func check(_ c: @autoclosure () -> Bool, _ text: String) {
        guard c() else { fatalError(text) }
        print("PASS \(text)")
    }
    check(QuickGeometry.editorWidth(for: "14:30") == 210 && QuickGeometry.editorWidth(for: "1h 15m 3s") > 210 &&
          QuickGeometry.editorWidth(for: "1h 15m 3s") <= QuickGeometry.maxEditor,
          "a long duration widens the editor within its reserved space")
    check(EntryText.time("٢٥") == "25" && EntryText.time("۲۵") == "25" && EntryText.time("١٤：٣٠") == "14:30" &&
          EntryText.time("١٫٥h") == "1.5h" && EntryText.time("2:30 pm") == "2:30 pm" && EntryText.time("½") == "½",
          "times can be typed with the digits of any keyboard")
    check(EntryText.oneLine("\nMilk\r\nEggs\n\nFlour\n") == "Milk Eggs Flour" && EntryText.oneLine("Two  words ") == "Two  words " &&
          EntryText.oneLine(String(repeating: "a", count: 9000)).count == 500, "a title is one line of a workable length")
    check(EntryText.readsRightToLeft("5 اتصل بـ Sara") && EntryText.readsRightToLeft("🍞 خبز") && !EntryText.readsRightToLeft("Call سارة") &&
          !EntryText.readsRightToLeft("25") && !EntryText.readsRightToLeft(""), "the first letter decides which way a title reads")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func spoken(_ seconds: Double, due: Bool = false) -> String {
        RingReading(createdAt: now, dueAt: now + seconds, now: now, isDue: due).spoken
    }
    check(spoken(1) == "1 second left" && spoken(59) == "59 seconds left" && spoken(60) == "1 minute left" &&
          spoken(241) == "5 minutes left" && spoken(3600) == "1 hour left" && spoken(7500) == "2 hours 5 minutes left" &&
          spoken(0, due: true) == "due now",
          "VoiceOver hears the time left in words")
}
