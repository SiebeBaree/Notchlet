import Foundation

/// What the agents call someone, after the habit that stands out most.
nonisolated enum YearProfile: Equatable, Sendable {
    case tokenmaxxer(tokens: Int, maker: String)
    case sailor(apologies: Int)
    case nightOwl(prompts: Int)
    case twoTimer(affair: String, days: Int, partner: String)
    case saint
    case freeloader(multiple: String)
    case micromanager(stops: Int)
    case novelist(words: Int, agent: String)
    case caveman(words: Int)

    /// Fewer say nothing about someone.
    static let minPrompts = 20

    var name: String {
        switch self {
        case .tokenmaxxer: "Tokenmaxxer"
        case .sailor: "Sailor"
        case .nightOwl: "Night Owl"
        case .twoTimer: "Two-Timer"
        case .saint: "Saint"
        case .freeloader: "Freeloader"
        case .micromanager: "Micromanager"
        case .novelist: "Novelist"
        case .caveman: "Caveman"
        }
    }

    /// One or two sentences for under the name.
    var lines: [String] {
        switch self {
        case let .tokenmaxxer(tokens, maker):
            let short = YearScript.tokens(tokens)
            return ["\(short.word) \(short.unit).", "Someone at \(maker) knows your name."]
        case let .sailor(apologies):
            return [apologies > 0 ? "They said sorry \(YearScript.times(apologies))." : "They never said sorry."]
        case let .nightOwl(prompts):
            return ["You sent \(YearScript.number(prompts)) prompts after midnight.", "Standup was at 9."]
        case let .twoTimer(affair, days, partner):
            return ["You saw \(affair) on \(days) days", "and never told \(partner)."]
        case .saint:
            return ["The robots will remember."]
        case let .freeloader(multiple):
            return ["You got \(multiple) what you paid.", "You're why there are weekly limits."]
        case let .micromanager(stops):
            return ["You stopped your agent \(YearScript.times(stops)).", "It was almost done."]
        case let .novelist(words, agent):
            return ["Your usual prompt is \(words) words.", "\(agent) read the first line."]
        case let .caveman(words):
            return ["Your usual prompt is \(words == 1 ? "one word" : "\(words) words").", "Few word do trick."]
        }
    }

    /// The one whose bar someone clears by most. Without one it is the one
    /// they came closest to, but not without the prompts to go by.
    static func of(
        _ rows: [DailyUsage], chats: [ChatDay], worth: YearFacts.Worth?
    ) -> YearProfile? {
        func usage(of kind: String) -> (tokens: Int, days: Int) {
            let rows = rows.filter { $0.providerID.hasPrefix(kind) && $0.tokens.total > 0 }
            return (rows.reduce(0) { $0 + $1.tokens.total }, Set(rows.map(\.day)).count)
        }
        let claude = usage(of: "claude-code"), codex = usage(of: "codex")
        let prefersCodex = codex.tokens > claude.tokens
        let tokens = rows.reduce(0) { $0 + $1.tokens.total }
        guard tokens > 0 else { return nil }

        // Each with its bar: 1 is on it, 2 is twice what it takes.
        var scores: [(profile: YearProfile, score: Double)] = [
            (.tokenmaxxer(tokens: tokens, maker: prefersCodex ? "OpenAI" : "Anthropic"), Double(tokens) / 100e9),
            (
                prefersCodex
                    ? .twoTimer(affair: "Claude", days: claude.days, partner: "Codex")
                    : .twoTimer(affair: "Codex", days: codex.days, partner: "Claude"),
                Double(min(claude.tokens, codex.tokens)) / Double(tokens) / 0.3
            ),
        ]
        if let worth {
            scores.append((.freeloader(multiple: worth.multiple), worth.atAPIPrices / worth.paid / 10))
        }
        let prompts = chats.flatMap(\.prompts).sorted(), count = Double(prompts.count)
        if prompts.count >= minPrompts {
            func said(_ words: [ChatWord]) -> Int {
                chats.reduce(0) { total, day in total + words.reduce(0) { $0 + (day.said[$1] ?? 0) } }
            }
            let usual = prompts[prompts.count / 2], swears = said(ChatWord.swears)
            let nights = chats.reduce(0) { $0 + $1.nightPrompts }, stops = chats.reduce(0) { $0 + $1.stops }
            scores += [
                (.sailor(apologies: said([.sorry])), Double(swears) / count * 25),
                (.nightOwl(prompts: nights), Double(nights) / count * 5),
                (.saint, swears > 0 ? 0 : Double(said([.please, .thanks])) / count * 4),
                (.micromanager(stops: stops), Double(stops) / count * 10),
                (.novelist(words: usual, agent: prefersCodex ? "Codex" : "Claude"), Double(usual) / 80),
                (.caveman(words: usual), 8 / Double(usual)),
            ]
        }
        guard let best = scores.max(by: { $0.score < $1.score }), best.score >= 1 || prompts.count >= minPrompts
        else { return nil }
        return best.profile
    }
}
