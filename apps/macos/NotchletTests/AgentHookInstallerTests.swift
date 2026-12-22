import Foundation
@testable import Notchlet
import Testing

struct AgentHookInstallerTests {
    private func makeHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "notchlet-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }

    private func json(at url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    @Test func installKeepsOtherKeysAndHooksAndRemoveTakesOnlyOurs() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let settings = installer.configURL(for: .claudeCode)
        try FileManager.default.createDirectory(
            at: settings.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("""
        {"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]},"tui":"fullscreen"}
        """.utf8).write(to: settings)

        installer.install([.claudeCode])
        var root = try json(at: settings)
        #expect(root["model"] as? String == "opus")
        #expect(root["tui"] as? String == "fullscreen")
        var hooks = try #require(root["hooks"] as? [String: Any])
        let stop = try #require(hooks["Stop"] as? [[String: Any]])
        #expect(stop.count == 2)
        #expect((stop[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String == "say done")
        let ours = try #require((stop[1]["hooks"] as? [[String: Any]])?.first)
        #expect(ours["command"] as? String == "\(installer.scriptURL.path) claude-code")
        #expect(ours["async"] as? Bool == true)
        #expect(hooks["Notification"] != nil)
        #expect(hooks["UserPromptSubmit"] != nil)
        #expect(hooks["SessionEnd"] != nil)
        let script = try String(contentsOf: installer.scriptURL, encoding: .utf8)
        #expect(script.hasPrefix("#!/bin/sh"))
        #expect(script.contains(installer.socketPath))

        // Installing twice does not stack entries.
        installer.install([.claudeCode])
        root = try json(at: settings)
        #expect(((root["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])?.count == 2)

        installer.remove()
        root = try json(at: settings)
        hooks = try #require(root["hooks"] as? [String: Any])
        #expect((hooks["Stop"] as? [[String: Any]])?.count == 1)
        #expect(hooks["Notification"] == nil)
        #expect(hooks["SessionEnd"] == nil)
        #expect(root["model"] as? String == "opus")
        #expect(!FileManager.default.fileExists(atPath: installer.scriptURL.path))
    }

    @Test(arguments: [("2.1.332", true), ("2.1.78", true), ("2.1.9", false)])
    func anOldClaudeCodeIsNotAskedForAnEventItDoesNotKnow(version: String, isAsked: Bool) throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try Data(#"{"lastReleaseNotesSeen":"\#(version)"}"#.utf8).write(to: home.appending(path: ".claude.json"))
        let installer = AgentHookInstaller(home: home)

        installer.install([.claudeCode])

        let hooks = try json(at: installer.configURL(for: .claudeCode))["hooks"] as? [String: Any]
        #expect((hooks?["StopFailure"] != nil) == isAsked)
        #expect(hooks?["Stop"] != nil)
    }

    @Test func codexAndOpenCodeFiles() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)

        installer.install([.codex, .opencode])

        let codex = try json(at: installer.configURL(for: .codex))
        let codexHooks = try #require(codex["hooks"] as? [String: Any])
        #expect(Set(codexHooks.keys) == ["Stop", "UserPromptSubmit", "SessionEnd", "Interrupt"])
        let codexEntry = try #require(((codexHooks["Stop"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]])?
            .first)
        #expect(codexEntry["async"] == nil)

        let plugin = try String(contentsOf: installer.configURL(for: .opencode), encoding: .utf8)
        #expect(plugin.contains("session.idle"))
        #expect(plugin.contains("\(installer.scriptURL.path) opencode"))

        installer.remove()
        #expect(!FileManager.default.fileExists(atPath: installer.configURL(for: .opencode).path))
        #expect(try (json(at: installer.configURL(for: .codex))["hooks"] as? [String: Any])?.isEmpty == true)
    }

    @Test func codexUpgradeRemovesOurPermissionHookAndPreservesOtherHooks() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let settings = installer.configURL(for: .codex)
        try FileManager.default.createDirectory(
            at: settings.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let other: [String: Any] = ["hooks": [["type": "command", "command": "review-command"]]]
        let ours: [String: Any] = ["hooks": [["type": "command", "command": "\(installer.scriptURL.path) codex"]]]
        let data = try JSONSerialization.data(withJSONObject: [
            "hooks": ["PermissionRequest": [other, ours]],
        ])
        try data.write(to: settings)

        installer.install([.codex])
        installer.install([.codex])

        let hooks = try #require(try json(at: settings)["hooks"] as? [String: Any])
        let permission = try #require(hooks["PermissionRequest"] as? [[String: Any]])
        #expect(permission.count == 1)
        #expect((permission.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String == "review-command")
        #expect((hooks["Stop"] as? [[String: Any]])?.count == 1)

        installer.remove()
        let remaining = try #require(try json(at: settings)["hooks"] as? [String: Any])
        #expect(Set(remaining.keys) == ["PermissionRequest"])
    }

    @Test func aFileThatDoesNotParseIsLeftAlone() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let settings = installer.configURL(for: .claudeCode)
        try FileManager.default.createDirectory(
            at: settings.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("{ not json".utf8).write(to: settings)

        installer.install([.claudeCode])

        #expect(try String(contentsOf: settings, encoding: .utf8) == "{ not json")
    }

    @Test func removingFromAMissingFileCreatesNothing() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)

        installer.remove()

        #expect(!FileManager.default.fileExists(atPath: installer.configURL(for: .codex).path))
    }

    @Test func theHooksOlderVersionsPutInCursorAreTakenOut() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let hooks = installer.cursorHooksURL
        try FileManager.default.createDirectory(
            at: hooks.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try JSONSerialization.data(withJSONObject: ["version": 1, "hooks": [
            "stop": [["command": "say done"], ["command": "\(installer.scriptURL.path) cursor"]],
            "sessionEnd": [["command": "\(installer.scriptURL.path) cursor"]],
        ]]).write(to: hooks)

        installer.install([.claudeCode])

        let left = try #require(try json(at: hooks)["hooks"] as? [String: Any])
        #expect(Set(left.keys) == ["stop"])
        #expect((left["stop"] as? [[String: Any]])?.compactMap { $0["command"] as? String } == ["say done"])
    }

    @Test func aFileThatNeedsNoChangeIsNotRewritten() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let settings = installer.configURL(for: .claudeCode)
        installer.install([.claudeCode])
        // Compact, so a rewrite would show in the bytes.
        let compact = try JSONSerialization.data(withJSONObject: json(at: settings))
        try compact.write(to: settings)

        installer.install([.claudeCode])

        #expect(try Data(contentsOf: settings) == compact)
    }

    @Test func everyClaudeAccountGetsTheHooksAndLosesThemAgain() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let installer = AgentHookInstaller(home: home)
        let work = home.appending(path: ".claude-work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let settings = AgentHookInstaller.claudeSettingsURL(in: work)
        try Data(#"{"model":"sonnet"}"#.utf8).write(to: settings)

        installer.install([.claudeCode], claudeConfigDirs: [work])
        for url in [installer.configURL(for: .claudeCode), settings] {
            let hooks = try #require(json(at: url)["hooks"] as? [String: Any])
            let stop = try #require(hooks["Stop"] as? [[String: Any]])
            #expect((stop.first?["hooks"] as? [[String: Any]])?.first?["command"] as? String
                == "\(installer.scriptURL.path) claude-code")
        }
        #expect(try json(at: settings)["model"] as? String == "sonnet")

        installer.remove(claudeConfigDirs: [work])
        #expect(try (json(at: settings)["hooks"] as? [String: Any])?.isEmpty == true)
        #expect(try json(at: settings)["model"] as? String == "sonnet")
    }
}
