import AppKit
import Carbon

struct GlobalShortcut: Codable, Equatable {
    let code: UInt32
    let flags: UInt32
    let label: String
    func matches(_ other: Self) -> Bool { code == other.code && flags == other.flags }
}

/// Owns the global hot keys and the recorder. TimerState holds what Settings displays.
@MainActor final class ShortcutCenter {
    private static let ids = 0...7
    private let s: TimerState
    private let pressed: (Int) -> Void
    private var hotkeys: [Int: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    private var recorder: Any?

    init(state: TimerState, pressed: @escaping (Int) -> Void) {
        s = state
        self.pressed = pressed
    }

    func register() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let ptr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, ref in
            guard let event, let ref else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let r = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard r == noErr else { return r }
            let owner = Unmanaged<ShortcutCenter>.fromOpaque(ref).takeUnretainedValue()
            let id = Int(key.id)
            Task { @MainActor in owner.hotkeyPressed(id) }
            return noErr
        }, 1, &spec, ptr, &handler)
        guard status == noErr else { s.error = "Global shortcuts could not be registered."; return }
        if let data = s.prefs.data(forKey: "customShortcuts"),
           let stored = try? JSONDecoder().decode([Int: GlobalShortcut].self, from: data) {
            s.recordedShortcuts = stored.filter { Self.ids.contains($0.key) }
        }
        for id in Self.ids {
            if let ref = hotkey(binding(id), id: id) { hotkeys[id] = ref }
            else { s.shortcutNote = "A shortcut is already in use. Choose a different combination." }
        }
    }

    /// Tockpin's own shortcuts never reach the recorder as key presses, so the recording ends here instead.
    private func hotkeyPressed(_ id: Int) {
        guard let recording = s.recordingShortcut else { return pressed(id) }
        stopRecording()
        if recording != id { s.shortcutNote = "That shortcut is already assigned in Tockpin." }
    }

    func unregister() {
        for hotkey in hotkeys.values { UnregisterEventHotKey(hotkey) }
        hotkeys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    func binding(_ id: Int) -> GlobalShortcut { s.recordedShortcuts[id] ?? defaultBinding(id) }

    private func defaultBinding(_ id: Int) -> GlobalShortcut {
        let codes = [kVK_Space, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_H, kVK_ANSI_Comma, kVK_Delete]
        let keys = ["Space", "1", "2", "3", "4", "H", ",", "⌫"]
        return GlobalShortcut(code: UInt32(codes[id]), flags: UInt32(controlKey | optionKey), label: "⌃⌥" + keys[id])
    }

    private func hotkey(_ binding: GlobalShortcut, id: Int) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(binding.code, binding.flags, EventHotKeyID(signature: 0x44544D50, id: UInt32(id)),
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr ? ref : nil
    }

    private func replace(_ binding: GlobalShortcut, id: Int, reset: Bool = false) {
        if Self.ids.contains(where: { $0 != id && self.binding($0).matches(binding) }) {
            s.shortcutNote = "That shortcut is already assigned in Tockpin."
            return
        }
        let previous = self.binding(id)
        if let ref = hotkeys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        guard let new = hotkey(binding, id: id) else {
            hotkeys[id] = hotkey(previous, id: id)
            s.shortcutNote = "macOS couldn’t register that shortcut. Try a combination that isn’t already in use."
            return
        }
        hotkeys[id] = new
        if reset { s.recordedShortcuts.removeValue(forKey: id) }
        else { s.recordedShortcuts[id] = binding }
        s.prefs.set(try? JSONEncoder().encode(s.recordedShortcuts), forKey: "customShortcuts")
        s.shortcutNote = nil
    }

    func reset(_ id: Int) {
        stopRecording()
        replace(defaultBinding(id), id: id, reset: true)
    }

    func stopRecording() {
        if let recorder { NSEvent.removeMonitor(recorder) }
        recorder = nil
        s.recordingShortcut = nil
    }

    /// Takes the next key combination pressed in `window`.
    func record(_ id: Int, in window: NSWindow?) {
        stopRecording()
        s.recordingShortcut = id
        s.shortcutNote = nil
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.s.recordingShortcut == id, event.window === window else { return false }
                if event.keyCode == UInt16(kVK_Escape) { self.stopRecording(); return true }
                let flags = event.modifierFlags
                if let problem = ShortcutKeys.problem(command: flags.contains(.command), control: flags.contains(.control),
                                                      option: flags.contains(.option), shift: flags.contains(.shift)) {
                    self.s.shortcutNote = problem
                    return true
                }
                self.stopRecording()
                self.replace(Self.binding(from: event), id: id)
                return true
            }
            return handled ? nil : event
        }
    }

    private static func binding(from event: NSEvent) -> GlobalShortcut {
        let flags = event.modifierFlags
        let parts: [(NSEvent.ModifierFlags, Int, String)] = [(.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
        var mask: UInt32 = 0
        var label = ""
        for (flag, value, symbol) in parts where flags.contains(flag) { mask |= UInt32(value); label += symbol }
        let key = ShortcutKeys.name(code: Int(event.keyCode), typed: event.characters(byApplyingModifiers: []) ?? "")
        return GlobalShortcut(code: UInt32(event.keyCode), flags: mask, label: label + key)
    }
}
