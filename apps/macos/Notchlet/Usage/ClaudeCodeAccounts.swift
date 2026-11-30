import CryptoKit
import Foundation

/// One Claude Code login. Claude Code has no account switcher: a second
/// account is a second config folder that `CLAUDE_CONFIG_DIR` points at,
/// and its keychain item, `.claude.json`, transcripts, hooks and refresh
/// locks all live in or are named after that folder.
nonisolated struct ClaudeCodeAccount: Equatable, Sendable {
    let configDir: URL
    /// From the folder's name. Nil for the default `~/.claude`, which keeps
    /// the plain name and id so everything saved before multiple accounts
    /// stays with it.
    let label: String?
    /// False when `projects` links to transcripts another account already
    /// reads, as `cswap run` sets up, so no day is counted twice.
    var ownsTranscripts = true
    /// Other paths that lead to this folder. Claude Code names the keychain
    /// item after `CLAUDE_CONFIG_DIR` as typed, so a login made through a
    /// link is stored under the link's name.
    var links: [URL] = []

    static let `default` = ClaudeCodeAccount(
        configDir: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude"),
        label: nil
    )

    var isDefault: Bool { label == nil }

    /// Over the real path, so adding or removing a link to the folder
    /// keeps its settings, history and notifications.
    var providerID: String {
        guard !isDefault else { return "claude-code" }
        return "claude-code-\(ClaudeCodeAccounts.hashPrefix(ClaudeCodeAccounts.resolvedPath(configDir)))"
    }

    var name: String { label.map { "Claude \($0)" } ?? "Claude" }

    var projectsDirectory: URL { configDir.appending(path: "projects") }

    /// "~/.claude-work", for the settings page and the sign-in hint.
    var displayPath: String { (configDir.path as NSString).abbreviatingWithTildeInPath }

    /// `displayPath` where a shell takes it as one word, else the full path
    /// in single quotes, inside which `~` would not expand.
    var shellPath: String {
        guard displayPath.contains(where: { !($0.isLetter || $0.isNumber || "/._-~+@".contains($0)) }) else {
            return displayPath
        }
        return "'" + configDir.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Where Claude Code keeps the signed-in account and its last usage
    /// answer: beside the default folder, inside any other. A non-empty
    /// `.config.json` from older versions wins, as it does in Claude Code.
    var globalConfigURL: URL {
        ClaudeCodeAccounts.globalConfigURL(in: configDir, isDefault: isDefault)
    }

    /// The `oauthAccount` Claude Code saved at sign-in; nil when signed out.
    func signedInAccount() -> ClaudeCodeAccounts.OAuthAccount? {
        ClaudeCodeAccounts.oauthAccount(at: globalConfigURL)
    }
}

enum ClaudeCodeAccounts {
    nonisolated struct OAuthAccount: Decodable, Equatable, Sendable {
        var accountUuid: String?
        var emailAddress: String?
    }

    /// The default account first, then every other signed-in config folder
    /// by name. Only folder listings and small JSON reads: the keychain is
    /// never touched here.
    nonisolated static func discover(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [ClaudeCodeAccount] {
        let defaultDir = home.appending(path: ".claude")
        let others = configFolderGroups(home: home)
            .filter { oauthAccount(at: globalConfigURL(in: $0.folder, isDefault: false)) != nil }
            .map { group in
                ClaudeCodeAccount(
                    configDir: group.folder, label: label(forFolder: group.folder.lastPathComponent), links: group.links
                )
            }
            .sorted { ($0.label ?? "", $0.configDir.path) < ($1.label ?? "", $1.configDir.path) }

        var readTranscripts: Set<String> = []
        return ([ClaudeCodeAccount(configDir: defaultDir, label: nil)] + others).map { account in
            var account = account
            account.ownsTranscripts = readTranscripts.insert(resolvedPath(account.projectsDirectory)).inserted
            return account
        }
    }

    /// Every config folder beside the default one, signed in or not, so the
    /// hooks also come out of a folder that signed out since. Looks at
    /// `~/.claude*` and `~/.config/claude*` and up to two folders below
    /// each, which covers aliases (`~/.claude-work`) and profile managers
    /// (`~/.claude-profiles/work`). One folder reached through two links
    /// counts once, under its own path when that was found too, so a new
    /// link does not rename it.
    nonisolated static func configFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        configFolderGroups(home: home).map(\.folder)
    }

    /// Each folder with the other paths found for it.
    private nonisolated static func configFolderGroups(home: URL) -> [(folder: URL, links: [URL])] {
        let defaultPath = resolvedPath(home.appending(path: ".claude"))
        let roots = folders(in: home) { $0.hasPrefix(".claude") }
            + folders(in: home.appending(path: ".config")) { $0.hasPrefix("claude") }
        var found: [URL] = []
        for root in roots where resolvedPath(root) != defaultPath {
            collect(root, depth: 2, into: &found)
        }
        let direct = found.filter { resolvedPath($0) == $0.standardizedFileURL.path }
        var groups: [(folder: URL, links: [URL])] = []
        var groupIndex: [String: Int] = [:]
        for url in direct + found.filter({ !direct.contains($0) }) {
            let path = resolvedPath(url)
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
        for child in folders(in: folder, where: { _ in true }) {
            collect(child, depth: depth - 1, into: &found)
        }
    }

    /// Links to folders count as folders: `~/.claude-work` may live in a
    /// synced folder.
    private nonisolated static func folders(in parent: URL, where include: (String) -> Bool) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
        return names.sorted().filter(include).compactMap { name in
            let url = parent.appending(path: name)
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(
                atPath: url.resolvingSymlinksInPath().path,
                isDirectory: &isDirectory
            )
            return exists && isDirectory.boolValue ? url : nil
        }
    }

    nonisolated static func resolvedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// ".claude-work" is "work", ".claude2" is "2", "work" stays "work".
    nonisolated static func label(forFolder name: String) -> String {
        var label = Substring(name)
        for prefix in [".claude", "claude"] where label.lowercased().hasPrefix(prefix) {
            label = label.dropFirst(prefix.count)
            break
        }
        label = label.drop { "-_. ".contains($0) }
        return label.isEmpty ? name : String(label)
    }

    nonisolated static func oauthAccount(at url: URL) -> OAuthAccount? {
        struct Config: Decodable { var oauthAccount: OAuthAccount? }
        guard let data = try? Data(contentsOf: url),
              let account = try? JSONDecoder().decode(Config.self, from: data).oauthAccount,
              account.accountUuid?.isEmpty == false
        else { return nil }
        return account
    }

    /// The first eight hex digits of SHA-256, which is how Claude Code
    /// names the keychain item of a `CLAUDE_CONFIG_DIR`: over the value
    /// exactly as set, in NFC.
    nonisolated static func hashPrefix(_ path: String) -> String {
        let digest = SHA256.hash(data: Data(path.precomposedStringWithCanonicalMapping.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(8))
    }
}
