import Foundation

/// A waiting agent's row, in words.
enum WaitCopy {
    static func title(_ wait: AgentWait) -> String {
        wait.project ?? wait.provider.name
    }

    /// "Claude Code is asking", or just "is asking" when the title already
    /// is the provider. `limit` is the one that stopped the agent.
    static func detail(_ wait: AgentWait, limit: UsageWindow?) -> String {
        let action = switch wait.kind {
        case .needsInput: "is asking"
        case .stopped: limit.map { "hit the \($0.nameInText) limit" } ?? "hit a limit"
        case .canGoOn: "can go on"
        case .finished: "is done"
        }
        return wait.project == nil ? action : "\(wait.provider.name) \(action)"
    }

    /// How long it has been waiting, or when a stopped agent can go on:
    /// "6 min", "back 16:20", "back Fri 09:00".
    static func time(_ wait: AgentWait, limit: UsageWindow?, now: Date = .now) -> String {
        if wait.kind == .stopped, let back = limit?.resetsAt, back > now {
            let time = back.formatted(date: .omitted, time: .shortened)
            guard back.timeIntervalSince(now) >= 24 * 3600 else { return "back \(time)" }
            return "back \(back.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        }
        let waited = now.timeIntervalSince(wait.since)
        return switch waited {
        case ..<60: "now"
        case ..<3600: "\(Int(waited / 60)) min"
        default: UsageCopy.shortDuration(waited)
        }
    }
}
