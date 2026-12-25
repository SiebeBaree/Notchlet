import Foundation

/// The complete catalog of what leaves the machine; event names and
/// property keys exist only here.
enum AnalyticsEvent {
    case appInstalled
    case appLaunched
    case appUpdated(fromVersion: String, toVersion: String)
    /// Once per calendar day. A login-item agent rarely relaunches, so DAU
    /// and retention come from this, not launches.
    case appHeartbeat(uptimeHours: Double)
    case notchOpened
    case notchClosed(openSeconds: TimeInterval)
    case providerStateChanged(provider: String, state: UsageStore.ProviderState)
    case settingsOpened
    case historyOpened(scope: String)
    /// Booleans and enum values only, never free text.
    case settingChanged(key: String, value: String)
    case shareOpened(scope: String)
    /// How the card was configured, never the numbers on it.
    case shareExported(method: String, theme: String, period: String, graph: String, cost: Bool, models: Bool)
    case updateAvailable(fromVersion: String, toVersion: String)
    case updateInstallClicked(toVersion: String)
    case updateFailed(errorCode: Int)
    /// Counts only. `kind` is "full" or "hourly".
    case secretScanCompleted(provider: String, kind: String, findings: Int, new: Int, seconds: TimeInterval)
    /// The one place a fragment of chat content leaves the machine, on an
    /// explicit click: the preview of a match the user says is not a secret.
    case secretFalsePositive(provider: String, rule: String, preview: String, length: Int)
    case secretIgnored(provider: String, rule: String)
    case secretHelpOpened(provider: String, rule: String)
    /// Thresholds only, never the usage number that crossed them.
    case usageAlertRuleChanged(provider: String, window: String, percent: Int, enabled: Bool)
    /// Which notification, without what it said.
    case usageAlertFired(provider: String, window: String, kind: UsageAlertNotice.Kind)
    /// Never the session, the directory or the app it runs in.
    case agentWaitShown(provider: String, kind: String)
    /// "hover", "click", "focus" or "prompt".
    case agentWaitCleared(by: String)
    /// "asked", "asked_last", "played", "finished", "copied" or "saved",
    /// never a number of the year.
    case yourYear(action: String)

    var name: String {
        switch self {
        case .appInstalled: "app_installed"
        case .appLaunched: "app_launched"
        case .appUpdated: "app_updated"
        case .appHeartbeat: "app_heartbeat"
        case .notchOpened: "notch_opened"
        case .notchClosed: "notch_closed"
        case .providerStateChanged: "provider_state_changed"
        case .settingsOpened: "settings_opened"
        case .historyOpened: "history_opened"
        case .settingChanged: "setting_changed"
        case .shareOpened: "share_opened"
        case .shareExported: "share_exported"
        case .updateAvailable: "update_available"
        case .updateInstallClicked: "update_install_clicked"
        case .updateFailed: "update_failed"
        case .secretScanCompleted: "secret_scan_completed"
        case .secretFalsePositive: "secret_false_positive"
        case .secretIgnored: "secret_ignored"
        case .secretHelpOpened: "secret_help_opened"
        case .usageAlertRuleChanged: "usage_alert_rule_changed"
        case .usageAlertFired: "usage_alert_fired"
        case .agentWaitShown: "agent_wait_shown"
        case .agentWaitCleared: "agent_wait_cleared"
        case .yourYear: "your_year"
        }
    }

    /// Every Claude account reports as `claude-code`: the id of a second
    /// one carries a hash of its folder's path, which stays on the Mac.
    var properties: [String: Any] {
        var properties = rawProperties
        for key in ["provider", "key", "scope"] {
            if let value = properties[key] as? String {
                properties[key] = Self.withoutAccount(value)
            }
        }
        return properties
    }

    static func withoutAccount(_ providerID: String) -> String {
        providerID.replacing(/claude-code-[0-9a-f]{8}/, with: "claude-code")
    }

    private var rawProperties: [String: Any] {
        switch self {
        case .appInstalled, .appLaunched, .notchOpened, .settingsOpened:
            [:]
        case let .appUpdated(fromVersion, toVersion):
            ["from_version": fromVersion, "to_version": toVersion]
        case let .appHeartbeat(uptimeHours):
            ["uptime_hours": (uptimeHours * 10).rounded() / 10]
        case let .notchClosed(openSeconds):
            ["open_seconds": (openSeconds * 10).rounded() / 10]
        case let .providerStateChanged(provider, state):
            ["provider": provider, "state": state.analyticsName]
        case let .settingChanged(key, value):
            ["key": key, "value": value]
        case let .historyOpened(scope), let .shareOpened(scope):
            ["scope": scope]
        case let .shareExported(method, theme, period, graph, cost, models):
            ["method": method, "theme": theme, "period": period, "graph": graph, "cost": cost, "models": models]
        case let .updateAvailable(fromVersion, toVersion):
            ["from_version": fromVersion, "to_version": toVersion]
        case let .updateInstallClicked(toVersion):
            ["to_version": toVersion]
        case let .updateFailed(errorCode):
            ["error_code": errorCode]
        case let .secretScanCompleted(provider, kind, findings, new, seconds):
            [
                "provider": provider,
                "kind": kind,
                "findings": findings,
                "new": new,
                "seconds": (seconds * 10).rounded() / 10,
            ]
        case let .secretFalsePositive(provider, rule, preview, length):
            ["provider": provider, "rule": rule, "preview": preview, "length": length]
        case let .secretIgnored(provider, rule), let .secretHelpOpened(provider, rule):
            ["provider": provider, "rule": rule]
        case let .usageAlertRuleChanged(provider, window, percent, enabled):
            ["provider": provider, "window": window, "percent": percent, "enabled": enabled]
        case let .usageAlertFired(provider, window, .mark(percent)):
            ["provider": provider, "window": window, "kind": "mark", "percent": percent]
        case let .usageAlertFired(provider, window, kind):
            ["provider": provider, "window": window, "kind": kind.name]
        case let .agentWaitShown(provider, kind):
            ["provider": provider, "kind": kind]
        case let .agentWaitCleared(by):
            ["by": by]
        case let .yourYear(action):
            ["action": action]
        }
    }
}
