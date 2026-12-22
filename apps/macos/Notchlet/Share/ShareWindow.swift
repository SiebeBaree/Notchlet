import AppKit
import SwiftUI

/// One window, reused across opens.
final class ShareWindowController: NSWindowController {
    /// Wide enough that the image previews at three quarters of its size.
    static let contentSize = CGSize(
        width: 1250,
        height: (ShareImage.size.height * 0.75 + 2 * ShareView.stagePadding).rounded(.up)
    )

    private let history: UsageHistory
    private let store: UsageStore
    private let placement: NotchPlacement
    private var model: ShareModel?

    init(history: UsageHistory, store: UsageStore, placement: NotchPlacement) {
        self.history = history
        self.store = store
        self.placement = placement
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Activating the app is needed because the notch panel never does.
    func show(scope: UsageHistory.Scope) {
        if let model, let window {
            model.scope = scope
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let model = ShareModel(history: history, store: store, scope: scope)
        self.model = model
        let window = ShareWindow(
            contentRect: CGRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Share usage"
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.12, alpha: 1)
        window.isReleasedWhenClosed = false
        window.onCopy = { [weak model] in model?.copy() }
        window.onSave = { [weak model, weak window] in
            guard let window else { return }
            model?.save(from: window)
        }
        let hosting = NSHostingView(rootView: ShareView(model: model))
        hosting.sizingOptions = []
        window.contentView = hosting
        self.window = window
        center(window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// On the notch's screen rather than wherever the cursor is.
    private func center(_ window: NSWindow) {
        guard let screen = placement.updateScreen() else { return }
        let frame = screen.visibleFrame
        let size = window.frame.size
        window.setFrameOrigin(CGPoint(
            x: (frame.midX - size.width / 2).rounded(),
            y: (frame.midY - size.height / 2).rounded()
        ))
    }
}

/// The app has no main menu to route key equivalents.
private final class ShareWindow: NSWindow {
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "c":
            onCopy?()
        case "s":
            onSave?()
        case "w":
            close()
        default:
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            close()
        } else {
            super.keyDown(with: event)
        }
    }
}
