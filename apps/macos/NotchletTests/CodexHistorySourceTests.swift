import Foundation
@testable import Notchlet
import Testing

struct CodexHistorySourceTests {
    /// Real lines from a Codex 0.147 rollout, the system prompt removed.
    private static let sessionMeta = """
    {"timestamp":"2026-08-06T05:31:51.757Z","type":"session_meta","payload":{"id":"019fd58e-71a4-76d0-96e5-b0331fdcec26","timestamp":"2026-08-06T05:31:50.053Z","cwd":"/Users/me/project","originator":"Codex Desktop","cli_version":"0.147.0-alpha.1.2","source":"vscode","thread_source":"automation","base_instructions":{"text":"You are Codex."}}}
    """
    private static let taskStarted = """
    {"timestamp":"2026-08-06T05:31:51.784Z","type":"event_msg","payload":{"type":"task_started","turn_id":"019fd58e-7853","started_at":1785994311,"model_context_window":258400}}
    """
    private static let turnContext = """
    {"timestamp":"2026-08-06T05:31:53.107Z","type":"turn_context","payload":{"turn_id":"019fd58e-7853","cwd":"/Users/me/project","model":"gpt-5.6-luna","effort":"max","summary":"auto"}}
    """
    private static let firstCall = """
    {"timestamp":"2026-08-06T05:32:12.282Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":20677,"cached_input_tokens":9984,"cache_write_input_tokens":0,"output_tokens":974,"reasoning_output_tokens":395,"total_tokens":21651},"last_token_usage":{"input_tokens":20677,"cached_input_tokens":9984,"cache_write_input_tokens":0,"output_tokens":974,"reasoning_output_tokens":395,"total_tokens":21651},"model_context_window":258400},"rate_limits":null}}
    """
    private static let secondCall = """
    {"timestamp":"2026-08-06T05:32:26.043Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":55230,"cached_input_tokens":30208,"cache_write_input_tokens":0,"output_tokens":1689,"reasoning_output_tokens":567,"total_tokens":56919},"last_token_usage":{"input_tokens":34553,"cached_input_tokens":20224,"cache_write_input_tokens":0,"output_tokens":715,"reasoning_output_tokens":172,"total_tokens":35268},"model_context_window":258400},"rate_limits":null}}
    """
    /// Shape from Codex's `ThreadSettingsAppliedEvent`, other settings removed.
    private static let settingsApplied = """
    {"timestamp":"2026-08-06T05:31:52.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_id":"019fd58e-71a4-76d0-96e5-b0331fdcec26","thread_settings":{"model":"gpt-5.6-luna","model_provider_id":"openai","service_tier":"priority","cwd":"/Users/me/project"}}}
    """
    private static let reasoning = """
    {"timestamp":"2026-08-06T05:32:00.000Z","type":"response_item","payload":{"type":"reasoning","summary":[{"type":"summary_text","text":"token_count is a word here"}]}}
    """

    private func events(_ lines: [String]) -> [UsageEvent] {
        var state = CodexLogParser.initialState
        return lines.compactMap { CodexLogParser.parse(Data($0.utf8), state: &state) }
    }

