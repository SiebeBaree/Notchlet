import Foundation

/// The sealed archive plus the live days, reused while the source is unchanged.
nonisolated struct ProviderHistory: Equatable, Sendable {
    var archive: ProviderArchive
    var live: [DailyUsage]
    var liveChats: [ChatDay] = []

    var rows: [DailyUsage] { archive.rows + live }
    var chats: [ChatDay] { (archive.chats ?? []) + liveChats }
}

/// Asks a source for events, rolls them into days, seals the days that are
/// old enough into the archive and hands back the rest as live rows. One
/// ingest per provider at a time: the actor is reentrant across the wait
/// on the source, and two ingests racing to save could move
/// `sealedThrough` backwards.
actor HistoryIngestor {
    private let archives: HistoryArchiveStore
    private let calendar: Calendar
    private var loaded: [String: ProviderArchive] = [:]
    private var running: [String: Task<ProviderHistory, any Error>] = [:]
    private var previous: [String: (revision: UInt64, history: ProviderHistory)] = [:]

    init(archives: HistoryArchiveStore = .default, calendar: Calendar = .localGregorian) {
        self.archives = archives
        self.calendar = calendar
    }

    /// As last saved, without reading any log.
    func archive(for providerID: String) -> ProviderArchive? {
        if let archive = loaded[providerID] {
            return archive
        }
        let archive = archives.load(providerID)
        loaded[providerID] = archive
        return archive
    }

    func ingest(_ providerID: String, from source: any UsageHistorySource,
                now: Date = .now) async throws -> ProviderHistory
    {
        if let running = running[providerID] {
            return try await running.value
        }
        let task = Task(priority: .utility) { try await run(providerID, from: source, now: now) }
        running[providerID] = task
        defer { running[providerID] = nil }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func run(_ providerID: String, from source: any UsageHistorySource,
                     now: Date) async throws -> ProviderHistory
    {
        var archive = archive(for: providerID) ?? ProviderArchive(providerID: providerID)
        var plan = SealPlan(sealedThrough: archive.sealedThrough, now: now, calendar: calendar)
        let addsProjects = archive.hasProjects != true, addsChats = archive.chats == nil
        if addsProjects || addsChats {
            plan.readSince = nil
        }
        let events = try await source.events(since: plan.readSince)
        try Task.checkCancellation()
        let revision = await source.revision
        if let revision, let previous = previous[providerID], previous.revision == revision,
           previous.history.archive.sealedThrough == plan.sealThrough
        {
            return previous.history
        }
        let chats = try await ChatDay.days(source.chats(since: plan.readSince), calendar: calendar)
        try Task.checkCancellation()
        let rows = UsageRollup.daily(UsageRollup.deduplicated(events), providerID: providerID, calendar: calendar)

        let today = DayKey(now, calendar: calendar)
        if archive.coverageStart == nil {
            archive.coverageStart = min(rows.map(\.day).min() ?? today, today)
        }
        let sealedThrough = archive.sealedThrough, sealThrough = plan.sealThrough
        func seals(_ day: DayKey) -> Bool {
            day <= sealThrough && sealedThrough.map { $0 < day } ?? true
        }
        let sealing = rows.filter { seals($0.day) }
        if addsProjects || addsChats || !sealing.isEmpty || sealedThrough != sealThrough {
            if addsProjects {
                archive.rows = UsageRollup.addingProjects(to: archive.rows, from: rows)
                archive.hasProjects = true
            }
            archive.rows = UsageRollup.sorted(archive.rows + sealing)
            archive.chats = (archive.chats ?? [])
                + chats.filter { addsChats ? $0.day <= sealThrough : seals($0.day) }
            archive.sealedThrough = sealThrough
            try archives.save(archive)
            loaded[providerID] = archive
        }

        await source.discardEvents(before: sealThrough.advanced(by: 1, calendar: calendar).start(in: calendar))
        let history = ProviderHistory(
            archive: archive, live: rows.filter { $0.day > sealThrough },
            liveChats: chats.filter { $0.day > sealThrough }
        )
        if let revision {
            previous[providerID] = (revision, history)
        }
        return history
    }
}
