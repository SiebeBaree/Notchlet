import Foundation
import Observation

/// The latest snapshot per provider and the refresh loop: slow while the
/// panel is closed, every 60s while open, per-provider backoff on a rate
/// limit. A failing provider keeps its previous snapshot. Snapshots and
/// schedules are saved, so a relaunch or an update shows the last numbers
/// at once and does not fetch before they are due.
@Observable
final class UsageStore {
    enum ProviderState: Codable, Equatable {
        case ok
        case notAvailable(AuthProblem)
        case rateLimited
        case error
        /// Failed too, and the provider's status page says why.
        case down

        var analyticsName: String {
            switch self {
            case .ok: "ok"
            case .notAvailable: "not_available"
            case .rateLimited: "rate_limited"
            case .error: "error"
            case .down: "down"
            }
        }
    }

    struct Entry: Identifiable {
        var provider: any UsageProvider
        var snapshot: UsageSnapshot?
        var state: ProviderState?
        var schedule = RefreshSchedule()

        var id: String { provider.id }
    }

    /// Three columns fit side by side in the expanded panel. A column holds
    /// every account of its kind, so this counts kinds.
    static let maxActiveProviders = 3

    /// Closed-panel poll interval in minutes; the settings picker writes the
    /// same key. Unknown values fall back to 10.
    static let intervalDefaultsKey = "refreshIntervalMinutes"
    static let intervalChoicesMinutes = [3, 5, 10, 15, 30]
    private static let mainViewDefaultsKey = "mainView"

    /// Poll interval while the panel is open, and the age past which opening
    /// it triggers an immediate refetch.
    private static let openInterval: TimeInterval = 60

    private let defaults: UserDefaults
    private(set) var entries: [Entry]
    /// Unset means on when the CLI is installed, up to the cap; a stored
    /// choice always wins. Disabled providers keep their entry but are
    /// neither polled nor shown.
    private var providerEnabled: [String: Bool]
    /// Nil until someone changes which limits the main view shows.
    var mainView: MainViewLayout? {
        didSet {
            defaults.set(mainView.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.mainViewDefaultsKey)
        }
    }

    /// Whether the user has the notch open, not a notification holding it.
    private(set) var isPanelOpen = false
    /// Providers with a request in flight, for the refresh button.
    private(set) var fetchingIDs: Set<String> = []
    private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var cycle: Task<Void, Never>?
    @ObservationIgnored private var maintenance: Task<Void, Never>?
    private var isSuspended = false
    var nextBackgroundRefresh: (() -> Date?)?
    var backgroundRefresh: (() async -> Void)?
    /// Every successful fetch with the snapshot it replaced; the alerts
    /// hang off this.
    var snapshotObserver: ((any UsageProvider, _ previous: UsageSnapshot?, _ current: UsageSnapshot) -> Void)?
    var discoverProviders: (() async -> [any UsageProvider])?
    /// A provider found after launch needs its hooks.
    var providersDidChange: (() -> Void)?

    init(providers: [any UsageProvider], defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = providers.map { Self.entry(for: $0, defaults: defaults) }
        mainView = defaults.data(forKey: Self.mainViewDefaultsKey)
            .flatMap { try? JSONDecoder().decode(MainViewLayout.self, from: $0) }
        // Stored choices first, then installed CLIs fill the remaining slots
        // in registration order.
        var enabled: [String: Bool] = [:]
        for provider in providers {
            enabled[provider.id] = defaults.object(forKey: Self.enabledDefaultsKey(provider.id)) as? Bool
        }
        var onKinds = Set(providers.filter { enabled[$0.id] == true }.map(\.kind))
        for provider in providers where enabled[provider.id] == nil {
            let on = provider.isInstalled
                && (onKinds.contains(provider.kind) || onKinds.count < Self.maxActiveProviders)
            enabled[provider.id] = on
            if on {
                onKinds.insert(provider.kind)
            }
        }
        providerEnabled = enabled
    }

    static func enabledDefaultsKey(_ providerID: String) -> String {
        "providerEnabled.\(providerID)"
    }

