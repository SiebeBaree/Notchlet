import Foundation

/// Dollars per million tokens at API list price: a value, never a bill.
nonisolated struct ModelPrice: Hashable, Sendable {
    var input: Double
    var output: Double
    var cacheRead: Double
    var cacheWrite5m: Double
    var cacheWrite1h: Double

    func cost(of tokens: TokenCount) -> Double {
        (Double(tokens.input) * input
            + Double(tokens.cacheRead) * cacheRead
            + Double(tokens.cacheWrite5m) * cacheWrite5m
            + Double(tokens.cacheWrite1h) * cacheWrite1h
            + Double(tokens.output) * output) / 1_000_000
    }

    /// Models with discounted cache reads override the usual 10% rate.
    static func anthropic(input: Double, output: Double, cacheRead: Double? = nil) -> ModelPrice {
        ModelPrice(
            input: input,
            output: output,
            cacheRead: cacheRead ?? input / 10,
            cacheWrite5m: input * 1.25,
            cacheWrite1h: input * 2
        )
    }

    /// Older models count cache writes as ordinary input.
    static func openAI(input: Double, output: Double, cacheRead: Double, cacheWrite: Double? = nil) -> ModelPrice {
        ModelPrice(
            input: input,
            output: output,
            cacheRead: cacheRead,
            cacheWrite5m: cacheWrite ?? input,
            cacheWrite1h: cacheWrite ?? input
        )
    }

    static func cursor(input: Double, output: Double, cacheRead: Double, cacheWrite: Double) -> ModelPrice {
        ModelPrice(
            input: input,
            output: output,
            cacheRead: cacheRead,
            cacheWrite5m: cacheWrite,
            cacheWrite1h: cacheWrite
        )
    }
}

