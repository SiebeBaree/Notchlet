import Foundation

/// What a year of usage comes down to.
nonisolated struct YearFacts: Equatable, Sendable {
    struct Project: Equatable, Sendable {
        let name: String
        /// Against the biggest one.
        let share: Double
    }

    /// What the plans cost and what the same tokens cost without one.
    struct Worth: Equatable, Sendable {
        let paid: Double
        let atAPIPrices: Double
        /// The first day it counts.
        let since: DayKey

        var multiple: String { ShareContent.multiple(atAPIPrices / paid) }
    }

    /// Less than this is not a year to look back on.
    static let minDays = 7
    static let minStreak = 5
    static let maxProjects = 4

    let year: Int
    let tokens: Int
    let topModel: String?
    /// Empty unless there were several.
    let projects: [Project]
    let biggestDay: DayKey
    /// Nil when it is too short to mention.
    let streak: Int?
    /// Nil when no plan has a list price, or when it cost more than it gave.
    let worth: Worth?
    /// No tokens in the year after it yet.
    let nextYearIsUntouched: Bool
}

nonisolated extension YearFacts {
    /// Nil without a week of usage to show. `thisMac` is the part of the ledger that knows its projects.
    init?(
        year: Int, ledger: UsageLedger, thisMac: UsageLedger, coverageStart: DayKey?, plans: PlanLog, today: DayKey,
        calendar: Calendar
    ) {
        guard let days = Self.days(
            of: year, ledger: ledger, coverageStart: coverageStart, today: today, calendar: calendar
        ) else { return nil }
        let totals = Dictionary(grouping: ledger.rows.filter { days.contains($0.day) }, by: \.day)
            .mapValues { $0.reduce(0) { $0 + $1.tokens.total } }
        guard let biggest = totals.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }

        let streak = ledger.longestStreak(days, calendar: calendar)
        self.init(
            year: year, tokens: totals.values.reduce(0, +), topModel: Self.topModel(ledger.models(days)),
            projects: Self.projects(thisMac.projects(days)), biggestDay: biggest.key,
            streak: streak >= Self.minStreak ? streak : nil, worth: Self.worth(ledger, days: days, plans: plans),
            nextYearIsUntouched: !ledger.rows.contains { $0.day.year > year && $0.tokens.total > 0 }
        )
    }

    /// The days of the year there is history for, or nil without a week of
    /// it or any usage in it.
    static func days(
        of year: Int, ledger: UsageLedger, coverageStart: DayKey?, today: DayKey, calendar: Calendar
    ) -> ClosedRange<DayKey>? {
        // Another Mac can know more than this one, which `coverageStart` is about.
        guard let known = [coverageStart, ledger.rows.map(\.day).min()].compactMap(\.self).min() else { return nil }
        let first = max(known, DayKey(year: year, month: 1, day: 1))
        let last = min(today, DayKey(year: year, month: 12, day: 31))
        guard first.advanced(by: minDays - 1, calendar: calendar) <= last,
              ledger.rows.contains(where: { $0.day >= first && $0.day <= last && $0.tokens.total > 0 })
        else { return nil }
        return first ... last
    }

    /// The same model through two providers counts once.
    private static func topModel(_ models: [UsageLedger.ModelUsage]) -> String? {
        var tokens: [String: Int] = [:]
        for usage in models {
            guard let model = usage.model else { continue }
            tokens[ModelPrices.displayName(model), default: 0] += usage.tokens.total
        }
        return tokens.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// In the order the historic view lists them, sized by cost when each
    /// has one.
    private static func projects(_ usage: [UsageLedger.ProjectUsage]) -> [Project] {
        let named = usage.filter { $0.project != nil && $0.tokens > 0 }.prefix(maxProjects)
        guard named.count > 1 else { return [] }
        let costs = named.compactMap(\.cost)
        let sizes = costs.count == named.count ? costs : named.map { Double($0.tokens) }
        let biggest = max(sizes.max() ?? 1, .leastNonzeroMagnitude)
        return zip(named, sizes).map { Project(name: $0.project ?? "", share: $1 / biggest) }
    }

    /// Month by month, so a change of plan counts from the month it
    /// happened. Months without a plan or on one without a list price stay
    /// out of both amounts.
    private static func worth(_ ledger: UsageLedger, days: ClosedRange<DayKey>, plans: PlanLog) -> Worth? {
        var paid = 0.0, atAPIPrices = 0.0, since: DayKey?
        let rows = ledger.rows.filter { days.contains($0.day) && $0.tokens.total > 0 }
        for (providerID, rows) in Dictionary(grouping: rows, by: \.providerID) {
            guard let first = rows.map(\.day).min() else { continue }
            for month in first.month ... days.upperBound.month {
                guard let price = plans.price(of: providerID, year: first.year, month: month) else { continue }
                paid += price
                atAPIPrices += rows.filter { $0.day.month == month }.compactMap(ModelPrices.cost).reduce(0, +)
                let start = max(first, DayKey(year: first.year, month: month, day: 1))
                since = min(since ?? start, start)
            }
        }
        guard let since, paid > 0, atAPIPrices > paid else { return nil }
        return Worth(paid: paid, atAPIPrices: atAPIPrices, since: since)
    }

    #if DEBUG
        /// Made up, for looking at the show before the year is over.
        static let sample = YearFacts(
            year: 2026, tokens: 4_100_000_000, topModel: "Opus 5.5",
            projects: [
                Project(name: "notchlet", share: 1), Project(name: "website", share: 0.6),
                Project(name: "boat", share: 0.27), Project(name: "dotfiles", share: 0.1),
            ],
            biggestDay: DayKey(year: 2026, month: 11, day: 17), streak: 41,
            worth: Worth(paid: 480, atAPIPrices: 4920, since: DayKey(year: 2026, month: 9, day: 2)),
            nextYearIsUntouched: true
        )
    #endif
}

/// The list price of every provider's plan since Notchlet first saw it.
/// Providers only report the plan of today, so this is the one place that
/// remembers a change.
nonisolated struct PlanLog: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        let price: Double?
        let firstSeen: DayKey
        /// To the month.
        var lastSeen: DayKey
    }

    private(set) var entries: [String: [Entry]] = [:]

    /// Says whether there is something to save.
    mutating func note(_ plan: UsagePlan, of providerID: String, on day: DayKey) -> Bool {
        var log = entries[providerID] ?? []
        if let last = log.last, last.price == plan.monthlyPrice {
            guard Self.month(last.lastSeen) < Self.month(day) else { return false }
            log[log.count - 1].lastSeen = day
        } else {
            log.append(Entry(price: plan.monthlyPrice, firstSeen: day, lastSeen: day))
        }
        entries[providerID] = log
        return true
    }

    /// What the plan cost that month, by the last one seen in it. A month
    /// from before the log had the first plan it knows. One after the plan
    /// was last seen had none, since nothing reports that a plan ended.
    func price(of providerID: String, year: Int, month: Int) -> Double? {
        let log = entries[providerID] ?? []
        guard let entry = log.last(where: { Self.month($0.firstSeen) <= (year, month) }) ?? log.first,
              (year, month) <= Self.month(entry.lastSeen)
        else { return nil }
        return entry.price
    }

    private static func month(_ day: DayKey) -> (year: Int, month: Int) {
        (day.year, day.month)
    }
}
