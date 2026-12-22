import Foundation
@testable import Notchlet
import Testing

struct ProjectNameTests {
    private func makeFolder(_ path: String, in root: URL) throws -> URL {
        let folder = root.appending(path: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func subfoldersAndWorktreesBelongToTheirRepository() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "notchlet-projects-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try makeFolder("boat/.git/worktrees/fix", in: root)
        let nested = try makeFolder("boat/apps/web", in: root)
        let worktree = try makeFolder("elsewhere/fix", in: root)
        try Data("gitdir: \(root.path)/boat/.git/worktrees/fix\n".utf8).write(to: worktree.appending(path: ".git"))

        #expect(ProjectName.resolve(nested.path) == "boat")
        #expect(ProjectName.resolve(worktree.path) == "boat")
        #expect(ProjectName.resolve(worktree.appending(path: "src").path) == "boat")
    }

    @Test(arguments: [
        ("/Users/x/dev/website", "website"),
        ("/Users/x/.t3/worktrees/boat/t3-4a042e5b", "boat"),
        ("/Users/x/.codex/worktrees/4f2a/boat", "boat"),
        ("/Users/x/.t3/scratch/2026-12-05-some-question", nil),
        ("/private/var/folders/4j/T/t3code-title", nil),
        ("/Users/x", nil),
    ])
    func aFolderThatIsGoneIsNamedByItsPath(path: String, name: String?) {
        #expect(ProjectName.resolve(path, home: "/Users/x") == name)
    }
}
