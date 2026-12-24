import Foundation

nonisolated enum AgentHookEffect: Equatable, Sendable {
    case wait(AgentWait.Kind)
    case clear
    case ignore
}

nonisolated struct AgentHookMessage: Equatable, Sendable {
    let provider: AgentCLI
    let sessionID: String
    /// The CLI's pid, where the parent walk starts.
    let pid: pid_t
    /// `__CFBundleIdentifier`; nil when the CLI came from ssh or launchd.
    let bundleID: String?
    /// The folder the agent works in.
    var folder: String?
    /// The file the session is logged in, which tells the account.
    var transcript: String?
    let effect: AgentHookEffect

    /// The matching `AgentWait.id`.
    var waitID: String { "\(provider.rawValue)/\(sessionID)" }
}

/// What the bytes the hook script sends mean, per CLI.
nonisolated enum AgentWaitRules {
    static let claudeNeedsInputTypes: Set<String> = [
        "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input",
        // Its limit came back while the Mac slept, and it waits for Enter.
        "quota_auto_resume_stale",
    ]

    /// Background tasks that end by handing their result to the main agent.
    static let claudeHandBackTypes: Set<String> = ["subagent", "workflow"]

    /// The fallback for a wait with no host: any of these coming to the
    /// front means the person went to look at a terminal.
    static let terminalHosts: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
        "com.raphaelamorim.rio", "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders",
        "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed", "com.t3tools.t3code",
        "com.anthropic.claudefordesktop", "com.openai.codex", "com.conductor.app",
    ]

    /// An agent stopped by a limit is no further once its terminal is in
    /// front, so that wait stays until the limit is back.
    static func clears(_ wait: AgentWait, activated bundleID: String) -> Bool {
        guard wait.kind != .stopped else { return false }
        return isHost(of: wait, bundleID)
    }

    static func isHost(of wait: AgentWait, _ bundleID: String) -> Bool {
        if let host = wait.host {
            return host == bundleID
        }
        return terminalHosts.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.")
    }

    /// `provider pid bundleid\n{json}`. Cursor also runs the hooks it finds
    /// in Claude Code's settings; those are not Claude Code's agents.
    static func parse(_ data: Data) -> AgentHookMessage? {
        guard let newline = data.firstIndex(of: UInt8(ascii: "\n")),
              let header = String(data: data[data.startIndex ..< newline], encoding: .utf8)
        else { return nil }
        let fields = header.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count >= 2, let pid = pid_t(fields[1]) else { return nil }
        let body = data[data.index(after: newline)...]
        guard let payload = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        let bundleID = fields.count > 2 ? String(fields[2]).trimmingCharacters(in: .whitespaces) : ""
        guard payload["cursor_version"] == nil, let provider = AgentCLI(rawValue: String(fields[0])),
              let sessionID = sessionID(provider: provider, payload: payload)
        else { return nil }
        return AgentHookMessage(
            provider: provider,
            sessionID: sessionID,
            pid: pid,
            bundleID: bundleID.isEmpty ? nil : bundleID,
            folder: payload["cwd"] as? String,
            transcript: payload["transcript_path"] as? String,
            effect: effect(provider: provider, payload: payload)
        )
    }

    static func sessionID(provider: AgentCLI, payload: [String: Any]) -> String? {
        switch provider {
        case .opencode:
            (payload["properties"] as? [String: Any])?["sessionID"] as? String
        case .claudeCode, .codex:
            payload["session_id"] as? String
        }
    }

    /// Claude Code also sends Stop when the main agent only pauses for its
    /// subagents. Their report starts its next turn, which ends in a Stop of
    /// its own. A shell does not count: a dev server never reports back.
    private static func claudeGoesOnByItself(_ payload: [String: Any]) -> Bool {
        let tasks = payload["background_tasks"] as? [[String: Any]] ?? []
        return tasks.contains { claudeHandBackTypes.contains($0["type"] as? String ?? "") }
    }

    static func effect(provider: AgentCLI, payload: [String: Any]) -> AgentHookEffect {
        let event = payload["hook_event_name"] as? String
        switch provider {
        case .claudeCode:
            switch event {
            case "Stop": return claudeGoesOnByItself(payload) ? .ignore : .wait(.finished)
            // Fires instead of Stop when the API refused the turn.
            case "StopFailure":
                return payload["error"] as? String == "rate_limit" ? .wait(.stopped) : .ignore
            case "Notification":
                let type = payload["notification_type"] as? String ?? ""
                // Claude Code went on by itself once the limit reset.
                if type == "quota_auto_resume_fired" {
                    return .clear
                }
                return claudeNeedsInputTypes.contains(type) ? .wait(.needsInput) : .ignore
            case "UserPromptSubmit", "SessionEnd": return .clear
            default: return .ignore
            }
        case .codex:
            switch event {
            case "Stop": return .wait(.finished)
            // PermissionRequest also runs before auto-review, without telling us
            // whether a prompt will reach the user. It cannot signal a wait.
            case "PermissionRequest": return .ignore
            case "UserPromptSubmit", "SessionEnd", "Interrupt": return .clear
            default: return .ignore
            }
        case .opencode:
            let properties = payload["properties"] as? [String: Any]
            switch payload["type"] as? String {
            case "session.idle": return .wait(.finished)
            case "permission.asked": return .wait(.needsInput)
            case "session.status":
                switch (properties?["status"] as? [String: Any])?["type"] as? String {
                case "busy": return .clear
                case "idle": return .wait(.finished)
                default: return .ignore
                }
            case "session.deleted", "permission.replied": return .clear
            default: return .ignore
            }
        }
    }
}
