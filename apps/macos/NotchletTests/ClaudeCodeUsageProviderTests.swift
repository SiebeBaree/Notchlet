import Foundation
@testable import Notchlet
import Testing

struct ClaudeCodeUsageProviderTests {
    /// Trimmed from a real /api/oauth/usage response.
    private let fixture = Data("""
    {
      "five_hour": { "utilization": 31.0, "resets_at": "2026-08-29T09:50:00.003920+00:00" },
      "seven_day": { "utilization": 0.0, "resets_at": "2026-09-05T09:00:01.003938+00:00" },
      "limits": [
        {
          "kind": "session", "group": "session", "percent": 31, "severity": "normal",
          "resets_at": "2026-08-29T09:50:00.003920+00:00", "scope": null, "is_active": true
        },
        {
          "kind": "weekly_all", "group": "weekly", "percent": 7, "severity": "normal",
          "resets_at": "2026-09-05T09:00:01.003938+00:00", "scope": null, "is_active": false
        },
        {
          "kind": "weekly_scoped", "group": "weekly", "percent": 52, "severity": "normal",
          "resets_at": "2026-09-05T09:00:00.004122+00:00",
          "scope": { "model": { "id": null, "display_name": "Fable" }, "surface": null },
          "is_active": false
        }
      ]
    }
    """.utf8)

    @Test func parsesAllThreeWindows() throws {
        let windows = try ClaudeCodeUsageProvider().parseWindows(from: fixture)

        #expect(windows.map(\.id) == ["session", "weekly", "weekly-fable"])
        #expect(windows.map(\.label) == ["5h", "Weekly", "Fable"])
        #expect(windows.map(\.usedFraction) == [0.31, 0.07, 0.52])
        #expect(windows[0].duration == 5 * 3600)
        #expect(windows[2].duration == 7 * 24 * 3600)
    }

    @Test func parsesMicrosecondResetDates() throws {
        let date = try #require(UsageDate.parse("2026-08-29T09:50:00.003920+00:00"))
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-08-29T09:50:00+00:00"))
        #expect(date == expected)
        #expect(UsageDate.parse("2026-08-29T11:50:00+02:00") == expected)
        #expect(UsageDate.parse("2026-08-29T09:50:00.999Z") == expected)
        #expect(UsageDate.parse("2026-08-29T09:50:00") == nil)
    }

    @Test func skipsUnknownLimitKinds() throws {
        let data = Data("""
        { "limits": [ { "kind": "daily_novel", "percent": 10, "resets_at": null, "scope": null } ] }
        """.utf8)
        #expect(try ClaudeCodeUsageProvider().parseWindows(from: data).isEmpty)
    }

    private func config(savedAccount: String) -> Data {
        Data("""
        {
          "projects": { "/tmp": { "allowedTools": [] } },
          "oauthAccount": {
            "accountUuid": "a1", "organizationType": "claude_max",
            "organizationRateLimitTier": "default_claude_max_5x"
          },
          "cachedUsageUtilization": {
            "fetchedAtMs": 1791296411298, "accountUuid": "\(savedAccount)",
            "utilization": \(String(decoding: fixture, as: UTF8.self))
          }
        }
        """.utf8)
    }

