import AppKit
import Network

/// Builds every service at launch and keeps them alive for the life of the
/// app.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private struct Services {
        let store: UsageStore
        let history: UsageHistory
        let scanner: SecretScanner
        let alerts: UsageAlerts
        let waits: AgentWaits
        let year: YourYear
        let updater: UpdateController
        let shareController: ShareWindowController
        let shortcut: OpenShortcut
        let notchController: NotchWindowController
    }

    private var services: Services?
    private let connectivity = NWPathMonitor()
    private var wasConnected: Bool?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // As the tests' host app, stay away from credentials and the
        // network: the keychain prompt would hang the test runner.
        guard NSClassFromString("XCTestCase") == nil else { return }
        let services = Self.makeServices()
        self.services = services
        services.history.start()
        services.store.reschedule()
        services.waits.start()
        services.notchController.showWindow(nil)
        services.shortcut.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        connectivity.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                if wasConnected == false, connected {
                    services.store.connectionRestored()
                }
                wasConnected = connected
            }
        }
        connectivity.start(queue: DispatchQueue(label: "be.baree.Notchlet.connectivity", qos: .utility))
        LoginItem.seedIfNeeded()
        Task { await PastedSecrets.removeRetired() }
        Analytics.bootstrap()
        Analytics.beatIfNewDay()
        #if DEBUG
            DebugTrigger.listen(.init(
                store: services.store, scanner: services.scanner, alerts: services.alerts, waits: services.waits,
                year: services.year
            ))
        #endif
    }

    private static func makeServices() -> Services {
        // Settings order, and the order installed CLIs claim the active slots.
        // Other Claude and Codex accounts join their default one's column.
        let claude = ClaudeCodeAccounts.discover().map { ClaudeCodeUsageProvider(account: $0) }
        let codex = CodexAccounts.discover().map { CodexUsageProvider(account: $0) }
        let store = UsageStore(providers: [
            claude[0],
            codex[0],
            OpenCodeUsageProvider(),
            AntigravityUsageProvider(),
        ])
        store.adopt(Array(claude.dropFirst()) + Array(codex.dropFirst()))
        store.discoverProviders = {
            let (claude, codex) = await Task.detached(priority: .utility) {
                (ClaudeCodeAccounts.discover(), CodexAccounts.discover())
            }.value
            return claude.map { ClaudeCodeUsageProvider(account: $0) as any UsageProvider }
                + codex.map { CodexUsageProvider(account: $0) }
        }
        let history = UsageHistory(store: store)
        let scanner = SecretScanner(store: store)
        let updater = UpdateController()
        let waits = AgentWaits(
            installedProviderIDs: { store.entries.filter(\.provider.isInstalled).map(\.id) },
            claudeConfigDirs: { ClaudeCodeAccounts.configFolders() },
            codexHomes: { CodexAccounts.homes() },
            claudeAccountID: { transcript in
                let accounts = store.entries.compactMap { ($0.provider as? ClaudeCodeUsageProvider)?.claudeAccount }
                return ClaudeCodeAccounts.account(ofTranscript: transcript, among: accounts)?.providerID
            }
        )
        store.providersDidChange = { [weak waits] in waits?.installHooks() }
        waits.limitRanOut = { [weak store] in store?.refreshSoon($0) }
        updater.installBecameReady = { [weak store] in store?.reschedule() }
        let alerts = UsageAlerts()
        let placement = NotchPlacement()
        let year = YourYear(history: history, placement: placement)
        // The schedule survives a relaunch, so the next fetch can be half an
        // hour away.
        for entry in store.entries {
            entry.snapshot.map { year.note($0, of: entry.id) }
        }
        store.nextBackgroundRefresh = { [weak history, weak scanner] in
            [history?.nextRefreshAt, scanner?.nextRefreshAt, updater.nextInstallAt, year.nextQuestionAt]
                .compactMap(\.self).min()
        }
        store.backgroundRefresh = { [weak store, weak history, weak scanner] in
            updater.installIfIdle(
                notchInUse: store?.isPanelOpen ?? true || waits.isWaiting || year.stage != .closed
            )
            await history?.ingestIfDue()
            await year.askIfDue {
                store?.isPanelOpen ?? true || waits.isWaiting || alerts.current != nil
                    || scanner?.pending.isEmpty == false || updater.releaseNotes != nil
            }
            guard !Task.isCancelled, history?.isIngesting != true else { return }
            await scanner?.scanIfDue()
            Analytics.beatIfNewDay()
        }
        store.snapshotObserver = { [alerts, waits] provider, previous, current in
            year.note(current, of: provider.id)
            alerts.snapshotDidChange(
                providerID: provider.id, previous: previous, current: current,
                freed: waits.snapshotDidChange(providerID: provider.id, current: current)
            )
        }
        let shareController = ShareWindowController(history: history, store: store, placement: placement)
        let shortcut = OpenShortcut()
        let notchController = NotchWindowController(
            store: store, history: history, updater: updater, scanner: scanner, alerts: alerts, waits: waits,
            placement: placement, shortcut: shortcut, year: year
        ) { scope in
            Analytics.capture(.shareOpened(scope: scope.rawValue))
            shareController.show(scope: scope)
        }
        return Services(
            store: store, history: history, scanner: scanner, alerts: alerts, waits: waits, year: year,
            updater: updater, shareController: shareController, shortcut: shortcut, notchController: notchController
        )
    }

    @objc private func didWake() {
        services?.store.resume()
    }

    @objc private func willSleep() {
        services?.store.suspend()
    }
}
