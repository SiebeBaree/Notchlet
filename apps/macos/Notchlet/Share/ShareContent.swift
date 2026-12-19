import Foundation

/// Everything on a shared image, already formatted, so the view never
/// touches history and the wording is testable without rendering.
nonisolated struct ShareContent: Equatable, Sendable {
    struct Provider: Equatable, Sendable {
        let id: String
        let name: String
        let logoAssetName: String
    }

    struct Stat: Equatable, Sendable {
        let value: String
        let label: String
    }

    struct ModelRow: Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let tokens: String
        /// Nil when the image leads with tokens or the model has no price.
        let cost: String?
        /// Of the period's cost when the row shows one, else of its tokens.
        let share: Double
    }

    struct Bars: Equatable, Sendable {
        struct Bar: Equatable, Sendable {
            /// Of the tallest bar.
            let height: Double
            /// 0 for nothing, then 1 through 4 by quartile.
            let level: Int
        }

        /// "Cost per day".
        let title: String
        /// The tallest bar's value: "$99".
        let peak: String
        let bars: [Bar]
        /// The first, middle and last bar's dates.
        let labels: [String]
    }

    enum Chart: Equatable, Sendable {
        case bars(Bars)
        case calendar(ActivityGrid)
        case none
    }

    static let tagline = "Your agent limits, in the notch."

    var providers: [Provider]
    /// "Last 30 days · Nov 20 to Dec 19, 2026", then "3 Macs" when other
    /// Macs count.
    var period: String
    /// Nil when the period has no usage, which also stops export.
    var headline: String?
    var caption: String
    var stats: [Stat]
    var chart: Chart
    var models: [ModelRow]
    /// The caveats, or the tagline.
    var footer: String

    var hasUsage: Bool { headline != nil }

    var hasChart: Bool {
        if case .none = chart {
            return false
        }
        return true
    }

    /// `planPrice` is what the person pays a month for these providers;
    /// `macs` counts the Macs whose usage the ledger adds up.
    static func make(
        choices: ShareChoices,
        providers: [Provider],
        ledger: UsageLedger,
        coverageStart: DayKey?,
        planPrice: Double?,
        macs: Int = 1,
        today: DayKey,
        calendar: Calendar
    ) -> ShareContent {
        let facts = Facts(choices: choices, ledger: ledger, coverageStart: coverageStart, planPrice: planPrice,
                          today: today, calendar: calendar)
        let period = periodLabel(choices.period, span: facts.selected, coverageStart: coverageStart, calendar: calendar)
            + (macs > 1 ? " · \(macs) Macs" : "")
        let summary = facts.summary
        guard summary.tokens > 0 else {
            return ShareContent(providers: providers, period: period, headline: nil, caption: "", stats: [],
                                chart: .none, models: [], footer: tagline)
        }

        let who = providersPhrase(providers)
        let todaySuffix = choices.period == .today ? " today" : ""
        let tokens = Stat(value: HistoryCopy.tokens(summary.tokens), label: "tokens")
        let requests = Stat(value: count(summary.requests), label: "requests")
        let days = choices.period == .today ? [] : dayStats(ledger: ledger, span: facts.span, period: choices.period,
                                                            calendar: calendar)
        let headline: String
        let caption: String
        let stats: [Stat]
        switch facts.lead {
        case .cost:
            headline = HistoryCopy.cost(summary.cost ?? 0)
            caption = "\(capitalized(who))\(todaySuffix) at API prices"
            stats = [tokens, requests] + days
        case .tokens:
            headline = HistoryCopy.tokens(summary.tokens)
            caption = "tokens with \(who)\(todaySuffix)"
            let active = ledger.activeDays(facts.span)
            let average = HistoryCopy.tokens(summary.tokens / max(active, 1))
            let perDay = active > 1 ? [Stat(value: average, label: "per active day")] : []
            stats = [requests] + days + perDay
        case .plan:
            let cost = summary.cost ?? 0
            let price = planPrice ?? 1
            headline = multiple(cost / price)
            let plans = providers.count > 1 ? "\(planLabel(price)) of plans" : "a \(planLabel(price)) plan"
            caption = "\(capitalized(who)) at API prices, on \(plans)"
            stats = [Stat(value: HistoryCopy.cost(cost), label: "API cost"), tokens] + days
        }

        let showsCost = facts.lead != .tokens
        let models = choices.showsModels && choices.modelsApply
            ? modelRows(ledger.models(facts.span), limit: facts.chart == .none ? 5 : 3, summary: summary,
                        showsCost: showsCost)
            : []

        let caveats = HistoryCopy.caveats(unpricedModels: showsCost ? summary.unpricedModels : [])
        return ShareContent(
            providers: providers,
            period: period,
            headline: headline,
            caption: caption,
            stats: stats,
            chart: chart(facts, ledger: ledger, calendar: calendar),
            models: models,
            footer: caveats.isEmpty ? tagline : caveats.joined(separator: " · ")
        )
    }

    /// Ranked and barred by what the image leads with: a cheap model that
    /// reads a lot of cache would otherwise top a list of dollar amounts.
    private static func modelRows(
        _ models: [UsageLedger.ModelUsage],
        limit: Int,
        summary: UsageLedger.Summary,
        showsCost: Bool
    ) -> [ModelRow] {
        let ranked = showsCost ? models
            .sorted { ($0.cost ?? -1, $0.tokens.total) > ($1.cost ?? -1, $1.tokens.total) } : models
        return ranked.prefix(limit).map { model in
            let costShare: Double? = if showsCost, let cost = model.cost, let total = summary.cost, total > 0 {
                cost / total
            } else {
                nil
            }
            return ModelRow(
                id: model.id,
                name: model.model.map(ModelPrices.displayName) ?? "Unknown model",
                tokens: HistoryCopy.tokens(model.tokens.total),
                cost: showsCost ? model.cost.map(HistoryCopy.cost) : nil,
                share: costShare ?? Double(model.tokens.total) / Double(max(summary.tokens, 1))
            )
        }
    }

    /// The period clipped to the archive and the choices that apply to it,
    /// shared by the content and the view's controls so they never disagree.
    struct Facts {
        let selected: ClosedRange<DayKey>
        let span: ClosedRange<DayKey>
        let summary: UsageLedger.Summary
        let days: Int
        let lead: ShareChoices.Lead
        let chart: ShareChoices.Chart
        /// A year of daily bars would be too thin.
        let weekly: Bool

        init(
            choices: ShareChoices,
            ledger: UsageLedger,
            coverageStart: DayKey?,
            planPrice: Double?,
            today: DayKey,
            calendar: Calendar
        ) {
            selected = choices.period.span(endingOn: today, calendar: calendar)
            span = min(today, max(selected.lowerBound, coverageStart ?? selected.lowerBound)) ... today
            summary = ledger.summary(span)
            days = span.lowerBound.days(through: today, calendar: calendar).count
            lead = choices.effectiveLead(hasCost: summary.cost != nil, hasPlanPrice: (planPrice ?? 0) > 0)
            chart = choices.effectiveChart(days: days)
            weekly = choices.period == .year && days > 30
        }
    }

    private static func chart(_ facts: Facts, ledger: UsageLedger, calendar: Calendar) -> Chart {
        switch facts.chart {
        case .none:
            return .none
        case .calendar:
            return .calendar(ActivityGrid(
                today: facts.span.upperBound, calendar: calendar,
                tokens: ledger.byDay(facts.span).mapValues(\.summary.tokens),
                coverageStart: facts.span.lowerBound, start: facts.span.lowerBound
            ))
        case .bars:
            let weekly = facts.weekly
            let groups = groups(of: facts.span, weekly: weekly, calendar: calendar)
            let byCost = facts.lead != .tokens
            let values = groups.map { group -> Double in
                let summary = ledger.summary(group)
                return byCost ? summary.cost ?? 0 : Double(summary.tokens)
            }
            let peak = values.max() ?? 0
            let thresholds = quartiles(of: values.filter { $0 > 0 })
            let middle = groups[groups.count / 2].lowerBound
            let label: (DayKey) -> String = weekly
                ? { HistoryCopy.monthYear($0, calendar: calendar) }
                : { HistoryCopy.shortDay($0, calendar: calendar) }
            return .bars(Bars(
                title: "\(byCost ? "Cost" : "Tokens") per \(weekly ? "week" : "day")",
                peak: byCost ? HistoryCopy.cost(peak) : HistoryCopy.tokens(Int(peak)),
                bars: values.map { value in
                    Bars.Bar(
                        height: peak > 0 ? value / peak : 0,
                        level: value > 0 ? 1 + thresholds.filter { value >= $0 }.count : 0
                    )
                },
                labels: [label(facts.span.lowerBound), label(middle), label(facts.span.upperBound)]
            ))
        }
    }

    /// Days, or weeks starting on the calendar's first weekday with the
    /// first and last cut to the span.
    static func groups(of span: ClosedRange<DayKey>, weekly: Bool, calendar: Calendar) -> [ClosedRange<DayKey>] {
        let dates = span.lowerBound.days(through: span.upperBound, calendar: calendar)
        guard weekly else { return dates.map { $0 ... $0 } }
        var groups: [ClosedRange<DayKey>] = []
        var start = span.lowerBound
        for day in dates.dropFirst()
            where calendar.component(.weekday, from: day.start(in: calendar)) == calendar.firstWeekday
        {
            groups.append(start ... day.advanced(by: -1, calendar: calendar))
            start = day
        }
        groups.append(start ... span.upperBound)
        return groups
    }

    private static func quartiles(of values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [] }
        let sorted = values.sorted()
        return [0.25, 0.5, 0.75].map { sorted[min(Int(Double(sorted.count) * $0), sorted.count - 1)] }
    }

    /// "Today · Sep 3, 2026", "12 months · Sep 2025 to Sep 2026", or "since"
    /// the archive's first day when that falls inside the period.
    static func periodLabel(
        _ period: UsageHistory.Range,
        span: ClosedRange<DayKey>,
        coverageStart: DayKey?,
        calendar: Calendar
    ) -> String {
        let name = switch period {
        case .today: "Today"
        case .week: "Last 7 days"
        case .month: "Last 30 days"
        case .year: "12 months"
        }
        let dates = if let coverageStart, coverageStart > span.lowerBound {
            "since \(HistoryCopy.fullDay(coverageStart, calendar: calendar))"
        } else {
            switch period {
            case .today:
                HistoryCopy.fullDay(span.upperBound, calendar: calendar)
            case .week, .month:
                "\(HistoryCopy.shortDay(span.lowerBound, calendar: calendar)) to "
                    + HistoryCopy.fullDay(span.upperBound, calendar: calendar)
            case .year:
                "\(HistoryCopy.monthYear(span.lowerBound, calendar: calendar)) to "
                    + HistoryCopy.monthYear(span.upperBound, calendar: calendar)
            }
        }
        return "\(name) · \(dates)"
    }

    /// One provider by name, two joined with "and", more as "agent".
    static func providersPhrase(_ providers: [Provider]) -> String {
        switch providers.count {
        case 1: providers[0].name
        case 2: "\(providers[0].name) and \(providers[1].name)"
        default: "agent"
        }
    }

    private static func capitalized(_ phrase: String) -> String {
        phrase.prefix(1).uppercased() + phrase.dropFirst()
    }

    /// "27 of 30" days active over a fixed span, a plain count over a year,
    /// then the longest streak.
    private static func dayStats(
        ledger: UsageLedger,
        span: ClosedRange<DayKey>,
        period: UsageHistory.Range,
        calendar: Calendar
    ) -> [Stat] {
        let active = ledger.activeDays(span)
        let streak = ledger.longestStreak(span, calendar: calendar)
        return [
            Stat(
                value: period == .year ? count(active) :
                    "\(active) of \(span.lowerBound.days(through: span.upperBound, calendar: calendar).count)",
                label: "days active"
            ),
            Stat(value: streak == 1 ? "1 day" : "\(streak) days", label: "longest streak"),
        ]
    }

    /// "4.6x", "40x", "0.4x".
    static func multiple(_ value: Double) -> String {
        let tenths = (value * 10).rounded() / 10
        let text = tenths >= 10 || tenths == tenths.rounded()
            ? String(Int(tenths.rounded()))
            : String(format: "%.1f", tenths)
        return "\(text)x"
    }

    /// "$200", or "$19.99" when the cents matter.
    static func planLabel(_ price: Double) -> String {
        price == price.rounded()
            ? "$" + Int(price).formatted(.number.locale(Locale(identifier: "en_US")))
            : HistoryCopy.cost(price)
    }

    /// "3,418".
    private static func count(_ value: Int) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
