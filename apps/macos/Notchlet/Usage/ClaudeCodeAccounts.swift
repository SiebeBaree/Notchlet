import Foundation

/// One Claude Code login. Claude Code has no account switcher: a second
/// account is a second config folder that `CLAUDE_CONFIG_DIR` points at,
/// and its keychain item, `.claude.json`, transcripts, hooks and refresh
/// locks all live in or are named after that folder.
nonisolated struct ClaudeCodeAccount: Hashable, Sendable {
    let configDir: URL
    /// From the folder's name. Nil for the default `~/.claude`, which keeps
    /// the plain name and id so everything saved before multiple accounts
    /// stays with it.
    let label: String?
    /// Who signed in there, as Claude Code saved it.
    var email: String?
    /// `ProviderAccount.key` of the signed-in account.
    var key: String?
    /// The `projects` folders this account reads: its own, unless another
    /// account already reads it through a link (`cswap run` sets that up),
    /// plus those of folders signed in to the same account. No day is
    /// counted twice.
    var transcriptDirectories: [URL] = []
    /// Other paths that lead to this folder. Claude Code names the keychain
    /// item after `CLAUDE_CONFIG_DIR` as typed, so a login made through a
    /// link is stored under the link's name.
    var links: [URL] = []

    init(configDir: URL, label: String?, email: String? = nil, key: String? = nil, links: [URL] = []) {
        self.configDir = configDir
        self.label = label
        self.email = email
        self.key = key
        self.links = links
        transcriptDirectories = [configDir.appending(path: "projects")]
    }

    static let `default` = ClaudeCodeAccount(
        configDir: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude"),
        label: nil
    )

    var isDefault: Bool { label == nil }

    /// Over the real path, so adding or removing a link to the folder
    /// keeps its settings, history and notifications.
    var providerID: String {
        guard !isDefault else { return "claude-code" }
        return "claude-code-\(AccountFolders.hashPrefix(AccountFolders.resolvedPath(configDir)))"
    }

    var name: String { label.map { "Claude \($0)" } ?? "Claude" }

    var projectsDirectory: URL { configDir.appending(path: "projects") }

    var account: ProviderAccount { ProviderAccount(label: label, email: email, key: key, folder: configDir) }

    var shellPath: String { AccountFolders.shellPath(configDir) }

    /// Where Claude Code keeps the signed-in account and its last usage
    /// answer: beside the default folder, inside any other. A non-empty
    /// `.config.json` from older versions wins, as it does in Claude Code.
    var globalConfigURL: URL {
        ClaudeCodeAccounts.globalConfigURL(in: configDir, isDefault: isDefault)
    }
}

enum ClaudeCodeAccounts {
    nonisolated struct OAuthAccount: Decodable, Equatable, Sendable {
        var accountUuid: String?
        var emailAddress: String?
    }

    /// The default account first, then every other signed-in config folder
    /// by name. A folder signed in to an account found earlier adds its
    /// transcripts there instead of showing the same limits twice. Only
    /// folder listings and small JSON reads: the keychain is never touched
    /// here.
    nonisolated static func discover(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [ClaudeCodeAccount] {
        let defaultDir = home.appending(path: ".claude")
        let signedIn = configFolderGroups(home: home).compactMap { group in
            oauthAccount(at: globalConfigURL(in: group.folder, isDefault: false)).map { (group, $0) }
        }
        .map { group, signedIn in
            let account = ClaudeCodeAccount(
                configDir: group.folder,
                label: AccountFolders.label(forFolder: group.folder.lastPathComponent, dropping: "claude"),
                email: signedIn.emailAddress,
                key: signedIn.accountUuid.map(ProviderAccount.key),
                links: group.links
            )
            return (account: account, uuid: signedIn.accountUuid)
        }
        .sorted { ($0.account.label ?? "", $0.account.configDir.path) < (
            $1.account.label ?? "",
            $1.account.configDir.path
        ) }
        let defaultLogin = oauthAccount(at: globalConfigURL(in: defaultDir, isDefault: true))
        let defaultAccount = ClaudeCodeAccount(
            configDir: defaultDir, label: nil, email: defaultLogin?.emailAddress,
            key: defaultLogin?.accountUuid.map(ProviderAccount.key)
        )
        let found = [(defaultAccount, defaultLogin?.accountUuid)] + signedIn

        var accounts: [ClaudeCodeAccount] = []
        var indexByUuid: [String: Int] = [:]
        var readTranscripts: Set<String> = []
        for (account, uuid) in found {
            let projects = readTranscripts.insert(AccountFolders.resolvedPath(account.projectsDirectory)).inserted
                ? [account.projectsDirectory] : []
            if let uuid, let index = indexByUuid[uuid] {
                accounts[index].transcriptDirectories += projects
                continue
            }
            var account = account
            account.transcriptDirectories = projects
            if let uuid {
                indexByUuid[uuid] = accounts.count
            }
            accounts.append(account)
        }
        return accounts
    }

    /// The account a session runs on, by where it is logged:
    /// `<config folder>/projects/<project>/<session>.jsonl`. A folder signed
    /// in to an account found earlier belongs to that one.
    nonisolated static func account(
        ofTranscript path: String, among accounts: [ClaudeCodeAccount]
    ) -> ClaudeCodeAccount? {
        let projects = URL(filePath: path).deletingLastPathComponent().deletingLastPathComponent()
        let folder = AccountFolders.resolvedPath(projects.deletingLastPathComponent())
        return accounts.first { AccountFolders.resolvedPath($0.configDir) == folder }
            ?? accounts.first { account in
                account.transcriptDirectories.map(AccountFolders.resolvedPath)
                    .contains(AccountFolders.resolvedPath(projects))
            }
    }

    /// Every config folder beside the default one, signed in or not, so the
    /// hooks also come out of a folder that signed out since. Looks at
    /// `~/.claude*`, `~/.config/claude*` and ccs's `~/.ccs/instances` and up
    /// to two folders below each, which covers aliases (`~/.claude-work`)
    /// and profile managers (`~/.claude-profiles/work`). One folder reached
    /// through two links counts once, under its own path when that was
    /// found too, so a new link does not rename it.
    nonisolated static func configFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        configFolderGroups(home: home).map(\.folder)
    }

