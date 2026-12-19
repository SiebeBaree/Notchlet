import Foundation
@testable import Notchlet
import Testing

struct ShareContentTests {
    private static let claude = ShareContent.Provider(
        id: "claude-code",
        name: "Claude Code",
        logoAssetName: "ClaudeLogo"
    )
    private static let codex = ShareContent.Provider(id: "codex", name: "Codex", logoAssetName: "OpenAILogo")

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    private let today = TestSupport.day("2026-09-03")

    private static func row(_ day: String, model: String? = "claude-opus-5", output: Int) -> DailyUsage {
        DailyUsage(
            day: TestSupport.day(day),
            providerID: "claude-code",
            model: model,
            requests: 3,
            tokens: TokenCount(input: 1000, output: output)
        )
    }

    /// Five active days in the last week, one model unpriced.
    private let ledger = UsageLedger(rows: [
        Self.row("2026-08-28", output: 1_000_000),
        Self.row("2026-08-29", output: 1_000_000),
        Self.row("2026-08-31", output: 2_000_000),
        Self.row("2026-09-01", output: 500_000),
        Self.row("2026-09-01", model: "codex-auto-review", output: 10),
        Self.row("2026-09-03", model: "claude-sonnet-5", output: 500_000),
    ])

    private func make(_ choices: ShareChoices, providers: [ShareContent.Provider] = [claude],
                      coverageStart: DayKey? = nil, planPrice: Double? = nil, macs: Int = 1) -> ShareContent
    {
        ShareContent.make(
            choices: choices, providers: providers, ledger: ledger,
            coverageStart: coverageStart, planPrice: planPrice, macs: macs, today: today, calendar: calendar
        )
    }

    @Test func leadsWithCost() throws {
        let content = make(ShareChoices(period: .week))
        #expect(content.headline == "$117.52")
        #expect(content.caption == "Claude Code at API prices")
        #expect(content.period == "Last 7 days · Aug 28 to Sep 3, 2026")
        #expect(content.stats.map(\.value) == ["5M", "18", "5 of 7", "2 days"])
        #expect(content.stats.map(\.label) == ["tokens", "requests", "days active", "longest streak"])
        #expect(content.models.map(\.name) == ["Opus 5", "Sonnet 5", "Codex Auto Review"])
        #expect(content.models[0].cost == "$112.52")
        #expect(content.models[0].share > 0.95)
        #expect(content.footer == "codex-auto-review not priced")
        guard case let .bars(bars) = content.chart else { throw ChartError.wrongKind }
        #expect(bars.title == "Cost per day")
        #expect(bars.peak.hasPrefix("$50."))
        #expect(bars.bars.count == 7)
        #expect(bars.bars.map(\.level).filter { $0 == 0 }.count == 2)
        #expect(bars.labels == ["Aug 28", "Aug 31", "Sep 3"])
    }

    /// A cheap model that churns through tokens must not top a list of dollars.
    @Test func ranksModelsByWhatTheImageLeadsWith() {
        let ledger = UsageLedger(rows: [
            Self.row("2026-09-02", model: "claude-haiku-5-5", output: 9_000_000),
            Self.row("2026-09-03", model: "claude-opus-5", output: 1_000_000),
        ])
        func names(_ lead: ShareChoices.Lead) -> [String] {
            ShareContent.make(
                choices: ShareChoices(period: .week, lead: lead), providers: [Self.claude], ledger: ledger,
                coverageStart: nil, planPrice: nil, today: today, calendar: calendar
            ).models.map(\.name)
        }
        #expect(names(.cost) == ["Opus 5", "Haiku 5.5"])
        #expect(names(.tokens) == ["Haiku 5.5", "Opus 5"])
    }

    /// Someone hiding what they spend sees no dollar anywhere.
    @Test func leadsWithTokensWithoutACostInSight() throws {
        let content = make(ShareChoices(period: .week, lead: .tokens))
        #expect(content.headline == "5M")
        #expect(content.caption == "tokens with Claude Code")
        #expect(content.stats.map(\.label) == ["requests", "days active", "longest streak", "per active day"])
        #expect(content.models.allSatisfy { $0.cost == nil })
        #expect(content.footer == ShareContent.tagline)
        guard case let .bars(bars) = content.chart else { throw ChartError.wrongKind }
        #expect(bars.title == "Tokens per day")
    }

