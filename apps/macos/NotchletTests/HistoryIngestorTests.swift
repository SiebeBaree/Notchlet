import Foundation
@testable import Notchlet
import os
import Testing

struct HistoryIngestorTests {
    private final class StubSource: UsageHistorySource, @unchecked Sendable {
        var events: [UsageEvent] = []
        var requestedSince: [Date?] = []
        var chats: [ChatLog] = []
        var error: Error?
        /// Runs once, while the first read is busy.
        var duringRead: (@Sendable () async throws -> Void)?

        func events(since: Date?) async throws -> [UsageEvent] {
            requestedSince.append(since)
            if let duringRead {
                self.duringRead = nil
                try await duringRead()
            }
            if let error {
                throw error
            }
            return events
        }

        func chats(since: Date?) async throws -> [ChatLog] { chats }
    }

    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func event(_ iso: String, model: String = "m", output: Int = 1) -> UsageEvent {
        UsageEvent(model: model, timestamp: date(iso), tokens: TokenCount(output: output))
    }

    private func temporaryStore() -> HistoryArchiveStore {
        HistoryArchiveStore(directory: FileManager.default.temporaryDirectory
            .appending(path: "notchlet-ingest-\(UUID().uuidString)"))
    }

    @Test func firstIngestSealsOldDaysAndKeepsRecentOnesLive() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let source = StubSource()
        source.events = [
            event("2026-08-20T10:00:00Z"),
            event("2026-09-01T10:00:00Z"), event("2026-09-01T11:00:00Z"),
            event("2026-09-02T10:00:00Z"),
            event("2026-09-03T10:00:00Z"),
        ]
        let ingestor = HistoryIngestor(archives: store, calendar: utc)

