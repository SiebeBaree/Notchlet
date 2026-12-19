import Foundation
@testable import Notchlet
import Testing

struct AntigravityUsageProviderTests {
    /// `agy usage --json` from agy 1.6.1 on a weekly-only tier.
    private let weeklyOnly = Data("""
    {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\\tWeekly Limit Remaining\\t90%\\t2026-12-22T07:06:45Z\\n","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},"command":{"name":"usage","data":{"description":"Within each group, models share a weekly limit. Quota is consumed proportionally to the cost of the tokens. Thus, limits will last longer with shorter tasks or using more cost-effective models. Your weekly limit is tied directly to your individual tier.","groups":[{"name":"Gemini Models","description":"Models within this group: Gemini Helium, Gemini Hydrogen","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"You have used some of your weekly limit, it will fully refresh in 2 days, 19 hours.","window":"weekly","remaining_fraction":0.8957551717758179,"reset_time":"2026-12-22T07:06:45Z"}]}]}}}
    """.utf8)

    @Test func readsTheWeeklyLimit() throws {
        let windows = try AntigravityUsageProvider.windows(from: weeklyOnly)

        #expect(windows.map(\.id) == ["gemini-weekly"])
        #expect(windows.map(\.label) == ["Weekly"])
        #expect(windows[0].duration == 7 * 24 * 3600)
        #expect(abs(windows[0].usedFraction - 0.1042448282) < 0.000001)
        #expect(windows[0].resetsAt == ISO8601DateFormatter().date(from: "2026-12-22T07:06:45Z"))
    }

    /// The shape of a tier with a 5-hour limit and a second group, as
    /// CodexBar and OpenUsage document it.
    @Test func namesLimitsByGroupWhenThereAreSeveral() throws {
        let data = Data("""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-5h","window":"5h","remaining_fraction":0.5,"reset_time":"1970-01-01T00:00:00Z"},
            {"id":"gemini-weekly","window":"weekly","remaining_fraction":0.75,"reset_time":"2026-12-22T07:06:45Z"}]},
          {"name":"Claude and GPT Models","buckets":[
            {"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"2026-12-22T07:06:45Z"},
            {"id":"3p-5h","window":"5h","disabled":true,"remaining_fraction":1},
            {"id":"credits","window":"monthly","remaining_amount":40}]}
        ]}}}
        """.utf8)
        let windows = try AntigravityUsageProvider.windows(from: data)

        #expect(windows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-weekly"])
        #expect(windows.map(\.label) == ["Gemini 5h", "Gemini weekly", "Claude and GPT weekly"])
        #expect(windows[0].resetsAt == nil)
        #expect(UsageSnapshot(windows: windows, fetchedAt: .now).primaryWindow?.id == "gemini-5h")
    }

    @Test func readsWindowLengths() {
        let hour: TimeInterval = 3600
        #expect(AntigravityUsageProvider.duration(of: "5h") == 5 * hour)
        #expect(AntigravityUsageProvider.duration(of: "7d") == 7 * 24 * hour)
        #expect(AntigravityUsageProvider.duration(of: "Weekly") == 7 * 24 * hour)
        #expect(AntigravityUsageProvider.duration(of: "session") == nil)
    }

    @Test func refusesAFailedAnswer() {
        let data = Data(#"{"status":"ERROR","command":{"name":"usage","data":{"groups":[]}}}"#.utf8)
        #expect(throws: ProviderError.self) { try AntigravityUsageProvider.windows(from: data) }
    }
}
