import CryptoKit
import Foundation

/// One login of a CLI that keeps a second account in a second folder
/// (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`). The notch groups a provider's
/// accounts under one name and tells them apart by `name`.
nonisolated struct ProviderAccount: Hashable, Sendable {
    /// "work" from `~/.claude-work`, else the part of the email before the @.
    let name: String
    let email: String?
    /// Who is signed in, hashed so it can leave the Mac: other Macs file
    /// this account's history under their own folder for the same login.
    let key: String?
    let folder: URL

    init(label: String?, email: String?, key: String?, folder: URL) {
        let local = email?.split(separator: "@").first.map(String.init)
        name = label ?? local ?? "Default"
        self.email = email
        self.key = key
        self.folder = folder
    }

    /// Salted so the hash of an account id never matches one made elsewhere.
    static func key(for identity: String) -> String {
        AccountFolders.hashPrefix("notchlet-account:\(identity)")
    }

    /// "~/.codex-work", for settings and sign-in hints.
    var displayPath: String { AccountFolders.displayPath(folder) }
}

/// Finding the folders a CLI's other accounts live in, and naming them.
nonisolated enum AccountFolders {
    /// Links to folders count as folders: `~/.claude-work` may live in a
    /// synced folder.
    static func folders(in parent: URL, where include: (String) -> Bool) -> [URL] {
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

    static func resolvedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// ".claude-work" is "work", ".codex2" is "2", "work" stays "work".
    static func label(forFolder name: String, dropping cli: String) -> String {
        var label = Substring(name)
        for prefix in [".\(cli)", cli] where label.lowercased().hasPrefix(prefix) {
            label = label.dropFirst(prefix.count)
            break
        }
        label = label.drop { "-_. ".contains($0) }
        return label.isEmpty ? name : String(label)
    }

    static func displayPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// `displayPath` where a shell takes it as one word, else the full path
    /// in single quotes, inside which `~` would not expand.
    static func shellPath(_ url: URL) -> String {
        let display = displayPath(url)
        guard display.contains(where: { !($0.isLetter || $0.isNumber || "/._-~+@".contains($0)) }) else {
            return display
        }
        return "'" + url.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// The first eight hex digits of SHA-256 over the text in NFC, which is
    /// also how Claude Code names the keychain item of a `CLAUDE_CONFIG_DIR`.
    static func hashPrefix(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.precomposedStringWithCanonicalMapping.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(8))
    }
}
