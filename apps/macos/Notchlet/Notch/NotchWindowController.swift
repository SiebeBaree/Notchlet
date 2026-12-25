import AppKit
import SwiftUI

/// Pins the panel over the notch. The window is sized to the bare notch
/// while collapsed and grows to `panelSize` only while expanded: every
/// cursor move inside the window runs SwiftUI hover hit-testing, so the
/// window is never larger than what it draws.
final class NotchWindowController: NSWindowController {
    private let store: UsageStore
    private let history: UsageHistory
    private let updater: UpdateController
    private let scanner: SecretScanner
    private let alerts: UsageAlerts
    private let waits: AgentWaits
    private let placement: NotchPlacement
    private let shortcut: OpenShortcut
    private let year: YourYear
    private let share: (UsageHistory.Scope) -> Void
    private let panel = NotchPanel()
    private var notchSize = NotchGeometry.fallbackNotchSize
    private var displayNumber: CGDirectDisplayID?
    private var isExpanded = false
    private var isWaiting = false

    init(
        store: UsageStore,
        history: UsageHistory,
        updater: UpdateController,
        scanner: SecretScanner,
        alerts: UsageAlerts,
        waits: AgentWaits,
        placement: NotchPlacement,
        shortcut: OpenShortcut,
        year: YourYear,
        share: @escaping (UsageHistory.Scope) -> Void
    ) {
        self.store = store
        self.history = history
        self.updater = updater
        self.scanner = scanner
        self.alerts = alerts
        self.waits = waits
        self.placement = placement
        self.shortcut = shortcut
        self.year = year
        self.share = share

        super.init(window: panel)
        placement.didChange = { [weak self] in self?.reposition() }
        placement.isNotchShown = { [weak self] in
            guard let self else { return true }
            return !self.placement.hidesInFullScreen || panel.isOnActiveSpace
        }
        reposition()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static func notchSize(of screen: NSScreen) -> CGSize {
        let topInset = screen.safeAreaInsets.top
        guard topInset > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea
        else {
            return NotchGeometry.fallbackNotchSize
        }
        return CGSize(width: screen.frame.width - left.width - right.width, height: topInset)
    }

    private func makeRootView() -> NotchView {
        NotchView(
            store: store,
            history: history,
            updater: updater,
            scanner: scanner,
            alerts: alerts,
            waits: waits,
            placement: placement,
            shortcut: shortcut,
            year: year,
            notchSize: notchSize,
            resizePanel: { [weak self] expanded, waiting in self?.setPanelState(expanded: expanded, waiting: waiting) },
            share: share
        )
    }

    /// The view calls this before it grows and after it has shrunk, so the
    /// drawing always has room.
    private func setPanelState(expanded: Bool, waiting: Bool) {
        guard expanded != isExpanded || waiting != isWaiting else { return }
        isExpanded = expanded
        isWaiting = waiting
        reposition()
    }

    private var panelSize: CGSize {
        isExpanded
            ? NotchGeometry.panelSize
            : NotchGeometry.collapsedPanelSize(notchSize: notchSize, waiting: isWaiting)
    }

    /// Moving to another display can switch between a physical notch and the
    /// virtual fallback, and leaves the pointer behind, so the notch starts
    /// over there: collapsed, in a window of that size.
    @objc private func reposition() {
        guard let screen = placement.updateScreen() else { return }
        let currentNotchSize = Self.notchSize(of: screen)
        if panel.contentView == nil || currentNotchSize != notchSize || screen.displayNumber != displayNumber {
            notchSize = currentNotchSize
            displayNumber = screen.displayNumber
            isExpanded = false
            isWaiting = false
            store.setPanelOpen(false)
            shortcut.hold(false)
            let hostingView = NSHostingView(rootView: makeRootView())
            // The controller owns the frame, so the hosting view must not
            // publish an intrinsic size for AppKit to fit the window to.
            hostingView.sizingOptions = []
            panel.contentView = hostingView
        }
        panel.setHidesInFullScreen(placement.hidesInFullScreen)
        panel.setFrame(NotchGeometry.panelFrame(screenFrame: screen.frame, panelSize: panelSize), display: true)
    }
}
