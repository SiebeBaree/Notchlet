import Foundation

/// A reset the provider let the account keep for later. Using one empties
/// its limits before they reset by themselves. Notchlet only reads them:
/// using one stays a button in the provider's own settings.
nonisolated struct SavedReset: Codable, Equatable, Sendable {
    /// The `UsageWindow.id`s it empties; nothing when the provider names
    /// limits Notchlet does not know.
    var windowIDs: [String]
    /// Nil when it never expires, or when the provider does not say.
    var expiresAt: Date?

    func isUsable(at date: Date = .now) -> Bool {
        expiresAt.map { $0 > date } ?? true
    }
}

/// What the account pays beside its plan once a limit is empty.
nonisolated struct ExtraUsage: Codable, Equatable, Sendable {
    struct Money: Codable, Equatable, Sendable {
        var amount: Double
        /// ISO 4217, "USD".
        var currency: String
    }

    /// On, agents carry on past an empty limit and it costs money.
    var isOn: Bool
    /// This month's bill so far, from a provider that counts up (Claude).
    var spent: Money?
    /// What is left of bought credits, from one that counts down (Codex).
    var creditsLeft: Double?

    /// Whether anything was charged since `earlier`. Never true without an
    /// earlier reading to compare with.
    func hasCharged(since earlier: ExtraUsage?) -> Bool {
        if let spent, let before = earlier?.spent, spent.currency == before.currency {
            return spent.amount > before.amount
        }
        if let creditsLeft, let before = earlier?.creditsLeft {
            return creditsLeft < before
        }
        return false
    }
}

/// Decodes to nil instead of failing, for the parts of a response the
/// limits must not depend on.
nonisolated struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