    /// Each folder with the other paths found for it.
    private nonisolated static func configFolderGroups(home: URL) -> [(folder: URL, links: [URL])] {
        let defaultPath = AccountFolders.resolvedPath(home.appending(path: ".claude"))
        let roots = AccountFolders.folders(in: home) { $0.hasPrefix(".claude") }
            + AccountFolders.folders(in: home.appending(path: ".config")) { $0.hasPrefix("claude") }
            + AccountFolders.folders(in: home.appending(path: ".ccs/instances")) { _ in true }
        var found: [URL] = []
        for root in roots where AccountFolders.resolvedPath(root) != defaultPath {
            collect(root, depth: 2, into: &found)
        }
        let direct = found.filter { AccountFolders.resolvedPath($0) == $0.standardizedFileURL.path }
        var groups: [(folder: URL, links: [URL])] = []
        var groupIndex: [String: Int] = [:]
        for url in direct + found.filter({ !direct.contains($0) }) {
            let path = AccountFolders.resolvedPath(url)
            guard path != defaultPath else { continue }
            if let index = groupIndex[path] {
                groups[index].links.append(url)
            } else {
                groupIndex[path] = groups.count
                groups.append((url, []))
            }
        }
        return groups
    }

    nonisolated static func globalConfigURL(in configDir: URL, isDefault: Bool) -> URL {
        let legacy = configDir.appending(path: ".config.json")
        let attributes = try? FileManager.default.attributesOfItem(atPath: legacy.path)
        if attributes?[.type] as? FileAttributeType == .typeRegular, (attributes?[.size] as? Int ?? 0) > 0 {
            return legacy
        }
        let parent = isDefault ? configDir.deletingLastPathComponent() : configDir
        return parent.appending(path: ".claude.json")
    }

    /// A folder with a `.claude.json` is a config folder, signed in or not,
    /// so the walk never goes into one: below it are transcripts. Switchers
    /// keep copies of logins in backup folders (`~/.claude-swap-backup`);
    /// refreshing a copy would leave the switcher holding a dead token.
    private nonisolated static func collect(_ folder: URL, depth: Int, into found: inout [URL]) {
        guard !folder.lastPathComponent.lowercased().contains("backup") else { return }
        if FileManager.default.fileExists(atPath: globalConfigURL(in: folder, isDefault: false).path) {
            found.append(folder)
            return
        }
        guard depth > 0 else { return }
        for child in AccountFolders.folders(in: folder, where: { _ in true }) {
            collect(child, depth: depth - 1, into: &found)
        }
    }

    nonisolated static func oauthAccount(at url: URL) -> OAuthAccount? {
        struct Config: Decodable { var oauthAccount: OAuthAccount? }
        guard let data = try? Data(contentsOf: url),
              let account = try? JSONDecoder().decode(Config.self, from: data).oauthAccount,
              account.accountUuid?.isEmpty == false
        else { return nil }
        return account
    }
}
