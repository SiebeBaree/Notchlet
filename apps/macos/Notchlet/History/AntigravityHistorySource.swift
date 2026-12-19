import Foundation

/// Every conversation is a JSONL transcript at
/// `brain/<id>/.system_generated/logs/transcript.jsonl`, one line per step.
/// The same steps are also in `transcript_full.jsonl`, with long fields
/// kept whole, and in chunk copies of both, so only the compact one is
/// read. The editor and the CLI keep separate brains.
nonisolated struct AntigravityHistorySource: UsageHistorySource {
    static let defaultRoots = [".gemini/antigravity/brain", ".gemini/antigravity-cli/brain"].map {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: $0)
    }

    /// One reader per root: a reader takes a file name it already saw
    /// under an earlier root for a copy, and every transcript has the
    /// same name.
    private let readers: [LogDirectoryReader<AntigravityLogParser>]

    init(roots: [URL] = Self.defaultRoots) {
        readers = roots.map { LogDirectoryReader(roots: [$0], fileName: "transcript.jsonl") }
    }

    var revision: UInt64? {
        get async {
            var sum: UInt64 = 0
            for reader in readers {
                sum &+= await reader.revision
            }
            return sum
        }
    }

    func discardEvents(before date: Date) async {
        for reader in readers {
            await reader.discardEvents(before: date)
        }
    }

    func events(since: Date?) async throws -> [UsageEvent] {
        var events: [UsageEvent] = []
        for reader in readers {
            events += try await reader.events(since: since)
        }
        return events
    }
}

/// A `PLANNER_RESPONSE` step is one model call. `input_tokens` is the
/// uncached part, `cache_read_tokens` the rest of the prompt, and
/// `output_tokens` includes thinking.
nonisolated enum AntigravityLogParser: LogLineParser {
    static var initialState: Void { () }

    private static let marker = Data(#""type":"PLANNER_RESPONSE""#.utf8)

    static func parse(_ line: Data, state: inout Void) -> UsageEvent? {
        guard line.range(of: marker) != nil,
              let step = try? JSONDecoder().decode(Step.self, from: line),
              let timestamp = UsageDate.parse(step.createdAt)
        else { return nil }
        let tokens = TokenCount(
            input: step.inputTokens ?? 0,
            cacheRead: step.cacheReadTokens ?? 0,
            output: step.outputTokens ?? 0
        )
        guard tokens.total > 0 else { return nil }
        return UsageEvent(model: step.model, timestamp: timestamp, tokens: tokens)
    }

    private struct Step: Decodable {
        var createdAt: String
        var model: String?
        var inputTokens: Int?
        var cacheReadTokens: Int?
        var outputTokens: Int?

        enum CodingKeys: String, CodingKey {
            case model
            case createdAt = "created_at"
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
        }
    }
}
