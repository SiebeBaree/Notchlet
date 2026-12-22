import Foundation
import os

/// The project a folder belongs to, by name: what the historic view groups
/// cost by and what a waiting agent is called. Agents run in subfolders and
/// in worktrees, and both belong to the repository they came from.
nonisolated enum ProjectName {
    /// Every line of a log names its folder, so each is only looked up once.
    private static let known = OSAllocatedUnfairLock<[String: String?]>(initialState: [:])

    static func of(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        if let name = known.withLock({ $0[path] }) {
            return name
        }
        let name = resolve(path)
        known.withLock { $0[path] = .some(name) }
        return name
    }

    static func resolve(
        _ path: String, home: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> String? {
        var folder = URL(filePath: path).standardizedFileURL
        while folder.path != "/", folder.path != home {
            if let name = repositoryName(at: folder) {
                return name
            }
            folder.deleteLastPathComponent()
        }
        return nameFromPath(URL(filePath: path).standardizedFileURL.path, home: home)
    }

    /// A worktree's `.git` is a file pointing into the repository it was
    /// made from: "gitdir: /dev/notchlet/.git/worktrees/fix".
    private static func repositoryName(at folder: URL) -> String? {
        let git = folder.appending(path: ".git")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: git.path, isDirectory: &isDirectory) else { return nil }
        if !isDirectory.boolValue, let pointer = try? String(contentsOf: git, encoding: .utf8),
           let inside = pointer.range(of: "/.git/worktrees/")
        {
            let repository = pointer[..<inside.lowerBound].split(separator: "/").last
            return repository.map(String.init) ?? folder.lastPathComponent
        }
        return folder.lastPathComponent
    }

    /// For a folder that is gone or was never a repository. Worktrees are
    /// kept as `worktrees/<repository>/<name>`, by the Codex app as
    /// `worktrees/<four hex digits>/<repository>`. Temporary folders and a
    /// tool's own hidden ones are nobody's project.
    private static func nameFromPath(_ path: String, home: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        if let index = parts.lastIndex(of: "worktrees"), index + 2 < parts.count {
            let next = parts[index + 1]
            return next.wholeMatch(of: /[0-9a-f]{4}/) == nil ? next : parts[index + 2]
        }
        let isTemporary = ["/private/var/", "/var/", "/private/tmp", "/tmp"].contains { path.hasPrefix($0) }
        guard path != home, !isTemporary, !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }
        return parts.last
    }
}
