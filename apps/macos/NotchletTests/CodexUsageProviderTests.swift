import Foundation
@testable import Notchlet
import Testing

struct CodexUsageProviderTests {
    /// Trimmed from a real wham/usage response on the Go plan: one 30-day
    /// window, no secondary.
    private let goPlanFixture = Data("""
    {
      "plan_type": "go",
      "rate_limit": {
        "allowed": true,
        "limit_reached": false,
        "primary_window": {
          "used_percent": 12,
          "limit_window_seconds": 2592000,
          "reset_after_seconds": 2592001,
          "reset_at": 1790590498
        },
        "secondary_window": null
      }
    }
    """.utf8)

    @Test func parsesSingleWindowPlan() throws {
        let windows = try CodexUsageProvider().parseWindows(from: goPlanFixture)

        #expect(windows.count == 1)
        #expect(windows[0].id == "primary")
        #expect(windows[0].label == "Monthly")
        #expect(windows[0].duration == 2_592_000)
        #expect(windows[0].usedFraction == 0.12)
        #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1_790_590_498))
    }

    @Test func parsesDualWindowPlan() throws {
        let data = Data("""
        {
          "rate_limit": {
            "primary_window": { "used_percent": 40, "limit_window_seconds": 18000, "reset_at": 1790000000 },
            "secondary_window": { "used_percent": 65, "limit_window_seconds": 604800, "reset_at": 1790500000 }
          }
        }
        """.utf8)
        let windows = try CodexUsageProvider().parseWindows(from: data)

        #expect(windows.map(\.label) == ["5h", "Weekly"])
        #expect(windows.map(\.usedFraction) == [0.4, 0.65])
    }

    @Test func readsTheResetCountAndTheCredits() {
        let data = Data("""
        { "plan_type": "plus", "credits": { "has_credits": true, "unlimited": false, "balance": "2473.17" },
          "rate_limit_reset_credits": { "available_count": 2 } }
        """.utf8)
        let provider = CodexUsageProvider()
        #expect(provider.savedResets(from: data)?.count == 2)
        #expect(provider.extraUsage(from: data) == ExtraUsage(isOn: true, creditsLeft: 2473.17))
        #expect(provider.savedResets(from: Data("{}".utf8)) == nil)
        #expect(provider.extraUsage(from: Data("{}".utf8)) == nil)
    }

    @Test func theDatesOfSavedResetsSurviveACodexThatDoesNotAnswer() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let counted = [SavedReset(windowIDs: CodexUsageProvider.resetWindowIDs)]
        let listed = [SavedReset(windowIDs: CodexUsageProvider.resetWindowIDs, expiresAt: now.addingTimeInterval(9e5))]
        typealias Details = CodexUsageProvider.ResetDetails

        let known = Details.after(reading: listed, counted: counted, known: nil, now: now)
        #expect(known == Details(resets: listed, nextReadAt: now.addingTimeInterval(24 * 3600)))
        #expect(known.isCurrent(for: counted, now: now))
        #expect(!known.isCurrent(for: counted + counted, now: now))

        let failed = Details.after(reading: nil, counted: counted, known: known, now: now)
        #expect(failed == Details(resets: listed, nextReadAt: now.addingTimeInterval(3600)))
        #expect(Details.after(reading: nil, counted: counted, known: nil, now: now).resets == counted)
        // One was used since, so which dates are left is unknown.
        #expect(Details.after(reading: listed, counted: [], known: known, now: now).resets.isEmpty)
    }

    @Test func missingRateLimitGivesNoWindows() throws {
        #expect(try CodexUsageProvider().parseWindows(from: Data("{}".utf8)).isEmpty)
    }
}

struct CredentialSupportTests {
    @Test func readsJWTExpiry() {
        // Unsigned JWT with payload {"exp": 1790000000}.
        let payload = Data("{\"exp\": 1790000000}".utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        let token = "eyJhbGciOiJub25lIn0.\(payload).sig"
        #expect(CredentialSupport.jwtExpiry(of: token) == Date(timeIntervalSince1970: 1_790_000_000))
    }

    @Test func rejectsMalformedTokens() {
        #expect(CredentialSupport.jwtExpiry(of: "not-a-jwt") == nil)
        #expect(CredentialSupport.jwtExpiry(of: "a.b.c") == nil)
    }

    /// `hex()` output for a UTF-8 text value and for the same token stored
    /// as a UTF-16 blob; dropping NULs makes both read the same.
    @Test func decodesSQLiteHexValues() {
        #expect(CredentialSupport.data(fromHex: "65794A2E") == Data("eyJ.".utf8))
        #expect(CredentialSupport.data(fromHex: "650079004A002E00").filter { $0 != 0 } == Data("eyJ.".utf8))
        #expect(CredentialSupport.data(fromHex: "zz").isEmpty)
        #expect(CredentialSupport.data(fromHex: "").isEmpty)
        // Odd digit counts are malformed too; nothing is silently truncated.
        #expect(CredentialSupport.data(fromHex: "65794A2E0").isEmpty)
    }

    @Test func keychainNamesThatWouldBreakTheQuotingAreRefused() {
        #expect(CredentialSupport.isPlainKeychainName("Claude Code-credentials"))
        #expect(CredentialSupport.isPlainKeychainName("opencode.token"))
        #expect(!CredentialSupport.isPlainKeychainName(""))
        #expect(!CredentialSupport.isPlainKeychainName("a\"b"))
        #expect(!CredentialSupport.isPlainKeychainName("a\\b"))
        #expect(!CredentialSupport.isPlainKeychainName("a\nb"))
    }
}