    @Test func aSavedResetCountsOnlyWhileItCanBeUsed() throws {
        let now = try #require(UsageDate.parse("2026-12-22T12:00:00Z"))
        let data = Data("""
        { "limits": [], "cedar_ember": { "eligible": true, "grants": [
          { "resets_left": 2, "resets_total": 2, "starts_at": "2026-12-01T00:00:00Z",
            "ends_at": "2026-12-25T09:00:00Z", "clears": ["five_hour", "seven_day"], "paused": false },
          { "resets_left": 1, "starts_at": null, "ends_at": null, "clears": ["seven_day_fable"], "paused": false },
          { "resets_left": 1, "ends_at": "2026-12-25T09:00:00Z", "paused": true },
          { "resets_left": 1, "ends_at": "2026-12-22T11:00:00Z", "paused": false },
          { "resets_left": 1, "starts_at": "2026-12-23T00:00:00Z", "paused": false },
          { "resets_left": 1, "ends_at": "someday", "paused": false },
          { "ends_at": "2026-12-25T09:00:00Z" }
        ] } }
        """.utf8)
        let weekly = SavedReset(windowIDs: ["session", "weekly"], expiresAt: UsageDate.parse("2026-12-25T09:00:00Z"))
        #expect(ClaudeCodeUsageProvider.savedResets(from: data, now: now)
            == [weekly, weekly, SavedReset(windowIDs: ["weekly-fable"])])
    }

    @Test(arguments: [#""cedar_ember": null"#, #""cedar_ember": { "eligible": false, "grants": [] }"#])
    func anAccountWithoutSavedResetsHasNone(block: String) {
        #expect(ClaudeCodeUsageProvider.savedResets(from: Data("{ \"limits\": [], \(block) }".utf8)).isEmpty)
    }

    /// Trimmed from a real response.
    @Test func readsWhatExtraUsageCostThisMonth() {
        let data = Data("""
        { "limits": [], "spend": { "used": { "amount_minor": 1240, "currency": "USD", "exponent": 2 },
          "limit": null, "percent": 0, "severity": "normal", "enabled": true, "disabled_reason": null } }
        """.utf8)
        #expect(ClaudeCodeUsageProvider().extraUsage(from: data)
            == ExtraUsage(isOn: true, spent: .init(amount: 12.4, currency: "USD")))
        #expect(ClaudeCodeUsageProvider().extraUsage(from: fixture) == nil)
    }

    @Test func aRefusedResetsParameterLeavesTheRequest() {
        let provider = ClaudeCodeUsageProvider()
        #expect(provider.usageURL.query() == "cedar_ember=1")
        #expect(provider.simplifyRequest())
        #expect(provider.usageURL.query() == nil)
        #expect(provider.savedResets(from: fixture) == nil)
        #expect(!provider.simplifyRequest())
    }

    @Test func readsTheUsageClaudeCodeSaved() throws {
        let snapshot = try #require(
            ClaudeCodeUsageProvider.savedUsage(fromConfig: config(savedAccount: "a1"), authOptionID: "keychain")
        )
        #expect(snapshot.windows.map(\.id) == ["session", "weekly", "weekly-fable"])
        #expect(snapshot.fetchedAt == Date(timeIntervalSince1970: 1_791_296_411.298))
        #expect(snapshot.plan?.name == "Claude Max 5x")
        #expect(snapshot.authOptionID == "keychain")
        #expect(snapshot.accountKey == ProviderAccount.key(for: "a1"))
    }

    @Test func aSecondAccountAnswersFromItsOwnSavedUsage() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "notchlet-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Int(Date.now.timeIntervalSince1970 * 1000)
        let saved = String(decoding: config(savedAccount: "a1"), as: UTF8.self)
            .replacingOccurrences(of: "1791296411298", with: "\(now)")
            // Every limit still has to reset, or the saved answer is over.
            .replacingOccurrences(of: "\"2026-", with: "\"2096-")
        try Data(saved.utf8).write(to: dir.appending(path: ".claude.json"))

        // Fresh, so no keychain read and no request.
        let provider = ClaudeCodeUsageProvider(account: ClaudeCodeAccount(configDir: dir, label: "work"))
        let snapshot = try await provider.fetchUsage()

        #expect(snapshot.windows.map(\.id) == ["session", "weekly", "weekly-fable"])
        #expect(snapshot.plan?.name == "Claude Max 5x")
    }

    @Test func ignoresUsageSavedForAnotherAccount() {
        #expect(ClaudeCodeUsageProvider
            .savedUsage(fromConfig: config(savedAccount: "b2"), authOptionID: "keychain") == nil)
    }
}
