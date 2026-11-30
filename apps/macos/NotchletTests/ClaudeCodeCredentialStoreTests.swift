import Foundation
@testable import Notchlet
import Testing

/// The parts of the store that are pure naming: which keychain item and
/// which lock paths belong to a config directory. Nothing here touches the
/// keychain or the network.
struct ClaudeCodeCredentialStoreTests {
    @Test func defaultConfigDirUsesClaudeCodesPlainServiceName() {
        #expect(ClaudeCodeCredentialStore().keychainServices == ["Claude Code-credentials"])
    }

    @Test func otherConfigDirsGetClaudeCodesHashSuffixForEverySpelling() {
        let services = ClaudeCodeCredentialStore(configDir: URL(filePath: "/tmp/claude-work")).keychainServices

        // sha256("/tmp/claude-work") starts with bfc1769a, the item Claude
        // Code writes for CLAUDE_CONFIG_DIR=/tmp/claude-work.
        #expect(services.first == "Claude Code-credentials-bfc1769a")
        #expect(services.contains("Claude Code-credentials-\(ClaudeCodeAccounts.hashPrefix("/tmp/claude-work/"))"))
        #expect(Set(services).count == services.count)
    }

    private func stored(expiresAt: Double, service: String) -> ClaudeCodeCredentialStore.Stored {
        let json = #"{"claudeAiOauth":{"accessToken":"t","expiresAt":\#(expiresAt)}}"#
        return .init(json: Data(json.utf8), backend: .keychain, keychainService: service)
    }

    @Test func theItemThatExpiresLastIsTheLiveLogin() {
        let stale = stored(expiresAt: 1000, service: "plain")
        let live = stored(expiresAt: 2000, service: "slash")

        #expect(ClaudeCodeCredentialStore.freshest([stale, live])?.keychainService == "slash")
        #expect(ClaudeCodeCredentialStore.freshest([live, stored(expiresAt: 2000, service: "b")])?
            .keychainService == "slash")
        #expect(ClaudeCodeCredentialStore.freshest([]) == nil)
    }

    @Test func accountNameFallsBackLikeClaudeCode() {
        #expect(ClaudeCodeCredentialStore.keychainAccount(userName: "siebe.b-2") == "siebe.b-2")
        #expect(ClaudeCodeCredentialStore.keychainAccount(userName: "sië be") == "claude-code-user")
    }

    @Test func lockPathsMatchClaudeCodes() {
        let store = ClaudeCodeCredentialStore(configDir: URL(filePath: "/tmp/claude-work"))
        #expect(store.refreshLockURL.path == "/tmp/claude-work/.oauth_refresh.lock")
        #expect(store.storageWriteLockURL.path == "/tmp/claude-work/.storage-write.lock")
        #expect(store.legacyRefreshLockURL.path.hasSuffix("/claude-work.lock"))
        #expect(store.fileURL.path == "/tmp/claude-work/.credentials.json")
    }
}
