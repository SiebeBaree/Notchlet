import Foundation
import Observation

/// The rows of one or more providers and the sums the pane asks for.
nonisolated struct UsageLedger: Sendable {
    /// `cost` is nil when nothing could be priced; `unpricedModels` names
    /// what was left out of it, so a low number never passes for a complete
    /// one.
    struct Summary: Equatable, Sendable {
        var requests = 0
        var tokens = 0
        var cost: Double?
        var unpricedModels: [String] = []
    }

    struct ModelUsage: Identifiable, Equatable, Sendable {
        let providerID: String
        let model: String?
        var requests: Int
        var tokens: TokenCount
        var cost: Double?

        var id: String { "\(providerID)/\(model ?? "")" }
    }

    struct ProjectUsage: Identifiable, Equatable, Sendable {
        /// Nil for usage outside any project, and for days from before
        /// projects were kept.
        let project: String?
        var providerIDs: Set<String>
        var tokens: Int
        var cost: Double?

        var id: String { project ?? "" }
    }

    struct DayUsage: Equatable, Sendable {
        let day: DayKey
        var summary: Summary
        var models: [ModelUsage]
    }

    var rows: [DailyUsage]

    func summary(_ days: ClosedRange<DayKey>) -> Summary {
        Self.summarize(rows.filter { days.contains($0.day) })
    }

    /// Largest first.
    func models(_ days: ClosedRange<DayKey>) -> [ModelUsage] {
        Self.models(of: rows.filter { days.contains($0.day) })
    }

    /// Most expensive first, what has no project last.
    func projects(_ days: ClosedRange<DayKey>) -> [ProjectUsage] {
        var projects: [String?: ProjectUsage] = [:]
        for row in rows where days.contains(row.day) {
            var usage = projects[row.project]
                ?? ProjectUsage(project: row.project, providerIDs: [], tokens: 0)
            usage.providerIDs.insert(row.providerID)
            usage.tokens += row.tokens.total
            if let cost = ModelPrices.cost(of: row) {
                usage.cost = (usage.cost ?? 0) + cost
            }
            projects[row.project] = usage
        }
        return projects.values.sorted {
            ($0.project == nil ? 0 : 1, $0.cost ?? 0, $0.tokens, $0.id)
                > ($1.project == nil ? 0 : 1, $1.cost ?? 0, $1.tokens, $1.id)
        }
    }

    func activeDays(_ days: ClosedRange<DayKey>) -> Int {
        Set(rows.filter { days.contains($0.day) && $0.tokens.total > 0 }.map(\.day)).count
    }

    func longestStreak(_ days: ClosedRange<DayKey>, calendar: Calendar) -> Int {
        let active = Set(rows.filter { days.contains($0.day) && $0.tokens.total > 0 }.map(\.day))
        var longest = 0
        var current = 0
        var day = days.lowerBound
        while day <= days.upperBound {
            current = active.contains(day) ? current + 1 : 0
            longest = max(longest, current)
            day = day.advanced(by: 1, calendar: calendar)
        }
        return longest
    }

    func byDay(_ days: ClosedRange<DayKey>) -> [DayKey: DayUsage] {
        let grouped = Dictionary(grouping: rows.filter { days.contains($0.day) }, by: \.day)
        return grouped.mapValues { rows in
            DayUsage(day: rows[0].day, summary: Self.summarize(rows), models: Self.models(of: rows))
        }
    }

    private static func summarize(_ rows: [DailyUsage]) -> Summary {
        var summary = Summary()
        var unpriced: Set<String> = []
        for row in rows {
            summary.requests += row.requests
            summary.tokens += row.tokens.total
            if let cost = ModelPrices.cost(of: row) {
                summary.cost = (summary.cost ?? 0) + cost
            } else {
                unpriced.insert(row.model ?? "unknown model")
            }
        }
        summary.unpricedModels = unpriced.sorted()
        return summary
    }

    private static func models(of rows: [DailyUsage]) -> [ModelUsage] {
        struct Key: Hashable {
            let providerID: String
            let model: String?
        }

        var models: [Key: ModelUsage] = [:]
        for row in rows {
            let key = Key(providerID: row.providerID, model: row.model)
            var usage = models[key] ?? ModelUsage(
                providerID: key.providerID,
                model: key.model,
                requests: 0,
                tokens: .zero
            )
            usage.requests += row.requests
            usage.tokens += row.tokens
            if let cost = ModelPrices.cost(of: row) {
                usage.cost = (usage.cost ?? 0) + cost
            }
            models[key] = usage
        }
        return models.values.sorted { ($0.tokens.total, $0.id) > ($1.tokens.total, $1.id) }
    }
}

