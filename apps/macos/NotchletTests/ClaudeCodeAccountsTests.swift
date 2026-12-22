import Foundation
@testable import Notchlet
import Testing

/// Finding Claude Code config folders in a made-up home folder laid out
/// the way aliases, profile managers and unrelated tools leave it.
struct ClaudeCodeAccountsTests {
    private let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "notchlet-accounts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    private func folder(_ path: String) throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ json: String, to path: String) throws {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    private func signIn(_ configDir: String, email: String = "sam@example.com", uuid: UUID = UUID()) throws {
        try write(
            #"{"projects":{},"oauthAccount":{"accountUuid":"\#(uuid)","emailAddress":"\#(email)"}}"#,
            to: "\(configDir)/.claude.json"
        )
    }

    @Test func findsSignedInFoldersAndSkipsEverythingElse() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        _ = try folder(".claude/projects")
        try write("{}", to: ".claude.json")
        try signIn(".claude-work")
        try signIn(".claude_personal")
        try signIn(".claude-profiles/client")
        try signIn(".config/claude/profiles/team")
        try write(#"{"oauthAccount":null}"#, to: ".claude-signedout/.claude.json")
        try write(#"{"Providers":[]}"#, to: ".claude-code-router/config.json")
        _ = try folder(".claude-mem/logs")
        try signIn(".claude-deep/a/b/c")
        try signIn(".claude-swap-backup/sessions/1-sam")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".claude-work-link"), withDestinationURL: home.appending(path: ".claude-work")
        )
        try write("{}", to: ".claude.json.backup")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".claude-link"), withDestinationURL: home.appending(path: ".claude")
        )

        let accounts = ClaudeCodeAccounts.discover(home: home)

        #expect(accounts.map(\.label) == [nil, "client", "personal", "team", "work"])
        #expect(accounts[0].configDir.lastPathComponent == ".claude")
        #expect(accounts.map(\.name) == ["Claude", "Claude client", "Claude personal", "Claude team", "Claude work"])
    }

    @Test func aSignedOutFolderIsNotSearchedForAccountsBelowItButStillGetsUnhooked() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try write("{}", to: ".claude-old/.claude.json")
        try signIn(".claude-old/projects/nested")
        try signIn(".claude/projects/inside-the-default")

        #expect(ClaudeCodeAccounts.discover(home: home).map(\.label) == [nil])
        #expect(ClaudeCodeAccounts.configFolders(home: home).map(\.lastPathComponent) == [".claude-old"])
    }

    @Test func linksChangeNeitherTheIDNorTheCount() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try signIn(".claude-work")
        let before = try #require(ClaudeCodeAccounts.discover(home: home).last)
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".claude-a"), withDestinationURL: home.appending(path: ".claude-work")
        )
        let after = ClaudeCodeAccounts.discover(home: home)

        #expect(after.count == 2)
        #expect(after.last?.providerID == before.providerID)
        #expect(after.last?.label == "work")

        // A login made with CLAUDE_CONFIG_DIR=~/.claude-a is under that name.
        let link = home.appending(path: ".claude-a")
        #expect(after.last?.links == [link])
        let store = try ClaudeCodeCredentialStore(configDir: #require(after.last).configDir, links: [link])
        #expect(store.keychainServices.contains(
            "Claude Code-credentials-\(AccountFolders.hashPrefix(link.standardizedFileURL.path))"
        ))
    }

    @Test func theSignInHintSurvivesTheShell() {
        let plain = ClaudeCodeAccount(configDir: URL(filePath: "/tmp/claude-work"), label: "work")
        let spaced = ClaudeCodeAccount(configDir: URL(filePath: "/tmp/claude work's"), label: "work's")

        #expect(plain.shellPath == "/tmp/claude-work")
        #expect(spaced.shellPath == #"'/tmp/claude work'\''s'"#)
    }

    @Test func aFolderLinkedToAnotherAccountsTranscriptsReadsNone() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        _ = try folder(".claude/projects")
        try signIn(".claude-swap")
        try FileManager.default.createSymbolicLink(
            at: home.appending(path: ".claude-swap/projects"),
            withDestinationURL: home.appending(path: ".claude/projects")
        )
        try signIn(".claude-work")

        let accounts = ClaudeCodeAccounts.discover(home: home)

        #expect(accounts.map(\.label) == [nil, "swap", "work"])
        #expect(accounts.map(\.transcriptDirectories.count) == [1, 0, 1])
        #expect(ClaudeCodeUsageProvider(account: accounts[1]).history == nil)
        #expect(ClaudeCodeUsageProvider(account: accounts[1]).secrets == nil)
        #expect(ClaudeCodeUsageProvider(account: accounts[2]).history != nil)
    }

    /// The same login in two folders is one set of limits, with the
    /// transcripts of both.
    @Test func twoFoldersOnOneAccountShowOnce() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let uuid = UUID()
        try write(#"{"oauthAccount":{"accountUuid":"\#(uuid)","emailAddress":"sam@example.com"}}"#, to: ".claude.json")
        _ = try folder(".claude/projects")
        try signIn(".claude-again", uuid: uuid)
        try signIn(".claude-work", email: "work@example.com")

        let accounts = ClaudeCodeAccounts.discover(home: home)

        #expect(accounts.map(\.label) == [nil, "work"])
        #expect(accounts[0].transcriptDirectories.map { $0.deletingLastPathComponent().lastPathComponent }
            == [".claude", ".claude-again"])
        #expect(accounts.map(\.account.name) == ["sam", "work"])
    }

    @Test func aTranscriptTellsTheAccountOfItsSession() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let uuid = UUID()
        try write(#"{"oauthAccount":{"accountUuid":"\#(uuid)","emailAddress":"sam@example.com"}}"#, to: ".claude.json")
        _ = try folder(".claude/projects")
        try signIn(".claude-again", uuid: uuid)
        _ = try folder(".claude-again/projects")
        try signIn(".claude-work", email: "work@example.com")
        let accounts = ClaudeCodeAccounts.discover(home: home)
        func account(_ path: String) -> ClaudeCodeAccount? {
            ClaudeCodeAccounts.account(ofTranscript: home.appending(path: path).path, among: accounts)
        }

        #expect(account(".claude/projects/-boat/1.jsonl") == accounts[0])
        #expect(account(".claude-again/projects/-boat/1.jsonl") == accounts[0])
        #expect(account(".claude-work/projects/-boat/1.jsonl") == accounts[1])
        #expect(account(".claude-gone/projects/-boat/1.jsonl") == nil)
    }

    @Test func eachAccountReadsItsOwnClaudeJSONUnlessALegacyOneWins() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        try signIn(".claude-work", email: "work@example.com")
        let work = try #require(ClaudeCodeAccounts.discover(home: home).last)
        let defaultAccount = ClaudeCodeAccount(configDir: home.appending(path: ".claude"), label: nil)

        #expect(defaultAccount.globalConfigURL == home.appending(path: ".claude.json"))
        #expect(work.globalConfigURL == home.appending(path: ".claude-work/.claude.json"))
        #expect(ClaudeCodeAccounts.oauthAccount(at: work.globalConfigURL)?.emailAddress == "work@example.com")

        // Claude Code ignores an empty `.config.json` and prefers a filled one.
        try write("", to: ".claude-work/.config.json")
        #expect(work.globalConfigURL.lastPathComponent == ".claude.json")
        try write(#"{"oauthAccount":{"accountUuid":"old","emailAddress":"old@example.com"}}"#,
                  to: ".claude-work/.config.json")
        #expect(work.globalConfigURL.lastPathComponent == ".config.json")
        #expect(ClaudeCodeAccounts.oauthAccount(at: work.globalConfigURL)?.emailAddress == "old@example.com")
    }

    @Test func idsKeepTheDefaultAccountsSettingsAndHashTheRest() {
        let work = ClaudeCodeAccount(configDir: URL(filePath: "/tmp/claude-work"), label: "work")

        #expect(ClaudeCodeAccount.default.providerID == "claude-code")
        // sha256("/tmp/claude-work") starts with bfc1769a.
        #expect(work.providerID == "claude-code-bfc1769a")
    }

    @Test func labelsComeFromTheFolderName() {
        #expect(AccountFolders.label(forFolder: ".claude-work", dropping: "claude") == "work")
        #expect(AccountFolders.label(forFolder: ".claude_personal", dropping: "claude") == "personal")
        #expect(AccountFolders.label(forFolder: ".claude2", dropping: "claude") == "2")
        #expect(AccountFolders.label(forFolder: "claude-team", dropping: "claude") == "team")
        #expect(AccountFolders.label(forFolder: "client", dropping: "claude") == "client")
        #expect(AccountFolders.label(forFolder: ".claude", dropping: "claude") == ".claude")
    }

    @Test func hashesTheComposedFormLikeClaudeCode() {
        #expect(AccountFolders.hashPrefix("/tmp/claude-work") == "bfc1769a")
        #expect(AccountFolders.hashPrefix("/tmp/cafe\u{301}") == AccountFolders.hashPrefix("/tmp/caf\u{e9}"))
    }

    @Test func aSecondAccountSignsInAndShowsItsOwnFolder() {
        let account = ClaudeCodeAccount(configDir: URL(filePath: "/tmp/claude-work"), label: "work")
        let provider = ClaudeCodeUsageProvider(account: account)

        #expect(provider.id == "claude-code-bfc1769a")
        #expect(provider.name == "Claude work")
        #expect(provider.signInHint == "Run CLAUDE_CONFIG_DIR=/tmp/claude-work claude to sign in")
        // Claude Desktop only ever signs in the default folder's account.
        #expect(provider.authOptions == [ClaudeCodeUsageProvider.keychainOption, ClaudeCodeUsageProvider.fileOption])
        #expect(provider.isInstalled)
        #expect(ClaudeCodeUsageProvider().authOptions.contains(ClaudeCodeUsageProvider.desktopOption))
    }
}
