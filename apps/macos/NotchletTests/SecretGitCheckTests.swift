import Foundation
@testable import Notchlet
import Testing

struct SecretGitCheckTests {
    private let secret = "sk_demo_4eC39HqLyjWDarjtT1zdp7dc"

    /// A repository, a worktree made from it and a chat that ran in the
    /// worktree and has the key on its second line.
    private struct Setup {
        let root = FileManager.default.temporaryDirectory.appending(path: "notchlet-git-\(UUID().uuidString)")
        var repository: URL { root.appending(path: "website") }
        var worktree: URL { root.appending(path: "fix") }
        var chat: URL { root.appending(path: "chat.jsonl") }

        init(secret: String) async throws {
            try FileManager.default.createDirectory(
                at: repository.appending(path: "config"), withIntermediateDirectories: true
            )
            try await git(repository, "init", "--quiet")
            try await commit("nothing here", to: "README.md")
            try await git(repository, "worktree", "add", "--quiet", worktree.path)
            try Data("""
            {"type":"session_meta","payload":{"cwd":"\(worktree.path)"}}
            {"type":"tool","output":"STRIPE_KEY=\(secret)"}

            """.utf8).write(to: chat)
        }

        func commit(_ text: String, to file: String, in folder: URL? = nil) async throws {
            let folder = folder ?? repository
            try Data(text.utf8).write(to: folder.appending(path: file))
            try await git(folder, "add", ".")
            try await git(folder, "commit", "--quiet", "--message", "test")
        }

        private func git(_ folder: URL, _ arguments: String...) async throws {
            let exit = try await ChildProcess.run(
                #require(SecretGitCheck.executable),
                ["-C", folder.path, "-c", "user.name=test", "-c", "user.email=test@example.com",
                 "-c", "commit.gpgsign=false"] + arguments,
                environment: ["HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1"]
            )
            #expect(exit.status == 0)
        }
    }

    private func finding(in chat: URL) -> SecretFinding {
        SecretFinding(
            id: SecretFinding.id(of: secret), ruleID: "stripe", kind: "Stripe Access Token", preview: "sk_dem…dc",
            length: secret.count, providerID: "codex", locations: [.init(file: chat.path, line: 2)],
            firstSeenAt: .now, status: .pending
        )
    }

    private func check(_ chat: URL) async throws -> SecretGitCheck.Result {
        let secret = secret
        return try await SecretGitCheck.run(finding(in: chat), mayAsk: false) { input in
            guard case let .text(line) = input, String(decoding: line, as: UTF8.self).contains(secret)
            else { return [] }
            return [SecretMatch(ruleID: "stripe", description: "", secret: secret, line: 1)]
        }
    }

    @Test func aCommittedKeyIsFoundInTheWorktreeTheChatRanIn() async throws {
        let setup = try await Setup(secret: secret)
        defer { try? FileManager.default.removeItem(at: setup.root) }
        try Data("KEY=\(secret)".utf8).write(to: setup.worktree.appending(path: ".env"))
        #expect(try await check(setup.chat) == .notFound)

        try FileManager.default.createDirectory(
            at: setup.worktree.appending(path: "config"), withIntermediateDirectories: true
        )
        try await setup.commit("key: \(secret)", to: "config/dev.ts", in: setup.worktree)
        #expect(try await check(setup.chat) == .found(file: "website/.env", others: 1))
    }

    @Test func aChatWithoutARepositoryHasNothingToLookIn() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "notchlet-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chat = folder.appending(path: "chat.jsonl")
        try Data("{}\n{\"cwd\":\"\(folder.path)\",\"text\":\"\(secret)\"}\n".utf8).write(to: chat)

        #expect(try await check(chat) == .impossible)
        #expect(try await check(folder.appending(path: "gone.jsonl")) == .impossible)
    }

    @Test func aPrivateKeyIsLookedForByALineNoOtherKeyHas() {
        // Every OpenSSH key of one kind starts with the same line.
        let shared = "b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAA"
        let own = "QyNTUxOQAAACDkq7Zp0a4mWc5vJt1sYx8uRb2nEg6hLd9fKi"
        let key = "-----BEGIN KEY-----\\n\(shared)\\n\(own)\\nshort\\n-----END KEY-----"
        #expect(shared.count == own.count)
        #expect(SecretGitCheck.pattern(for: key) == own)
        #expect(SecretGitCheck.pattern(for: secret) == secret)
    }

    @Test func foldersMacOSGuardsAreNotOpened() {
        let guarded = ["/Users/x/Documents/dev/web", "/Users/x/Desktop", "/Volumes/Disk/web"]
        let free = ["/Users/x/dev/web", "/Users/x/Documents-old/web", "/Users/y/Documents/web"]
        #expect(guarded.allSatisfy { Repository.isProtected(URL(filePath: $0), home: "/Users/x") })
        #expect(!free.contains { Repository.isProtected(URL(filePath: $0), home: "/Users/x") })
    }
}
