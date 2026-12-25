import Foundation

/// Every thread is a JSONL file under `~/.codex/sessions/YYYY/MM/DD/`, or
/// under `archived_sessions/` once archived. Codex keeps them forever, so
/// here the archive only saves re-reading.
nonisolated struct CodexHistorySource: UsageHistorySource {
    static let defaultRoots = [".codex/sessions", ".codex/archived_sessions"].map {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: $0)
    }

    private let roots: [URL]
    private let reader: LogDirectoryReader<CodexLogParser>

    /// A thread present under both roots keeps the live copy.
    init(roots: [URL] = Self.defaultRoots) {
        self.roots = roots
        reader = LogDirectoryReader(roots: roots)
    }

    var revision: UInt64? { get async { await reader.revision } }

    func discardEvents(before date: Date) async {
        await reader.discardEvents(before: date)
    }

    func events(since: Date?) async throws -> [UsageEvent] {
        try await reader.events(since: since)
    }

    func chats(since: Date?) async throws -> [ChatLog] {
        let chats = await reader.chats
        return since == nil ? await chats + compressedChats() : chats
    }

    /// The lines of a chat out of the threads Codex has compressed, read
    /// like any other.
    private func compressedChats() async -> [ChatLog] {
        let threads = LogFiles.list(under: roots, withExtension: "zst", modifiedSince: nil).map(\.url)
        let lines = try? await Betterleaks.matches(of: CodexLogParser.chatPattern, keyword: "timestamp", in: threads)
        return Dictionary(grouping: lines ?? [], by: \.file).values.map { lines in
            var state = CodexLogParser.initialState
            return ChatLog(messages: lines.sorted { $0.line < $1.line }.compactMap { match in
                let line = Data(match.secret.utf8)
                _ = CodexLogParser.parse(line, state: &state)
                return CodexLogParser.message(in: line, state: state)
            })
        }
    }

    /// Codex compresses a thread after about a week, and the scanner is the
    /// one thing here that can open those. The newest threads of a month
    /// say which plan it ended on.
    @concurrent
    func plans() async -> [LoggedPlan] {
        let threads = ["jsonl", "zst"].flatMap {
            LogFiles.list(under: roots, withExtension: $0, modifiedSince: nil).map(\.url)
        }
        // rollout-2026-10-09T15-18-02-<id>.jsonl
        let months = Dictionary(grouping: threads) { $0.lastPathComponent.prefix("rollout-2026-10".count) }
        let newest = months.values.flatMap { threads in
            threads.sorted { $0.lastPathComponent < $1.lastPathComponent }.suffix(5)
        }
        let matches = try? await Betterleaks.matches(of: CodexLogParser.planPattern, keyword: "plan_type", in: newest)
        return (matches ?? []).compactMap { CodexLogParser.plan(in: $0.secret) }
    }
}

