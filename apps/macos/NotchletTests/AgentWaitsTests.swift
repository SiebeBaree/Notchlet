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

    @Test func aLimitThatIsBackOnlyFreesTheAgentsItStopped() {
        let service = makeWaits([
            wait("a", .stopped, project: "website", ago: 60), wait("b", .stopped), wait("c", .stopped, ago: 30),
            wait("d", .stopped, .codex), wait("late", .stopped, ago: -60),
        ])
        #expect(service.stoppedProjects(of: "claude-code") == ["website", "boat"])

        service.limitIsBack(for: "claude-code", asOf: now.addingTimeInterval(1))

        #expect(service.waits.filter { $0.kind == .canGoOn }.map(\.sessionID) == ["a", "b", "c"])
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
