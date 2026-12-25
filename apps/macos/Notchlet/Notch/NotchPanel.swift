import AppKit

/// Floats over the menu bar and stays put across spaces and, unless
/// settings say otherwise, full-screen apps.
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Over the show, which covers the menu bar.
        level = .init(NSWindow.Level.statusBar.rawValue + 1)
        isMovable = false
        isReleasedWhenClosed = false
    }

    func setHidesInFullScreen(_ hides: Bool) {
        collectionBehavior = hides
            ? [.canJoinAllSpaces, .stationary]
            : [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
    }

    /// Key is required: a mouse-down on the settings switches in a window
    /// that refuses key status collapses the panel instead of toggling.
    override var canBecomeKey: Bool { true }
}