/// `token_count` carries the call's delta and the running total; the total
/// is the fallback for older rollouts and how a re-emitted snapshot (same
/// total twice) is told from a real call. Cache reads and writes are both
/// part of Codex's input count, so they are subtracted out of it. Codex does
/// not say which cache duration a write went to; OpenAI's 30-minute rate sits
/// in `cacheWrite5m`.
///
/// A subagent or forked thread starts by replaying its parent's history
/// with fresh timestamps. Those events only seed the running total and
/// are dropped until the thread's first `task_started` at or after its own
/// creation. OpenUsage documents a 20x inflation from counting the replay.
///
/// Fast and Ultrafast bill at a multiple of the model's rate, but only
/// `thread_settings_applied` records the tier, so it is carried in the
/// state and appended to the model as `-fast` or `-ultrafast`.
nonisolated enum CodexLogParser: LogLineParser {
    struct State: Sendable {
        var model: String?
        /// `-fast`, `-ultrafast` or empty, from the latest settings snapshot.
        var tierSuffix = ""
        var previousTotal: Totals?
        /// False while a child thread is still replaying its parent.
        var isLive = true
        /// Epoch seconds, from `session_meta`.
        var createdAt: TimeInterval?
        /// The folder of the turn, or of the thread before its first one.
        var folder: String?
        /// Nobody types in those. From the thread's own `session_meta`, which
        /// its parent's can follow.
        var isSubagent: Bool?
    }

    struct Totals: Decodable, Equatable, Sendable {
        var inputTokens = 0
        var cachedInputTokens = 0
        /// Absent from older rollouts.
        var cacheWriteInputTokens: Int?
        var outputTokens = 0

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case cachedInputTokens = "cached_input_tokens"
            case cacheWriteInputTokens = "cache_write_input_tokens"
            case outputTokens = "output_tokens"
        }

        static func - (lhs: Totals, rhs: Totals) -> Totals {
            Totals(
                inputTokens: max(lhs.inputTokens - rhs.inputTokens, 0),
                cachedInputTokens: max(lhs.cachedInputTokens - rhs.cachedInputTokens, 0),
                cacheWriteInputTokens: max((lhs.cacheWriteInputTokens ?? 0) - (rhs.cacheWriteInputTokens ?? 0), 0),
                outputTokens: max(lhs.outputTokens - rhs.outputTokens, 0)
            )
        }
    }

    static var initialState: State { State() }

    private static let markers = [
        Data(#""type":"token_count""#.utf8),
        Data(#""type":"turn_context""#.utf8),
        Data(#""type":"session_meta""#.utf8),
        Data(#""type":"task_started""#.utf8),
        Data(#""type":"thread_settings_applied""#.utf8),
    ]

    static func parse(_ line: Data, state: inout State) -> UsageEvent? {
        guard markers.contains(where: { line.range(of: $0) != nil }),
              let record = try? JSONDecoder().decode(Line.self, from: line)
        else { return nil }
        switch record.type {
        case "session_meta":
            readSessionMeta(line, into: &state)
        case "turn_context":
            if let model = record.payload?.model ?? record.payload?.modelName {
                state.model = model
            }
            state.folder = record.payload?.cwd ?? state.folder
        case "event_msg" where record.payload?.type == "task_started":
            if !state.isLive, let startedAt = record.payload?.startedAt,
               startedAt >= (state.createdAt ?? 0).rounded(.down)
            {
                state.isLive = true
            }
        case "event_msg" where record.payload?.type == "thread_settings_applied":
            state.tierSuffix = tierSuffix(record.payload?.threadSettings?.serviceTier)
        case "event_msg" where record.payload?.type == "token_count":
            return tokenCount(record, state: &state)
        default:
            break
        }
        return nil
    }

    private static let chatMarkers = ["UserMessage", "AgentMessage", "user_message", "agent_message", "turn_aborted"]
        .map { Data(#""type":"\#($0)""#.utf8) }

    /// Every line `message` can use, with the ones that say whose thread it is.
    static let chatPattern = #"(?m)^\{"timestamp":"[^"]+".{0,300}"type":"(?:session_meta|task_started|turn_aborted"#
        + #"|UserMessage|user_message|(?:AgentMessage|agent_message)".*(?:orry|pologi)).*$"#

    static func message(in line: Data, state: State) -> ChatMessage? {
        // Further on it is text that talks about one.
        let start = line.prefix(400)
        guard state.isLive, state.isSubagent != true, chatMarkers.contains(where: { start.range(of: $0) != nil }),
              let record = try? JSONDecoder().decode(ChatLine.self, from: line),
              let date = UsageDate.parse(record.timestamp)
        else { return nil }
        let payload = record.payload
        let texts = payload.item?.content?.compactMap(\.text) ?? [payload.message ?? ""]
        switch payload.item?.type ?? payload.type {
        case "UserMessage", "user_message": return .prompt(texts, at: date)
        case "AgentMessage", "agent_message": return .reply(texts, at: date)
        case "turn_aborted": return .stop(at: date)
        default: return nil
        }
    }

    private struct ChatLine: Decodable {
        struct Payload: Decodable {
            struct Item: Decodable {
                struct Block: Decodable {
                    var text: String?
                }

                var type: String
                var content: [Block]?
            }

            var type: String?
            var item: Item?
            /// Older threads have the text here.
            var message: String?
        }

        var timestamp: String
        var payload: Payload
    }

    private static func tokenCount(_ record: Line, state: inout State) -> UsageEvent? {
        guard let info = record.payload?.info, let total = info.totalTokenUsage else { return nil }
        defer { state.previousTotal = total }
        guard state.isLive, total != state.previousTotal else { return nil }
        let delta = info.lastTokenUsage ?? state.previousTotal.map { total - $0 } ?? total
        let cached = min(delta.cachedInputTokens, delta.inputTokens)
        let written = min(delta.cacheWriteInputTokens ?? 0, delta.inputTokens - cached)
        let tokens = TokenCount(
            input: delta.inputTokens - cached - written,
            cacheRead: cached,
            cacheWrite5m: written,
            output: delta.outputTokens
        )
        guard tokens.total > 0, let timestamp = UsageDate.parse(record.timestamp) else { return nil }
        return UsageEvent(
            model: state.model.map { $0 + state.tierSuffix }, timestamp: timestamp, tokens: tokens,
            project: ProjectName.of(state.folder)
        )
    }

    /// Codex repeats the plan with the limits after every request. In a
    /// message these quotes are escaped, so talking about it never matches.
    static let planPattern = #"\{"timestamp":"[^"]+".*"plan_type":"[a-z_]+""#

    /// From a match of `planPattern`.
    static func plan(in match: String) -> LoggedPlan? {
        let parts = match.split(separator: "\"").map(String.init)
        guard parts.count > 4, let date = UsageDate.parse(parts[3]), let plan = UsagePlan.chatGPT(planType: parts.last)
        else { return nil }
        return LoggedPlan(date: date, plan: plan)
    }

    /// Codex writes Fast as `priority` (older builds `fast`). Flex and
    /// `default` stay at the standard rate.
    static func tierSuffix(_ serviceTier: String?) -> String {
        switch serviceTier {
        case "priority", "fast": "-fast"
        case "ultrafast": "-ultrafast"
        default: ""
        }
    }

    /// Large (it carries the system prompt) and shaped differently per
    /// version, so read as a dictionary rather than modeled.
    private static func readSessionMeta(_ line: Data, into state: inout State) {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = record["payload"] as? [String: Any]
        else { return }
        if let created = (payload["timestamp"] as? String).flatMap(UsageDate.parse) {
            state.createdAt = created.timeIntervalSince1970
        }
        state.folder = payload["cwd"] as? String ?? state.folder
        let source = payload["source"]
        let isSubagent = payload["thread_source"] as? String == "subagent" || source as? String == "subagent"
            || (source as? [String: Any])?["subagent"] != nil
        state.isSubagent = state.isSubagent ?? isSubagent
        if isSubagent || payload["forked_from_id"] is String || payload["parent_thread_id"] is String {
            state.isLive = false
        }
    }

    private struct Line: Decodable {
        struct Payload: Decodable {
            struct Info: Decodable {
                var totalTokenUsage: Totals?
                var lastTokenUsage: Totals?

                enum CodingKeys: String, CodingKey {
                    case totalTokenUsage = "total_token_usage"
                    case lastTokenUsage = "last_token_usage"
                }
            }

            struct ThreadSettings: Decodable {
                var serviceTier: String?

                enum CodingKeys: String, CodingKey {
                    case serviceTier = "service_tier"
                }
            }

            var type: String?
            var model: String?
            var modelName: String?
            var info: Info?
            var startedAt: TimeInterval?
            var threadSettings: ThreadSettings?
            var cwd: String?

            enum CodingKeys: String, CodingKey {
                case type, model, info, cwd
                case modelName = "model_name"
                case startedAt = "started_at"
                case threadSettings = "thread_settings"
            }
        }

        var type: String
        var timestamp: String
        var payload: Payload?
    }
}
