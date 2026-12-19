import Foundation

/// Every session and subagent JSONL under `~/.claude/projects`. Tool
/// results, where most leaks sit, are in the same lines as the messages.
nonisolated struct ClaudeCodeSecretSource: SecretScanSource {
    private let projectsDirectories: [URL]

    init(projectsDirectories: [URL] = [ClaudeCodeHistorySource.defaultProjectsDirectory]) {
        self.projectsDirectories = projectsDirectories
    }

    @concurrent
    func input(since: Date?) async throws -> SecretScanInput {
        .files(SecretScanInput.files(under: projectsDirectories, withExtension: "jsonl", modifiedSince: since))
    }
}
