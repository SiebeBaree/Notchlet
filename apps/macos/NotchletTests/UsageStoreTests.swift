import Foundation
@testable import Notchlet
import os
import Testing

/// Default visibility under the active-provider cap, against a throwaway
/// defaults suite so the real settings are never touched.
struct UsageStoreTests {
    private actor Gate {
        var calls = 0
        var cancellations = 0
        private var release: CheckedContinuation<Void, any Error>?
        private var started: CheckedContinuation<Void, Never>?

        func fetch() async throws {
            calls += 1
            started?.resume()
            started = nil
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { release = $0 }
            } onCancel: {
                Task { await self.cancel() }
            }
        }

        func waitUntilStarted(after previousCalls: Int = 0) async {
            if calls > previousCalls {
                return
            }
            await withCheckedContinuation { started = $0 }
        }

        func finish() {
            release?.resume(); release = nil
        }

        func cancel() {
            cancellations += 1
            release?.resume(throwing: CancellationError())
            release = nil
        }
    }

    private struct SlowProvider: UsageProvider {
        let gate: Gate
        let id = "slow"
        let name = "Slow"
        let isInstalled = true
        let logoAssetName = "ClaudeLogo"
        let authOptions: [AuthOption] = []
        let signInHint = ""

        func fetchUsage() async throws -> UsageSnapshot {
            try await gate.fetch()
            return UsageSnapshot(windows: [], fetchedAt: .now)
        }
    }

    @Test func twoQuickRefreshClicksFetchOnce() async {
        let gate = Gate()
        let store = UsageStore(providers: [SlowProvider(gate: gate)], defaults: defaults)
        store.refreshShownNow()
        store.refreshShownNow()
        await gate.waitUntilStarted()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await gate.calls == 1)

        await gate.finish()
        while !store.fetchingIDs.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        store.suspend()
    }

    @Test func hoverReschedulingJoinsTheCurrentFetchAndMaintenanceRunsOnce() async {
        let gate = Gate()
        let store = UsageStore(providers: [SlowProvider(gate: gate)], defaults: defaults)
        var maintenanceCalls = 0
        var completed: CheckedContinuation<Void, Never>?
        var nextMaintenance = Date.distantPast
        store.nextBackgroundRefresh = { nextMaintenance }
        store.backgroundRefresh = {
            maintenanceCalls += 1
            nextMaintenance = .distantFuture
            completed?.resume()
            completed = nil
        }
        store.reschedule()
        await gate.waitUntilStarted()
        for _ in 0 ..< 10 {
            store.setPanelOpen(true)
            store.setPanelOpen(false)
        }
        await withCheckedContinuation { continuation in
            completed = continuation
            Task { await gate.finish() }
        }
        store.suspend()
        #expect(await gate.calls == 1)
        #expect(await gate.cancellations == 0)
        #expect(maintenanceCalls == 1)
        #expect(store.entries.first?.state == .ok)
    }

    @Test func sleepCancelsMaintenanceAndWakeResumesThroughTheSameScheduler() async {
        let store = UsageStore(providers: [], defaults: defaults)
        let gate = Gate()
        var completed: CheckedContinuation<Void, Never>?
        var calls = 0
        var nextMaintenance = Date.distantPast
        store.nextBackgroundRefresh = { nextMaintenance }
        store.backgroundRefresh = {
            calls += 1
            if calls == 1 {
                try? await gate.fetch()
            } else {
                nextMaintenance = .distantFuture
            }
            completed?.resume()
            completed = nil
        }
        store.reschedule()
        await gate.waitUntilStarted()
        await withCheckedContinuation { continuation in
            completed = continuation
            store.suspend()
        }
        #expect(await gate.cancellations == 1)
        await withCheckedContinuation { continuation in
            completed = continuation
            store.resume()
        }
        store.suspend()
        #expect(calls == 2)
    }

    @Test func usageRefreshContinuesWhileMaintenanceIsBlocked() async {
        let provider = Gate()
        let maintenance = Gate()
        let store = UsageStore(providers: [SlowProvider(gate: provider)], defaults: defaults)
        defer { store.suspend() }
        var nextMaintenance = Date.distantPast
        store.nextBackgroundRefresh = { nextMaintenance }
        store.backgroundRefresh = {
            try? await maintenance.fetch()
            nextMaintenance = .distantFuture
        }
        store.reschedule()
        await provider.waitUntilStarted()
        await provider.finish()
        await maintenance.waitUntilStarted()

        store.refreshNow("slow")
        await provider.waitUntilStarted(after: 1)
        #expect(await provider.calls == 2)
        #expect(await maintenance.calls == 1)
        await provider.finish()
    }

    private struct InstantProvider: UsageProvider {
        let id = "instant"
        let name = "Instant"
        let isInstalled = true
        let logoAssetName = "ClaudeLogo"
        let authOptions: [AuthOption] = []
        let signInHint = ""
        let snapshot: UsageSnapshot

        func fetchUsage() async throws -> UsageSnapshot {
            snapshot
        }
    }

    @Test func aRelaunchKeepsTheNumbersAndDoesNotRefetch() async {
        let window = UsageWindow(id: "session", label: "5h", duration: 5 * 3600, usedFraction: 0.4, resetsAt: nil)
        let snapshot = UsageSnapshot(windows: [window], fetchedAt: Date(timeIntervalSince1970: 1_791_296_411))
        let first = UsageStore(providers: [InstantProvider(snapshot: snapshot)], defaults: defaults)
        await withCheckedContinuation { continuation in
            first.snapshotObserver = { _, _, _ in continuation.resume() }
            first.reschedule()
        }
        first.suspend()

        let relaunched = UsageStore(providers: [InstantProvider(snapshot: snapshot)], defaults: defaults)
        let entry = relaunched.entries[0]
        #expect(entry.snapshot == snapshot)
        #expect(entry.state == .ok)
        #expect(entry.schedule.nextDue(interval: 600) > .now)
    }

    /// Its answers in turn.
    private struct ScriptedProvider: UsageProvider {
        let id = "scripted"
        let name = "Scripted"
        let isInstalled = true
        let logoAssetName = "ClaudeLogo"
        let authOptions: [AuthOption] = []
        let signInHint = ""
        let answers: OSAllocatedUnfairLock<[UsageSnapshot]>

        func fetchUsage() async throws -> UsageSnapshot {
            answers.withLock { $0.removeFirst() }
        }
    }

    @Test func anotherAccountStartsWithoutThePreviousNumbers() async {
        let reset = SavedReset(windowIDs: ["weekly"])
        func snapshot(_ account: String, resets: [SavedReset]? = nil) -> UsageSnapshot {
            UsageSnapshot(windows: [], fetchedAt: .now, savedResets: resets, accountKey: account)
        }
        let answers = [snapshot("a", resets: [reset]), snapshot("a"), snapshot("b")]
        let provider = ScriptedProvider(answers: OSAllocatedUnfairLock(initialState: answers))
        let store = UsageStore(providers: [provider], defaults: defaults)
        defer { store.suspend() }

        var changes: [(before: UsageSnapshot?, after: UsageSnapshot)] = []
        for _ in answers {
            await withCheckedContinuation { continuation in
                store.snapshotObserver = { _, before, after in
                    changes.append((before, after))
                    continuation.resume()
                }
                store.refreshNow(provider.id)
            }
            while !store.fetchingIDs.isEmpty {
                await Task.yield()
            }
        }

        #expect(changes.map(\.before?.accountKey) == [nil, "a", nil])
        #expect(changes.map(\.after.savedResets) == [[reset], [reset], nil])
    }

    private struct StubProvider: UsageProvider {
        let id: String
        let isInstalled: Bool
        /// Accounts of one CLI share a kind; by default each stub is its own.
        var accountOf: String?
        var kind: String { accountOf ?? id }
        var name: String { id }
        var logoAssetName: String { "ClaudeLogo" }
        var authOptions: [AuthOption] { [] }
        var signInHint: String { "" }

        func fetchUsage() async throws -> UsageSnapshot {
            throw ProviderError.notAvailable(.signedOut)
        }
    }

    private let ids = ["test-a", "test-b", "test-c", "test-d"]
    private let defaults: UserDefaults

    init() {
        let suite = "notchlet-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func installedProvidersFillTheSlotsInOrder() {
        let store = UsageStore(providers: ids.map { StubProvider(id: $0, isInstalled: true) }, defaults: defaults)

        #expect(ids.map(store.isEnabled) == [true, true, true, false])
        #expect(!store.canEnable("test-d"))
    }

    @Test func storedChoicesWinOverInstalledDefaults() {
        defaults.set(false, forKey: UsageStore.enabledDefaultsKey("test-a"))
        defaults.set(true, forKey: UsageStore.enabledDefaultsKey("test-d"))
        let store = UsageStore(providers: ids.map { StubProvider(id: $0, isInstalled: true) }, defaults: defaults)

        // a is off by choice, d on by choice, so b and c take the two open slots.
        #expect(ids.map(store.isEnabled) == [false, true, true, true])
    }

    @Test func uninstalledProvidersStayOff() {
        let store = UsageStore(
            providers: ids.map { StubProvider(id: $0, isInstalled: $0 == "test-b") },
            defaults: defaults
        )

        #expect(ids.map(store.isEnabled) == [false, true, false, false])
        #expect(store.canEnable("test-a"))
    }

    @Test func enablingPastTheCapIsIgnored() {
        let store = UsageStore(providers: ids.map { StubProvider(id: $0, isInstalled: true) }, defaults: defaults)

        store.setEnabled("test-d", true)
        #expect(!store.isEnabled("test-d"))

        store.setEnabled("test-a", false)
        store.setEnabled("test-d", true)
        #expect(ids.map(store.isEnabled) == [false, true, true, true])
    }

    private struct OtherProvider: UsageProvider {
        let id: String
        var name: String { id }
        var isInstalled: Bool { true }
        var logoAssetName: String { "ClaudeLogo" }
        var authOptions: [AuthOption] { [] }
        var signInHint: String { "" }

        func fetchUsage() async throws -> UsageSnapshot {
            throw ProviderError.notAvailable(.signedOut)
        }
    }

    /// Slots count kinds, so another account of a kind that is on joins it
    /// even with every slot taken.
    @Test func anAccountFoundLaterJoinsItsKindWithoutASlot() {
        let store = UsageStore(
            providers: [StubProvider(id: "test-a", isInstalled: true, accountOf: "stub")]
                + ["x", "y"].map { OtherProvider(id: $0) },
            defaults: defaults
        )
        #expect(store.adopt([
            StubProvider(id: "test-a", isInstalled: true, accountOf: "stub"),
            StubProvider(id: "test-b", isInstalled: true, accountOf: "stub"),
        ]))
        #expect(store.entries.map(\.id) == ["test-a", "test-b", "x", "y"])
        #expect(["test-a", "test-b", "x", "y"].allSatisfy(store.isEnabled))
        #expect(store.enabledKinds == ["stub", "x", "y"])

        // On by an earlier choice, but a new kind finds the slots full.
        defaults.set(true, forKey: UsageStore.enabledDefaultsKey("z"))
        store.adopt([OtherProvider(id: "z")])
        #expect(!store.isEnabled("z"))

        #expect(!store.adopt([StubProvider(id: "test-b", isInstalled: true, accountOf: "stub")]))
    }

    @Test func turningAKindOffFreesItsSlotForAnother() {
        let store = UsageStore(
            providers: ["a", "b"].map { StubProvider(id: $0, isInstalled: true, accountOf: "stub") }
                + ["x", "y", "z"].map { OtherProvider(id: $0) },
            defaults: defaults
        )
        #expect(!store.isEnabled("z"))

        store.setEnabled("a", false)
        #expect(!store.canEnable("z"))
        store.setEnabled("b", false)
        store.setEnabled("z", true)
        #expect(store.enabledKinds == ["x", "y", "z"])
    }

    @Test func rediscoveryUpdatesAnAccountWhoseSetupChanged() {
        let dir = URL(filePath: "/tmp/notchlet-shared")
        let owner = ClaudeCodeAccount(configDir: dir, label: "shared")
        var follower = owner
        follower.transcriptDirectories = []
        var linked = follower
        linked.links = [URL(filePath: "/tmp/notchlet-link")]
        let store = UsageStore(providers: [ClaudeCodeUsageProvider(account: owner)], defaults: defaults)

        #expect(!store.adopt([ClaudeCodeUsageProvider(account: owner)]))
        #expect(store.adopt([ClaudeCodeUsageProvider(account: follower)]))
        #expect(store.entries[0].provider.history == nil)
        #expect(store.adopt([ClaudeCodeUsageProvider(account: linked)]))
        #expect(store.entries.count == 1)
        #expect(store.entries[0].provider.setup == AnyHashable(linked))
    }

    @Test func aFetchInFlightLandsOnItsOwnProviderAfterAnInsert() async {
        let gate = Gate()
        let store = UsageStore(
            providers: [StubProvider(id: "test-a", isInstalled: false, accountOf: "stub"), SlowProvider(gate: gate)],
            defaults: defaults
        )
        store.refreshShownNow()
        await gate.waitUntilStarted()

        store.adopt([StubProvider(id: "test-b", isInstalled: false, accountOf: "stub")])
        await gate.finish()
        while !store.fetchingIDs.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        store.suspend()

        #expect(store.entries.map(\.id) == ["test-a", "test-b", "slow"])
        #expect(store.entries[1].state == nil)
        #expect(store.entries[2].state == .ok)
    }
}
