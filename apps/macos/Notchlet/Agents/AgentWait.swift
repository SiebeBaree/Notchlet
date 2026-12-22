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
nonisolated struct AgentWait: Equatable, Sendable, Identifiable {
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
    /// The account it runs on, by provider id. Nil for the default one.
    var accountID: String?
    /// The limit that stopped it, nil until numbers from after that say
    /// which.
    var stoppedBy: UsageWindow?
    var since = Date.now
    /// Seen means the line has done its job. The wait stays listed until
    /// someone goes back to the agent.
    var isSeen = false

    var id: String { "\(provider.rawValue)/\(sessionID)" }
    var providerID: String { accountID ?? provider.rawValue }

    /// Anything older is a session that was closed without its CLI saying
    /// so. One that a limit stopped counts from when that limit resets,
    /// which can take days for a weekly one.
    func isAbandoned(now: Date) -> Bool {
        let limitResetsAt = kind == .stopped ? stoppedBy?.resetsAt : nil
        return now.timeIntervalSince(max(since, limitResetsAt ?? since)) > 12 * 3600
    }

    /// By kind, then newest first.
    static func listed(_ waits: [AgentWait]) -> [AgentWait] {
        let order = Dictionary(uniqueKeysWithValues: Kind.allCases.enumerated().map { ($1, $0) })
        return waits.sorted {
            (order[$0.kind] ?? 0, $1.since) < (order[$1.kind] ?? 0, $0.since)
        }
    }
}

/// Agents that can go on now that the limit that stopped them is back.
nonisolated struct FreedAgents: Equatable, Sendable {
    let limit: UsageWindow
    /// Oldest first, without the agents that work outside one.
    var projects: [String]
}
