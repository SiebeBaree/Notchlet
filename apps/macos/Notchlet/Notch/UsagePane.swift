import SwiftUI

/// A provider and every account of it that is on. Accounts of one CLI sit
/// next to each other in the store, in settings order.
struct ProviderGroup: Identifiable {
    /// One gauge of the main view.
    struct Gauge: Identifiable {
        let entry: UsageStore.Entry
        /// Nil when the provider has no numbers.
        let window: UsageWindow?

        var id: MainViewLayout.Slot { .init(providerID: entry.id, windowID: window?.id) }
    }

    let kind: String
    /// The kind's own name ("Claude"), not an account's.
    let name: String
    let logoAssetName: String
    let entries: [UsageStore.Entry]
    var gauges: [Gauge] = []

    var id: String { kind }
}

/// The main view: the gauges someone picked, grouped per provider, with
/// every limit of the hovered one unfolded below. A lone provider shows its
/// limits with their reset times right away. A provider that is on but has
/// no window to draw keeps its place and says why: still fetching, signed
/// out, rate limited, a plan without limits.
struct UsagePane: View {
    let store: UsageStore
    @Binding var focusedProviderID: String?
    /// Inside the notch's padding.
    let width: CGFloat
    let showHistory: (String) -> Void

    /// The provider shown when exactly one is on. `NotchView` puts its name
    /// beside the notch cutout, so the pane itself leaves the name out.
    static func soloGroup(in store: UsageStore) -> ProviderGroup? {
        let groups = shownGroups(in: store)
        return groups.count == 1 ? groups.first : nil
    }

    static func shownEntries(in store: UsageStore) -> [UsageStore.Entry] {
        store.entries.filter { store.isEnabled($0.id) }
    }

    static func shownGroups(in store: UsageStore) -> [ProviderGroup] {
        store.enabledKinds.compactMap { group(of: $0, in: store) }
    }

    private static func group(of kind: String, in store: UsageStore) -> ProviderGroup? {
        guard let first = store.entries.first(where: { $0.provider.kind == kind }) else { return nil }
        return ProviderGroup(
            kind: kind,
            name: first.provider.name,
            logoAssetName: first.provider.logoAssetName,
            entries: shownEntries(in: store).filter { $0.provider.kind == kind }
        )
    }

    /// In the main view's own order, with the gauges picked for each.
    private static func mainGroups(in store: UsageStore) -> [ProviderGroup] {
        let gauges = store.mainViewSlots.compactMap { slot in
            store.entries.first { $0.id == slot.providerID }.map { entry in
                ProviderGroup.Gauge(entry: entry, window: entry.snapshot?.windows.first { $0.id == slot.windowID })
            }
        }
        var kinds: Set<String> = []
        return gauges.map(\.entry.provider.kind).filter { kinds.insert($0).inserted }.compactMap { kind in
            var group = group(of: kind, in: store)
            group?.gauges = gauges.filter { $0.entry.provider.kind == kind }
            return group
        }
    }

    /// The first provider whose status page reports an outage.
    static func outage(in store: UsageStore) -> (name: String, url: URL)? {
        shownGroups(in: store).lazy.compactMap { group in
            group.entries.first { $0.state == .down }?.provider.statusPage.map { (group.name, $0.url) }
        }.first
    }

    /// How many gauges sit side by side, which is what the notch grows with.
    /// The accounts of a lone provider stand in rows until someone picks.
    static func gaugeCount(in store: UsageStore) -> Int {
        soloGroup(in: store) != nil && store.showsDefaultMainView ? 1 : store.mainViewSlots.count
    }

    /// One name per kind: a second Claude account is not something to
    /// install.
    private static func installableNames(in store: UsageStore) -> [String] {
        var kinds: Set<String> = []
        return store.entries.filter { kinds.insert($0.provider.kind).inserted }
            .map(\.provider.name)
    }

    var body: some View {
        content
        footer
    }

