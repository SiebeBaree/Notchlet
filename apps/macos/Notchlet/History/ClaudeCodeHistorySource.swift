import Foundation

/// Every session is a JSONL file under `~/.claude/projects/<project>/`, and
/// every subagent a file under `<session>/subagents/`. Claude Code deletes
/// them after 30 days by default, which is why the archive exists.
nonisolated struct ClaudeCodeHistorySource: UsageHistorySource {
    static let defaultProjectsDirectory = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".claude/projects")

    private let projectsDirectories: [URL]
    private let reader: LogDirectoryReader<ClaudeCodeLogParser>

    init(projectsDirectories: [URL] = [Self.defaultProjectsDirectory]) {
        self.projectsDirectories = projectsDirectories
        reader = LogDirectoryReader(roots: projectsDirectories)
    }

    var revision: UInt64? { get async { await reader.revision } }

    func discardEvents(before date: Date) async {
        await reader.discardEvents(before: date)
    }

    func events(since: Date?) async throws -> [UsageEvent] {
        try await reader.events(since: since)
    }

    /// Prompts typed in the terminal outlive their session: the history
    /// behind the up arrow keeps them all.
    func chats(since: Date?) async throws -> [ChatLog] {
        let chats = await reader.chats
        guard since == nil else { return chats }
        let sessions = Set(LogFiles.list(under: projectsDirectories, withExtension: "jsonl", modifiedSince: nil)
            .map { $0.url.deletingPathExtension().lastPathComponent })
        return chats + projectsDirectories.map { directory in
            var typed = ChatLog(messages: [])
            let history = directory.deletingLastPathComponent().appending(path: "history.jsonl")
            _ = try? LineReader.forEachLine(in: history, from: 0) { line in
                if let prompt = ClaudeCodeLogParser.typedPrompt(line, notIn: sessions) {
                    typed.messages.append(prompt)
                }
            }
            return typed
        }
    }
}

/// A reply with several content blocks is one line per block, each with
/// the message id and the full usage, so the event id is the message id.
/// `<synthetic>` is Claude Code's own filler and never a billed request.
/// Older lines have only the cache-write total, all of it 5-minute.
/// Fast mode bills at its own rate but leaves the model id bare, so the model
/// gets a `-fast` suffix here.
nonisolated enum ClaudeCodeLogParser: LogLineParser {
    struct State: Sendable {}

    static var initialState: State { State() }

    /// Skips user lines and bookkeeping before any JSON is decoded.
    private static let marker = LineMarker(#""usage":{"#)

    static func parse(_ line: Data, state: inout State) -> UsageEvent? {
        guard marker.isIn(line), let record = try? JSONDecoder().decode(Line.self, from: line),
              record.type == "assistant", let message = record.message, let usage = message.usage,
              message.model != "<synthetic>", let timestamp = UsageDate.parse(record.timestamp)
        else { return nil }
        let tokens = TokenCount(
            input: usage.inputTokens ?? 0,
            cacheRead: usage.cacheReadInputTokens ?? 0,
            cacheWrite5m: usage.cacheCreation?.ephemeral5m ?? usage.cacheCreationInputTokens ?? 0,
            cacheWrite1h: usage.cacheCreation?.ephemeral1h ?? 0,
            output: usage.outputTokens ?? 0
        )
        return UsageEvent(
            id: message.id ?? record.requestId,
            model: message.model.map { usage.speed == "fast" ? ModelPrices.normalize($0) + "-fast" : $0 },
            timestamp: timestamp,
            tokens: tokens,
            reportedCost: record.costUSD,
            project: ProjectName.of(record.cwd)
        )
    }

    private static let userMarker = LineMarker(#""type":"user""#)
    private static let replyMarker = LineMarker(#""type":"assistant""#)
    /// A tool result is a user line too, and by far the biggest kind.
    private static let toolResultMarker = LineMarker(#""tool_use_id""#)

    static func message(in line: Data, state: State) -> ChatMessage? {
        guard userMarker.isIn(line) ? !toolResultMarker.isIn(line)
            : replyMarker.isIn(line) && ChatMessage.mayApologize(line),
            let record = try? JSONDecoder().decode(ChatLine.self, from: line),
            let texts = record.message?.content.texts, let date = UsageDate.parse(record.timestamp)
        else { return nil }
        switch record.type {
        case "user" where record.isAutomatic: return .automatic(at: date)
        case "user" where texts.contains { $0.hasPrefix("[Request interrupted") }: return .stop(at: date)
        case "user": return .prompt(texts, at: date)
        case "assistant" where !record.isAutomatic: return .reply(texts, at: date)
        default: return nil
        }
    }

    /// A line of `history.jsonl`, unless its session is still there.
    static func typedPrompt(_ line: Data, notIn sessions: Set<String>) -> ChatMessage? {
        guard let typed = try? JSONDecoder().decode(TypedLine.self, from: line),
              !["/", "!"].contains(typed.display.prefix(1)), !(typed.sessionId.map(sessions.contains) ?? false)
        else { return nil }
        return .prompt([typed.display], at: Date(timeIntervalSince1970: typed.timestamp / 1000))
    }

    private struct TypedLine: Decodable {
        var display: String
        /// In milliseconds.
        var timestamp: Double
        var sessionId: String?
    }

    private struct ChatLine: Decodable {
        struct Message: Decodable {
            var content: Content
        }

        /// A string, or blocks of which some are text.
        struct Content: Decodable {
            struct Block: Decodable {
                var text: String?
            }

            let texts: [String]

            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) {
                    texts = [text]
                } else {
                    texts = try container.decode([Block].self).compactMap(\.text)
                }
            }
        }

        struct Origin: Decodable {
            var kind: String?
        }

        var type: String
        var timestamp: String
        var message: Message?
        var isMeta: Bool?
        var isSidechain: Bool?
        var isCompactSummary: Bool?
        var promptSource: String?
        var origin: Origin?

        /// Not between someone and their agent.
        var isAutomatic: Bool {
            isMeta == true || isSidechain == true || isCompactSummary == true || promptSource == "system"
                || origin?.kind.map { $0 != "human" } ?? false
        }
    }

    private struct Line: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                struct CacheCreation: Decodable {
                    var ephemeral5m: Int?
                    var ephemeral1h: Int?

                    enum CodingKeys: String, CodingKey {
                        case ephemeral5m = "ephemeral_5m_input_tokens"
                        case ephemeral1h = "ephemeral_1h_input_tokens"
                    }
                }

                var inputTokens: Int?
                var outputTokens: Int?
                var cacheReadInputTokens: Int?
                var cacheCreationInputTokens: Int?
                var cacheCreation: CacheCreation?
                var speed: String?

                enum CodingKeys: String, CodingKey {
                    case speed
                    case inputTokens = "input_tokens"
                    case outputTokens = "output_tokens"
                    case cacheReadInputTokens = "cache_read_input_tokens"
                    case cacheCreationInputTokens = "cache_creation_input_tokens"
                    case cacheCreation = "cache_creation"
                }
            }

            var id: String?
            var model: String?
            var usage: Usage?
        }

        var type: String
        var timestamp: String
        var message: Message?
        var requestId: String?
        var costUSD: Double?
        var cwd: String?
    }
}
