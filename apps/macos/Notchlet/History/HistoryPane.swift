import SwiftUI

/// How much was used rather than how much is left: scope chips, a tile per
/// range, the activity or spend graph, then the models or projects of the
/// selected range and, with other Macs counted, each Mac's share of it.
struct HistoryPane: View {
    enum Graph: String {
        case activity
        case spend
    }

    enum Table: String {
        case models
        case projects
    }

    let history: UsageHistory
    let year: YourYear
    @Binding var scope: UsageHistory.Scope

    @AppStorage("historyGraph") private var graph: Graph = .activity
    @AppStorage("historyTable") private var table: Table = .models
    @State private var range: UsageHistory.Range = .month
    @State private var showsAllRows = false
    @State private var showsMacs = false

    var body: some View {
        let providers = history.providersWithHistory
        let calendar = history.calendar
        let today = history.today
        let ledger = history.ledger(scope)
        let coverageStart = history.coverageStart(scope)
        let span = range.span(endingOn: today, calendar: calendar)
        let selected = ledger.summary(span)
        let macs = history.macs(scope, in: span)
        let offeredYear = year.offeredYear

        VStack(alignment: .leading, spacing: 12) {
            if providers.count > 1 || offeredYear != nil {
                HStack(spacing: 0) {
                    if providers.count > 1 {
                        ScopeChips(providers: providers, scope: $scope)
                    }
                    Spacer(minLength: 4)
                    if let offeredYear {
                        HoverTextButton("Your \(String(offeredYear))") { year.open(offeredYear) }
                    }
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach([UsageHistory.Range.today, .week, .month], id: \.self) { range in
                    RangeTile(
                        range: range,
                        summary: ledger.summary(range.span(endingOn: today, calendar: calendar)),
                        isSelected: range == self.range
                    ) {
                        self.range = range
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            NotchRule()
            graphSection(ledger: ledger, today: today, calendar: calendar, coverageStart: coverageStart)
            NotchRule()
            HStack(spacing: 10) {
                HoverTextButton("Models", isActive: table == .models) { setTable(.models) }
                HoverTextButton("Projects", isActive: table == .projects) { setTable(.projects) }
            }
            let shownProviders = scope == .all && providers.count > 1 ? providers : []
            switch table {
            case .models:
                UsageTable(
                    header: ("Model", "Input", "Output"),
                    rows: ledger.models(span).map { UsageTable.Row($0, providers: shownProviders) },
                    showsAll: $showsAllRows
                )
            case .projects:
                UsageTable(
                    header: ("Project", "Tokens", "Cost"),
                    rows: history.thisMacLedger(scope).projects(span)
                        .map { UsageTable.Row($0, providers: shownProviders) }
                        + macs.filter { !$0.isThisMac }.map(UsageTable.Row.init),
                    showsAll: $showsAllRows
                )
            }
            if showsMacs, !macs.isEmpty {
                MacTable(macs: macs, total: selected)
            }
            HStack(spacing: 6) {
                if macs.contains(where: { !$0.isThisMac }) {
                    HoverTextButton(macs.count == 1 ? "1 Mac" : "\(macs.count) Macs", isActive: showsMacs) {
                        withAnimation(.spring(duration: 0.25, bounce: 0.1)) {
                            showsMacs.toggle()
                        }
                    }
                }
                footer(unpricedModels: selected.unpricedModels, providers: providers)
            }
        }
    }

    @ViewBuilder
    private func graphSection(
        ledger: UsageLedger,
        today: DayKey,
        calendar: Calendar,
        coverageStart: DayKey?
    ) -> some View {
        HStack(spacing: 10) {
            HoverTextButton("Activity", isActive: graph == .activity) { setGraph(.activity) }
            HoverTextButton("Spend", isActive: graph == .spend) { setGraph(.spend) }
            Spacer()
            Text(graph == .activity ? "Tokens, 12 months" : "Cost per day, 30 days")
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.4))
        }
        switch graph {
        case .activity:
            let days = ledger.byDay(today.advanced(by: -(ActivityGrid.weeks * 7), calendar: calendar) ... today)
            ActivityHeatmap(
                grid: ActivityGrid(
                    today: today, calendar: calendar,
                    tokens: days.mapValues(\.summary.tokens),
                    coverageStart: coverageStart
                ),
                days: days,
                calendar: calendar
            )
            .zIndex(1)
        case .spend:
            let span = today.advanced(by: 1 - SpendSeries.days, calendar: calendar) ... today
            let days = ledger.byDay(span)
            SpendChart(
                series: SpendSeries(
                    today: today, calendar: calendar,
                    costs: days.compactMapValues(\.summary.cost),
                    coverageStart: coverageStart
                ),
                days: days,
                calendar: calendar
            )
            .zIndex(1)
        }
    }

    private func setGraph(_ graph: Graph) {
        guard graph != self.graph else { return }
        self.graph = graph
        Analytics.capture(.settingChanged(key: "history_graph", value: graph.rawValue))
    }

    private func setTable(_ table: Table) {
        guard table != self.table else { return }
        self.table = table
        showsAllRows = false
        Analytics.capture(.settingChanged(key: "history_table", value: table.rawValue))
    }

    /// The caveats, or what is standing in the way of any numbers at all.
    private func footer(unpricedModels: [String], providers: [any UsageProvider]) -> some View {
        let failed = providers.filter { history.failedProviderIDs.contains($0.id) }
        let text: String = if providers.isEmpty {
            "No usage logs found"
        } else if !failed.isEmpty {
            "Could not load \(UsageCopy.list(failed.map(\.name))) history"
        } else if history.lastIngestAt == nil {
            "Reading logs"
        } else if let problem = history.macProblem {
            HistoryCopy.macProblem(problem)
        } else {
            HistoryCopy.footer(unpricedModels: unpricedModels)
        }
        let isProblem = !failed.isEmpty || (history.lastIngestAt != nil && history.macProblem != nil)
        return Text(text)
            .font(.system(size: 10))
            .foregroundStyle(isProblem ? NotchPalette.amber : .white.opacity(0.4))
            .lineLimit(1)
    }
}

/// Cost over tokens for one range; the selected one feeds the table.
private struct RangeTile: View {
    let range: UsageHistory.Range
    let summary: UsageLedger.Summary
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(isSelected ? 0.85 : 0.5))
                if summary.tokens == 0 {
                    Text("$0")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("0 tokens")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                } else if let cost = summary.cost {
                    Text(HistoryCopy.cost(cost))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("\(HistoryCopy.tokens(summary.tokens)) tokens")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                } else {
                    Text(HistoryCopy.tokens(summary.tokens))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("tokens, unpriced")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var label: String {
        switch range {
        case .today: "Today"
        case .week: "7 days"
        case .month: "30 days"
        case .year: "12 months"
        }
    }
}

/// A name and two numbers a row. The first few show; the rest unfold in
/// place, and scroll when there are too many for the notch.
private struct UsageTable: View {
    struct Row: Identifiable {
        let id: String
        let name: String
        /// The providers it is about, when the table mixes several.
        var detail = ""
        let first: String
        let second: String
    }

    let header: (name: String, first: String, second: String)
    let rows: [Row]
    @Binding var showsAll: Bool

    private static let visible = 4
    /// Half a row, so it is seen to go on.
    private static let unfolded = 12.5
    private static let numberWidth: CGFloat = 60
    private static let rowHeight: CGFloat = 14
    private static let spacing: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            row(Text(header.name), header.first, header.second)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
            if showsAll, Double(rows.count) > Self.unfolded {
                ScrollView {
                    list(rows)
                }
                .frame(height: Self.unfolded * (Self.rowHeight + Self.spacing))
            } else {
                list(showsAll ? rows : Array(rows.prefix(Self.visible)))
            }
            if rows.count > Self.visible {
                HoverTextButton(showsAll ? "Fewer" : "\(rows.count - Self.visible) more") {
                    withAnimation(.spring(duration: 0.25, bounce: 0.1)) {
                        showsAll.toggle()
                    }
                }
                .font(.system(size: 10))
            }
            if rows.isEmpty {
                Text("No usage")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .monospacedDigit()
    }

    private func list(_ rows: [Row]) -> some View {
        VStack(spacing: Self.spacing) {
            ForEach(rows) { item in
                row(name(of: item), item.first, item.second)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(height: Self.rowHeight)
            }
        }
    }

    private func name(of row: Row) -> Text {
        let name = Text(row.name).foregroundStyle(.white)
        guard !row.detail.isEmpty else { return name }
        return name + Text("  \(row.detail)").foregroundStyle(.white.opacity(0.4)).font(.system(size: 10))
    }

    private func row(_ name: Text, _ first: String, _ second: String) -> some View {
        HStack(spacing: 8) {
            name
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(first)
                .frame(width: Self.numberWidth, alignment: .trailing)
            Text(second)
                .frame(width: Self.numberWidth, alignment: .trailing)
        }
    }
}

private extension UsageTable.Row {
    init(_ model: UsageLedger.ModelUsage, providers: [any UsageProvider]) {
        self.init(
            id: model.id, name: model.model ?? "unknown model",
            detail: providers.first { $0.id == model.providerID }?.name ?? "",
            first: HistoryCopy.tokens(model.tokens.promptTokens), second: HistoryCopy.tokens(model.tokens.output)
        )
    }

    init(_ project: UsageLedger.ProjectUsage, providers: [any UsageProvider]) {
        self.init(
            id: project.id, name: project.project ?? "No project",
            detail: providers.filter { project.providerIDs.contains($0.id) }.map(\.name).joined(separator: ", "),
            first: HistoryCopy.tokens(project.tokens), second: Self.cost(project.cost)
        )
    }

    /// Projects are never shared between Macs, so another one is a single
    /// row.
    init(_ mac: UsageHistory.MacUsage) {
        self.init(
            id: "mac/\(mac.id)", name: mac.name,
            first: HistoryCopy.tokens(mac.summary.tokens), second: Self.cost(mac.summary.cost)
        )
    }

    private static func cost(_ cost: Double?) -> String {
        cost.map(HistoryCopy.cost) ?? "unpriced"
    }
}

/// Each Mac's part of the selected range, by cost when every Mac has one.
private struct MacTable: View {
    let macs: [UsageHistory.MacUsage]
    let total: UsageLedger.Summary

    private static let numberWidth: CGFloat = 60

    var body: some View {
        let byCost = total.cost != nil && macs.allSatisfy { $0.summary.cost != nil }
        VStack(alignment: .leading, spacing: 3) {
            ForEach(macs) { mac in
                let share = byCost
                    ? (mac.summary.cost ?? 0) / max(total.cost ?? 0, 0.000_001)
                    : Double(mac.summary.tokens) / Double(max(total.tokens, 1))
                HStack(spacing: 8) {
                    (Text(mac.name).foregroundStyle(.white)
                        + Text(mac.isThisMac ? "  this Mac" : "").foregroundStyle(.white.opacity(0.4))
                        .font(.system(size: 10)))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(Int((share * 100).rounded()))%")
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: Self.numberWidth, alignment: .trailing)
                    Text(byCost ? HistoryCopy.cost(mac.summary.cost ?? 0) : HistoryCopy.tokens(mac.summary.tokens))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: Self.numberWidth, alignment: .trailing)
                }
                .font(.system(size: 11))
            }
        }
        .monospacedDigit()
    }
}