    @ViewBuilder
    private var content: some View {
        let solo = Self.soloGroup(in: store)
        let groups = Self.mainGroups(in: store)
        if groups.isEmpty {
            Text(UsageCopy.noProviderText(names: Self.installableNames(in: store)))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        } else if let solo, store.showsDefaultMainView {
            detail(for: solo, ringDiameter: 62)
        } else {
            let gauges = groups.map(\.gauges.count).reduce(0, +)
            HStack(alignment: .top, spacing: 0) {
                ForEach(groups) { group in
                    GroupSummary(
                        group: group,
                        showsName: solo == nil,
                        diameter: gauges < 5 ? 62 : gauges < 7 ? 50 : 44,
                        isFocused: focusedProviderID == group.id,
                        isDimmed: focusedProviderID != nil && focusedProviderID != group.id,
                        showHistory: showHistory
                    )
                    .frame(width: width * CGFloat(group.gauges.count) / CGFloat(gauges))
                    .overlay(alignment: .leading) {
                        // One gauge each needs no telling apart.
                        if gauges > groups.count, group.id != groups.first?.id {
                            Rectangle().fill(NotchPalette.rule).frame(width: 1)
                        }
                    }
                    .onHover { hovering in
                        guard hovering else { return }
                        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                            focusedProviderID = group.id
                        }
                    }
                }
            }
            if let focused = groups.first(where: { $0.id == focusedProviderID }) {
                NotchRule()
                detail(for: focused, ringDiameter: 48)
            }
        }
    }

    /// A lone account's windows, or the full reason there are none; several
    /// accounts get a row each.
    @ViewBuilder
    private func detail(for group: ProviderGroup, ringDiameter: CGFloat) -> some View {
        if group.entries.count > 1 {
            AccountGrid(entries: group.entries, showHistory: showHistory)
        } else if let entry = group.entries.first {
            Group {
                if let windows = entry.snapshot?.windows, !windows.isEmpty {
                    WindowRow(windows: windows, ringDiameter: ringDiameter)
                } else {
                    HStack(spacing: 14) {
                        PendingRing(state: entry.state, diameter: ringDiameter)
                        Text(entry.pendingStatus.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(entry.hasProblem ? NotchPalette.amber : .white.opacity(0.85))
                        Spacer(minLength: 0)
                    }
                }
            }
            .opacity(entry.staleOpacity)
            .contentShape(.rect)
            .onTapGesture { showHistory(entry.id) }
        }
    }

    /// Only a rate limit earns a line under numbers it has frozen; the
    /// refresh button carries everything else. A provider without numbers
    /// says so in its own column.
    @ViewBuilder
    private var footer: some View {
        let limited = Self.shownEntries(in: store)
            .filter { $0.snapshot != nil && $0.state == .rateLimited }
            .compactMap { entry in entry.schedule.retryAt.map { (name: entry.provider.name, retryAt: $0) } }
            .min { $0.retryAt < $1.retryAt }
        if let limited {
            Text(UsageCopy.rateLimitText(providerName: limited.name, retryAt: limited.retryAt))
                .font(.system(size: 10))
                .foregroundStyle(NotchPalette.amber)
        }
    }
}

/// Fetches every shown provider, and turns into a spinner while any of
/// them fetches, whoever started it. Amber means a provider shows numbers
/// it could not refresh, so stale numbers never pass as live. `showsAge`
/// adds how old the oldest numbers are, for the ear beside the cutout.
struct UsageRefreshButton: View {
    let store: UsageStore
    var showsAge = false

    @State private var isSpinning = false
    @State private var isHovering = false

    private var shown: [UsageStore.Entry] {
        UsagePane.shownEntries(in: store)
    }

    private var isFetching: Bool {
        shown.contains { store.fetchingIDs.contains($0.id) }
    }

    var body: some View {
        let withNumbers = shown.filter { $0.snapshot != nil }
        let isStale = withNumbers.contains { $0.state != .ok }
        // `NotchIconButton`'s opacities, so it reads as one of the icons.
        let tint = isStale ? NotchPalette.amber : .white
        Button(action: refresh) {
            HStack(spacing: 4) {
                Group {
                    if isSpinning {
                        ProgressView()
                            .controlSize(.mini)
                            .colorScheme(.dark)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tint.opacity(isHovering ? 0.85 : isStale ? 0.7 : 0.35))
                    }
                }
                .frame(width: 18, height: 18)
                if showsAge, let oldest = withNumbers.compactMap(\.snapshot?.fetchedAt).min() {
                    FetchAge(fetchedAt: oldest)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(isHovering ? 0.85 : 0.4))
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        // Held a moment past the fetch, so a quick one reads as a spin
        // rather than a flicker.
        .task(id: isFetching) {
            if isFetching {
                isSpinning = true
                return
            }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled {
                isSpinning = false
            }
        }
    }

    private func refresh() {
        isSpinning = true
        store.refreshShownNow()
        // A click with nothing due still shows it was heard.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !isFetching {
                isSpinning = false
            }
        }
    }
}

