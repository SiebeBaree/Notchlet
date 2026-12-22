import Foundation
@testable import Notchlet
import Testing

struct StatusPageTests {
    /// Trimmed from a real summary.
    private func summary(claudeCode: String, website: String = "operational") -> Data {
        Data("""
        {"page":{"id":"tymt9n04zgry","name":"Claude"},"components":[
        {"id":"a","name":"claude.ai","status":"\(website)"},
        {"id":"b","name":"Claude API (api.anthropic.com)","status":"operational"},
        {"id":"c","name":"Claude Code","status":"\(claudeCode)"}],
        "incidents":[],"status":{"indicator":"none","description":"All Systems Operational"}}
        """.utf8)
    }

    @Test func onlyAnOutageOfWhatTheCLINeedsCounts() {
        #expect(StatusPage.claude.reportsOutage(in: summary(claudeCode: "major_outage")))
        #expect(StatusPage.claude.reportsOutage(in: summary(claudeCode: "partial_outage")))
        #expect(!StatusPage.claude.reportsOutage(in: summary(claudeCode: "degraded_performance")))
        #expect(!StatusPage.claude.reportsOutage(in: summary(claudeCode: "operational", website: "major_outage")))
        #expect(!StatusPage.claude.reportsOutage(in: Data("<html>".utf8)))
    }
}
