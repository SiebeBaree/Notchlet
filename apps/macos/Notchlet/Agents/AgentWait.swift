import Foundation

/// The raw value is the provider's kind and the tag the hook script sends.
nonisolated enum AgentCLI: String, CaseIterable, Sendable {
    case claudeCode = "claude-code"
    case codex
    case opencode

    var name: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}

/// One agent session that stopped or is asking for something. `host` is
/// the bundle id of the app that launched the CLI, so bringing it to the
/// front clears the wait and a click on the wait can bring it there.
nonisolated struct AgentWait: Hashable, Sendable, Identifiable {
    /// In the order the notch lists them.
    enum Kind: String, CaseIterable, Sendable {
        /// A permission prompt or a question.
        case needsInput
        /// A limit ran out under it.
        case stopped
        /// A limit had run out under it and is back.
        case canGoOn
        case finished
    }

    let provider: AgentCLI
    let sessionID: String
    var kind: Kind
    let host: String?
    /// The repository it works in, nil outside one.
    var project: String?
    var since = Date.now
    /// Seen means the line has done its job. The wait stays listed until
    /// someone goes back to the agent.
    var isSeen = false

    var id: String { "\(provider.rawValue)/\(sessionID)" }

    /// Anything older is a session that was closed without its CLI saying so.
    static let maxAge: TimeInterval = 12 * 3600

    /// By kind, then newest first.
    static func listed(_ waits: [AgentWait]) -> [AgentWait] {
        let order = Dictionary(uniqueKeysWithValues: Kind.allCases.enumerated().map { ($1, $0) })
        return waits.sorted {
            (order[$0.kind] ?? 0, $1.since) < (order[$1.kind] ?? 0, $0.since)
        }
    }
}