/// Past usage per provider and the ingest cadence: shortly after launch,
/// hourly so days seal on time, and when the pane opens onto data older
/// than a minute. One source at a time. With other Macs counted, each
/// ingest ends by trading daily rows with them through iCloud Drive.
@Observable
final class UsageHistory {
    /// The raw value ("all" or the provider id) is what UserDefaults keeps.
    nonisolated enum Scope: Hashable, Sendable, RawRepresentable {
        case all
        case provider(String)

        init(rawValue: String) {
            self = rawValue == "all" ? .all : .provider(rawValue)
        }

        var rawValue: String {
            switch self {
            case .all: "all"
            case let .provider(id): id
            }
        }
    }

    /// The pane shows the first three; the year exists for the share card.
    nonisolated enum Range: String, CaseIterable, Codable, Sendable {
        case today
        case week
        case month
        case year

        var days: Int {
            switch self {
            case .today: 1
            case .week: 7
            case .month: 30
            case .year: 365
            }
        }

        func span(endingOn today: DayKey, calendar: Calendar) -> ClosedRange<DayKey> {
            today.advanced(by: 1 - days, calendar: calendar) ... today
        }
    }

    /// One Mac's share of a range, for the historic view.
    struct MacUsage: Identifiable {
        let id: String
        let name: String
        let isThisMac: Bool
        let summary: UsageLedger.Summary
    }

    static let ingestInterval: TimeInterval = 3600
    static let staleAge: TimeInterval = 60
    static let launchDelay: TimeInterval = 5
    static let countsOtherMacsDefaultsKey = "countsOtherMacs"

    let calendar: Calendar
    private let store: UsageStore
    private let ingestor: HistoryIngestor
    private(set) var histories: [String: ProviderHistory] = [:]
    private(set) var lastIngestAt: Date?
    private(set) var isIngesting = false
    private(set) var failedProviderIDs: Set<String> = []
    private(set) var nextRefreshAt = Date.now.addingTimeInterval(launchDelay)
    private let macFolder: MacFolder
    /// Each Mac's last file that read, so history never dips while iCloud
    /// catches up.
    private var macFiles: [String: MacFile] = [:]
    private(set) var otherMacs: [OtherMac] = []
    private(set) var macProblem: MacFolder.Problem?
    /// As this Mac's file last named it.
    private var thisMacName = "This Mac"

    init(
        store: UsageStore,
        archives: HistoryArchiveStore = .default,
        macFolder: MacFolder = .iCloudDrive,
        calendar: Calendar = .localGregorian
    ) {
        self.store = store
        self.calendar = calendar
        self.macFolder = macFolder
        ingestor = HistoryIngestor(archives: archives, calendar: calendar)
    }

    var countsOtherMacs: Bool {
        UserDefaults.standard.bool(forKey: Self.countsOtherMacsDefaultsKey)
    }

