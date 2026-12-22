import AppKit
import Observation

/// Agents that stopped or need an answer, fed by the CLIs' hooks over
/// `HookSocket`. The line shows until someone looks, the list until they go
/// back to the agent. Not persisted: a stale line after a crash would be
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
    /// A limit ran out under an agent, so the numbers just changed.
    @ObservationIgnored var limitRanOut: ((AgentCLI) -> Void)?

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
    /// Whether the line shows.
    var isWaiting: Bool { waits.contains { !$0.isSeen } }
    /// What the line's color says: the first of the kinds nobody has seen.
    var lineKind: AgentWait.Kind? { AgentWait.listed(waits.filter { !$0.isSeen }).first?.kind }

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

    /// The notch opened: the line stops and the list takes over.
    func markSeen(now: Date = .now) {
        guard !waits.isEmpty else { return }
        if isWaiting {
            Analytics.capture(.agentWaitCleared(by: "hover"))
        }
        waits.removeAll { now.timeIntervalSince($0.since) > AgentWait.maxAge }
        for index in waits.indices {
            waits[index].isSeen = true
        }
    }

    /// Brings the app that runs the agent to the front, which also clears
    /// the wait.
    func open(_ wait: AgentWait) {
        guard let host = wait.host else { return }
        HostApp.open(host)
        Analytics.capture(.agentWaitCleared(by: "click"))
    }

    /// The projects of the agents a limit of this CLI stopped, oldest first.
    func stoppedProjects(of kind: String) -> [String] {
        waits.filter { $0.kind == .stopped && $0.provider.rawValue == kind }
            .sorted { $0.since < $1.since }
            .compactMap(\.project)
            .reduce(into: []) { names, name in
                if !names.contains(name) {
                    names.append(name)
                }
            }
    }

    func hasStopped(_ kind: String) -> Bool {
        waits.contains { $0.kind == .stopped && $0.provider.rawValue == kind }
    }

    /// `date` is when the numbers that say so were fetched: ones from before
    /// an agent stopped know nothing about it. The notch opens for a limit
    /// that is back, so these need no line.
    func limitIsBack(for kind: String, asOf date: Date) {
        for index in waits.indices
            where waits[index].kind == .stopped && waits[index].provider.rawValue == kind && waits[index].since < date
        {
            waits[index].kind = .canGoOn
            waits[index].isSeen = true
        }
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
            // Watching the agent work is not waiting for it. One stopped by
            // a limit is kept anyway, to say when it can go on.
            let isWatched = host != nil && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == host
            guard !isWatched || kind == .stopped else { return }
            waits.append(AgentWait(
                provider: message.provider, sessionID: message.sessionID, kind: kind, host: host,
                project: ProjectName.of(message.folder), isSeen: isWatched
            ))
            if !isWatched {
                Analytics.capture(.agentWaitShown(provider: message.provider.rawValue, kind: kind.rawValue))
            }
            if kind == .stopped {
                limitRanOut?(message.provider)
            }
        }
    }

    #if DEBUG
        /// A wait with no host, for `DebugTrigger`: any terminal or editor
        /// coming to the front clears it.
        func showTestWait(kind: AgentWait.Kind) {
            show([AgentWait(
                provider: .claudeCode, sessionID: "debug-\(kind.rawValue)", kind: kind, host: nil, project: "notchlet"
            )])
        }

        func show(_ test: [AgentWait]) {
            waits.removeAll { wait in test.contains { $0.id == wait.id } }
            waits += test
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
        var remaining = waits.filter { !AgentWaitRules.clears($0, activated: bundleID) }
        for index in remaining.indices where AgentWaitRules.isHost(of: remaining[index], bundleID) {
            remaining[index].isSeen = true
        }
        guard remaining != waits else { return }
        if remaining.count != waits.count {
            Analytics.capture(.agentWaitCleared(by: "focus"))
        }
        waits = remaining
    }
}
