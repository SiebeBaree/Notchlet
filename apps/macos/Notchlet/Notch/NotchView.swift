import SwiftUI

/// The collapsed notch shape shows nothing; hovering expands it into the
/// usage card, and the corner icons swap in the other panes. A
/// notification holds it open until it is dealt with. Only the notch shape
/// is drawn: the panel is non-opaque, so clicks in the transparent area go
/// to the window below.
struct NotchView: View {
    private enum Pane: Equatable {
        case usage
        case editor
        case history
        case secrets
        case alerts
        case releaseNotes
        case settings
        case year(YourYear.Stage)

        /// Not opened by hand but by something the notch has to say.
        var isNotification: Bool {
            switch self {
            case .alerts, .secrets, .releaseNotes, .year: true
            case .usage, .editor, .history, .settings: false
            }
        }

        var isYear: Bool {
            if case .year = self { true } else { false }
        }

        var isYearImage: Bool {
            if case .year(.finished) = self { true } else { false }
        }
    }

    let store: UsageStore
    let history: UsageHistory
    let updater: UpdateController
    let scanner: SecretScanner
    let alerts: UsageAlerts
    let waits: AgentWaits
    let placement: NotchPlacement
    let shortcut: OpenShortcut
    let year: YourYear
    let notchSize: CGSize
    /// Grows the window before the card expands or the wait line appears,
    /// and shrinks it once the collapse animation has ended.
    let resizePanel: (_ expanded: Bool, _ waiting: Bool) -> Void
    let share: (UsageHistory.Scope) -> Void

    @State private var isExpanded = false
    @State private var focusedProviderID: String?
    @State private var pane: Pane = .usage
    @AppStorage("historyScope") private var historyScope: UsageHistory.Scope = .all
    @State private var openedAt: Date?
    @State private var openDebounce: Task<Void, Never>?
    @State private var isHovering = false
    /// Mirrors `waits.lineKind` while collapsed so the change can animate,
    /// the window can shrink after it and the line fades in its own color.
    @State private var lineKind: AgentWait.Kind?
    /// The root's height as SwiftUI last laid it out, which lags the
    /// window by an update, and whether an expansion is waiting on it.
    @State private var rootHeight: CGFloat = 0
    @State private var expandsWhenRootGrows = false
    /// A gauge is being dragged in the editor.
    @State private var isDragging = false
    /// The most gauges the main view had since the notch opened: getting
    /// narrower would leave the pointer outside and close it.
    @State private var widestGauges = 0

    /// Open because someone wants it to be, not for a notification.
    private var isInUse: Bool { isHovering || isDragging || shortcut.isHoldingOpen }

    private var expandedWidth: CGFloat {
        if pane.isYearImage {
            return YearPane.imageWidth
        }
        return NotchGeometry.expandedWidth(
            notchSize: notchSize,
            gauges: max(widestGauges, UsagePane.gaugeCount(in: store))
        )
    }

