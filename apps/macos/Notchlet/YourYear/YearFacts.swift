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

    struct Word: Equatable, Sendable {
        let word: ChatWord
        let count: Int
    }

    /// Less than this is not a year to look back on.
    static let minDays = 7
    static let minStreak = 5
    static let maxProjects = 4
    static let minAgents = 5
    /// How much of the usage the amounts can miss before they mislead.
    static let maxLeftOut = 0.1

    let year: Int
    let tokens: Int
    let topModel: String?
    /// Empty unless there were several.
    let projects: [Project]
    let biggestDay: DayKey
    /// Nil when it is too short to mention.
    let streak: Int?
    /// The most that worked at the same moment on one Mac. Nil when it is too
    /// few to mention.
    let agentsAtOnce: Int?
    /// Please, thank you and the swear word they use most, without the ones
    /// they never typed.
    let words: [Word]
    /// Nil when there is too little to go by.
    let profile: YearProfile?
    /// Nil when the plans behind the usage are not known well enough, or
    /// when they cost more than they gave.
    let worth: Worth?
    /// No tokens in the year after it yet.
    let nextYearIsUntouched: Bool
}

nonisolated extension YearFacts {
    /// Nil without a week of usage to show. `thisMac` is the part of the ledger that knows its projects.
    init?(
        year: Int, ledger: UsageLedger, thisMac: UsageLedger, chats: [ChatDay], coverageStart: DayKey?,
        plans: PlanLog, today: DayKey, calendar: Calendar
    ) {
        guard let days = Self.days(
            of: year, ledger: ledger, coverageStart: coverageStart, today: today, calendar: calendar
        ) else { return nil }
        let rows = ledger.rows.filter { days.contains($0.day) }
        // The terminal remembers prompts from before the first day with usage.
        let chats = chats.filter { $0.day.year == year }
        let totals = Dictionary(grouping: rows, by: \.day)
            .mapValues { $0.reduce(0) { $0 + $1.tokens.total } }
        guard let biggest = totals.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) else { return nil }

        let streak = ledger.longestStreak(days, calendar: calendar)
        let agents = chats.map(\.agentsAtOnce).max() ?? 0, worth = Self.worth(ledger, days: days, plans: plans)
        self.init(
            year: year, tokens: totals.values.reduce(0, +), topModel: Self.topModel(ledger.models(days)),
            projects: Self.projects(thisMac.projects(days)), biggestDay: biggest.key,
            streak: streak >= Self.minStreak ? streak : nil, agentsAtOnce: agents >= Self.minAgents ? agents : nil,
            words: Self.words(chats), profile: .of(rows, chats: chats, worth: worth), worth: worth,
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

    private static func words(_ chats: [ChatDay]) -> [Word] {
        func count(_ word: ChatWord) -> Word {
            Word(word: word, count: chats.reduce(0) { $0 + ($1.said[word] ?? 0) })
        }
        let swear = ChatWord.swears.map(count).max { $0.count < $1.count }
        return [count(.please), count(.thanks), swear].compactMap(\.self).filter { $0.count > 0 }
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
    /// happened. Months on a plan without a list price stay out of both
    /// amounts, and there are none at all when that leaves out too much.
    private static func worth(_ ledger: UsageLedger, days: ClosedRange<DayKey>, plans: PlanLog) -> Worth? {
        var paid = 0.0, atAPIPrices = 0.0, leftOut = 0.0, since: DayKey?
        let rows = ledger.rows.filter { days.contains($0.day) && $0.tokens.total > 0 }
        for (providerID, rows) in Dictionary(grouping: rows, by: \.providerID) {
            guard let first = rows.map(\.day).min() else { continue }
            for month in first.month ... days.upperBound.month {
                let cost = rows.filter { $0.day.month == month }.compactMap(ModelPrices.cost).reduce(0, +)
                guard let price = plans.price(of: providerID, year: first.year, month: month) else {
                    leftOut += cost
                    continue
                }
                paid += price
                atAPIPrices += cost
                let start = max(first, DayKey(year: first.year, month: month, day: 1))
                since = min(since ?? start, start)
            }
        }
        guard let since, paid > 0, atAPIPrices > paid, leftOut <= maxLeftOut * (atAPIPrices + leftOut)
        else { return nil }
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
            biggestDay: DayKey(year: 2026, month: 11, day: 17), streak: 41, agentsAtOnce: 23,
            words: [Word(word: .please, count: 212), Word(word: .thanks, count: 9), Word(word: .fuck, count: 86)],
            profile: .sailor(apologies: 17),
            worth: Worth(paid: 480, atAPIPrices: 4920, since: DayKey(year: 2026, month: 9, day: 2)),
            nextYearIsUntouched: true
        )
    #endif
}

/// The last plan every provider had in each month. Providers only report
/// the plan of today, so this is what remembers a change.
nonisolated struct PlanLog: Codable, Equatable, Sendable {
    /// By `month(_:)`.
    private var plans: [String: [Int: UsagePlan]] = [:]

    /// Says whether there is something to save.
    mutating func note(_ plan: UsagePlan, of providerID: String, on day: DayKey) -> Bool {
        let month = Self.month(day.year, day.month)
        guard plans[providerID]?[month] != plan else { return false }
        plans[providerID, default: [:]][month] = plan
        return true
    }

    /// For the months Notchlet did not see itself.
    mutating func fill(with logged: [LoggedPlan], of providerID: String, calendar: Calendar) {
        var log = PlanLog()
        for logged in logged.sorted(by: { $0.date < $1.date }) {
            _ = log.note(logged.plan, of: providerID, on: DayKey(logged.date, calendar: calendar))
        }
        plans[providerID, default: [:]].merge(log.plans[providerID] ?? [:]) { mine, _ in mine }
    }

    /// An unknown month had the plan of the last known one before it, or of
    /// the first one after it. One after the plan was last seen had none,
    /// since nothing reports that a plan ended.
    func price(of providerID: String, year: Int, month: Int) -> Double? {
        let plans = plans[providerID] ?? [:], month = Self.month(year, month)
        guard let last = plans.keys.max(), month <= last else { return nil }
        let known = plans.keys.filter { $0 <= month }.max() ?? plans.keys.min()
        return known.flatMap { plans[$0]?.monthlyPrice }
    }

    private static func month(_ year: Int, _ month: Int) -> Int { year * 100 + month }
}
