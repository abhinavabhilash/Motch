import AppKit

/// Borderless, transparent, non-activating NSPanel that floats above the menu bar
/// across all Spaces and over full-screen apps without ever stealing focus by accident.
final class IslandPanel: NSPanel {
    /// Set to true only when the user explicitly clicks inside the expanded island
    /// (later used for pasting into the shelf with ⌘V).
    var allowsKeyFocus: Bool = false

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // Sit right above the menu bar and full-screen menu bar, while leaving
        // system menus (NSMenu popups) above us so our menu bar dropdown stays visible.
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

        // Visible on all Spaces, over full-screen apps, and excluded from Cmd+Tab / Mission Control cycling.
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none

        // Click-through by default; IslandPanelController flips this dynamically
        // only when the cursor is inside the visible island shape.
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool {
        allowsKeyFocus
    }

    override var canBecomeMain: Bool {
        false
    }

    /// Prevent AppKit from pushing the panel down below the menu bar or notch safe area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
