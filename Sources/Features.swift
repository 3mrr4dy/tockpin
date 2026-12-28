import Foundation

/// Parts of the app that are built but not offered yet.
enum Features {
    /// Connecting ChatGPT or Claude. `TockpinAssistants` in Info.plist turns it on. While it's off the app
    /// opens no connection, reads no connection key and doesn't mention assistants (docs/ASSISTANTS.md).
    static let assistants = Bundle.main.object(forInfoDictionaryKey: "TockpinAssistants") as? Bool == true
}