    /// With the real scanner. The thread of July is compressed the way
    /// Codex does it, and its last request came without a plan.
    @Test func plansComeFromPlainAndCompressedThreads() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "codex-plans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let july = try #require(Data(base64Encoded: """
        KLUv/WA/AE0EALLIGxtgiduAe/xiUwuHRmMxSXpFEQPl32oORABYECfFe2+34aN47117bVtcYrUJVVryvLIS04utTdpqOdptON8KvI7e3LQksR5aP3lFtXWUO7qBYalZEfq8OqePTkBEACYeA+QwBGgEEESed0w1o2z1nwgAF1JRMpvScBKF5S0SOlV4DYpeBs4J
        """))
        try july.write(to: root.appending(path: "rollout-2026-07-12T10-00-00-a.jsonl.zst"))
        let october = """
        {"timestamp":"2026-10-09T10:00:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"plus"}}}
        {"timestamp":"2026-10-09T11:00:00.000Z","type":"response_item","payload":{"text":"\\"plan_type\\":\\"pro\\""}}

        """
        try Data(october.utf8).write(to: root.appending(path: "rollout-2026-10-09T10-00-00-b.jsonl"))

        let plans = await CodexHistorySource(roots: [root]).plans().sorted { $0.date < $1.date }
        #expect(plans == [
            LoggedPlan(
                date: TestSupport.date("2026-07-12T10:00:00Z"), plan: UsagePlan(name: "ChatGPT Pro", monthlyPrice: 100)
            ),
            LoggedPlan(
                date: TestSupport.date("2026-10-09T10:00:00Z"), plan: UsagePlan(name: "ChatGPT Plus", monthlyPrice: 20)
            ),
        ])
    }

    @Test func eachCallIsItsTurnDeltaWithCachedTokensSplitOut() {
        let events = events([
            Self.sessionMeta,
            Self.taskStarted,
            Self.turnContext,
            Self.reasoning,
            Self.firstCall,
            Self.secondCall,
        ])

        #expect(events.count == 2)
        #expect(events.map(\.model) == ["gpt-5.6-luna", "gpt-5.6-luna"])
        #expect(events[0].tokens == TokenCount(input: 20677 - 9984, cacheRead: 9984, output: 974))
        #expect(events[1].tokens == TokenCount(input: 34553 - 20224, cacheRead: 20224, output: 715))
        #expect(events[1].timestamp == ISO8601DateFormatter().date(from: "2026-08-06T05:32:26Z"))
        #expect(events.allSatisfy { $0.id == nil })
        #expect(events.allSatisfy { $0.project == "project" })
    }

    @Test(arguments: [("priority", "gpt-5.6-luna-fast"), ("ultrafast", "gpt-5.6-luna-ultrafast"),
                      ("flex", "gpt-5.6-luna"), ("default", "gpt-5.6-luna")])
    func theServiceTierNamesTheModel(tier: String, model: String) {
        let tiered = Self.settingsApplied.replacingOccurrences(of: "priority", with: tier)
        let untiered = Self.settingsApplied.replacingOccurrences(of: #""service_tier":"priority","#, with: "")
        let events = events([tiered, Self.turnContext, Self.firstCall, untiered, Self.secondCall])
        #expect(events.map(\.model) == [model, "gpt-5.6-luna"])
    }

    @Test func cacheWritesAreSplitOutOfInput() {
        let written = Self.firstCall.replacingOccurrences(
            of: #""cache_write_input_tokens":0"#,
            with: #""cache_write_input_tokens":4000"#
        )
        let older = Self.firstCall.replacingOccurrences(of: #""cache_write_input_tokens":0,"#, with: "")

        #expect(events([Self.turnContext, written])[0].tokens
            == TokenCount(input: 20677 - 9984 - 4000, cacheRead: 9984, cacheWrite5m: 4000, output: 974))
        #expect(events([Self.turnContext, older])[0].tokens
            == TokenCount(input: 20677 - 9984, cacheRead: 9984, output: 974))
    }

    @Test func aRepeatedTotalIsNotASecondCall() {
        let events = events([Self.turnContext, Self.firstCall, Self.firstCall, Self.secondCall])
        #expect(events.count == 2)
    }

    @Test func withoutADeltaTheTotalsDifferenceCounts() {
        let stripped = [Self.firstCall, Self.secondCall].map {
            $0.replacingOccurrences(of: #""last_token_usage":\{[^}]*\},"#, with: "", options: .regularExpression)
        }
        let events = events([Self.turnContext] + stripped)

        #expect(events.count == 2)
        #expect(events[0].tokens == TokenCount(input: 20677 - 9984, cacheRead: 9984, output: 974))
        #expect(events[1].tokens == TokenCount(input: 34553 - 20224, cacheRead: 20224, output: 715))
    }

    @Test func aTurnInAnotherFolderCountsForThatProject() {
        let moved = Self.turnContext.replacingOccurrences(of: "/Users/me/project", with: "/Users/me/other")
        let events = events([
            Self.sessionMeta, Self.taskStarted, Self.turnContext, Self.firstCall, moved, Self.secondCall,
        ])
        #expect(events.map(\.project) == ["project", "other"])
    }

    @Test func aCallBeforeAnyTurnContextHasNoModel() {
        let events = events([Self.firstCall])
        #expect(events.count == 1)
        #expect(events[0].model == nil)
    }

    @Test func skipsLinesWithoutUsage() {
        let nullInfo = """
        {"timestamp":"2026-08-05T08:27:06.927Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex"}}}
        """
        #expect(events([Self.turnContext, nullInfo, Self.reasoning, "", "not json"]).isEmpty)
    }

    @Test func aChildThreadDropsTheReplayOfItsParent() {
        let child = Self.sessionMeta.replacingOccurrences(
            of: #""thread_source":"automation""#,
            with: #""thread_source":"subagent""#
        )
        // Replayed before the thread's own first turn starts.
        let replayed = Self.firstCall.replacingOccurrences(
            of: "2026-08-06T05:32:12.282Z",
            with: "2026-08-06T05:31:50.900Z"
        )
        let events = events([child, Self.turnContext, replayed, Self.taskStarted, Self.secondCall])

        #expect(events.count == 1)
        #expect(events[0].tokens == TokenCount(input: 34553 - 20224, cacheRead: 20224, output: 715))
    }

    @Test func aForkedThreadIsAChildToo() {
        let forked = Self.sessionMeta.replacingOccurrences(
            of: #""source":"vscode""#, with: #""source":"vscode","forked_from_id":"019fd58e-0000""#
        )
        #expect(events([forked, Self.turnContext, Self.firstCall]).isEmpty)
        #expect(events([forked, Self.turnContext, Self.taskStarted, Self.firstCall]).count == 1)

        let nested = Self.sessionMeta.replacingOccurrences(
            of: #""source":"vscode""#, with: #""source":{"subagent":{"other":"guardian"}}"#
        )
        #expect(events([nested, Self.turnContext, Self.firstCall]).isEmpty)
    }

    @Test func countsWhatIsSaidInAChat() {
        func messages(_ lines: [String]) -> [ChatMessage] {
            var state = CodexLogParser.initialState
            return lines.compactMap { line in
                _ = CodexLogParser.parse(Data(line.utf8), state: &state)
                return CodexLogParser.message(in: Data(line.utf8), state: state)
            }
        }
        let typed = """
        {"timestamp":"2026-08-06T05:32:01.000Z","type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"text","text":"pls fix it"}]}}}
        """
        let olderReply = """
        {"timestamp":"2026-08-06T05:32:02.000Z","type":"event_msg","payload":{"type":"agent_message","message":"Sorry."}}
        """
        let stop = """
        {"timestamp":"2026-08-06T05:32:03.000Z","type":"event_msg","payload":{"type":"turn_aborted","reason":"interrupted"}}
        """
        let chat = [Self.taskStarted, typed, Self.reasoning, olderReply, stop]
        #expect(messages([Self.sessionMeta] + chat).map(\.kind) == [.prompt(words: 3), .reply, .stop])
        #expect(messages([Self.sessionMeta] + chat).map(\.said) == [[.please: 1], [.sorry: 1], [:]])

        // Its parent's own start follows the subagent's.
        let subagent = Self.sessionMeta.replacingOccurrences(
            of: #""thread_source":"automation""#, with: #""thread_source":"subagent""#
        )
        #expect(messages([subagent, Self.sessionMeta] + chat).isEmpty)
    }

    /// With the real scanner, and compressed the way Codex does it.
    @Test func readsTheChatsOfCompressedThreads() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "codex-chats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let thread = try #require(Data(base64Encoded: """
        KLUv/WCTAQUIAILPLyJAiVYHeIbRVlDdZdLiqxA1M+A+eEamtUqNPRFcIZqi1jEmhlrvtqdD6XZ8X4+S2VIqF6ZE6nSCIJoxGrUj
        F4YeSmWBIum4zIBATah3zXMWxMSn0BZoGY0cb4G4mV/t2EZY77gdZXs6sgxjXgK6bJDutreZUDYFbj+GodJxG4sYav062bjx9W3U
        kfz0CTux0L7u3h/rjsnmYfPprBcqUT7m5a/vfPrpB0ophFoKUSTIIUAdABKVfH1C1rzw9R8BGACFaziCiReaZ8FxoLCk6Z4CKoQ0
        5KoFE2sRTVU9xgBQ1odm6IwBNG137wKNkQ+6a8fgoMo2KpT1zS25ujw=
        """, options: .ignoreUnknownCharacters))
        try thread.write(to: root.appending(path: "rollout-2026-07-12T10-00-00-a.jsonl.zst"))
        let source = CodexHistorySource(roots: [root])

        let chats = try await source.chats(since: nil).flatMap(\.messages)

        #expect(chats.map(\.said) == [[.please: 1, .fuck: 1], [.sorry: 1], [:]])
        #expect(chats.map(\.kind) == [.prompt(words: 5), .reply, .stop])
        #expect(try await source.chats(since: .distantPast).isEmpty)
    }

    @Test func liveSessionsWinOverArchivedCopies() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "notchlet-codex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sessions = root.appending(path: "sessions/2026/08/06")
        let archived = root.appending(path: "archived_sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archived, withIntermediateDirectories: true)
        let thread = [Self.sessionMeta, Self.turnContext, Self.firstCall].joined(separator: "\n") + "\n"
        try Data(thread.utf8).write(to: sessions.appending(path: "rollout-a.jsonl"))
        try Data(thread.utf8).write(to: archived.appending(path: "rollout-a.jsonl"))
        try Data(thread.utf8).write(to: archived.appending(path: "rollout-b.jsonl"))

        let source = CodexHistorySource(roots: [root.appending(path: "sessions"), archived])
        let events = try await source.events(since: nil)

        #expect(events.count == 2)
    }
}
