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

    /// The last one of each thread, which is enough to tell the months
    /// apart and only reads the end of every file.
    @concurrent
    func plans() async -> [LoggedPlan] {
        LogFiles.list(under: roots, withExtension: "jsonl", modifiedSince: nil).compactMap { file in
            guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
            defer { try? handle.close() }
            let tail = UInt64(LineReader.chunkSize)
            guard (try? handle.seek(toOffset: file.size > tail ? file.size - tail : 0)) != nil,
                  let data = try? handle.readToEnd() else { return nil }
            return CodexLogParser.lastPlan(in: data)
        }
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

    /// Codex repeats the plan with the limits after every request.
    static func lastPlan(in log: Data) -> LoggedPlan? {
        struct Line: Decodable {
            struct Payload: Decodable {
                struct RateLimits: Decodable {
                    var planType: String?
                }

                var rateLimits: RateLimits?
            }

            var timestamp: String
            var payload: Payload
        }

        let marker = Data(#""plan_type":""#.utf8), decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        for line in log.split(separator: UInt8(ascii: "\n")).reversed() where line.range(of: marker) != nil {
            if let line = try? decoder.decode(Line.self, from: line), let date = UsageDate.parse(line.timestamp),
               let plan = UsagePlan.chatGPT(planType: line.payload.rateLimits?.planType)
            {
                return LoggedPlan(date: date, plan: plan)
            }
        }
        return nil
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
        let isChild = payload["thread_source"] as? String == "subagent"
            || payload["forked_from_id"] is String
            || payload["parent_thread_id"] is String
            || source as? String == "subagent"
            || (source as? [String: Any])?["subagent"] != nil
        if isChild {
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
