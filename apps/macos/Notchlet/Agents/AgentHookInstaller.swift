import Foundation

/// Writes the hook script into each CLI's own hook config and takes exactly
/// those entries out again. Claude Code and Codex share one JSON shape,
/// OpenCode loads a plugin file. A file that does not parse is left alone.
/// Every Claude and Codex account has its own hook file in its folder;
/// `claudeConfigDirs` and `codexHomes` are the ones beside `~/.claude` and
/// `~/.codex`.
struct AgentHookInstaller {
    /// Tests point this at a temp directory.
    var home = FileManager.default.homeDirectoryForCurrentUser

    var directory: URL { home.appending(path: ".notchlet") }
    var scriptURL: URL { directory.appending(path: "hook") }
    var socketPath: String { directory.appending(path: "hook.sock").path }

    private var script: String {
        """
        #!/bin/sh
        # Written by Notchlet. Tells the notch an agent stopped or needs you.
        # Usage: hook <provider>; the CLI's hook payload arrives on stdin.
        { printf '%s %s %s\\n' "$1" "$PPID" "${__CFBundleIdentifier:-}"; cat; } \\
          | /usr/bin/nc -U -w 2 "\(socketPath)" 2>/dev/null
        exit 0

        """
    }

    private var plugin: String {
        """
        // Written by Notchlet. Tells the notch when a session stops or asks you something.
        export const Notchlet = async ({ $, directory }) => ({
          event: async ({ event }) => {
            const wanted = ["session.idle", "session.status", "session.deleted", "permission.asked", "permission.replied"]
            if (!wanted.includes(event.type)) return
            await $`\(scriptURL
            .path) opencode < ${new Response(JSON.stringify({ ...event, cwd: directory }))}`.quiet().nothrow()
          },
        })

        """
    }

