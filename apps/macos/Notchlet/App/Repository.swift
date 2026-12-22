import Foundation

/// The git repository a folder is in. Agents run in subfolders and in
/// worktrees, and both belong to the repository they came from.
nonisolated struct Repository: Equatable {
    /// The checkout, which for a worktree is not where its history is.
    let root: URL
    /// The folder a worktree was made from, `root` for anything else.
    let origin: URL

    var name: String { origin.lastPathComponent }

    /// macOS asks before an app opens a file in here. Checking that one
    /// exists is free.
    var isProtected: Bool { Self.isProtected(root) || Self.isProtected(origin) }

    /// A worktree's `.git` is a file pointing into the repository it was
    /// made from: "gitdir: /dev/notchlet/.git/worktrees/fix". Left unread
    /// where that would make macOS ask.
    static func containing(_ path: String, home: String = homeDirectory) -> Repository? {
        var folder = URL(filePath: path).standardizedFileURL
        while folder.path != "/", folder.path != home {
            let git = folder.appending(path: ".git")
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: git.path, isDirectory: &isDirectory) else {
                folder.deleteLastPathComponent()
                continue
            }
            if !isDirectory.boolValue, !isProtected(folder),
               let pointer = try? String(contentsOf: git, encoding: .utf8).trimmingPrefix("gitdir: "),
               let inside = pointer.range(of: "/.git/worktrees/")
            {
                return Repository(root: folder, origin: URL(filePath: String(pointer[..<inside.lowerBound])))
            }
            return Repository(root: folder, origin: folder)
        }
        return nil
    }

    static func isProtected(_ folder: URL, home: String = homeDirectory) -> Bool {
        let protected = ["Desktop", "Documents", "Downloads", "Library/CloudStorage", "Library/Mobile Documents"]
            .map { "\(home)/\($0)" } + ["/Volumes"]
        return protected.contains { folder.path == $0 || folder.path.hasPrefix($0 + "/") }
    }

    static let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
}