/// "Claude is down" where the age of its numbers would be. A click opens the
/// provider's status page.
struct OutageLink: View {
    let title: String
    let url: URL

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(NotchPalette.amber)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// "4m ago", kept current while the notch is open; the view only exists
/// then, so the timeline costs nothing while closed.
struct FetchAge: View {
    let fetchedAt: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(UsageCopy.fetchAgeText(fetchedAt: fetchedAt, now: context.date))
        }
    }
}

extension UsageStore.Entry {
    fileprivate var pendingStatus: (title: String, detail: String) {
        UsageCopy.pendingStatus(state: state, signInHint: provider.signInHint, retryAt: schedule.retryAt)
    }

    /// Fetching and a plan without limits are not problems.
    fileprivate var hasProblem: Bool {
        state != nil && state != .ok
    }

    /// During an outage the numbers stay, but cannot be trusted.
    fileprivate var staleOpacity: Double {
        state == .down ? 0.45 : 1
    }

    /// "work" under its gauge; a provider that is not an account keeps its
    /// own name.
    var accountName: String {
        provider.account?.name ?? provider.name
    }
}

/// A provider's name over the gauges picked for it. One without numbers
/// shows the pending ring with the short reason.
private struct GroupSummary: View {
    let group: ProviderGroup
    /// Off for a lone provider, whose name is beside the cutout.
    let showsName: Bool
    let diameter: CGFloat
    let isFocused: Bool
    let isDimmed: Bool
    let showHistory: (String) -> Void

    var body: some View {
        let isAccounts = group.entries.count > 1
        let labels = Set(group.gauges.compactMap(\.window?.label))
        // The limit's name shows once when every account leads with the same
        // one.
        let sharedLabel = isAccounts && labels.count == 1 ? labels.first : nil
        VStack(spacing: 6) {
            if showsName {
                BrandRow(name: group.name, logoAssetName: group.logoAssetName)
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(group.gauges) { gauge in
                    VStack(spacing: 6) {
                        ring(gauge)
                        VStack(spacing: 1) {
                            if isAccounts {
                                account(gauge, showsLimit: sharedLabel == nil)
                            } else {
                                limit(gauge)
                            }
                        }
                        .font(.system(size: 10.5))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, 2)
                    }
                    .frame(maxWidth: .infinity)
                    .opacity(gauge.entry.staleOpacity)
                    .contentShape(.rect)
                    .onTapGesture { showHistory(gauge.entry.id) }
                }
            }
            if let sharedLabel {
                Text(sharedLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, group.gauges.count > 1 ? 4 : 12)
        .background(
            isFocused ? .white.opacity(0.08) : .clear,
            in: .rect(cornerRadius: 12)
        )
        .padding(.horizontal, group.gauges.count > 1 ? 4 : 0)
        .opacity(isDimmed ? 0.55 : 1)
    }

    @ViewBuilder
    private func ring(_ gauge: ProviderGroup.Gauge) -> some View {
        if let window = gauge.window {
            UsageRing(
                remainingFraction: window.remainingFraction,
                expectedRemainingFraction: window.expectedRemainingFraction(),
                color: NotchPalette.pace(BurnProjection.project(window)?.verdict),
                diameter: diameter
            )
        } else {
            PendingRing(state: gauge.entry.state, diameter: diameter)
        }
    }

    @ViewBuilder
    private func limit(_ gauge: ProviderGroup.Gauge) -> some View {
        if let window = gauge.window {
            let projection = BurnProjection.project(window)
            Text(window.label)
                .foregroundStyle(.white.opacity(0.55))
            if let pace = UsageCopy.paceText(projection: projection, resetsAt: window.resetsAt) {
                Text(pace)
                    .foregroundStyle(NotchPalette.pace(projection?.verdict))
            }
        } else {
            Text(gauge.entry.pendingStatus.title)
                .foregroundStyle(gauge.entry.hasProblem ? NotchPalette.amber : .white.opacity(0.55))
        }
    }

    @ViewBuilder
    private func account(_ gauge: ProviderGroup.Gauge, showsLimit: Bool) -> some View {
        Text(gauge.entry.accountName)
            .foregroundStyle(gauge.entry.hasProblem ? NotchPalette.amber : .white.opacity(0.55))
        if showsLimit, let window = gauge.window {
            Text(window.label)
                .foregroundStyle(.white.opacity(0.4))
        }
    }
}

/// A row per account and a column per limit, for a provider with several
/// accounts. A limit one account's plan lacks stays empty in its row.
private struct AccountGrid: View {
    let entries: [UsageStore.Entry]
    let showHistory: (String) -> Void

