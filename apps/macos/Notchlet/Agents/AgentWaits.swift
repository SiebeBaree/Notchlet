import AppKit
import Observation

/// Agents that stopped or need an answer, fed by the CLIs' hooks over
/// `HookSocket`. Not persisted: a stale outline after a crash would be
/// worse than a missed one.
@Observable
final class AgentWaits {
    static let enabledDefaultsKey = "agentWaitEnabled"

    private let defaults: UserDefaults
    private let installedProviderIDs: () -> [String]
    private let claudeConfigDirs: () -> [URL]
    private let codexHomes: () -> [URL]
    private let socket = HookSocket()
    private let installer = AgentHookInstaller()
    private(set) var waits: [AgentWait] = []

    /// `claudeConfigDirs` and `codexHomes` are the account folders beside
    /// `~/.claude` and `~/.codex`.
    init(
        defaults: UserDefaults = .standard,
        installedProviderIDs: @escaping () -> [String],
        claudeConfigDirs: @escaping () -> [URL] = { [] },
        codexHomes: @escaping () -> [URL] = { [] }
    ) {
        self.defaults = defaults
        self.installedProviderIDs = installedProviderIDs
        self.claudeConfigDirs = claudeConfigDirs
        self.codexHomes = codexHomes
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledDefaultsKey) }
    var isWaiting: Bool { !waits.isEmpty }
    var needsInput: Bool { waits.contains { $0.kind == .needsInput } }

    /// Reinstalls the hooks every launch: a CLI installed since, or one
    /// whose update dropped them.
    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidActivate),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        guard isEnabled else { return }
        installer.install(targets, claudeConfigDirs: claudeConfigDirs(), codexHomes: codexHomes())
        listen()
    }

    func installHooks() {
        guard isEnabled else { return }
        installer.install(targets, claudeConfigDirs: claudeConfigDirs(), codexHomes: codexHomes())
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledDefaultsKey)
        if enabled {
            installer.install(targets, claudeConfigDirs: claudeConfigDirs(), codexHomes: codexHomes())
            listen()
        } else {
            installer.remove(claudeConfigDirs: claudeConfigDirs(), codexHomes: codexHomes())
            socket.stop()
            waits = []
        }
        Analytics.capture(.settingChanged(key: "agent_wait", value: String(enabled)))
    }

    func clearAll(by reason: String) {
        guard !waits.isEmpty else { return }
        waits = []
        Analytics.capture(.agentWaitCleared(by: reason))
    }

    func receive(_ data: Data) {
        guard let message = AgentWaitRules.parse(data) else { return }
        let id = message.waitID
        switch message.effect {
        case .ignore:
            return
        case .clear:
            if waits.contains(where: { $0.id == id }) {
                waits.removeAll { $0.id == id }
                Analytics.capture(.agentWaitCleared(by: "prompt"))
            }
        case let .wait(kind):
            let host = HostApp.resolve(bundleID: message.bundleID, pid: message.pid)
            waits.removeAll { $0.id == id }
            // Watching the agent work is not waiting for it.
            if let host, NSWorkspace.shared.frontmostApplication?.bundleIdentifier == host {
                return
            }
            waits.insert(
                AgentWait(provider: message.provider, sessionID: message.sessionID, kind: kind, host: host),
                at: 0
            )
            Analytics.capture(.agentWaitShown(provider: message.provider.rawValue, kind: kind.rawValue))
        }
    }

    #if DEBUG
        /// A wait with no host, for `DebugTrigger`: a hover or any terminal
        /// or editor coming to the front clears it.
        func showTestWait(kind: AgentWait.Kind) {
            waits.removeAll { $0.sessionID == "debug" }
            waits.insert(AgentWait(provider: .claudeCode, sessionID: "debug", kind: kind, host: nil), at: 0)
        }
    #endif

    private var targets: [AgentCLI] {
        installedProviderIDs().compactMap(AgentCLI.init(rawValue:))
    }

    private func listen() {
        do {
            try socket.start { [weak self] data in
                self?.receive(data)
            }
        } catch {
            NSLog("Notchlet: hook socket failed: \(error)")
        }
    }

    @objc private func appDidActivate(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier
        else { return }
        let remaining = waits.filter { !AgentWaitRules.clears($0, activated: bundleID) }
        if remaining.count != waits.count {
            waits = remaining
            Analytics.capture(.agentWaitCleared(by: "focus"))
        }
    }
}