    /// The notification the notch holds open until it is dealt with: Your
    /// 2026 first, then a usage alert, then leaked secrets, then what a new
    /// version changed. They wait for the show to end.
    private var notificationPane: Pane? {
        if year.isPlaying {
            return nil
        }
        if year.isInNotch {
            return .year(year.stage)
        }
        if alerts.current != nil {
            return .alerts
        }
        if !scanner.pending.isEmpty {
            return .secrets
        }
        if updater.releaseNotes != nil {
            return .releaseNotes
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            shape
                .onHover { hovering in
                    isHovering = hovering
                    if !hovering {
                        shortcut.hold(false)
                    }
                    if !isDragging {
                        hoverChanged(hovering)
                    }
                }
                .onChange(of: isDragging) { _, dragging in
                    if !dragging, !isHovering {
                        hoverChanged(false)
                    }
                }
                .onChange(of: shortcut.isHoldingOpen) { _, isOpen in
                    if !isHovering, !isDragging {
                        hoverChanged(isOpen)
                    }
                }
            Spacer(minLength: 0)
        }
        // The panel's full width whatever the window is: both window sizes
        // are centred on the notch, so an overflowing root keeps the shape
        // in place, while a root that follows the window would slide the
        // shape from the window's left edge whenever the resize and the
        // expansion land in one animated update.
        .frame(width: NotchGeometry.panelSize.width)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            rootHeight = height
            if expandsWhenRootGrows, height >= NotchGeometry.panelSize.height {
                expandsWhenRootGrows = false
                animateExpansion()
            }
        }
        .onChange(of: waits.lineKind, initial: true) { _, kind in
            if !isExpanded {
                setLine(kind)
            }
        }
        .onChange(of: year.isPlaying) { _, isPlaying in
            if isPlaying {
                close()
            }
        }
        .onChange(of: notificationPane, initial: true) { _, target in
            if let target {
                // Someone reading another pane is not interrupted; they see
                // it when they leave. The image is what they were watching for.
                if !isInUse || pane.isNotification || target.isYearImage {
                    showNotification(target)
                }
            } else if pane.isYear {
                close()
            } else {
                if pane.isNotification {
                    show(.usage)
                }
                if !isInUse {
                    setExpanded(false)
                }
            }
        }
    }

    /// Also under the pointer, for a button that is about closing it.
    private func close() {
        isHovering = false
        shortcut.hold(false)
        setExpanded(false)
        store.setPanelOpen(false)
        trackOpenClose(hovering: false)
    }

    private func hoverChanged(_ hovering: Bool) {
        guard !year.isPlaying else {
            shortcut.hold(false)
            return
        }
        if hovering {
            waits.markSeen()
        } else if let notificationPane {
            // Leaving hands the notch back to the notification.
            focusedProviderID = nil
            show(notificationPane)
        }
        setExpanded(hovering || notificationPane != nil)
        store.setPanelOpen(hovering)
        trackOpenClose(hovering: hovering)
    }

    /// Not through `setPanelOpen`: a notification is not the user looking
    /// at usage, so it never speeds up the polling.
    private func showNotification(_ target: Pane) {
        if isExpanded {
            show(target)
        } else {
            pane = target
            setExpanded(true)
        }
    }

    private var shape: some View {
        let growth = lineKind == nil ? 0 : NotchGeometry.waitInset
        let bottomRadius: CGFloat = isExpanded ? 20 : 10 + growth
        return ZStack(alignment: .top) {
            if isExpanded {
                // One layer that moves as a whole. Without this every label and
                // gauge in the view is moved and faded on its own each frame.
                expandedContent
                    .compositingGroup()
                    .geometryGroup()
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(width: (isExpanded ? expandedWidth : notchSize.width) + 2 * NotchGeometry
            .notchTopCornerRadius + 2 * growth)
        .frame(height: isExpanded ? nil : notchSize.height + growth, alignment: .top)
        .background(
            .black,
            in: NotchShape(
                topRadius: NotchGeometry.notchTopCornerRadius,
                bottomRadius: bottomRadius
            )
        )
        .overlay {
            if let lineKind {
                WaitOutline(
                    color: NSColor(lineKind.color),
                    topRadius: NotchGeometry.notchTopCornerRadius,
                    bottomRadius: bottomRadius,
                    inset: NotchGeometry.waitLineInset,
                    lineWidth: NotchGeometry.waitLineWidth
                )
                .transition(.opacity)
            }
        }
        .onChange(of: UsagePane.gaugeCount(in: store)) { _, gauges in
            if isExpanded {
                widestGauges = max(widestGauges, gauges)
            }
        }
        // A row leaves when its terminal comes to the front, which no click
        // in here animates.
        .animation(.spring(duration: 0.3, bounce: 0.1), value: waits.waits.count)
    }

    /// The window is resized around the animation the way `setExpanded`
    /// does.
    private func setLine(_ kind: AgentWait.Kind?) {
        guard kind != lineKind else { return }
        if kind != nil {
            resizePanel(false, true)
        }
        withAnimation(.spring(duration: 0.35, bounce: 0.15), completionCriteria: .removed) {
            lineKind = kind
        } completion: {
            if lineKind == nil, !isExpanded {
                resizePanel(false, false)
            }
        }
    }

    /// The window grows before the card appears and shrinks only once the
    /// collapse has settled; a hover that returns mid-collapse keeps it.
    /// The card waits for the root to be laid out at the grown window:
    /// SwiftUI takes the new size an update late, and until then the old
    /// layout sits at the bottom-left of the grown view, so an expansion
    /// started in the same update as that catch-up slides the card in from
    /// the corner instead of growing it out of the notch.
    private func setExpanded(_ expanded: Bool) {
        let isOpening = isExpanded || expandsWhenRootGrows
        guard expanded != isOpening else { return }
        expandsWhenRootGrows = false
        if expanded {
            resizePanel(true, false)
            if rootHeight >= NotchGeometry.panelSize.height {
                animateExpansion()
            } else {
                expandsWhenRootGrows = true
            }
            return
        }
        withAnimation(.spring(duration: 0.35, bounce: 0.15), completionCriteria: .removed) {
            isExpanded = false
            // A wait that arrived while the card was open shows on the
            // way back down.
            lineKind = waits.lineKind
            focusedProviderID = nil
            pane = .usage
            widestGauges = 0
        } completion: {
            if !isExpanded {
                resizePanel(false, lineKind != nil)
            }
        }
    }

    private func animateExpansion() {
        withAnimation(.spring(duration: 0.35, bounce: 0.15)) {
            isExpanded = true
            lineKind = nil
            widestGauges = UsagePane.gaugeCount(in: store)
        }
    }

    /// The 250ms debounce keeps accidental hover grazes out of the numbers.
    private func trackOpenClose(hovering: Bool) {
        if hovering {
            openDebounce = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                openedAt = .now
                Analytics.capture(.notchOpened)
            }
        } else {
            openDebounce?.cancel()
            if let openedAt {
                Analytics.capture(.notchClosed(openSeconds: Date.now.timeIntervalSince(openedAt)))
                self.openedAt = nil
            }
        }
    }

    /// Either side of everything under the cutout.
    private static let inset: CGFloat = 20

    @ViewBuilder
    private var expandedContent: some View {
        if case let .year(stage) = pane {
            YearPane(year: year, stage: stage, notchHeight: notchSize.height)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Leave room for the physical notch cutout.
            Spacer().frame(height: notchSize.height)

            switch pane {
            case .settings:
                NotchSettingsView(
                    store: store, history: history, updater: updater, scanner: scanner, alerts: alerts, waits: waits,
                    placement: placement, shortcut: shortcut, year: year,
                    editMainView: { show(.editor) }
                )
            case .secrets:
                SecretsPane(scanner: scanner)
            case .alerts:
                AlertsPane(alerts: alerts, store: store)
            case .releaseNotes:
                ReleaseNotesPane(updater: updater)
            case .history:
                HistoryPane(
                    history: history, year: year,
                    scope: Binding(get: { resolvedScope }, set: { historyScope = $0 })
                )
            case .usage:
                WaitList(waits: waits, store: store)
                UsagePane(
                    store: store, focusedProviderID: $focusedProviderID, width: expandedWidth - 2 * Self.inset,
                    showHistory: showHistory
                )
            case .editor:
                MainViewEditor(store: store, isDragging: $isDragging) { show(.usage) }
            case .year:
                EmptyView()
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) { cornerHeader }
        .overlay(alignment: .topTrailing) { cornerIcons }
    }

    /// The strip left of the cutout says how old the numbers are, and has
    /// the way into the editor. A lone provider's name sits there with its
    /// age under it, since the pane leaves the name out; several providers
    /// get the refresh button and the oldest age, which the full icon row on
    /// the right has no room for. During an outage the age makes way.
    private var cornerHeader: some View {
        Group {
            if pane == .editor {
                Text("Main view")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            } else if pane == .usage {
                HStack(spacing: 6) {
                    let outage = UsagePane.outage(in: store)
                    if let solo = UsagePane.soloGroup(in: store) {
                        soloHeader(solo, outage: outage?.url)
                    } else if !UsagePane.shownEntries(in: store).isEmpty {
                        UsageRefreshButton(store: store, showsAge: outage == nil)
                        if let outage {
                            OutageLink(title: "\(outage.name) is down", url: outage.url)
                        }
                    }
                    // Nothing to pick from with a single limit.
                    if outage == nil,
                       UsagePane.shownEntries(in: store).flatMap({ $0.snapshot?.windows ?? [] }).count > 1
                    {
                        NotchIconButton(systemName: "slider.horizontal.3") { show(.editor) }
                    }
                }
            }
        }
        .frame(
            maxWidth: (expandedWidth - notchSize.width) / 2 + NotchGeometry.notchTopCornerRadius - 26,
            alignment: .leading
        )
        .frame(height: notchSize.height)
        .padding(.leading, Self.inset)
    }

    private func soloHeader(_ group: ProviderGroup, outage: URL?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BrandRow(
                name: group.entries.count > 1 ? group.name : group.entries.first?.provider.name ?? group.name,
                logoAssetName: group.logoAssetName
            )
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            Group {
                if let outage {
                    OutageLink(title: "is down", url: outage)
                } else if let fetchedAt = group.entries.compactMap(\.snapshot?.fetchedAt).min() {
                    FetchAge(fetchedAt: fetchedAt)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            // Under the name, past the logo and its gap.
            .padding(.leading, 20)
        }
        .contentShape(.rect)
        .onTapGesture {
            if let id = group.entries.first?.id {
                showHistory(for: id)
            }
        }
    }

    /// The key's slot holds a spinner while a scan runs and the key only
    /// while a leaked secret waits; the update icon only exists while an
    /// update does, and the refresh button only beside a lone provider's
    /// numbers; with several it moves to the left strip.
    private var cornerIcons: some View {
        HStack(spacing: 6) {
            if scanner.isScanning {
                Button {
                    toggle(.secrets)
                } label: {
                    ProgressView()
                        .controlSize(.mini)
                        .colorScheme(.dark)
                        .frame(width: 18, height: 18)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(SecretsPane.statusText(.scanning) ?? "")
            } else if !scanner.pending.isEmpty {
                NotchIconButton(systemName: "key.fill", isActive: pane == .secrets, tint: NotchPalette.amber) {
                    toggle(.secrets)
                }
            }
            if let version = updater.availableUpdateVersion {
                NotchIconButton(systemName: "arrow.down.circle.fill", tint: NotchPalette.blue) {
                    updater.installAvailableUpdate()
                }
                .help("Update to \(version)")
            }
            if pane == .usage, UsagePane.soloGroup(in: store) != nil {
                UsageRefreshButton(store: store)
            }
            NotchIconButton(systemName: "square.and.arrow.up") {
                share(pane == .history ? resolvedScope : .all)
            }
            .disabled(history.providersWithHistory.isEmpty)
            .opacity(history.providersWithHistory.isEmpty ? 0.4 : 1)
            NotchIconButton(systemName: "chart.bar.fill", isActive: pane == .history) {
                toggle(.history)
            }
            NotchIconButton(systemName: "gearshape.fill", isActive: pane == .settings) {
                toggle(.settings)
            }
        }
        .frame(height: notchSize.height)
        .padding(.trailing, 14)
    }

    /// All when the remembered provider no longer has history: a scope with
    /// no data and no chips to leave it would be a dead end.
    private var resolvedScope: UsageHistory.Scope {
        if case let .provider(id) = historyScope, !history.providersWithHistory.contains(where: { $0.id == id }) {
            return .all
        }
        return historyScope
    }

    private func toggle(_ target: Pane) {
        show(pane == target ? .usage : target)
    }

    private func showHistory(for providerID: String) {
        historyScope = .provider(providerID)
        show(.history)
    }

    private func show(_ target: Pane) {
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            pane = target
        }
        switch target {
        case .settings:
            Analytics.capture(.settingsOpened)
        case .history:
            history.ingestIfStale()
            Analytics.capture(.historyOpened(scope: resolvedScope.rawValue))
        case .usage, .editor, .secrets, .alerts, .releaseNotes, .year:
            break
        }
    }
}
