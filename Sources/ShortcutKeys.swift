import Foundation

/// How a recorded key is written in Settings, and which combinations are left to other apps.
enum ShortcutKeys {
    private static let names: [Int: String] = [
        49: "Space", 51: "⌫", 117: "⌦", 36: "↩", 76: "⌅", 48: "⇥", 123: "←", 124: "→", 126: "↑", 125: "↓",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟"
    ]
    private static let functionKeys: ClosedRange<UInt32> = 0xF704...0xF726

    /// `typed` is what the key types without modifiers. Function keys report a private character that has no glyph.
    static func name(code: Int, typed: String) -> String {
        if let name = names[code] { return name }
        guard let scalar = typed.unicodeScalars.first else { return "Key \(code)" }
        if functionKeys.contains(scalar.value) { return "F\(scalar.value - functionKeys.lowerBound + 1)" }
        let hidden = scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .privateUse
        return hidden ? "Key \(code)" : typed.uppercased()
    }

    /// A global shortcut takes the keys away from every app, so ⌘C or ⌘Q would stop working everywhere.
    static func problem(command: Bool, control: Bool, option: Bool, shift: Bool) -> String? {
        if !command && !control { return "Use Command or Control. Add Option or Shift if you like." }
        if command && !control && !option && !shift { return "Other apps use Command with one key. Add Control, Option or Shift." }
        return nil
    }
}
