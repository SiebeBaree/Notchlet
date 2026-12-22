import Foundation
import Observation

/// The reasons to open the notch, checked on every refresh the usage store
/// already does, never on a timer of their own.
@Observable
final class UsageAlerts {
    static let defaultsKey = "usageAlerts"

    private let defaults: UserDefaults
    private(set) var state: UsageAlertState

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = Self.load(from: defaults) ?? UsageAlertState()
    }

    var rules: Set<UsageAlertRule> { state.rules }

    /// The newest notice nobody has acknowledged; the notch stays open on
    /// it.
    var current: UsageAlertNotice? { state.pending.first }

    func isOn(_ rule: UsageAlertRule) -> Bool {
        state.rules.contains(rule)
    }

    /// A rule added to a window already past its mark is seeded with the
    /// current cycle, so it reports the next crossing rather than the one
    /// that already happened. Removing a rule takes its notice with it.
    func setRule(_ rule: UsageAlertRule, on: Bool, window: UsageWindow) {
        let notice = UsageAlertNotice(
            providerID: rule.providerID, kind: .mark(percent: rule.percent), window: window, firedAt: .now
        )
        if on {
            state.rules.insert(rule)
            if rule.matches(window), let cycle = notice.cycle {
                state.firedCycles[notice.id] = cycle
            }
        } else {
            state.rules.remove(rule)
            state.firedCycles[notice.id] = nil
            state.pending.removeAll { $0.id == notice.id }
        }
        save()
        Analytics.capture(.usageAlertRuleChanged(
            provider: rule.providerID, window: rule.windowID, percent: rule.percent, enabled: on
        ))
    }

    func isOn(_ topic: UsageAlertTopic) -> Bool {
        !state.mutedTopics.contains(topic)
    }

    func setTopic(_ topic: UsageAlertTopic, on: Bool) {
        if on {
            state.mutedTopics.remove(topic)
        } else {
            state.mutedTopics.insert(topic)
            state.pending.removeAll { $0.kind.topic == topic }
        }
        save()
        Analytics.capture(.settingChanged(key: "usage_alert_\(topic.rawValue)", value: String(on)))
    }

    func acknowledge() {
        guard !state.pending.isEmpty else { return }
        state.pending.removeFirst()
        save()
    }

    /// `stoppedProjects` are the projects of the agents a limit of this
    /// provider stopped, nil when there are none.
    func snapshotDidChange(
        providerID: String, previous: UsageSnapshot?, current: UsageSnapshot, stoppedProjects: [String]? = nil,
        now: Date = .now
    ) {
        let before = state
        state.pending.removeAll {
            $0.providerID == providerID && UsageAlertEvaluator.isOver($0, current: current, now: now)
        }
        let marks = UsageAlertEvaluator.marks(
            rules: state.rules, providerID: providerID, previous: previous, current: current,
            firedCycles: state.firedCycles, now: now
        )
        let news = UsageAlertEvaluator.news(
            providerID: providerID, previous: previous, current: current, stoppedProjects: stoppedProjects,
            firedCycles: state.firedCycles, now: now
        ).filter { notice in notice.kind.topic.map(isOn) ?? true }
        for notice in marks + news {
            state.firedCycles[notice.id] = notice.cycle ?? now
            state.pending.removeAll { $0.id == notice.id }
            state.pending.insert(notice, at: 0)
            Analytics.capture(.usageAlertFired(
                provider: providerID, window: notice.window?.id ?? "account", kind: notice.kind
            ))
        }
        if state != before {
            save()
        }
    }

    #if DEBUG
        private var testNotice: UsageAlertNotice?

        /// For `DebugTrigger`. Never saved: `save()` drops this exact notice,
        /// so a real one like it still lands.
        func showTestNotice(_ notice: UsageAlertNotice) {
            testNotice = notice
            state.pending.removeAll { $0.id == notice.id }
            state.pending.insert(notice, at: 0)
        }
    #endif

    private static func load(from defaults: UserDefaults) -> UsageAlertState? {
        guard let data = defaults.data(forKey: defaultsKey),
              let state = try? JSONDecoder().decode(UsageAlertState.self, from: data),
              state.version == UsageAlertState.currentVersion
        else { return nil }
        return state
    }

    private func save() {
        var persisted = state
        #if DEBUG
            persisted.pending.removeAll { $0 == testNotice }
        #endif
        if let data = try? JSONEncoder().encode(persisted) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}
