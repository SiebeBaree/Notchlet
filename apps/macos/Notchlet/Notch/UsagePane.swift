import SwiftUI

/// One column of the notch: a provider and every account of it that is
/// on. Accounts of one CLI sit next to each other in the store, in
/// settings order.
struct ProviderGroup: Identifiable {
    let kind: String
    /// The kind's own name ("Claude"), not an account's.
    let name: String
    let logoAssetName: String
    let entries: [UsageStore.Entry]

    var id: String { kind }
}

/// One provider's full breakdown, or a summary column per provider with
/// the hovered one unfolded below. A provider with several accounts shows a
/// small gauge per account in its column and a row per account unfolded. A
/// provider that is on but has no window to draw keeps its place and says
/// why: still fetching, signed out, rate limited, a plan without limits.
struct UsagePane: View {
    let store: UsageStore
    @Binding var focusedProviderID: String?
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
        let shown = shownEntries(in: store)
        return store.enabledKinds.compactMap { kind in
            guard let first = store.entries.first(where: { $0.provider.kind == kind }) else { return nil }
            return ProviderGroup(
                kind: kind,
                name: first.provider.name,
                logoAssetName: first.provider.logoAssetName,
                entries: shown.filter { $0.provider.kind == kind }
            )
        }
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
        let groups = Self.shownGroups(in: store)
        if groups.isEmpty {
            Text(UsageCopy.noProviderText(names: Self.installableNames(in: store)))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))
        } else if groups.count == 1, let group = groups.first {
            detail(for: group, ringDiameter: 62)
        } else {
            HStack(alignment: .top, spacing: 0) {
                ForEach(groups) { group in
                    GroupSummary(
                        group: group,
                        isFocused: focusedProviderID == group.id,
                        isDimmed: focusedProviderID != nil && focusedProviderID != group.id,
                        showHistory: showHistory
                    )
                    .frame(maxWidth: .infinity)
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

private extension UsageStore.Entry {
    var pendingStatus: (title: String, detail: String) {
        UsageCopy.pendingStatus(state: state, signInHint: provider.signInHint, retryAt: schedule.retryAt)
    }

    /// Fetching and a plan without limits are not problems.
    var hasProblem: Bool {
        state != nil && state != .ok
    }

    /// "work" under its gauge; a provider that is not an account keeps its
    /// own name.
    var accountName: String {
        provider.account?.name ?? provider.name
    }
}

/// The primary window's gauge, label and pace, or the pending ring with
/// the short reason. Several accounts share the column as smaller gauges,
/// each named underneath.
private struct GroupSummary: View {
    let group: ProviderGroup
    let isFocused: Bool
    let isDimmed: Bool
    let showHistory: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            BrandRow(name: group.name, logoAssetName: group.logoAssetName)
            if group.entries.count > 1 {
                accounts
            } else if let entry = group.entries.first {
                single(entry)
                    .contentShape(.rect)
                    .onTapGesture { showHistory(entry.id) }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(
            isFocused ? .white.opacity(0.08) : .clear,
            in: .rect(cornerRadius: 12)
        )
        .opacity(isDimmed ? 0.55 : 1)
    }

    private func single(_ entry: UsageStore.Entry) -> some View {
        VStack(spacing: 6) {
            if let window = entry.snapshot?.primaryWindow {
                let projection = BurnProjection.project(window)
                UsageRing(
                    remainingFraction: window.remainingFraction,
                    expectedRemainingFraction: window.expectedRemainingFraction(),
                    color: NotchPalette.pace(projection?.verdict),
                    diameter: 62
                )
                VStack(spacing: 1) {
                    Text(window.label)
                        .foregroundStyle(.white.opacity(0.55))
                    if let pace = UsageCopy.paceText(projection: projection, resetsAt: window.resetsAt) {
                        Text(pace)
                            .foregroundStyle(NotchPalette.pace(projection?.verdict))
                    }
                }
                .font(.system(size: 10.5))
            } else {
                PendingRing(state: entry.state, diameter: 62)
                Text(entry.pendingStatus.title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(entry.hasProblem ? NotchPalette.amber : .white.opacity(0.55))
            }
        }
    }

    /// Smaller as accounts are added, so the column never outgrows its
    /// third of the notch. The window's name shows once when every account
    /// leads with the same one.
    private var accounts: some View {
        let diameter: CGFloat = switch group.entries.count {
        case 2: 46
        case 3: 40
        default: 34
        }
        let labels = Set(group.entries.compactMap { $0.snapshot?.primaryWindow?.label })
        return VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(group.entries) { entry in
                    VStack(spacing: 4) {
                        if let window = entry.snapshot?.primaryWindow {
                            UsageRing(
                                remainingFraction: window.remainingFraction,
                                expectedRemainingFraction: window.expectedRemainingFraction(),
                                color: NotchPalette.pace(BurnProjection.project(window)?.verdict),
                                diameter: diameter
                            )
                        } else {
                            PendingRing(state: entry.state, diameter: diameter)
                        }
                        Text(entry.accountName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(entry.hasProblem ? NotchPalette.amber : .white.opacity(0.55))
                            .lineLimit(1)
                            .frame(maxWidth: diameter + 10)
                    }
                    .contentShape(.rect)
                    .onTapGesture { showHistory(entry.id) }
                }
            }
            if labels.count == 1, let label = labels.first {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.4))
            }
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
        case .notAvailable, .error: "exclamationmark"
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