/// Lookup is exact after normalizing, never fuzzy: a guess between
/// `gpt-5.7` and `gpt-5.7-mini` would be off by a factor of five, so an
/// unpriced model is named in the pane instead. Kept by hand because the
/// public catalogs lag new models by weeks. Standard short-context rates;
/// daily token totals cannot determine per-request context or service tiers.
/// Latest OpenAI and Anthropic model rates checked December 22, 2026:
/// https://developers.openai.com/api/docs/pricing
/// https://platform.claude.com/docs/en/about-claude/pricing
nonisolated enum ModelPrices {
    /// Without a day, the rate before any scheduled change.
    static func price(for model: String, providerID: String? = nil, on day: DayKey? = nil) -> ModelPrice? {
        let name = normalize(model)
        if providerID == "cursor", let price = cursorTable[name] {
            return price
        }
        if let day, let later = laterRates[name], day >= later.from {
            return later.price
        }
        return table[name]
    }

    /// What the CLI reported, else the table.
    static func cost(of row: DailyUsage) -> Double? {
        if let reported = row.reportedCost {
            return reported
        }
        guard let model = row.model,
              let price = price(for: model, providerID: row.providerID, on: row.day) else { return nil }
        return price.cost(of: row.tokens)
    }

    /// `anthropic/claude-sonnet-4-5-20250929[1m]` becomes
    /// `claude-sonnet-4-5`.
    static func normalize(_ model: String) -> String {
        var name = model.lowercased().trimmingCharacters(in: .whitespaces)
        for prefix in ["anthropic/", "openai/", "google/", "anthropic."] where name.hasPrefix(prefix) {
            name.removeFirst(prefix.count)
        }
        name = name.replacingOccurrences(of: "[1m]", with: "")
        name = name.replacingOccurrences(of: #"[-@](\d{8}|\d{4}-\d{2}-\d{2})$"#, with: "", options: .regularExpression)
        // Antigravity names the thinking level, which bills at the same rate.
        name = name.replacingOccurrences(
            of: #"^(gemini-.+)-(minimal|low|medium|high)$"#, with: "$1", options: .regularExpression
        )
        return name
    }

    /// The name people say: "claude-opus-5-5" is "Opus 5.5", "gpt-6.2-sol"
    /// is "GPT-6.2 Sol", "gemini-4-hydrogen-high" is "Gemini 4 Hydrogen".
    /// Anthropic's models drop the vendor, as Anthropic writes them.
    static func displayName(_ model: String) -> String {
        var parts = normalize(model).split(separator: "-").map(String.init)
        if parts.count > 1, parts[0] == "claude" {
            parts.removeFirst()
        }
        // "opus-5-5" carries its version as separate numbers.
        var words: [String] = []
        for part in parts {
            if let last = words.last, isNumber(part), isNumber(last) {
                words[words.count - 1] += "." + part
            } else {
                words.append(part)
            }
        }
        var name = ""
        for (index, word) in words.enumerated() {
            let shown = acronyms.contains(word) ? word.uppercased()
                : word.first?.isNumber == true ? word : word.prefix(1).uppercased() + word.dropFirst()
            if index == 0 {
                name = shown
            } else {
                // "GPT-6.2", the way OpenAI and Zhipu write theirs.
                name += acronyms.contains(words[index - 1]) && isNumber(word) ? "-" + shown : " " + shown
            }
        }
        return name
    }

    private static let acronyms: Set<String> = ["gpt", "glm", "oss"]

    private static func isNumber(_ word: String) -> Bool {
        !word.isEmpty && word.allSatisfy { $0.isNumber || $0 == "." }
    }

    static let table: [String: ModelPrice] = [
        // Anthropic. Opus 4 and 4.1 were the last at the old rate. Claude Code
        // usage in fast mode carries `-fast`.
        "claude-opus-4": .anthropic(input: 15, output: 75),
        "claude-opus-4-1": .anthropic(input: 15, output: 75),
        "claude-opus-4-5": .anthropic(input: 5, output: 25),
        "claude-opus-4-6": .anthropic(input: 5, output: 25),
        "claude-opus-4-7": .anthropic(input: 5, output: 25),
        "claude-opus-4-7-fast": .anthropic(input: 30, output: 150),
        "claude-opus-4-8": .anthropic(input: 5, output: 25),
        "claude-opus-4-8-fast": .anthropic(input: 10, output: 50),
        "claude-opus-5": .anthropic(input: 5, output: 25),
        "claude-opus-5-fast": .anthropic(input: 10, output: 50),
        "claude-opus-5-5": .anthropic(input: 4, output: 20, cacheRead: 0.2),
        "claude-opus-5-5-fast": .anthropic(input: 8, output: 40, cacheRead: 0.4),
        "claude-opus-5-6": .anthropic(input: 4, output: 20, cacheRead: 0.2),
        "claude-opus-5-6-fast": .anthropic(input: 8, output: 40, cacheRead: 0.4),
        "claude-sonnet-4": .anthropic(input: 3, output: 15),
        "claude-sonnet-4-5": .anthropic(input: 3, output: 15),
        "claude-sonnet-4-6": .anthropic(input: 3, output: 15),
        "claude-sonnet-5": .anthropic(input: 2, output: 10),
        "claude-sonnet-5-5": .anthropic(input: 2, output: 10, cacheRead: 0.1),
        "claude-sonnet-5-6": .anthropic(input: 2, output: 10, cacheRead: 0.1),
        "claude-haiku-4-5": .anthropic(input: 1, output: 5),
        // Prompts over 100k tokens pay five times this.
        "claude-haiku-5-5": .anthropic(input: 0.1, output: 0.5),
        "claude-3-5-haiku": .anthropic(input: 0.8, output: 4),
        "claude-3-5-sonnet": .anthropic(input: 3, output: 15),
        "claude-3-7-sonnet": .anthropic(input: 3, output: 15),
        "claude-fable-5": .anthropic(input: 10, output: 50),
        "claude-fable-5-1": .anthropic(input: 10, output: 50, cacheRead: 0.25),
        "claude-fable-5-2": .anthropic(input: 8, output: 40, cacheRead: 0.2),
        "claude-fable-5-2-fast": .anthropic(input: 16, output: 80, cacheRead: 0.4),
        "claude-mythos-5": .anthropic(input: 10, output: 50),
        "claude-mythos-5-1": .anthropic(input: 10, output: 50, cacheRead: 0.25),
        "claude-mythos-5-2": .anthropic(input: 8, output: 40, cacheRead: 0.2),
        "claude-mythos-5-2-fast": .anthropic(input: 16, output: 80, cacheRead: 0.4),

        // OpenAI. Codex logs the bare model id from its config, plus `-fast`
        // or `-ultrafast` for those tiers.
        "gpt-4o": .openAI(input: 2.5, output: 10, cacheRead: 1.25),
        "gpt-4.1": .openAI(input: 2, output: 8, cacheRead: 0.5),
        "gpt-4.1-mini": .openAI(input: 0.4, output: 1.6, cacheRead: 0.1),
        "gpt-4.1-nano": .openAI(input: 0.1, output: 0.4, cacheRead: 0.025),
        "o3": .openAI(input: 2, output: 8, cacheRead: 0.5),
        "o4-mini": .openAI(input: 1.1, output: 4.4, cacheRead: 0.275),
        "codex-mini-latest": .openAI(input: 1.5, output: 6, cacheRead: 0.375),
        "gpt-5": .openAI(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5-fast": .openAI(input: 2.5, output: 20, cacheRead: 0.25),
        "gpt-5-mini": .openAI(input: 0.25, output: 2, cacheRead: 0.025),
        "gpt-5-mini-fast": .openAI(input: 0.45, output: 3.6, cacheRead: 0.045),
        "gpt-5-nano": .openAI(input: 0.05, output: 0.4, cacheRead: 0.005),
        "gpt-5-codex": .openAI(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5-pro": .openAI(input: 15, output: 120, cacheRead: 1.5),
        "gpt-5.1": .openAI(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.1-fast": .openAI(input: 2.5, output: 20, cacheRead: 0.25),
        "gpt-5.1-codex": .openAI(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.1-codex-max": .openAI(input: 1.25, output: 10, cacheRead: 0.125),
        "gpt-5.1-codex-mini": .openAI(input: 0.25, output: 2, cacheRead: 0.025),
        "gpt-5.2": .openAI(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.2-fast": .openAI(input: 3.5, output: 28, cacheRead: 0.35),
        "gpt-5.2-codex": .openAI(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.2-pro": .openAI(input: 21, output: 168, cacheRead: 2.1),
        "gpt-5.3-codex": .openAI(input: 1.75, output: 14, cacheRead: 0.175),
        "gpt-5.3-codex-fast": .openAI(input: 3.5, output: 28, cacheRead: 0.35),
        "gpt-5.4": .openAI(input: 2.5, output: 15, cacheRead: 0.25),
        "gpt-5.4-fast": .openAI(input: 5, output: 30, cacheRead: 0.5),
        "gpt-5.4-mini": .openAI(input: 0.75, output: 4.5, cacheRead: 0.075),
        "gpt-5.4-mini-fast": .openAI(input: 1.5, output: 9, cacheRead: 0.15),
        "gpt-5.4-nano": .openAI(input: 0.2, output: 1.25, cacheRead: 0.02),
        "gpt-5.4-pro": .openAI(input: 30, output: 180, cacheRead: 3),
        "gpt-5.5": .openAI(input: 5, output: 30, cacheRead: 0.5),
        "gpt-5.5-fast": .openAI(input: 12.5, output: 75, cacheRead: 1.25),
        "gpt-5.5-pro": .openAI(input: 30, output: 180, cacheRead: 3),
        // GPT-5.6 Sol's promotion ended November 30, 2026. `laterRates` holds the list price.
        "gpt-5.6-sol": .openAI(input: 4, output: 20, cacheRead: 0.4, cacheWrite: 5),
        "gpt-5.6-sol-fast": .openAI(input: 8, output: 40, cacheRead: 0.8, cacheWrite: 10),
        "gpt-5.6-terra": .openAI(input: 2, output: 12, cacheRead: 0.2, cacheWrite: 2.5),
        "gpt-5.6-terra-fast": .openAI(input: 4, output: 24, cacheRead: 0.4, cacheWrite: 5),
        "gpt-5.6-luna": .openAI(input: 0.2, output: 1.2, cacheRead: 0.02, cacheWrite: 0.25),
        "gpt-5.6-luna-fast": .openAI(input: 0.4, output: 2.4, cacheRead: 0.04, cacheWrite: 0.5),
        "gpt-6-astra": .openAI(input: 10, output: 50, cacheRead: 1, cacheWrite: 12.5),
        "gpt-6-astra-fast": .openAI(input: 20, output: 100, cacheRead: 2, cacheWrite: 25),
        "gpt-6-astra-ultrafast": .openAI(input: 60, output: 300, cacheRead: 6, cacheWrite: 75),
        "gpt-6-sol": .openAI(input: 2, output: 10, cacheRead: 0.2, cacheWrite: 2.5),
        "gpt-6-sol-fast": .openAI(input: 4, output: 20, cacheRead: 0.4, cacheWrite: 5),
        "gpt-6.1-sol": .openAI(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5),
        "gpt-6.1-sol-fast": .openAI(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5),
        "gpt-6.1-sol-ultrafast": .openAI(input: 12, output: 60, cacheRead: 0.6, cacheWrite: 15),
        "gpt-6.1-terra": .openAI(input: 1, output: 5, cacheRead: 0.05, cacheWrite: 1.25),
        "gpt-6.1-terra-fast": .openAI(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5),
        // GPT-6.2 Ultrafast is 3x Standard until March 1, 2027. `laterRates` holds the 6x after.
        "gpt-6.2-astra": .openAI(input: 8, output: 40, cacheRead: 0.4, cacheWrite: 10),
        "gpt-6.2-astra-fast": .openAI(input: 16, output: 80, cacheRead: 0.8, cacheWrite: 20),
        "gpt-6.2-astra-ultrafast": .openAI(input: 24, output: 120, cacheRead: 1.2, cacheWrite: 30),
        "gpt-6.2-sol": .openAI(input: 2, output: 10, cacheRead: 0.1, cacheWrite: 2.5),
        "gpt-6.2-sol-fast": .openAI(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 5),
        "gpt-6.2-sol-ultrafast": .openAI(input: 6, output: 30, cacheRead: 0.3, cacheWrite: 7.5),
        // GPT-6.3 Astra has no Ultrafast tier.
        "gpt-6.3-astra": .openAI(input: 8, output: 40, cacheRead: 0.4, cacheWrite: 10),
        "gpt-6.3-astra-fast": .openAI(input: 16, output: 80, cacheRead: 0.8, cacheWrite: 20),
        "gpt-6-luna": .openAI(input: 0.1, output: 0.5, cacheRead: 0.01, cacheWrite: 0.125),
        "gpt-6-luna-fast": .openAI(input: 0.2, output: 1, cacheRead: 0.02, cacheWrite: 0.25),
        // Daybreak's cyber models, which Codex runs once the toggle is on. No Fast tier.
        "gpt-5.5-cyber": .openAI(input: 12.5, output: 75, cacheRead: 1.25),
        "gpt-5.6-cyber": .openAI(input: 12.5, output: 75, cacheRead: 1.25, cacheWrite: 15.625),
        "gpt-6-cyber": .openAI(input: 20, output: 100, cacheRead: 2, cacheWrite: 25),
        "gpt-6.2-cyber": .openAI(input: 40, output: 200, cacheRead: 2, cacheWrite: 50),

        // Google text rates checked December 19, 2026. Storage time is absent from the logs.
        // https://ai.google.dev/gemini-api/docs/pricing
        // Argon, Carbon and Flash 3.6 through 3.8 are on promotional rates.
        // `laterRates` holds what they cost after.
        "gemini-4-argon": ModelPrice(input: 2, output: 10, cacheRead: 0.1, cacheWrite5m: 2, cacheWrite1h: 2),
        "gemini-4-carbon": ModelPrice(input: 2, output: 10, cacheRead: 0.1, cacheWrite5m: 2, cacheWrite1h: 2),
        "gemini-4-neon": ModelPrice(input: 3, output: 15, cacheRead: 0.15, cacheWrite5m: 3, cacheWrite1h: 3),
        "gemini-4-hydrogen": ModelPrice(
            input: 1.5,
            output: 7.5,
            cacheRead: 0.075,
            cacheWrite5m: 1.5,
            cacheWrite1h: 1.5
        ),
        "gemini-helium": ModelPrice(input: 1.5, output: 7.5, cacheRead: 0.075, cacheWrite5m: 1.5, cacheWrite1h: 1.5),
        "gemini-3.5-flash": ModelPrice(input: 1.5, output: 9, cacheRead: 0.15, cacheWrite5m: 1.5, cacheWrite1h: 1.5),
        "gemini-3.6-flash": ModelPrice(
            input: 0.75,
            output: 3.75,
            cacheRead: 0.075,
            cacheWrite5m: 0.75,
            cacheWrite1h: 0.75
        ),
        "gemini-3.7-flash": ModelPrice(
            input: 0.75,
            output: 3.75,
            cacheRead: 0.075,
            cacheWrite5m: 0.75,
            cacheWrite1h: 0.75
        ),
        "gemini-3.8-flash": ModelPrice(
            input: 0.75,
            output: 3.75,
            cacheRead: 0.075,
            cacheWrite5m: 0.75,
            cacheWrite1h: 0.75
        ),
        "gemini-3.5-flash-lite": ModelPrice(
            input: 0.3,
            output: 2.5,
            cacheRead: 0.03,
            cacheWrite5m: 0.3,
            cacheWrite1h: 0.3
        ),
        "gemini-3.1-flash-lite": ModelPrice(
            input: 0.25,
            output: 1.5,
            cacheRead: 0.025,
            cacheWrite5m: 0.25,
            cacheWrite1h: 0.25
        ),

        // Open models OpenCode Go hosts, at its rates, checked December 22, 2026:
        // https://opencode.ai/inference/go/v1/models
        // DeepSeek doubles weekday peak hours (UTC), which daily totals cannot see.
        "deepseek-v4.1-flash": ModelPrice(
            input: 0.15,
            output: 0.6,
            cacheRead: 0.003,
            cacheWrite5m: 0.15,
            cacheWrite1h: 0.15
        ),
        "deepseek-v4.1-flash-fast": ModelPrice(
            input: 0.3,
            output: 1.2,
            cacheRead: 0.006,
            cacheWrite5m: 0.3,
            cacheWrite1h: 0.3
        ),
        "glm-5.3-fast": ModelPrice(input: 2.8, output: 8.8, cacheRead: 0.52, cacheWrite5m: 2.8, cacheWrite1h: 2.8),
        "glm-5.4": ModelPrice(input: 1.4, output: 4.4, cacheRead: 0.26, cacheWrite5m: 1.4, cacheWrite1h: 1.4),
        "kimi-k3.1-pro-fast": ModelPrice(input: 4, output: 20, cacheRead: 0.4, cacheWrite5m: 4, cacheWrite1h: 4),
        "minimax-m4": ModelPrice(input: 0.8, output: 3.1, cacheRead: 0.05, cacheWrite5m: 0.8, cacheWrite1h: 0.8),
        "muse-ember-1.1": ModelPrice(
            input: 0.07,
            output: 0.35,
            cacheRead: 0.002,
            cacheWrite5m: 0.07,
            cacheWrite1h: 0.07
        ),
        "qwen4-max": ModelPrice(input: 1.5, output: 4.5, cacheRead: 0.075, cacheWrite5m: 1.875, cacheWrite1h: 3),

        // Cursor's own models and its router, as the usage export names them.
        "auto": .cursor(input: 1.25, output: 6, cacheRead: 0.25, cacheWrite: 1.25),
        "composer-1": .cursor(input: 1.25, output: 10, cacheRead: 0.125, cacheWrite: 1.25),
        "composer-1.5": .cursor(input: 3.5, output: 17.5, cacheRead: 0.35, cacheWrite: 3.5),
        "composer-2": .cursor(input: 0.5, output: 2.5, cacheRead: 0.2, cacheWrite: 0.5),
        "composer-2-fast": .cursor(input: 1.5, output: 7.5, cacheRead: 0.35, cacheWrite: 1.5),
        "composer-2.5": .cursor(input: 0.5, output: 2.5, cacheRead: 0.2, cacheWrite: 0.5),
        "composer-2.5-fast": .cursor(input: 3, output: 15, cacheRead: 0.5, cacheWrite: 3),
    ]

    /// Promotions with a published end. Usage from `from` on pays `price`, so
    /// days billed at the promotional rate keep it once the promotion is over.
    /// Days are local and the vendors' cutoffs are not, so usage on the day of
    /// a change can land on the wrong side.
    private static let laterRates: [String: (from: DayKey, price: ModelPrice)] = {
        let december = DayKey(year: 2026, month: 12, day: 1)
        let january = DayKey(year: 2027, month: 1, day: 1)
        let march = DayKey(year: 2027, month: 3, day: 1)
        let gemini4 = ModelPrice(input: 4, output: 20, cacheRead: 0.2, cacheWrite5m: 4, cacheWrite1h: 4)
        let flash = ModelPrice(input: 1.5, output: 7.5, cacheRead: 0.15, cacheWrite5m: 1.5, cacheWrite1h: 1.5)
        return [
            "gpt-5.6-sol": (december, .openAI(input: 5, output: 30, cacheRead: 0.5, cacheWrite: 6.25)),
            "gpt-5.6-sol-fast": (december, .openAI(input: 10, output: 60, cacheRead: 1, cacheWrite: 12.5)),
            "gpt-6.2-astra-ultrafast": (march, .openAI(input: 48, output: 240, cacheRead: 2.4, cacheWrite: 60)),
            "gpt-6.2-sol-ultrafast": (march, .openAI(input: 12, output: 60, cacheRead: 0.6, cacheWrite: 15)),
            "gemini-4-argon": (december, gemini4),
            "gemini-4-carbon": (december, gemini4),
            "gemini-3.6-flash": (january, flash),
            "gemini-3.7-flash": (january, flash),
            "gemini-3.8-flash": (january, flash),
        ]
    }()

    /// Cursor rates can differ from the vendor's API. Scope these to Cursor history.
    /// Checked December 16, 2026: https://cursor.com/docs/models-and-pricing
    /// (it now redirects to Grok Build's page, which lists the same table).
    /// A dash in the cache-write column means ordinary input, with no separate write fee.
    private static let cursorTable: [String: ModelPrice] = [
        "grok-4.5": .cursor(input: 2, output: 6, cacheRead: 0.5, cacheWrite: 2),
        "grok-4.5-fast": .cursor(input: 4, output: 18, cacheRead: 1, cacheWrite: 4),
        "grok-4.6": .cursor(input: 2, output: 6, cacheRead: 0.5, cacheWrite: 2),
        "grok-4.6-fast": .cursor(input: 4, output: 12, cacheRead: 1, cacheWrite: 4),
        "grok-4.7": .cursor(input: 2, output: 6, cacheRead: 0.5, cacheWrite: 2),
        "grok-4.7-fast": .cursor(input: 4, output: 12, cacheRead: 1, cacheWrite: 4),
        "grok-4.7-500k": .cursor(input: 4, output: 12, cacheRead: 1, cacheWrite: 4),
        "grok-4.7-500k-fast": .cursor(input: 6, output: 18, cacheRead: 1.5, cacheWrite: 6),
        "deepseek-v4.1-flash-1017": .cursor(input: 0.3, output: 1.2, cacheRead: 0.006, cacheWrite: 0.3),
        "gemini-2.5-flash": .cursor(input: 0.3, output: 2.5, cacheRead: 0.03, cacheWrite: 0.3),
        "gemini-3-flash": .cursor(input: 0.5, output: 3, cacheRead: 0.05, cacheWrite: 0.5),
        "gemini-3-pro": .cursor(input: 2, output: 12, cacheRead: 0.2, cacheWrite: 2),
        "gemini-3.1-pro": .cursor(input: 2, output: 12, cacheRead: 0.2, cacheWrite: 2),
        "gemini-3.6-flash": .cursor(input: 1.5, output: 7.5, cacheRead: 0.15, cacheWrite: 1.5),
        "glm-5.2": .cursor(input: 1.4, output: 4.4, cacheRead: 0.26, cacheWrite: 1.4),
        "glm-5.3": .cursor(input: 1.4, output: 4.4, cacheRead: 0.26, cacheWrite: 1.4),
        "glm-5.3-flash": .cursor(input: 0.15, output: 0.5, cacheRead: 0.029, cacheWrite: 0.15),
        "kimi-k2.7-code": .cursor(input: 0.95, output: 4, cacheRead: 0.19, cacheWrite: 0.95),
        "kimi-k3": .cursor(input: 3, output: 15, cacheRead: 0.3, cacheWrite: 3),
        "muse-spark-1.3": .cursor(input: 1.25, output: 4.25, cacheRead: 0.15, cacheWrite: 1.25),
        // Free in Cursor, unlike on OpenCode Go.
        "muse-ember-1.1": .cursor(input: 0, output: 0, cacheRead: 0, cacheWrite: 0),
        "muse-wonder": .cursor(input: 4, output: 20, cacheRead: 0.2, cacheWrite: 4),
    ]
}
