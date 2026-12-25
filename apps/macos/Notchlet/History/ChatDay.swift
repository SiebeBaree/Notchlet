import Foundation

/// A word worth counting. Days are saved under the raw value, and a Notchlet
/// that does not know one cannot read them, so a new word needs a new version
/// of `MacFile` and `ProviderArchive`.
nonisolated enum ChatWord: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable {
    case please, thanks
    case fuck, shit, damn, crap, hell, ass, bitch
    /// Only counted in what the agents say.
    case sorry

    static let swears: [ChatWord] = [.fuck, .shit, .damn, .crap, .hell, .ass, .bitch]

    /// How people spell it, typos and all.
    private var spellings: String {
        switch self {
        case .please: "p+l+e+a+s+e+|p+l+[sz]+|p+l+e+a+[sz]+|pl[ea]se|plaese|pleaes|pleae|pelase|palese|plesae"
        // "Thanks to" says why, not thank you.
        case .thanks: #"t+h+a+n+k+s*(?: (?:you|u|ya))?(?! to\b)|thank(?:you|u)|tha?n?x+|tnx|thnks|thansk|thakns|tysm"#
            + "|tyvm|ty|cheers"
        case .fuck: #"\w*f+u+c+k+\w*|f+c+k+\w*|fu+k+(?:ing|in|ed|er|s)?|fkn|fk(?:ing|in)|f+u+c+(?:ing|in)?|fukc\w*"#
            + #"|fcuk\w*|f[*@#]+\w*|w+t+f+|f+f+s+|stfu|omfg"#
        case .shit: #"\w*sh+i+t+\w*|sht|sh[*@#]+t\w*"#
        case .damn: #"\w*da+mn+\w*|dammit|damnit"#
        case .crap: #"crap\w*"#
        case .hell: "(?:the|bloody|fucking) hell|wth"
        case .ass: #"\w*(?:dumb|bad|lazy|jack)ass|ass(?:hole)?s?"#
        case .bitch: #"\w*bitch\w*"#
        case .sorry: "sorry|apologi[sz]e|apologies"
        }
    }

    /// Not in a path, a flag or a file name. The agents' word does not count
    /// in quotes either, where it is somebody else's.
    private static let patterns: [ChatWord: NSRegularExpression] = {
        var patterns: [ChatWord: NSRegularExpression] = [:]
        for word in allCases {
            let quotes = word == .sorry ? #""'“‘”’`*"# : ""
            patterns[word] = try? NSRegularExpression(
                pattern: #"(?<![\w/.\-\#(quotes)])(?:\#(word.spellings))(?![\w/\#(quotes)])"#, options: .caseInsensitive
            )
        }
        return patterns
    }()

    func count(in text: String) -> Int {
        Self.patterns[self]?.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)) ?? 0
    }
}

/// One thing said in a chat, as numbers. The text is never kept.
nonisolated struct ChatMessage: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case prompt(words: Int)
        /// From a tool or another agent in someone's name, or too long to
        /// have been typed. It only sets the agent to work.
        case automatic
        case reply
        /// Someone stopped the agent.
        case stop
    }

    /// A longer prompt is mostly something pasted.
    static let maxWords = 400
    /// A longer word is a key, a link or a cat on the keyboard, and it takes
    /// the patterns seconds to give up on one of thousands of letters.
    private static let maxLetters = 100

    /// What a tool or another agent sent in someone's name always starts
    /// like one of these.
    private static let automaticStarts = [
        "<", "[T3 Code:", "[Image:", "Delegated task node:", "Update on pull request", "Caveat:",
        "This session is being continued", "# AGENTS.md", "Base directory for this skill", "API Error", "Tool loaded.",
    ]
    private static let inserted = try? NSRegularExpression(
        pattern: #"<(system-reminder|pasted_content|task-notification)[\s\S]*?</\1[^>]*>"#
    )
    private static let quotedLine = try? NSRegularExpression(pattern: "^>.*$", options: .anchorsMatchLines)

    let date: Date
    let kind: Kind
    var said: [ChatWord: Int] = [:]
    /// The same for a copy of it, which resuming or forking a chat makes.
    let id: Int

    static func prompt(_ parts: [String], at date: Date) -> ChatMessage {
        let typed = parts.map { removing(inserted, from: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { part in !part.isEmpty && !automaticStarts.contains { part.hasPrefix($0) } }
        let words = typed.flatMap { $0.split(whereSeparator: \.isWhitespace) }
        guard !words.isEmpty, words.count <= maxWords else { return automatic(at: date) }
        let text = words.joined(separator: " ")
        let countable = words.filter { $0.utf8.count <= maxLetters }.joined(separator: " ")
        var said: [ChatWord: Int] = [:]
        for word in ChatWord.allCases where word != .sorry {
            let count = word.count(in: countable)
            said[word] = count > 0 ? count : nil
        }
        return ChatMessage(date: date, kind: .prompt(words: words.count), said: said, id: text.hashValue)
    }

    /// Nil without an apology, the one thing counted in it.
    static func reply(_ parts: [String], at date: Date) -> ChatMessage? {
        let text = parts.map { removing(quotedLine, from: $0) }.joined(separator: "\n")
        let count = ChatWord.sorry.count(in: text)
        return count > 0 ? ChatMessage(date: date, kind: .reply, said: [.sorry: count], id: text.hashValue) : nil
    }

    static func automatic(at date: Date) -> ChatMessage {
        ChatMessage(date: date, kind: .automatic, id: date.hashValue)
    }

    static func stop(at date: Date) -> ChatMessage {
        ChatMessage(date: date, kind: .stop, id: date.hashValue)
    }

    private static let apologies = [LineMarker("orry"), LineMarker("pologi")]

    /// Whether a line of a log is worth decoding for `reply`.
    static func mayApologize(_ line: Data) -> Bool {
        apologies.contains { $0.isIn(line) }
    }

    private static func removing(_ pattern: NSRegularExpression?, from text: String) -> String {
        pattern?.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: ""
        ) ?? text
    }
}

