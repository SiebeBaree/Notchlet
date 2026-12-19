import Foundation

/// What the person picked in the share view, saved as one value. A choice
/// that cannot apply to the current period stays saved and comes back when
/// it applies again; until then the image uses the first one that does.
nonisolated struct ShareChoices: Codable, Equatable, Sendable {
    enum Lead: String, Codable, CaseIterable, Sendable {
        case cost
        case tokens
        /// The month's API cost as a multiple of what the plans cost.
        case plan
    }

    /// Bars follow the lead: dollars with cost or plan, tokens with tokens.
    enum Chart: String, Codable, CaseIterable, Sendable {
        case bars
        case calendar
        case none
    }

    enum Look: String, Codable, CaseIterable, Sendable {
        /// The opened notch hanging from the top edge.
        case notch
        /// Big type on a full background.
        case poster
    }

    enum Palette: String, Codable, CaseIterable, Sendable {
        case blue
        case midnight
        case paper
    }

    var period: UsageHistory.Range = .month
    var lead: Lead = .cost
    var chart: Chart = .bars
    var showsModels = true
    var look: Look = .notch
    var palette: Palette = .blue

    /// Plan only over 30 days, and only when every provider on the image
    /// has a list price, so the multiple means something.
    func leads(hasCost: Bool, hasPlanPrice: Bool) -> [Lead] {
        var leads: [Lead] = []
        if hasCost {
            leads.append(.cost)
        }
        leads.append(.tokens)
        if hasCost, hasPlanPrice, period == .month {
            leads.append(.plan)
        }
        return leads
    }

    func effectiveLead(hasCost: Bool, hasPlanPrice: Bool) -> Lead {
        let leads = leads(hasCost: hasCost, hasPlanPrice: hasPlanPrice)
        return leads.contains(lead) ? lead : leads[0]
    }

    /// Nothing to chart in a single day. A calendar of seven days is one
    /// row, which bars say better.
    func charts(days: Int) -> [Chart] {
        guard period != .today, days > 1 else { return [] }
        return period == .week ? [.bars, .none] : [.bars, .calendar, .none]
    }

    func effectiveChart(days: Int) -> Chart {
        let charts = charts(days: days)
        guard !charts.isEmpty else { return .none }
        return charts.contains(chart) ? chart : .bars
    }

    /// The poster has no room for models under its chart.
    var modelsApply: Bool {
        look == .notch
    }
}
