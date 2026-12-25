#if DEBUG
    import Foundation
    import notify

    /// Fires a feature by hand while running from Xcode: the Fire row in
    /// settings, or `notifyutil -p com.notchlet.debug.<name>` from a shell.
    /// Nothing fired here is saved, so the next launch starts clean.
    enum DebugTrigger: String, CaseIterable {
        case usageAlert = "alert"
        case limitBack = "back"
        case paying
        case unused
        case useReset = "reset"
        case resetExpires = "expires"
        case leakedSecret = "secret"
        case agentFinished = "finished"
        case agentNeedsInput = "input"
        case agentStopped = "stopped"
        case yourYear = "year"

        struct Targets {
            let store: UsageStore
            let scanner: SecretScanner
            let alerts: UsageAlerts
            let waits: AgentWaits
            let year: YourYear
        }

        var title: String {
            switch self {
            case .usageAlert: "Usage alert"
            case .limitBack: "Limit is back"
            case .paying: "Now paying"
            case .unused: "Goes unused"
            case .useReset: "Use a reset"
            case .resetExpires: "Reset expires"
            case .leakedSecret: "Leaked secret"
            case .agentFinished: "Agent finished"
            case .agentNeedsInput: "Agent asks"
            case .agentStopped: "Agent stopped"
            case .yourYear: "Your year"
            }
        }

        var notifyName: String { "com.notchlet.debug.\(rawValue)" }

        func fire(_ targets: Targets) {
            switch self {
            case .usageAlert:
                notify(targets, .mark(percent: 80), used: 0.83)
            case .limitBack:
                notify(targets, .limitBack(projects: ["website", "boat"]), used: 0)
            case .paying:
                notify(
                    targets,
                    .paying(ExtraUsage(isOn: true, spent: .init(amount: 12.4, currency: "USD"))), used: 1
                )
            case .unused:
                notify(targets, .unused(fraction: 0.4), used: 0.45)
            case .useReset:
                notify(targets, .useReset(testReset), used: 0.94)
            case .resetExpires:
                notify(targets, .resetExpires(testReset), used: 0.5)
            case .leakedSecret:
                let providerID = targets.store.entries.first { $0.provider.secrets != nil }?.id ?? AgentCLI.claudeCode
                    .rawValue
                targets.scanner.showTestFinding(providerID: providerID)
            case .agentFinished:
                targets.waits.showTestWait(kind: .finished)
            case .agentNeedsInput:
                targets.waits.showTestWait(kind: .needsInput)
            case .agentStopped:
                targets.waits.showTestWait(kind: .stopped)
            case .yourYear:
                targets.year.showTestQuestion()
            }
        }

        private var testReset: SavedReset {
            SavedReset(windowIDs: ["weekly"], expiresAt: .now.addingTimeInterval(24 * 3600))
        }

        /// On the first provider that is on, with a made-up limit, so the
        /// card renders without a real fetch.
        private func notify(_ targets: Targets, _ kind: UsageAlertNotice.Kind, used: Double) {
            let store = targets.store
            guard let entry = store.entries.first(where: { store.isEnabled($0.id) }) ?? store.entries.first
            else { return }
            let window = UsageWindow(
                id: "debug", label: "Weekly", duration: 7 * 24 * 3600, usedFraction: used,
                resetsAt: .now.addingTimeInterval(20 * 3600)
            )
            targets.alerts.showTestNotice(
                UsageAlertNotice(providerID: entry.id, kind: kind, window: window, firedAt: .now)
            )
        }

        static func listen(_ targets: Targets) {
            for trigger in allCases {
                var token: Int32 = 0
                notify_register_dispatch(trigger.notifyName, &token, .main) { _ in
                    MainActor.assumeIsolated {
                        trigger.fire(targets)
                    }
                }
            }
        }
    }
#endif