    var body: some View {
        let labels = entries.flatMap { $0.snapshot?.windows.map(\.label) ?? [] }
            .reduce(into: [String]()) { labels, label in
                if !labels.contains(label) {
                    labels.append(label)
                }
            }
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                ForEach(labels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            ForEach(entries) { entry in
                GridRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.accountName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        if let plan = entry.snapshot?.plan?.shortName {
                            Text(plan)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    .lineLimit(1)
                    if let windows = entry.snapshot?.windows, !windows.isEmpty {
                        ForEach(labels, id: \.self) { label in
                            if let window = windows.first(where: { $0.label == label }) {
                                AccountCell(window: window)
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    } else {
                        Text(entry.pendingStatus.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(entry.hasProblem ? NotchPalette.amber : .white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                            .gridCellColumns(max(labels.count, 1))
                    }
                }
                .opacity(entry.staleOpacity)
                .contentShape(.rect)
                .onTapGesture { showHistory(entry.id) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small gauge with what is left and the pace beside it, too small for
/// the number inside.
private struct AccountCell: View {
    let window: UsageWindow

    var body: some View {
        let projection = BurnProjection.project(window)
        HStack(spacing: 8) {
            UsageRing(
                remainingFraction: window.remainingFraction,
                expectedRemainingFraction: window.expectedRemainingFraction(),
                color: NotchPalette.pace(projection?.verdict),
                diameter: 26,
                showsNumber: false
            )
            VStack(alignment: .leading, spacing: 0) {
                Text("\(Int((window.remainingFraction * 100).rounded()))% left")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                if let pace = UsageCopy.paceText(projection: projection, resetsAt: window.resetsAt) {
                    Text(pace)
                        .font(.system(size: 10.5))
                        .foregroundStyle(NotchPalette.pace(projection?.verdict))
                }
            }
            .lineLimit(1)
        }
    }
}

/// The gauge's track with a glyph where the number would be, so a column
/// without data lines up with the ones that have it.
private struct PendingRing: View {
    let state: UsageStore.ProviderState?
    let diameter: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.17), lineWidth: diameter / 12)
            Image(systemName: glyph)
                .font(.system(size: diameter * 0.26, weight: .semibold))
                .foregroundStyle(state == nil || state == .ok ? .white.opacity(0.55) : NotchPalette.amber)
        }
        .frame(width: diameter, height: diameter)
    }

    private var glyph: String {
        switch state {
        case nil: "ellipsis"
        case .ok: "infinity"
        case .rateLimited: "clock"
        case .notAvailable, .error, .down: "exclamationmark"
        }
    }
}

private struct WindowRow: View {
    let windows: [UsageWindow]
    let ringDiameter: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(windows) { window in
                WindowColumn(window: window, ringDiameter: ringDiameter)
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

private struct WindowColumn: View {
    let window: UsageWindow
    let ringDiameter: CGFloat

    var body: some View {
        let projection = BurnProjection.project(window)
        VStack(spacing: 6) {
            Text(window.label)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
            UsageRing(
                remainingFraction: window.remainingFraction,
                expectedRemainingFraction: window.expectedRemainingFraction(),
                color: NotchPalette.pace(projection?.verdict),
                diameter: ringDiameter
            )
            VStack(spacing: 1) {
                if let reset = UsageCopy.resetText(for: window.resetsAt) {
                    Text(reset)
                        .foregroundStyle(.white.opacity(0.55))
                }
                if let pace = UsageCopy.paceText(projection: projection, resetsAt: window.resetsAt) {
                    Text(pace)
                        .foregroundStyle(NotchPalette.pace(projection?.verdict))
                }
            }
            .font(.system(size: 10.5))
        }
    }
}