    static func savedDefaultsKey(_ providerID: String) -> String {
        "usageSnapshot.\(providerID)"
    }

    private struct Saved: Codable {
        var snapshot: UsageSnapshot?
        var state: ProviderState?
        var schedule: RefreshSchedule
    }

    private static func entry(for provider: any UsageProvider, defaults: UserDefaults) -> Entry {
        let saved = defaults.data(forKey: savedDefaultsKey(provider.id))
            .flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        return Entry(
            provider: provider,
            snapshot: saved?.snapshot,
            state: saved?.state,
            schedule: saved?.schedule ?? RefreshSchedule()
        )
    }

    /// Another Claude or Codex account, at launch or signed in since. Each
    /// goes after the last entry of its kind, so accounts stay together. It
    /// joins a kind that is on, and otherwise only ever takes a free slot:
    /// updating must never switch off a provider someone was looking at. A
    /// known provider is swapped in only when its `setup` changed, say which
    /// account reads a shared transcripts folder, so that folder is never
    /// read twice; otherwise the one in place keeps its cached token.
    /// Returns whether anything changed.
    @discardableResult
    func adopt(_ providers: [any UsageProvider]) -> Bool {
        var added = false
        for provider in providers {
            if let index = entries.firstIndex(where: { $0.id == provider.id }) {
                if entries[index].provider.setup != provider.setup {
                    entries[index].provider = provider
                    added = true
                }
                continue
            }
            let stored = defaults.object(forKey: Self.enabledDefaultsKey(provider.id)) as? Bool
            let enabled = (stored ?? provider.isInstalled) && canEnable(provider.kind)
            let index = entries.lastIndex { $0.provider.kind == provider.kind }
                .map { $0 + 1 } ?? entries.endIndex
            entries.insert(Self.entry(for: provider, defaults: defaults), at: index)
            providerEnabled[provider.id] = enabled
            added = true
        }
        return added
    }

    /// The Providers page calls this, so an account signed in since launch
    /// shows up without a relaunch.
    func rediscover() {
        guard let discoverProviders else { return }
        Task { [weak self] in
            let providers = await discoverProviders()
            guard let self, adopt(providers) else { return }
            providersDidChange?()
            reschedule()
        }
    }

