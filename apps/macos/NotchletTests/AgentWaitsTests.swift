import Foundation
@testable import Notchlet
import Testing

struct AgentWaitsTests {
    private let now = Date(timeIntervalSince1970: 1_787_990_000)

    private func wait(
        _ id: String, _ kind: AgentWait.Kind, _ provider: AgentCLI = .claudeCode, project: String? = "boat",
        ago: TimeInterval = 0
    ) -> AgentWait {
        AgentWait(
            provider: provider, sessionID: id, kind: kind, host: nil, project: project,
            since: now.addingTimeInterval(-ago)
        )
    }

    private func makeWaits(_ waits: [AgentWait]) -> AgentWaits {
        let service = AgentWaits(installedProviderIDs: { [] })
        service.show(waits)
        return service
    }

    @Test func whoNeedsSomeoneMostIsListedFirst() {
        let listed = AgentWait.listed([
            wait("done", .finished), wait("back", .canGoOn), wait("old", .needsInput, ago: 60),
            wait("stopped", .stopped), wait("new", .needsInput),
        ])
        #expect(listed.map(\.sessionID) == ["new", "old", "stopped", "back", "done"])
    }

    @Test func openingTheNotchStopsTheLineAndKeepsTheList() {
        let service = makeWaits([wait("a", .finished), wait("b", .stopped), wait("gone", .finished, ago: 13 * 3600)])
        #expect(service.lineKind == .stopped)

        service.markSeen(now: now)

        #expect(service.lineKind == nil)
        #expect(!service.isWaiting)
        #expect(service.waits.map(\.sessionID) == ["a", "b"])
    }

    private func limit(_ id: String, _ days: Double, used: Double) -> UsageWindow {
        let duration = days * 24 * 3600
        return UsageWindow(
            id: id, label: id == "fable" ? "Fable" : UsageWindow.label(forDuration: duration), duration: duration,
            usedFraction: used, resetsAt: now.addingTimeInterval(duration)
        )
    }

    private func numbers(
        session: Double, weekly: Double = 0.5, fable: Double = 0, after seconds: TimeInterval
    ) -> UsageSnapshot {
        UsageSnapshot(
            windows: [limit("session", 5 / 24, used: session), limit("weekly", 7, used: weekly),
                      limit("fable", 7, used: fable)],
            fetchedAt: now.addingTimeInterval(seconds)
        )
    }

    @Test func aLimitThatIsBackFreesTheAgentsItStopped() {
        var other = wait("other", .stopped)
        other.accountID = "claude-code-work"
        let service = makeWaits([
            wait("b", .stopped), wait("a", .stopped, project: "website", ago: 60), wait("c", .stopped, ago: 30),
            wait("codex", .stopped, .codex), wait("late", .stopped, ago: -600), other,
        ])

        // A limit for one model may not be the agent's.
        #expect(service.snapshotDidChange(
            providerID: "claude-code", current: numbers(session: 1, fable: 1, after: 5)
        ) == nil)
        #expect(service.waits.allSatisfy { $0.kind == .stopped })
        #expect(service.waits.filter { $0.stoppedBy?.id == "session" }.map(\.sessionID) == ["b", "a", "c"])

        let freed = service.snapshotDidChange(providerID: "claude-code", current: numbers(session: 0, after: 60))

        #expect(freed?.limit.id == "session")
        #expect(freed?.projects == ["website", "boat"])
        #expect(service.waits.filter { $0.kind == .canGoOn }.map(\.sessionID) == ["b", "a", "c"])
    }

    @Test func onlyAnEmptyLimitKeepsHoldingAnAgentAnotherOneStopped() {
        let service = makeWaits([wait("a", .stopped)])
        _ = service.snapshotDidChange(providerID: "claude-code", current: numbers(session: 1, weekly: 1, after: 5))

        _ = service.snapshotDidChange(providerID: "claude-code", current: numbers(session: 1, after: 10))
        #expect(service.waits.first?.stoppedBy?.id == "session")
        #expect(service.snapshotDidChange(
            providerID: "claude-code", current: numbers(session: 0, weekly: 1, after: 15)
        ) == nil)
        #expect(service.waits.first?.stoppedBy?.id == "weekly")

        #expect(service.snapshotDidChange(
            providerID: "claude-code", current: numbers(session: 0.92, weekly: 0, fable: 1, after: 20)
        )?.limit.id == "weekly")
    }

    @Test func throttlingWithoutALimitIsNoNews() {
        let service = makeWaits([wait("a", .stopped)])
        #expect(service.snapshotDidChange(providerID: "claude-code", current: numbers(session: 0.4, after: 5)) == nil)
        #expect(service.waits.map(\.kind) == [.canGoOn])
    }

    @Test func anAgentAWeeklyLimitStoppedIsKeptUntilAfterItsReset() {
        var held = wait("held", .stopped, ago: 3 * 24 * 3600)
        held.stoppedBy = limit("weekly", 7, used: 1)
        let service = makeWaits([held, wait("no numbers", .stopped, ago: 13 * 3600)])

        service.markSeen(now: now)
        #expect(service.waits.map(\.sessionID) == ["held"])
        service.markSeen(now: now.addingTimeInterval(7 * 24 * 3600 + 13 * 3600))
        #expect(service.waits.isEmpty)
    }

    @Test func rowsSayWhatHappenedAndSinceWhen() {
        let limit = UsageWindow(
            id: "weekly", label: "Weekly", duration: 7 * 24 * 3600, usedFraction: 1,
            resetsAt: now.addingTimeInterval(3600)
        )
        func row(_ wait: AgentWait, _ limit: UsageWindow? = nil) -> [String] {
            [WaitCopy.title(wait), WaitCopy.detail(wait, limit: limit), WaitCopy.time(wait, limit: limit, now: now)]
        }

        #expect(row(wait("a", .needsInput, ago: 370)) == ["boat", "Claude Code is asking", "6 min"])
        #expect(row(wait("a", .finished, .codex, project: nil, ago: 3900)) == ["Codex", "is done", "1h 5m"])
        #expect(row(wait("a", .stopped)) == ["boat", "Claude Code hit a limit", "now"])
        let stopped = row(wait("a", .stopped), limit)
        #expect(stopped[1] == "Claude Code hit the weekly limit")
        #expect(stopped[2].hasPrefix("back "))
    }
}