        let history = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))

        #expect(source.requestedSince == [nil])
        #expect(history.archive.coverageStart?.string == "2026-08-20")
        #expect(history.archive.sealedThrough?.string == "2026-09-01")
        #expect(history.archive.rows.map(\.day.string) == ["2026-08-20", "2026-09-01"])
        #expect(history.archive.rows[1].requests == 2)
        #expect(history.live.map(\.day.string) == ["2026-09-02", "2026-09-03"])
        #expect(store.load("p") == history.archive)
    }

    @Test func laterIngestsOnlySealWhatIsNewAndIgnoreSealedDays() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let source = StubSource()
        source.events = [event("2026-09-01T10:00:00Z"), event("2026-09-02T10:00:00Z")]
        let ingestor = HistoryIngestor(archives: store, calendar: utc)
        _ = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))

        // Two days later the log still holds the sealed day, now with an
        // extra recording of it (a resumed session copying old lines).
        source.events = [
            event("2026-09-01T10:00:00Z", output: 500),
            event("2026-09-02T10:00:00Z"), event("2026-09-03T10:00:00Z"), event("2026-09-05T10:00:00Z"),
        ]
        let history = try await ingestor.ingest("p", from: source, now: date("2026-09-05T15:00:00Z"))

        #expect(source.requestedSince.last == date("2026-09-02T00:00:00Z"))
        #expect(history.archive.sealedThrough?.string == "2026-09-03")
        #expect(history.archive.rows.map(\.day.string) == ["2026-09-01", "2026-09-02", "2026-09-03"])
        #expect(history.archive.rows[0].tokens.output == 1)
        #expect(history.live.map(\.day.string) == ["2026-09-05"])
        #expect(history.archive.coverageStart?.string == "2026-09-01")
    }

    @Test func anArchiveFromBeforeProjectsReadsTheLogsOnceMore() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("""
        {"version":1,"providerID":"p","coverageStart":"2026-08-01","sealedThrough":"2026-09-01","rows":[
          {"day":"2026-08-01","providerID":"p","model":"m","requests":9,
           "tokens":{"input":0,"cacheRead":0,"cacheWrite5m":0,"cacheWrite1h":0,"output":90}},
          {"day":"2026-09-01","providerID":"p","model":"m","requests":1,
           "tokens":{"input":0,"cacheRead":0,"cacheWrite5m":0,"cacheWrite1h":0,"output":1}}]}
        """.utf8).write(to: store.directory.appending(path: "p.json"))
        let source = StubSource()
        source.events = [event("2026-09-01T10:00:00Z"), event("2026-09-03T10:00:00Z")]
        source.events[0].project = "web"
        let ingestor = HistoryIngestor(archives: store, calendar: utc)

        let history = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))
        _ = try await ingestor.ingest("p", from: source, now: date("2026-09-03T16:00:00Z"))

        #expect(source.requestedSince == [nil, date("2026-09-02T00:00:00Z")])
        #expect(history.archive.rows.map(\.project) == [nil, "web"])
        #expect(history.archive.rows.map(\.tokens.output) == [90, 1])
        #expect(history.archive.coverageStart?.string == "2026-08-01")
        #expect(store.load("p") == history.archive)
    }

    @Test func anArchiveFromBeforeChatsReadsTheLogsOnceMore() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        var before = ProviderArchive(providerID: "p")
        before.sealedThrough = TestSupport.day("2026-09-01")
        before.hasProjects = true
        try store.save(before)
        let source = StubSource()
        func says(_ text: String, _ iso: String) -> ChatLog {
            ChatLog(messages: [.prompt([text], at: date(iso))])
        }
        source.chats = [
            says("pls", "2026-08-01T10:00:00Z"), says("ty", "2026-09-01T10:00:00Z"),
            says("go on", "2026-09-03T10:00:00Z"),
        ]
        let ingestor = HistoryIngestor(archives: store, calendar: utc)

        let history = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))

        #expect(source.requestedSince == [nil])
        #expect(history.archive.chats?.map(\.day.string) == ["2026-08-01", "2026-09-01"])
        #expect(history.chats.map(\.prompts) == [[1], [1], [2]])
        #expect(store.load("p") == history.archive)

        // The logs of August are gone by now.
        source.chats.removeFirst()
        let later = try await ingestor.ingest("p", from: source, now: date("2026-09-06T15:00:00Z"))
        #expect(source.requestedSince.last == date("2026-09-02T00:00:00Z"))
        #expect(later.archive.chats?.map(\.day.string) == ["2026-08-01", "2026-09-01", "2026-09-03"])
        #expect(later.liveChats.isEmpty)
    }

    @Test func anEmptyFirstIngestStartsCoverageToday() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let ingestor = HistoryIngestor(archives: store, calendar: utc)

        let history = try await ingestor.ingest("p", from: StubSource(), now: date("2026-09-03T15:00:00Z"))

        #expect(history.archive.coverageStart?.string == "2026-09-03")
        #expect(history.archive.sealedThrough?.string == "2026-09-01")
        #expect(history.rows.isEmpty)
    }

    @Test func anIngestThatArrivesDuringAnotherJoinsIt() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let source = StubSource()
        source.events = [event("2026-08-20T10:00:00Z")]
        let ingestor = HistoryIngestor(archives: store, calendar: utc)
        let later = date("2026-09-10T15:00:00Z")
        let second = OSAllocatedUnfairLock<Task<ProviderHistory, any Error>?>(initialState: nil)
        source.duringRead = {
            let task = Task { try await ingestor.ingest("p", from: source, now: later) }
            second.withLock { $0 = task }
            // Long enough for it to get in line.
            try await Task.sleep(for: .milliseconds(200))
        }

        let a = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))
        let b = try await second.withLock { $0 }?.value

        #expect(source.requestedSince.count == 1)
        #expect(a == b)
        #expect(a.archive.sealedThrough?.string == "2026-09-01")
        #expect(await ingestor.archive(for: "p") == a.archive)
    }

    @Test func aFailingSourceLeavesTheArchiveAlone() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let source = StubSource()
        source.events = [event("2026-08-20T10:00:00Z")]
        let ingestor = HistoryIngestor(archives: store, calendar: utc)
        let before = try await ingestor.ingest("p", from: source, now: date("2026-09-03T15:00:00Z"))

        source.error = CocoaError(.fileReadNoPermission)
        await #expect(throws: CocoaError.self) {
            try await ingestor.ingest("p", from: source, now: date("2026-09-10T15:00:00Z"))
        }
        #expect(await ingestor.archive(for: "p") == before.archive)
        #expect(store.load("p") == before.archive)
    }

    @Test func sealingEvictsCodexEventsWithoutLosingItsRunningCounter() async throws {
        let store = temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let logs = store.directory.appending(path: "logs")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appending(path: "session.jsonl")
        func line(_ day: String, _ output: Int) -> String {
            "{\"timestamp\":\"\(day)T10:00:00Z\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":{\"total_token_usage\":{\"input_tokens\":0,\"cached_input_tokens\":0,\"output_tokens\":\(output)}}}}\n"
        }
        try Data((line("2026-09-01", 100) + line("2026-09-03", 150)).utf8).write(to: file)
        let source = CodexHistorySource(roots: [logs])
        let ingestor = HistoryIngestor(archives: store, calendar: utc)
        let now = date("2026-09-03T15:00:00Z")
        let first = try await ingestor.ingest("codex", from: source, now: now)
        #expect(first.archive.rows.first?.tokens.output == 100)
        #expect(first.live.first?.tokens.output == 50)
        #expect(try await source.events(since: nil).map(\.tokens.output) == [50])
        #expect(try await ingestor.ingest("codex", from: source, now: now) == first)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(line("2026-09-03", 200).utf8))
        try handle.close()
        let updated = try await ingestor.ingest("codex", from: source, now: now)
        #expect(updated.archive == first.archive)
        #expect(updated.live.first?.tokens.output == 100)
        #expect(updated.live.first?.requests == 2)
    }
}