    private func save(at index: Int) {
        let entry = entries[index]
        let saved = Saved(snapshot: entry.snapshot, state: entry.state, schedule: entry.schedule)
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.savedDefaultsKey(entry.id))
    }

    func isEnabled(_ providerID: String) -> Bool {
        providerEnabled[providerID] ?? true
    }

    /// The kinds with at least one account on, in settings order.
    var enabledKinds: [String] {
        var seen: Set<String> = []
        return entries.filter { isEnabled($0.id) }.map(\.provider.kind).filter { seen.insert($0).inserted }
    }

    /// Another account of a kind that is on needs no slot.
    func canEnable(_ kind: String) -> Bool {
        let on = enabledKinds
        return on.contains(kind) || on.count < Self.maxActiveProviders
    }

    /// The limit the numbers on hand blame for an agent that just stopped.
    func stoppingWindow(of providerID: String) -> UsageWindow? {
        entries.first { $0.id == providerID }?.snapshot?.stoppingWindow
    }

    /// Ignores a request past the cap; the toggle is disabled then, so this
    /// only guards a race.
    func setEnabled(_ providerID: String, _ enabled: Bool) {
        guard let entry = entries.first(where: { $0.id == providerID }) else { return }
        if enabled, !isEnabled(providerID), !canEnable(entry.provider.kind) {
            return
        }
        providerEnabled[providerID] = enabled
        defaults.set(enabled, forKey: Self.enabledDefaultsKey(providerID))
        // Someone who turns a provider on wants to see it, whatever they
        // hid before.
        if enabled, mainView?.providerIDs.remove(providerID) != nil {
            mainView?.limits.removeAll { $0.providerID == providerID }
        }
        if !enabled {
            cycle?.cancel()
            maintenance?.cancel()
        }
        reschedule()
    }

    /// Error backoff included, not a rate limit: the user just changed how
    /// the provider signs in, but retrying into a rate limit only extends
    /// it. A provider that is off is fetched once anyway, outside a rate
    /// limit, so its settings page can say whether the login works.
    func refreshNow(_ providerID: String) {
        guard let index = entries.firstIndex(where: { $0.id == providerID }) else { return }
        entries[index].provider.retryCredentialAccess()
        entries[index].schedule.retryNow()
        if isEnabled(providerID) {
            reschedule()
        } else if nextDue(entries[index]) <= .now {
            Task { [weak self] in
                await self?.fetch([providerID], now: .now)
            }
        }
    }

    /// Something changed the numbers, such as a limit running out under an
    /// agent. Nobody pressed a button, so the provider's floor holds.
    func refreshSoon(_ providerID: String) {
        guard isEnabled(providerID), let index = entries.firstIndex(where: { $0.id == providerID }) else { return }
        entries[index].schedule.numbersChanged()
        reschedule()
    }

    /// The refresh button: every shown provider whose schedule allows it,
    /// outside the loop so the click never waits on the next wakeup.
    func refreshShownNow() {
        let now = Date.now
        let due = entries.filter { entry in
            isEnabled(entry.id) && !fetchingIDs.contains(entry.id)
                && entry.schedule.allowsManualRefresh(now: now)
        }.map(\.id)
        guard !due.isEmpty else { return }
        // Taken now, not when the task starts, so a second click in between
        // cannot pick the same providers.
        fetchingIDs.formUnion(due)
        Task { [weak self] in
            guard let self else { return }
            await fetch(due, now: now)
            // The fetch moved these providers' next due dates.
            reschedule()
        }
    }

    /// Opening shrinks the interval to `openInterval`, which makes anything
    /// older than that due now. Backoff still holds.
    func setPanelOpen(_ open: Bool) {
        guard open != isPanelOpen else { return }
        isPanelOpen = open
        reschedule()
    }

    /// Restarts the loop so a changed input (interval setting, wake from
    /// sleep) takes effect now.
    func reschedule() {
        refreshTask?.cancel()
        guard !isSuspended else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await refreshCycle()
                guard !Task.isCancelled else { return }
                startMaintenanceIfDue()
                guard let delay = timeUntilNextDue() else { return }
                try? await Task.sleep(for: .seconds(delay), tolerance: .seconds(min(delay * 0.1, 30)))
            }
        }
    }

    /// Rescheduling changes the next wakeup, not the ownership of work
    /// already in flight. Sleep and disabling a provider cancel that work.
    private func refreshCycle() async {
        if cycle == nil {
            cycle = Task(priority: .utility) { [weak self] in
                guard let self else { return }
                defer { cycle = nil }
                await refreshDueProviders()
            }
        }
        await cycle?.value
    }

    /// History and scanning stay serial, but a slow helper must not hold
    /// up usage refreshes. Completion updates the same scheduler's deadline.
    private func startMaintenanceIfDue() {
        guard maintenance == nil, let due = nextBackgroundRefresh?(), due <= .now,
              let backgroundRefresh else { return }
        maintenance = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                maintenance = nil
                reschedule()
            }
            await backgroundRefresh()
        }
    }

    func suspend() {
        isSuspended = true
        refreshTask?.cancel()
        cycle?.cancel()
        maintenance?.cancel()
    }

    func resume() {
        isSuspended = false
        reschedule()
    }

    func connectionRestored() {
        for index in entries.indices {
            entries[index].schedule.connectionRestored()
        }
        reschedule()
    }

    private var pollInterval: TimeInterval {
        if isPanelOpen {
            return Self.openInterval
        }
        let minutes = defaults.integer(forKey: Self.intervalDefaultsKey)
        return TimeInterval(Self.intervalChoicesMinutes.contains(minutes) ? minutes : 10) * 60
    }

    private func nextDue(_ entry: Entry) -> Date {
        entry.schedule.nextDue(
            interval: pollInterval, floor: entry.provider.minimumInterval,
            resets: entry.snapshot?.windows.compactMap(\.resetsAt) ?? []
        )
    }

    private func timeUntilNextDue() -> TimeInterval? {
        var due = entries.filter { isEnabled($0.id) }.map(nextDue)
        if maintenance == nil, let background = nextBackgroundRefresh?() {
            due.append(background)
        }
        let soonest = due.min()
        return soonest.map { max($0.timeIntervalSinceNow, 1) }
    }

    private func refreshDueProviders() async {
        let now = Date.now
        let due = entries.filter { entry in
            isEnabled(entry.id) && !fetchingIDs.contains(entry.id) && nextDue(entry) <= now
        }.map(\.id)
        guard !due.isEmpty else { return }
        await fetch(due, now: now)
    }

    /// By id, not index: `adopt` may insert an entry while this waits.
    private func fetch(_ ids: [String], now: Date) async {
        let fetching = ids.compactMap { id in entries.firstIndex { $0.id == id } }.map { index in
            entries[index].schedule.recordAttempt(now: now)
            fetchingIDs.insert(entries[index].id)
            return (id: entries[index].id, provider: entries[index].provider)
        }
        await withTaskGroup(of: (String, FetchOutcome).self) { group in
            for (id, provider) in fetching {
                group.addTask {
                    do {
                        return try await (id, .success(provider.fetchUsage()))
                    } catch let ProviderError.notAvailable(problem) {
                        return (id, .notAvailable(problem))
                    } catch let ProviderError.rateLimited(retryAfter) {
                        return (id, .rateLimited(retryAfter: retryAfter))
                    } catch is CancellationError {
                        return (id, .cancelled)
                    } catch let error as URLError where error.code == .cancelled {
                        return (id, .cancelled)
                    } catch {
                        let isDown = await provider.statusPage?.reportsOutage() ?? false
                        // Sleep can come while the status page is read.
                        return (id, Task.isCancelled ? .cancelled : .failed(isDown: isDown))
                    }
                }
            }
            for await (id, outcome) in group {
                apply(outcome, to: id)
            }
        }
        Analytics.updateProviderContext(
            activeProviders: entries.filter { isEnabled($0.id) && $0.state == .ok }.map(\.id)
        )
    }

    private enum FetchOutcome {
        case success(UsageSnapshot)
        case notAvailable(AuthProblem)
        case rateLimited(retryAfter: TimeInterval?)
        case failed(isDown: Bool)
        /// Sleep or a disabled provider, not a provider fault.
        case cancelled
    }

    private func apply(_ outcome: FetchOutcome, to id: String) {
        fetchingIDs.remove(id)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        switch outcome {
        case var .success(snapshot):
            let previous = entries[index].snapshot.flatMap { snapshot.isOtherAccount(than: $0) ? nil : $0 }
            snapshot.savedResets = snapshot.savedResets ?? previous?.savedResets
            entries[index].snapshot = snapshot
            snapshotObserver?(entries[index].provider, previous, snapshot)
            entries[index].schedule.recordSuccess()
            transition(at: index, to: .ok)
        case let .notAvailable(problem):
            // Nothing to back off from.
            entries[index].schedule.recordSuccess()
            transition(at: index, to: .notAvailable(problem))
        case let .rateLimited(retryAfter):
            entries[index].schedule.recordRateLimit(retryAfter: retryAfter)
            transition(at: index, to: .rateLimited)
        case let .failed(isDown):
            entries[index].schedule.recordError()
            transition(at: index, to: isDown ? .down : .error)
        case .cancelled:
            // No state change and no backoff; the recorded attempt still
            // holds the 30s spacing.
            break
        }
        save(at: index)
    }

    /// Only transitions are analytics events, never every refresh.
    private func transition(at index: Int, to newState: ProviderState) {
        let oldState = entries[index].state
        entries[index].state = newState
        if let oldState, oldState.analyticsName != newState.analyticsName {
            Analytics.capture(.providerStateChanged(provider: entries[index].id, state: newState))
        }
    }
}