    func install(_ targets: [AgentCLI], claudeConfigDirs: [URL] = [], codexHomes: [URL] = []) {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        } catch {
            NSLog("Notchlet: could not write the hook script: \(error)")
            return
        }
        removeCursorHooks()
        for target in targets {
            do {
                try apply(target, install: true)
            } catch {
                NSLog("Notchlet: could not hook into \(target.rawValue): \(error)")
            }
        }
        for dir in claudeConfigDirs {
            do {
                try editClaudeSettings(Self.claudeSettingsURL(in: dir), install: true)
            } catch {
                NSLog("Notchlet: could not hook into \(dir.path): \(error)")
            }
        }
        for dir in codexHomes {
            do {
                try editCodexHooks(Self.codexHooksURL(in: dir), install: true)
            } catch {
                NSLog("Notchlet: could not hook into \(dir.path): \(error)")
            }
        }
    }

    /// From every CLI, whether or not it is still installed.
    func remove(claudeConfigDirs: [URL] = [], codexHomes: [URL] = []) {
        for target in AgentCLI.allCases {
            do {
                try apply(target, install: false)
            } catch {
                NSLog("Notchlet: could not unhook \(target.rawValue): \(error)")
            }
        }
        for dir in claudeConfigDirs {
            do {
                try editClaudeSettings(Self.claudeSettingsURL(in: dir), install: false)
            } catch {
                NSLog("Notchlet: could not unhook \(dir.path): \(error)")
            }
        }
        for dir in codexHomes {
            do {
                try editCodexHooks(Self.codexHooksURL(in: dir), install: false)
            } catch {
                NSLog("Notchlet: could not unhook \(dir.path): \(error)")
            }
        }
        removeCursorHooks()
        try? FileManager.default.removeItem(at: scriptURL)
    }

    /// Notchlet up to 0.9.2 also hooked into Cursor. Without this, Cursor
    /// would run the script after every turn for good.
    private func removeCursorHooks() {
        do {
            try edit(cursorHooksURL, events: ["stop", "beforeSubmitPrompt", "sessionEnd"], entry: nil)
        } catch {
            NSLog("Notchlet: could not unhook Cursor: \(error)")
        }
    }

    var cursorHooksURL: URL { home.appending(path: ".cursor/hooks.json") }

    static func claudeSettingsURL(in configDir: URL) -> URL {
        configDir.appending(path: "settings.json")
    }

    static func codexHooksURL(in codexHome: URL) -> URL {
        codexHome.appending(path: "hooks.json")
    }

    func configURL(for target: AgentCLI) -> URL {
        switch target {
        case .claudeCode: Self.claudeSettingsURL(in: home.appending(path: ".claude"))
        case .codex: Self.codexHooksURL(in: home.appending(path: ".codex"))
        case .opencode: home.appending(path: ".config/opencode/plugins/notchlet.js")
        }
    }

    private func command(for target: AgentCLI) -> String {
        "\(scriptURL.path) \(target.rawValue)"
    }

    private func apply(_ target: AgentCLI, install: Bool) throws {
        let url = configURL(for: target)
        switch target {
        case .opencode:
            if install {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try plugin.write(to: url, atomically: true, encoding: .utf8)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        case .claudeCode:
            try editClaudeSettings(url, install: install)
        case .codex:
            try editCodexHooks(url, install: install)
        }
    }

    /// Every account's agents report as their CLI: the line does not care
    /// which login a session runs under.
    private func editCodexHooks(_ url: URL, install: Bool) throws {
        try edit(
            url,
            events: ["Stop", "UserPromptSubmit", "SessionEnd", "Interrupt"],
            retiredEvents: ["PermissionRequest"],
            entry: install
                ? ["hooks": [["type": "command", "command": command(for: .codex), "timeout": 5]]]
                : nil
        )
    }

    private func editClaudeSettings(_ url: URL, install: Bool) throws {
        try edit(
            url,
            events: ["Stop", "Notification", "UserPromptSubmit", "SessionEnd"]
                + (knowsStopFailure ? ["StopFailure"] : []),
            retiredEvents: knowsStopFailure ? [] : ["StopFailure"],
            entry: install
                ? ["hooks": [["type": "command", "command": command(for: .claudeCode), "async": true, "timeout": 5]]]
                : nil
        )
    }

    /// Claude Code has StopFailure since 2.1.78, and one from around then
    /// ignores a whole settings file that names an event it does not know.
    /// Every account runs the same Claude Code, so the default one's file
    /// says which version that is.
    private var knowsStopFailure: Bool {
        struct Config: Decodable {
            var lastReleaseNotesSeen: String?
            var lastOnboardingVersion: String?
        }
        guard let data = try? Data(contentsOf: home.appending(path: ".claude.json")),
              let config = try? JSONDecoder().decode(Config.self, from: data)
        else { return false }
        return [config.lastReleaseNotesSeen, config.lastOnboardingVersion].compactMap(\.self)
            .contains { $0.compare("2.1.78", options: .numeric) != .orderedAscending }
    }

    /// For each event, drops the entries that are Notchlet's and appends
    /// `entry`, unless it is nil or the event is retired. Every other key
    /// stays as it was, and so does the file when nothing changed.
    private func edit(
        _ url: URL, events: [String], retiredEvents: [String] = [], entry: [String: Any]?
    ) throws {
        var root: [String: Any]
        if let data = try? Data(contentsOf: url) {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            root = parsed
        } else if entry != nil {
            root = [:]
        } else {
            return
        }
        let original = root as NSDictionary
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in events + retiredEvents {
            var entries = (hooks[event] as? [[String: Any]] ?? [])
                .filter { !Self.isNotchlet($0, script: scriptURL.path) }
            if let entry, !retiredEvents.contains(event) {
                entries.append(entry)
            }
            hooks[event] = entries.isEmpty ? nil : entries
        }
        if !hooks.isEmpty || root["hooks"] != nil {
            root["hooks"] = hooks
        }
        guard !original.isEqual(to: root) else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        // Through a link, not over it: profile setups share one settings
        // file between accounts, and an atomic write would replace the link
        // with a copy.
        try data.write(to: url.resolvingSymlinksInPath(), options: .atomic)
    }

    /// Its command, or every command in its group, is exactly the hook
    /// script with one of the provider tags.
    static func isNotchlet(_ entry: [String: Any], script: String) -> Bool {
        let commands = Set((AgentCLI.allCases.map(\.rawValue) + ["cursor"]).map { "\(script) \($0)" })
        if let command = entry["command"] as? String {
            return commands.contains(command)
        }
        if let group = entry["hooks"] as? [[String: Any]], !group.isEmpty {
            return group.allSatisfy { commands.contains($0["command"] as? String ?? "") }
        }
        return false
    }
}