    @Test func leadsWithThePlanOnlyOverThirtyDaysWithAPrice() {
        let plan = make(ShareChoices(period: .month, lead: .plan), planPrice: 20)
        #expect(plan.headline == "5.9x")
        #expect(plan.caption == "Claude Code at API prices, on a $20 plan")
        #expect(plan.stats.map(\.label) == ["API cost", "tokens", "days active", "longest streak"])

        #expect(make(ShareChoices(period: .month, lead: .plan)).headline == "$117.52")
        #expect(make(ShareChoices(period: .week, lead: .plan), planPrice: 20).headline == "$117.52")
        let both = make(ShareChoices(period: .month, lead: .plan), providers: [Self.claude, Self.codex], planPrice: 220)
        #expect(both.caption == "Claude Code and Codex at API prices, on $220 of plans")
        let everyMac = make(ShareChoices(period: .month, lead: .plan), providers: [Self.claude, Self.codex],
                            planPrice: 220, macs: 3)
        #expect(everyMac.period == "Last 30 days · Aug 5 to Sep 3, 2026 · 3 Macs")
    }

    @Test func todayListsItsModelsInsteadOfAChart() {
        let content = make(ShareChoices(period: .today, chart: .calendar))
        #expect(content.headline == "$5.00")
        #expect(content.caption == "Claude Code today at API prices")
        #expect(content.stats.map(\.label) == ["tokens", "requests"])
        #expect(!content.hasChart)
        #expect(content.models.map(\.name) == ["Sonnet 5"])
    }

    /// A choice that cannot apply stays saved and returns with the period.
    @Test func calendarWaitsOutAWeek() {
        var choices = ShareChoices(period: .week, chart: .calendar)
        #expect(choices.charts(days: 7) == [.bars, .none])
        #expect(choices.effectiveChart(days: 7) == .bars)
        choices.period = .month
        #expect(choices.effectiveChart(days: 30) == .calendar)
        choices.period = .today
        #expect(choices.charts(days: 1).isEmpty)
    }

    @Test func thirtyDaysOfCalendarIsAMonth() throws {
        let content = make(ShareChoices(period: .month, chart: .calendar))
        guard case let .calendar(grid) = content.chart else { throw ChartError.wrongKind }
        #expect(grid.columnCount <= 6)
        #expect(grid.start <= TestSupport.day("2026-08-05"))
    }

    @Test func aYearOfBarsIsWeeks() throws {
        let content = make(ShareChoices(period: .year))
        guard case let .bars(bars) = content.chart else { throw ChartError.wrongKind }
        #expect(bars.title == "Cost per week")
        #expect((52 ... 54).contains(bars.bars.count))
        #expect(bars.labels.last == "Sep 2026")
    }

    @Test func coverageClipsThePeriod() {
        let content = make(ShareChoices(period: .month), coverageStart: TestSupport.day("2026-08-28"))
        #expect(content.period == "Last 30 days · since Aug 28, 2026")
        #expect(content.stats.map(\.value).contains("5 of 7"))
    }

    @Test func thePosterLeavesModelsOut() {
        #expect(make(ShareChoices(period: .week, look: .poster)).models.isEmpty)
        #expect(make(ShareChoices(period: .week, showsModels: false)).models.isEmpty)
    }

    @Test func nothingToShareWithoutUsage() {
        let content = ShareContent.make(
            choices: ShareChoices(), providers: [Self.claude], ledger: UsageLedger(rows: []),
            coverageStart: nil, planPrice: nil, today: today, calendar: calendar
        )
        #expect(!content.hasUsage)
        #expect(!content.hasChart)
    }

    @Test func multiplesRoundToTenths() {
        #expect(ShareContent.multiple(40) == "40x")
        #expect(ShareContent.multiple(4.5655) == "4.6x")
        #expect(ShareContent.multiple(5) == "5x")
        #expect(ShareContent.multiple(0.4) == "0.4x")
        #expect(ShareContent.planLabel(19.99) == "$19.99")
    }

    @Test func choicesSurviveARelaunch() throws {
        let choices = ShareChoices(period: .year, lead: .tokens, chart: .calendar, showsModels: false,
                                   look: .poster, palette: .paper)
        let data = try JSONEncoder().encode(choices)
        #expect(try JSONDecoder().decode(ShareChoices.self, from: data) == choices)
    }

    private enum ChartError: Error {
        case wrongKind
    }
}
