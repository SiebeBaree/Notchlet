import Foundation

/// One Codex login. A second account is a second folder that `CODEX_HOME`
/// points at; its `auth.json`, threads and hooks all live in that folder.
nonisolated struct CodexAccount: Hashable, Sendable {
    let home: URL
    /// From the folder's name. Nil for the default `~/.codex`, which keeps
    /// the plain name and id so everything saved before multiple accounts
    /// stays with it.
    let label: String?
    /// From the ID token Codex saved at sign-in.
    var email: String?
    /// `ProviderAccount.key` of the signed-in account.
    var key: String?
    /// The thread folders this account reads: its own, unless another
    /// account already reads them through a link, plus those of folders
    /// signed in to the same account.
    var threadRoots: [URL]

    init(home: URL, label: String?, email: String? = nil, key: String? = nil) {
        self.home = home
        self.label = label
        self.email = email
        self.key = key
        threadRoots = CodexAccounts.threadRoots(in: home)
    }

    static let `default` = CodexAccount(
        home: FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex"),
        label: nil
    )

    var isDefault: Bool { label == nil }

    /// Over the real path, so a link to the folder keeps its settings,
    /// history and notifications.
    var providerID: String {
        guard !isDefault else { return "codex" }
        return "codex-\(AccountFolders.hashPrefix(AccountFolders.resolvedPath(home)))"
    }

    var name: String { label.map { "Codex \($0)" } ?? "Codex" }

    var account: ProviderAccount { ProviderAccount(label: label, email: email, key: key, folder: home) }

    var shellPath: String { AccountFolders.shellPath(home) }

    var authURL: URL { home.appending(path: "auth.json") }

    /// `cli_auth_credentials_store` set to keyring or auto, which puts the
    /// login in the keychain. Reading the Codex Auth item through
    /// `/usr/bin/security` would prompt, so such a login is never read.
    var keepsLoginInKeychain: Bool {
        guard let config = try? String(contentsOf: home.appending(path: "config.toml"), encoding: .utf8) else {
            return false
        }
        return config.split(separator: "\n").contains { line in
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 && parts[0] == "cli_auth_credentials_store"
                && ["\"keyring\"", "\"auto\""]
                .contains(parts[1].split(separator: "#")[0].trimmingCharacters(in: .whitespaces))
        }
    }
}

enum CodexAccounts {
    /// What `auth.json` says about who signed in, without a network call.
    nonisolated struct Login: Equatable, Sendable {
        /// The workspace and the user in it: one person can be in several
        /// workspaces, and a workspace has several people.
        var identity: String
        var email: String?
    }

    /// The default account first, then every other signed-in Codex home by
    /// name. A home signed in to an account found earlier adds its threads
    /// there instead of showing the same limits twice. A home that keeps
    /// its login in the keychain is listed, so it can say why it shows
    /// nothing. Only folder listings and small file reads.
    nonisolated static func discover(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [CodexAccount] {
        let others = homes(home: home).compactMap { folder -> (CodexAccount, String?)? in
            let label = AccountFolders.label(forFolder: folder.lastPathComponent, dropping: "codex")
            if let login = login(at: folder.appending(path: "auth.json")) {
                return (CodexAccount(home: folder, label: label, email: login.email,
                                     key: ProviderAccount.key(for: login.identity)), login.identity)
            }
            let account = CodexAccount(home: folder, label: label)
            return account.keepsLoginInKeychain ? (account, nil) : nil
        }
        .sorted { ($0.0.label ?? "", $0.0.home.path) < ($1.0.label ?? "", $1.0.home.path) }
        let defaultHome = home.appending(path: ".codex")
        let defaultLogin = login(at: defaultHome.appending(path: "auth.json"))
        let defaultAccount = CodexAccount(
            home: defaultHome, label: nil, email: defaultLogin?.email,
            key: defaultLogin.map { ProviderAccount.key(for: $0.identity) }
        )
        let found = [(defaultAccount, defaultLogin?.identity)] + others

        var accounts: [CodexAccount] = []
        var indexByIdentity: [String: Int] = [:]
        var readThreads: Set<String> = []
        for (account, identity) in found {
            let roots = account.threadRoots.filter { readThreads.insert(AccountFolders.resolvedPath($0)).inserted }
            if let identity, let index = indexByIdentity[identity] {
                accounts[index].threadRoots += roots
                continue
            }
            var account = account
            account.threadRoots = roots
            if let identity {
                indexByIdentity[identity] = accounts.count
            }
            accounts.append(account)
        }
        return accounts
    }

    /// Every Codex home beside the default one, signed in or not, so the
    /// hooks also come out of a home that signed out since. Looks at
    /// `~/.codex*`, `~/.config/codex*` and ccs's `~/.ccs/codex-instances`
    /// and up to two folders below each. Switchers that copy logins in and
    /// out keep the copies elsewhere; those are never read.
    nonisolated static func homes(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let defaultPath = AccountFolders.resolvedPath(home.appending(path: ".codex"))
        let roots = AccountFolders.folders(in: home) { $0.hasPrefix(".codex") }
            + AccountFolders.folders(in: home.appending(path: ".config")) { $0.hasPrefix("codex") }
            + AccountFolders.folders(in: home.appending(path: ".ccs/codex-instances")) { _ in true }
        var found: [URL] = []
        for root in roots where AccountFolders.resolvedPath(root) != defaultPath {
            collect(root, depth: 2, into: &found)
        }
        // A home reached through a link counts once, under its own path
        // when that was found too.
        let direct = found.filter { AccountFolders.resolvedPath($0) == $0.standardizedFileURL.path }
        var seen: Set<String> = [defaultPath]
        return (direct + found.filter { !direct.contains($0) }).filter {
            seen.insert(AccountFolders.resolvedPath($0)).inserted
        }
    }

    /// A folder with `auth.json` or `config.toml` is a Codex home, and the
    /// walk never goes into one. Backup folders hold copies of logins.
    private nonisolated static func collect(_ folder: URL, depth: Int, into found: inout [URL]) {
        guard !folder.lastPathComponent.lowercased().contains("backup") else { return }
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.appending(path: "auth.json").path)
            || manager.fileExists(atPath: folder.appending(path: "config.toml").path)
        {
            found.append(folder)
            return
        }
        guard depth > 0 else { return }
        for child in AccountFolders.folders(in: folder, where: { _ in true }) {
            collect(child, depth: depth - 1, into: &found)
        }
    }

    /// Nil for an API-key login, which has no limits to show.
    nonisolated static func login(at authURL: URL) -> Login? {
        struct Auth: Decodable {
            struct Tokens: Decodable {
                var idToken: String
                enum CodingKeys: String, CodingKey { case idToken = "id_token" }
            }

            var tokens: Tokens?
        }

        guard let data = try? Data(contentsOf: authURL),
              let token = (try? JSONDecoder().decode(Auth.self, from: data))?.tokens?.idToken,
              let claims = CredentialSupport.jwtClaims(of: token),
              let auth = claims["https://api.openai.com/auth"] as? [String: Any],
              let workspace = auth["chatgpt_account_id"] as? String
        else { return nil }
        let user = auth["chatgpt_user_id"] as? String ?? auth["user_id"] as? String ?? ""
        return Login(identity: "\(workspace)/\(user)", email: claims["email"] as? String)
    }

    nonisolated static func threadRoots(in home: URL) -> [URL] {
        ["sessions", "archived_sessions"].map { home.appending(path: $0) }
    }
}
