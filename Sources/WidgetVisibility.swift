import Foundation

enum TransientSavePreview {
    static let visibleTime: TimeInterval = 0.60

    static func mayPreviewShortcut(visible: Bool, pinned: Bool, editorOpen: Bool,
                                   menuOpen: Bool, transitionInProgress: Bool) -> Bool {
        shouldDismiss(visible: visible, pinned: pinned, editorOpen: editorOpen, menuOpen: menuOpen)
            && !transitionInProgress
    }

    static func shouldDismiss(visible: Bool, pinned: Bool, editorOpen: Bool, menuOpen: Bool) -> Bool {
        visible && !pinned && !editorOpen && !menuOpen
    }
}

/// Visibility is independent of deadlines and of the status item's presence.
struct EntryVisibility: Equatable {
    var pinned: Bool
    var hasEntries: Bool
    var editorInUse: Bool
    var hasDraft: Bool
    var pointerInside: Bool
    var alertVisible: Bool

    var mayIdleHide: Bool { !pinned && !hasEntries && !editorInUse && !hasDraft && !pointerInside && !alertVisible }
    var mayHideEmptyTray: Bool { !pinned && !hasEntries && !editorInUse && !hasDraft }
}
