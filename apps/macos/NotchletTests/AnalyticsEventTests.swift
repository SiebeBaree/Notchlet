@testable import Notchlet
import Testing

struct AnalyticsEventTests {
    @Test func everyClaudeAccountReportsAsClaudeCode() {
        let state = AnalyticsEvent.providerStateChanged(provider: "claude-code-bfc1769a", state: .ok)
        #expect(state.properties["provider"] as? String == "claude-code")
        let setting = AnalyticsEvent.settingChanged(key: "provider_claude-code-bfc1769a_enabled", value: "true")
        #expect(setting.properties["key"] as? String == "provider_claude-code_enabled")
        let scope = AnalyticsEvent.historyOpened(scope: "claude-code-bfc1769a")
        #expect(scope.properties["scope"] as? String == "claude-code")
        #expect(AnalyticsEvent.withoutAccount("codex") == "codex")
    }

    @Test func heartbeatRoundsUptime() {
        let event = AnalyticsEvent.appHeartbeat(uptimeHours: 5.234)

        #expect(event.name == "app_heartbeat")
        #expect(event.properties["uptime_hours"] as? Double == 5.2)
    }

    @Test func providerStateUsesSnakeCaseValues() {
        let event = AnalyticsEvent.providerStateChanged(provider: "codex", state: .notAvailable(.expired))

        #expect(event.properties["state"] as? String == "not_available")
        #expect(event.properties["provider"] as? String == "codex")
    }

    @Test func notchClosedRoundsDuration() {
        let event = AnalyticsEvent.notchClosed(openSeconds: 4.2467)

        #expect(event.properties["open_seconds"] as? Double == 4.2)
    }
}
