import Foundation
@testable import Notchlet
import Testing

struct AntigravityHistorySourceTests {
    /// Real steps from an Antigravity transcript, thinking and tool
    /// arguments shortened.
    private static let firstCall = """
    {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-15T07:06:45Z","model":"gemini-4-hydrogen-high","input_tokens":15768,"cache_read_tokens":0,"output_tokens":277,"thinking":"Reading the README first.","tool_calls":[{"name":"read_file","args":{"Path":"/Users/me/project/README.md"}}]}
    """
    private static let cachedCall = """
    {"step_index":10,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-15T07:08:05Z","model":"gemini-4-hydrogen-high","input_tokens":3373,"cache_read_tokens":19249,"output_tokens":342,"tool_calls":[{"name":"list_dir","args":{"Path":"/Users/me/project"}}]}
    """
    private static let toolOutput = """
    {"step_index":2,"source":"MODEL","type":"GENERIC","status":"DONE","created_at":"2026-12-15T07:06:47Z","content":"PLANNER_RESPONSE is a word here"}
    """

    @Test func eachPlannerStepIsOneCall() throws {
        var state: Void = ()
        let events = [Self.firstCall, Self.toolOutput, Self.cachedCall]
            .compactMap { AntigravityLogParser.parse(Data($0.utf8), state: &state) }

        #expect(events.count == 2)
        #expect(events[0].model == "gemini-4-hydrogen-high")
        #expect(events[0].tokens == TokenCount(input: 15768, output: 277))
        #expect(events[1].tokens == TokenCount(input: 3373, cacheRead: 19249, output: 342))
        #expect(events[1].timestamp == ISO8601DateFormatter().date(from: "2026-12-15T07:08:05Z"))
        #expect(try ModelPrices.price(for: #require(events[0].model)) != nil)
    }

    /// Transcripts all share one file name, so a second brain must not
    /// read as a copy of the first. The full transcript and the chunks
    /// repeat the same steps.
    @Test func readsEachConversationOnceFromBothBrains() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let brains = [root.appending(path: "antigravity/brain"), root.appending(path: "antigravity-cli/brain")]
        for (brain, line) in zip(brains, [Self.firstCall, Self.cachedCall]) {
            let logs = brain.appending(path: UUID().uuidString).appending(path: ".system_generated/logs")
            let chunks = logs.appending(path: "chunks/transcript")
            try FileManager.default.createDirectory(at: chunks, withIntermediateDirectories: true)
            for file in [
                logs.appending(path: "transcript.jsonl"),
                logs.appending(path: "transcript_full.jsonl"),
                chunks.appending(path: "00000000.jsonl"),
            ] {
                try Data((line + "\n").utf8).write(to: file)
            }
        }

        let events = try await AntigravityHistorySource(roots: brains).events(since: nil)
        #expect(events.map(\.tokens.output).sorted() == [277, 342])
    }
}
