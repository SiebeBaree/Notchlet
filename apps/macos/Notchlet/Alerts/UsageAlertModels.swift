import Foundation

/// One threshold on one rate-limit window. The set of these is the whole
/// setting.
nonisolated struct UsageAlertRule: Codable, Hashable, Sendable {
    static let percentChoices = [50, 75, 80, 90, 100]

    let providerID: String
    let windowID: String
    let percent: Int

    /// Compared in fraction space: `80 / 100` is the same double as a
    /// provider's `0.8`, whereas `0.8 * 100` need not be exactly 80.
    func matches(_ window: UsageWindow) -> Bool {
        window.usedFraction >= Double(percent) / 100
    }
}

/// What the notch tells without being asked for a mark, each on until
/// switched off.
nonisolated enum UsageAlertTopic: String, Codable, CaseIterable, Sendable {
    case limitBack
    case paying
    case unused
    case savedReset
}

/// A reason to open the notch, with the window as it was. One per limit and
/// reason at most: a later cycle replaces an unacknowledged notice rather
/// than queueing.
nonisolated struct UsageAlertNotice: Codable, Equatable, Sendable, Identifiable {
    enum Kind: Codable, Equatable, Sendable {
        /// Past a mark someone set.
        case mark(percent: Int)
        /// It had stopped agents, and the ones in `projects` can go on.
        case limitBack(projects: [String])
        case backEarly(dueAt: Date)
        /// The plan ran out and extra usage took over.
        case paying(ExtraUsage)
        /// The part of the limit nobody will have used at its reset.
        case unused(fraction: Double)
        case useReset(SavedReset)
        case resetExpires(SavedReset)
    }

    let providerID: String
    let kind: Kind
    /// Nil only for a saved reset that names no limit Notchlet knows.
    let window: UsageWindow?
    let firedAt: Date

    /// Also the key a mark's cycle was always saved under.
    var id: String { "\(providerID)/\(window?.id ?? "account")/\(kind.name)" }

    /// It fires once per cycle. Nil when only a change between two fetches
    /// brings it about, which cannot repeat by itself.
    var cycle: Date? {
        switch kind {
        case .mark, .paying, .unused, .useReset: window?.resetsAt
        case let .resetExpires(reset): reset.expiresAt
        case .limitBack, .backEarly: nil
        }
    }
}

nonisolated extension UsageAlertNotice.Kind {
    var name: String {
        switch self {
        case let .mark(percent): "\(percent)"
        case .limitBack: "limit_back"
        case .backEarly: "back_early"
        case .paying: "paying"
        case .unused: "unused"
        case .useReset: "use_reset"
        case .resetExpires: "reset_expires"
        }
    }

    /// Nil for a mark, which has its own setting per limit.
    var topic: UsageAlertTopic? {
        switch self {
        case .mark: nil
        case .limitBack, .backEarly: .limitBack
        case .paying: .paying
        case .unused: .unused
        case .useReset, .resetExpires: .savedReset
        }
    }
}

/// Persisted so a relaunch neither loses a notice nor repeats one.
nonisolated struct UsageAlertState: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = Self.currentVersion
    var rules: Set<UsageAlertRule> = []
    /// Newest first.
    var pending: [UsageAlertNotice] = []
    /// By notice id.
    var firedCycles: [String: Date] = [:]
    var mutedTopics: Set<UsageAlertTopic> = []
}

nonisolated extension UsageAlertState {
    /// Up to 0.9.2 a notice was always a mark and saved in another shape.
    /// One of those is dropped; the marks themselves must survive.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            version: container.decode(Int.self, forKey: .version),
            rules: container.decode(Set<UsageAlertRule>.self, forKey: .rules),
            pending: container.decode([Lossy<UsageAlertNotice>].self, forKey: .pending).compactMap(\.value),
            firedCycles: container.decode([String: Date].self, forKey: .firedCycles),
            mutedTopics: container.decodeIfPresent(Set<UsageAlertTopic>.self, forKey: .mutedTopics) ?? []
        )
    }
}
