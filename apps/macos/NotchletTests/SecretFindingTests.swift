import Foundation
@testable import Notchlet
import Testing

struct SecretFindingTests {
    /// Two findings as betterleaks 2.0 reports them for `fs`, secrets and
    /// paths made up, fields the app ignores left in.
    private let report = """
    {"schema_version":"1","findings":[
     {"rule_id":"stripe-access-token","rule_hash":"f739","description":"Found a Stripe Access Token, posing a risk to payment processing services and sensitive financial data.","confidence":"high","match":{"full":"sk_demo_4eC39HqLyjWDarjtT1zdp7dc","value":"sk_demo_4eC39HqLyjWDarjtT1zdp7dc","entropy":4.1,"fingerprint":"3272"},"attributes":{"resource":"fs.content"},"location":{"path":"/Users/me/.claude/projects/-Users-me-umber/c06c.jsonl","start_line":181,"end_line":181,"start_column":2995,"end_column":3020}},
     {"rule_id":"github-oauth","rule_hash":"a1b2","description":"Discovered a GitHub OAuth Access Token, posing a risk of compromised GitHub account integrations and data leaks.","confidence":"high","match":{"full":"ghx_16C7e42F292c6912E7710c838347Ae178B4a","value":"ghx_16C7e42F292c6912E7710c838347Ae178B4a","entropy":3.9,"fingerprint":"9f0c"},"location":{"start_line":3,"end_line":3,"start_column":10,"end_column":50}}
    ],"scan":{"state":"complete","betterleaks_version":"2.0.3","num_findings":2}}
    """

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func match(_ secret: String, rule: String = "stripe-access-token", line: Int = 1) -> SecretMatch {
        SecretMatch(
            ruleID: rule,
            description: "Found a Stripe Access Token, posing a risk.",
            secret: secret,
            file: URL(filePath: "/tmp/a.jsonl"),
            line: line
        )
    }

    @Test func decodesABetterleaksReport() throws {
        let matches = try Betterleaks.matches(from: Data(report.utf8))
        #expect(matches.count == 2)
        #expect(matches[0].ruleID == "stripe-access-token")
        #expect(matches[0].line == 181)
        #expect(matches[0].file?.path == "/Users/me/.claude/projects/-Users-me-umber/c06c.jsonl")
        #expect(matches[1].file == nil)
        #expect(try Betterleaks.matches(from: Data(#"{"findings":[]}"#.utf8)).isEmpty)
    }

    @Test func oneSecretIsOneFindingHoweverOftenItAppears() {
        let matches = [
            match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc", line: 1),
            match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc", line: 9),
            match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc", line: 9),
            match("sk_demo_ZZC39HqLyjWDarjtT1zdp7dc", line: 2),
        ]
        let merged = SecretFinding.merge(matches, into: [], providerID: "claude-code", now: now)
        #expect(merged.new == 2)
        #expect(merged.findings.count == 2)
        #expect(merged.findings[0].locations.map(\.line) == [1, 9])
        #expect(merged.findings[0].status == .pending)
        #expect(merged.findings[0].id == SecretFinding.id(of: "sk_demo_4eC39HqLyjWDarjtT1zdp7dc"))
        #expect(merged.findings[0].id.count == 16)
    }

    @Test func aKnownSecretKeepsItsStatusAndCountsAsNothingNew() {
        let first = SecretFinding.merge(
            [match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc")],
            into: [],
            providerID: "p",
            now: now
        )
        var known = first.findings
        known[0].status = .ignored

        let again = SecretFinding.merge(
            [match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc", line: 40)], into: known, providerID: "p", now: now
        )
        #expect(again.new == 0)
        #expect(again.findings[0].status == .ignored)
        #expect(again.findings[0].locations.map(\.line) == [1, 40])
    }

    @Test func previewShowsHeadAndTailOnly() {
        #expect(SecretFinding.preview(of: "sk_demo_4eC39HqLyjWDarjtT1zdp7dc") == "sk_dem…dc")
        #expect(SecretFinding.preview(of: "short-key") == "shor…")
        #expect(!SecretFinding.preview(of: "sk_demo_4eC39HqLyjWDarjtT1zdp7dc").contains("4eC39"))
    }

    @Test func kindIsTheNounPhraseOfTheDescription() {
        #expect(SecretFinding
            .kind(from: "Found a Stripe Access Token, posing a risk to payment processing.") == "Stripe Access Token")
        #expect(SecretFinding
            .kind(from: "Uncovered an npm access token, potentially compromising packages.") == "npm access token")
        #expect(SecretFinding
            .kind(
                from: "Identified an AWS access key ID paired with a secret access key, which together can provide full access."
            ) ==
            "AWS access key ID paired with a secret access key")
        #expect(SecretFinding
            .kind(from: "Detected a Discord webhook URL. Anyone who holds it can post.") == "Discord webhook URL")
        #expect(SecretFinding.kind(from: "Zoho OAuth refresh token") == "Zoho OAuth refresh token")
        #expect(SecretFinding.kind(from: "") == "Unknown key")
    }

    @Test func placeholdersAndVariableNamesAreNotSecrets() {
        #expect(!SecretPolicy.accepts(match("sk_demo_YOUR_KEY_HERE_xxxxxxxx"), now: now))
        #expect(!SecretPolicy.accepts(match("sk_demo_example1234567890abcd"), now: now))
        #expect(!SecretPolicy.accepts(match("ACCESS_TOKEN"), now: now))
        #expect(!SecretPolicy.accepts(match("<your-token>"), now: now))
        #expect(SecretPolicy.accepts(match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc"), now: now))
    }

    @Test func onlyAJWTThatStillWorksCounts() {
        func jwt(exp: Int?) -> String {
            let payload = exp.map { "{\"sub\":\"me\",\"exp\":\($0)}" } ?? "{\"sub\":\"me\"}"
            let body = Data(payload.utf8).base64EncodedString()
                .replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            return "eyJhbGciOiJIUzI1NiJ9.\(body).c2lnbmF0dXJl"
        }
        let live = Int(now.timeIntervalSince1970) + 3600
        let dead = Int(now.timeIntervalSince1970) - 3600
        #expect(SecretPolicy.accepts(match(jwt(exp: live), rule: "jwt"), now: now))
        #expect(!SecretPolicy.accepts(match(jwt(exp: dead), rule: "jwt"), now: now))
        #expect(!SecretPolicy.accepts(match(jwt(exp: nil), rule: "jwt"), now: now))
    }

    @Test func stateRoundTripsThroughTheStore() throws {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "notchlet-secrets-\(UUID().uuidString)/findings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = SecretStateStore(url: url)
        #expect(store.load() == nil)

        var state = SecretScanState()
        state.findings = SecretFinding.merge(
            [match("sk_demo_4eC39HqLyjWDarjtT1zdp7dc")],
            into: [],
            providerID: "p",
            now: now
        ).findings
        state.lastScanAt["p"] = now
        try store.save(state)

        let loaded = try #require(store.load())
        #expect(loaded == state)
        let raw = try String(contentsOf: url, encoding: .utf8)
        #expect(!raw.contains("4eC39HqLyjWDarjtT1zdp7dc"))
        #expect(raw.contains("sk_dem…dc"))
    }

    @Test func paneTitleNamesTheProviderWhenThereIsOne() {
        #expect(SecretsPane.title(count: 1, providerName: "Claude") == "1 leaked secret in Claude chats")
        #expect(SecretsPane.title(count: 3, providerName: nil) == "3 leaked secrets in your chats")
    }
}