    /// Turning it on trades files right away; macOS asks for iCloud Drive
    /// access on the first write. Turning it off leaves this Mac's file for
    /// the others, since that usage still happened.
    func setCountsOtherMacs(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.countsOtherMacsDefaultsKey)
        Analytics.capture(.settingChanged(key: "count_other_macs", value: String(enabled)))
        if enabled {
            nextRefreshAt = .now
            store.reschedule()
        } else {
            macFiles = [:]
            otherMacs = []
            macProblem = nil
        }
    }

    var providersWithHistory: [any UsageProvider] {
        store.entries.map(\.provider).filter { store.isEnabled($0.id) && $0.history != nil }
    }

    /// The archives show right away; the first read of the logs follows.
    func start() {
        Task { [weak self] in
            guard let self else { return }
            for provider in providersWithHistory where histories[provider.id] == nil {
                if let archive = await ingestor.archive(for: provider.id) {
                    histories[provider.id] = ProviderHistory(archive: archive, live: [])
                }
            }
        }
        nextRefreshAt = Date.now.addingTimeInterval(Self.launchDelay)
    }

    /// Opening the historic view brings its next read forward without
    /// interrupting a scan already in progress.
    func ingestIfStale(now: Date = .now) {
        if isStale(at: now) {
            nextRefreshAt = now
            store.reschedule()
        }
    }

    /// For Your 2026, which must not say zero tokens an hour after the first.
    func catchUp() async {
        if isStale(at: .now) {
            await ingestAll()
        }
    }

    /// Not before the first read, which is on its way.
    private func isStale(at now: Date) -> Bool {
        lastIngestAt.map { now.timeIntervalSince($0) > Self.staleAge } ?? false
    }

    func ingestIfDue() async {
        guard Date.now >= nextRefreshAt else { return }
        await ingestAll()
    }

    private func ingestAll() async {
        guard !isIngesting else { return }
        isIngesting = true
        defer {
            isIngesting = false
            nextRefreshAt = Task.isCancelled ? .now : Date.now.addingTimeInterval(Self.ingestInterval)
        }
        for provider in providersWithHistory {
            guard !Task.isCancelled else { return }
            guard let source = provider.history else { continue }
            do {
                let history = try await ingestor.ingest(provider.id, from: source)
                if histories[provider.id] != history {
                    histories[provider.id] = history
                }
                failedProviderIDs.remove(provider.id)
            } catch is CancellationError {
                return
            } catch {
                failedProviderIDs.insert(provider.id)
            }
        }
        if countsOtherMacs {
            await tradeWithOtherMacs()
        }
        lastIngestAt = .now
    }

    private func tradeWithOtherMacs() async {
        let providers = store.entries.map {
            LocalProvider(id: $0.provider.id, kind: $0.provider.kind, account: $0.provider.account?.key)
        }
        let since = today.advanced(by: -OtherMacs.sharedDays, calendar: calendar)
        let rows = providersWithHistory.flatMap { provider in
            let rows = (histories[provider.id]?.rows ?? []).filter { $0.day >= since }
            return providers.first { $0.id == provider.id }.map { OtherMacs.rows(rows, of: $0) } ?? []
        }
        thisMacName = ThisMac.name
        let mine = MacFile(
            mac: ThisMac.id, name: thisMacName, rows: rows,
            chats: providersWithHistory.flatMap { histories[$0.id]?.chats ?? [] }.filter { $0.day >= since }
        )
        let result: Result<MacFolder.Exchange, MacFolder.Problem>
        do {
            result = try await .success(macFolder.exchange(mine))
        } catch {
            result = .failure(error)
        }
        // Turned off while the files were in flight.
        guard countsOtherMacs else { return }
        switch result {
        case let .success(exchange):
            macFiles = macFiles.filter { exchange.macs.contains($0.key) }
            for file in exchange.files {
                macFiles[file.mac] = file
            }
            macProblem = exchange.outdated.first.map(MacFolder.Problem.outdated)
        case let .failure(problem):
            macProblem = problem
        }
        let merged = OtherMacs.merge(Array(macFiles.values), mine: mine, providers: providers)
        if merged != otherMacs {
            otherMacs = merged
        }
    }

    var today: DayKey { DayKey(.now, calendar: calendar) }

    func loggedPlans() async -> [String: [LoggedPlan]] {
        var plans: [String: [LoggedPlan]] = [:]
        for provider in providersWithHistory {
            plans[provider.id] = await provider.history?.plans()
        }
        return plans
    }

    private func providerIDs(in scope: Scope) -> [String] {
        switch scope {
        case .all: providersWithHistory.map(\.id)
        case let .provider(id): [id]
        }
    }

    func ledger(_ scope: Scope) -> UsageLedger {
        let ids = providerIDs(in: scope)
        return UsageLedger(rows: thisMacLedger(scope).rows + otherMacs.flatMap { mac in
            mac.rows.filter { ids.contains($0.providerID) }
        })
    }

    /// Every day of every Mac there is something to say about, in no order.
    var chats: [ChatDay] {
        providersWithHistory.flatMap { histories[$0.id]?.chats ?? [] } + otherMacs.flatMap(\.chats)
    }

    /// The only rows that know their project.
    func thisMacLedger(_ scope: Scope) -> UsageLedger {
        UsageLedger(rows: providerIDs(in: scope).flatMap { histories[$0]?.rows ?? [] })
    }

    /// Every Mac with usage in the span, this one first. Empty unless other
    /// Macs count.
    func macs(_ scope: Scope, in span: ClosedRange<DayKey>) -> [MacUsage] {
        guard !otherMacs.isEmpty else { return [] }
        let ids = providerIDs(in: scope)
        let here = MacUsage(
            id: ThisMac.id, name: thisMacName, isThisMac: true,
            summary: thisMacLedger(scope).summary(span)
        )
        let others = otherMacs.map { mac in
            MacUsage(
                id: mac.mac, name: mac.name, isThisMac: false,
                summary: UsageLedger(rows: mac.rows.filter { ids.contains($0.providerID) }).summary(span)
            )
        }
        return ([here] + others).filter { $0.summary.tokens > 0 }
    }

    func summary(_ range: Range, scope: Scope) -> UsageLedger.Summary {
        ledger(scope).summary(range.span(endingOn: today, calendar: calendar))
    }

    func models(_ range: Range, scope: Scope) -> [UsageLedger.ModelUsage] {
        ledger(scope).models(range.span(endingOn: today, calendar: calendar))
    }

    func days(_ span: ClosedRange<DayKey>, scope: Scope) -> [DayKey: UsageLedger.DayUsage] {
        ledger(scope).byDay(span)
    }

    /// The earliest of the providers' coverage starts, so a provider used
    /// for the first time today never hides the months the others know. A
    /// day before another provider's start shows only what is known.
    func coverageStart(_ scope: Scope) -> DayKey? {
        providerIDs(in: scope).compactMap { histories[$0]?.archive.coverageStart }.min()
    }
}