/// One file of a CLI's logs, as far as it is about the chat in it.
nonisolated struct ChatLog: Equatable, Sendable {
    /// Longer without a request and the agent was waiting, not working.
    private static let longestPause: TimeInterval = 600

    var messages: [ChatMessage]
    /// When the agent asked its model for something.
    var requests: [Date] = []

    /// When the agent worked: from a prompt to its last request.
    var work: [DateInterval] {
        let prompts = messages.filter { $0.kind != .reply && $0.kind != .stop }
        let moments = (prompts.map { (date: $0.date, isPrompt: true) } + requests.map { (date: $0, isPrompt: false) })
            .sorted { $0.date < $1.date }
        guard var start = moments.first?.date else { return [] }
        var work: [DateInterval] = [], last = start
        for moment in moments {
            if moment.isPrompt || moment.date.timeIntervalSince(last) > Self.longestPause {
                work.append(DateInterval(start: start, end: last))
                start = moment.date
            }
            last = moment.date
        }
        work.append(DateInterval(start: start, end: last))
        return work.filter { $0.duration > 0 }
    }
}

/// What the chats of one day come down to. Only numbers.
nonisolated struct ChatDay: Hashable, Codable, Sendable {
    let day: DayKey
    /// How many words each prompt had, shortest first.
    var prompts: [Int] = []
    /// How many of them were sent between midnight and 5:00.
    var nightPrompts = 0
    var stops = 0
    var said: [ChatWord: Int] = [:]
    /// The most agents that worked at the same moment, subagents included.
    var agentsAtOnce = 0
    /// Of all agents together.
    var minutesWorked = 0

    static func days(_ logs: [ChatLog], calendar: Calendar) -> [ChatDay] {
        struct Copy: Hashable {
            let day: DayKey
            let id: Int
        }

        var days: [DayKey: ChatDay] = [:], seen: Set<Copy> = []
        for message in logs.flatMap(\.messages) where message.kind != .automatic {
            let key = DayKey(message.date, calendar: calendar)
            guard seen.insert(Copy(day: key, id: message.id)).inserted else { continue }
            var day = days[key] ?? ChatDay(day: key)
            day.said.merge(message.said, uniquingKeysWith: +)
            switch message.kind {
            case let .prompt(words):
                day.prompts.append(words)
                day.nightPrompts += calendar.component(.hour, from: message.date) < 5 ? 1 : 0
            case .stop: day.stops += 1
            case .reply, .automatic: break
            }
            days[key] = day
        }

        // A copied chat did the same work at the same moment.
        let work = Set(logs.flatMap(\.work)).sorted { $0.start < $1.start }
        var ends: [Date] = [], seconds: [DayKey: TimeInterval] = [:]
        for interval in work {
            let key = DayKey(interval.start, calendar: calendar)
            ends.removeAll { $0 <= interval.start }
            ends.append(interval.end)
            var day = days[key] ?? ChatDay(day: key)
            day.agentsAtOnce = max(day.agentsAtOnce, ends.count)
            days[key] = day
            seconds[key, default: 0] += interval.duration
        }
        // In order, so the archive on disk stays the same.
        return days.values.sorted { $0.day < $1.day }.map { day in
            var day = day
            day.prompts.sort()
            day.minutesWorked = Int(((seconds[day.day] ?? 0) / 60).rounded())
            return day
        }
    }
}
