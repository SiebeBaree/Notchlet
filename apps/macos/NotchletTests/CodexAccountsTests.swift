import Foundation
@testable import Notchlet
import Testing

/// Finding Codex homes in a made-up home folder laid out the way aliases,
/// ccs and unrelated tools leave it.
struct CodexAccountsTests {
    private let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "notchlet-codex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func write(_ text: String, to path: String) throws {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// An `auth.json` the way `codex login` writes it, with an unsigned ID
    /// token carrying the claims discovery reads.
    private func signIn(_ codexHome: String, email: String, workspace: String = UUID().uuidString) throws {
        let claims = #"{"email":"\#(email)","https://api.openai.com/auth":{"chatgpt_account_id":"\#(workspace)","chatgpt_user_id":"user-\#(email)"}}"#
        let payload = Data(claims.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try write(
            #"{"auth_mode":"chatgpt","tokens":{"id_token":"e30.\#(payload).sig","access_token":"x","account_id":"\#(workspace)"}}"#,
            to: "\(codexHome)/auth.json"
        )
    }

    @Test func findsSignedInHomesAndSkipsEverythingElse() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try signIn(".codex", email: "sam@home.dev")
        try signIn(".codex-work", email: "sam@work.dev")
        try signIn(".config/codex/team", email: "sam@team.dev")
        try signIn(".ccs/codex-instances/client", email: "sam@client.dev")
        try signIn(".codex-backup", email: "sam@home.dev")
        try write(#"{"OPENAI_API_KEY":"sk-test","tokens":null}"#, to: ".codex-api/auth.json")
        try write("{}", to: ".codexbar/config.json")
        try write("model = \"gpt-6\"\n", to: ".codex-signedout/config.toml")

        let accounts = CodexAccounts.discover(home: home)

        #expect(accounts.map(\.label) == [nil, "client", "team", "work"])
        #expect(accounts.map(\.account.name) == ["sam", "client", "team", "work"])
        #expect(accounts.map(\.name) == ["Codex", "Codex client", "Codex team", "Codex work"])
        #expect(accounts[3].providerID.hasPrefix("codex-"))
        // Signed out homes still get their hooks taken out again.
        #expect(CodexAccounts.homes(home: home).map(\.lastPathComponent)
            == [".codex-api", ".codex-signedout", ".codex-work", "team", "client"])
    }

    /// One login in two homes is one set of limits, with the threads of both.
    @Test func twoHomesOnOneAccountShowOnce() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try signIn(".codex", email: "sam@home.dev", workspace: "ws-1")
        try signIn(".codex-again", email: "sam@home.dev", workspace: "ws-1")
        try signIn(".codex-work", email: "sam@home.dev", workspace: "ws-2")

        let accounts = CodexAccounts.discover(home: home)

        #expect(accounts.map(\.label) == [nil, "work"])
        #expect(accounts[0].threadRoots.map { $0.deletingLastPathComponent().lastPathComponent }
            == [".codex", ".codex", ".codex-again", ".codex-again"])
    }

    /// Reading the Codex Auth item through `/usr/bin/security` would prompt,
    /// so the account shows up and says why it has no numbers.
    @Test func aKeychainLoginIsListedButNeverRead() async throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try signIn(".codex", email: "sam@home.dev")
        try write("cli_auth_credentials_store = \"keyring\" # set by hand\n", to: ".codex-vault/config.toml")

        let accounts = CodexAccounts.discover(home: home)
        let vault = try #require(accounts.last)

        #expect(vault.label == "vault")
        #expect(vault.keepsLoginInKeychain)
        do {
            _ = try await CodexUsageProvider(account: vault).authHeaders(for: CodexUsageProvider.cliOption)
            Issue.record("read a keychain login")
        } catch let ProviderError.notAvailable(problem) {
            #expect(problem == .inKeychain)
        }
    }

    @Test func aSecondAccountSignsInWithItsOwnHome() {
        let account = CodexAccount(home: URL(filePath: "/tmp/codex-work"), label: "work")
        let provider = CodexUsageProvider(account: account)

        #expect(provider.kind == "codex")
        #expect(provider.name == "Codex work")
        #expect(provider.signInHint == "Run CODEX_HOME=/tmp/codex-work codex login")
        #expect(CodexUsageProvider().id == "codex")
    }

    /// Trimmed from a real `account/rateLimits/read` reply on Plus.
    @Test func readsTheLimitsCodexRenewedItsLoginFor() throws {
        let reply = Data("""
        {"id":2,"result":{"ordinaryUsageAllowed":true,"rateLimits":{"limitId":"codex","limitName":null,\
        "primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1797700310},\
        "secondary":{"usedPercent":81,"windowDurationMins":10080,"resetsAt":1797732478},\
        "credits":{"hasCredits":true,"unlimited":false,"balance":"12.5"},"planType":"plus"},\
        "rateLimitResetCredits":{"availableCount":1,"credits":[\
        {"id":"a","resetType":"codexRateLimits","status":"available","grantedAt":1797000000,"expiresAt":1799000000},\
        {"id":"b","resetType":"codexRateLimits","status":"redeemed","grantedAt":1797000000,"expiresAt":1799000000}\
        ]}}}
        """.utf8)

        let limits = try CodexAppServer.parse(reply)

        #expect(limits.windows.map(\.id) == ["primary", "secondary"])
        #expect(limits.windows.map(\.label) == ["5h", "Weekly"])
        #expect(limits.windows[1].usedFraction == 0.81)
        #expect(limits.windows[0].resetsAt == Date(timeIntervalSince1970: 1_797_700_310))
        #expect(limits.planType == "plus")
        #expect(limits.savedResets == [SavedReset(
            windowIDs: ["primary", "secondary"], expiresAt: Date(timeIntervalSince1970: 1_799_000_000)
        )])
        #expect(limits.extraUsage == ExtraUsage(isOn: true, creditsLeft: 12.5))
    }

    @Test func aFailedRenewalReadsAsAnExpiredLogin() {
        let reply = Data(#"{"id":2,"error":{"code":-32603,"message":"failed to fetch codex rate limits: 401 Unauthorized"}}"#
            .utf8)

        do {
            _ = try CodexAppServer.parse(reply)
            Issue.record("parsed a failed renewal")
        } catch let ProviderError.notAvailable(problem) {
            #expect(problem == .expired)
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
