import Foundation

/// The five buckets every vendor bills. `input` is the uncached part of the
/// prompt (Codex counts cached tokens inside its input and its parser
/// subtracts them); reasoning tokens are output; Anthropic bills the two
/// cache-write tiers differently, so they stay apart.
nonisolated struct TokenCount: Hashable, Codable, Sendable {
    var input = 0
    var cacheRead = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0
    var output = 0

    static let zero = TokenCount()

    /// What the pane calls input.
    var promptTokens: Int { input + cacheRead + cacheWrite5m + cacheWrite1h }
    var total: Int { promptTokens + output }

    static func + (lhs: TokenCount, rhs: TokenCount) -> TokenCount {
        TokenCount(
            input: lhs.input + rhs.input,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h,
            output: lhs.output + rhs.output
        )
    }

    static func += (lhs: inout TokenCount, rhs: TokenCount) {
        lhs = lhs + rhs
    }
}

/// One request as a source recorded it.
nonisolated struct UsageEvent: Hashable, Sendable {
    /// For sources that record one request more than once (Claude writes a
    /// line per content block, each with the full usage). Nil otherwise.
    var id: String?
    var model: String?
    var timestamp: Date
    var tokens: TokenCount
    /// In dollars, as the CLI computed it. Wins over the price table.
    var reportedCost: Double?
    /// `ProjectName` of the folder the agent ran in.
    var project: String?
}

/// A Gregorian calendar day in the user's time zone, "2026-09-03". The only
/// place a `Date` becomes a day. Always Gregorian, whatever calendar the
/// Mac is set to: the archive stores these and parses them back.
nonisolated struct DayKey: Hashable, Comparable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    init(_ date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// "yyyy-MM-dd". A day the month does not have is refused; `Calendar`
    /// would roll it into the next month.
    init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1 ... 12).contains(month), (1 ... Self.days(inMonth: month, year: year)).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    static func days(inMonth month: Int, year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    var string: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    func start(in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    func advanced(by days: Int, calendar: Calendar) -> DayKey {
        let date = calendar.date(byAdding: .day, value: days, to: start(in: calendar)) ?? start(in: calendar)
        return DayKey(date, calendar: calendar)
    }

    /// Without a `Calendar`, which is far slower and gets asked for a year of
    /// days whenever the historic view is drawn.
    var next: DayKey {
        if day < Self.days(inMonth: month, year: year) {
            DayKey(year: year, month: month, day: day + 1)
        } else if month < 12 {
            DayKey(year: year, month: month + 1, day: 1)
        } else {
            DayKey(year: year + 1, month: 1, day: 1)
        }
    }

    /// Up to and including `other`.
    func days(through other: DayKey) -> [DayKey] {
        Array(sequence(first: self) { $0.next }.prefix { $0 <= other })
    }

    static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

nonisolated extension Calendar {
    /// The calendar every `DayKey` is made with; a Mac set to another
    /// calendar would produce keys the archive cannot read back.
    static var localGregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Calendar.current.timeZone
        calendar.locale = Calendar.current.locale
        return calendar
    }
}

extension DayKey: Codable {
    init(from decoder: Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        guard let day = DayKey(string) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Not a day: \(string)"
            ))
        }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(string)
    }
}

/// One provider's use of one model on one day in one project: what the
/// archive keeps and the pane sums.
nonisolated struct DailyUsage: Hashable, Codable, Sendable {
    var day: DayKey
    var providerID: String
    var model: String?
    var requests: Int
    var tokens: TokenCount
    var reportedCost: Double?
    /// Never leaves this Mac: other Macs and the image get rows without it.
    var project: String?
}

nonisolated enum UsageRollup {
    private struct Key: Hashable {
        let day: DayKey
        let model: String?
        let hasReportedCost: Bool

        init(_ row: DailyUsage) {
            day = row.day
            model = row.model
            hasReportedCost = row.reportedCost != nil
        }
    }

    /// Keeps the fullest recording of each id; events without one are kept
    /// as they are.
    static func deduplicated(_ events: [UsageEvent]) -> [UsageEvent] {
        var keyed: [String: UsageEvent] = [:]
        var unkeyed: [UsageEvent] = []
        for event in events {
            guard let id = event.id else {
                unkeyed.append(event)
                continue
            }
            if let existing = keyed[id] {
                // Fullest first: a priced recording outranks an unpriced one,
                // then token total; a tie between equals keeps the first.
                let costFulness = (event.reportedCost != nil) == (existing.reportedCost != nil)
                guard costFulness ? event.tokens.total > existing.tokens.total
                    : event.reportedCost != nil else { continue }
            }
            keyed[id] = event
        }
        return unkeyed + keyed.values
    }

    /// Events the CLI priced and events it did not stay in separate rows,
    /// so a reported cost never stands in for tokens it did not cover.
    /// Sorted so the archive on disk stays stable.
    static func daily(_ events: [UsageEvent], providerID: String, calendar: Calendar) -> [DailyUsage] {
        summed(events.map { event in
            DailyUsage(
                day: DayKey(event.timestamp, calendar: calendar), providerID: providerID, model: event.model,
                requests: 1, tokens: event.tokens, reportedCost: event.reportedCost, project: event.project
            )
        })
    }

    /// One provider's rows with the projects taken out, for what is shared.
    static func withoutProjects(_ rows: [DailyUsage]) -> [DailyUsage] {
        summed(rows.map { row in
            var row = row
            row.project = nil
            return row
        })
    }

    /// Days sealed before projects were kept, split by project as far as
    /// the logs still tell. A row the logs no longer add up to stays whole,
    /// so no usage is ever lost to this.
    static func addingProjects(to sealed: [DailyUsage], from read: [DailyUsage]) -> [DailyUsage] {
        let split = Dictionary(grouping: read, by: Key.init)
        return sorted(sealed.flatMap { row in
            guard row.project == nil, let parts = split[Key(row)],
                  parts.reduce(0, { $0 + $1.requests }) == row.requests,
                  parts.reduce(.zero, { $0 + $1.tokens }) == row.tokens
            else { return [row] }
            return parts
        })
    }

    static func sorted(_ rows: [DailyUsage]) -> [DailyUsage] {
        rows.sorted {
            ($0.day, $0.model ?? "", $0.reportedCost == nil ? 0 : 1, $0.project ?? "")
                < ($1.day, $1.model ?? "", $1.reportedCost == nil ? 0 : 1, $1.project ?? "")
        }
    }

    private static func summed(_ rows: [DailyUsage]) -> [DailyUsage] {
        struct ProjectKey: Hashable {
            let key: Key
            let project: String?
        }

        var sums: [ProjectKey: DailyUsage] = [:]
        for row in rows {
            let key = ProjectKey(key: Key(row), project: row.project)
            guard var sum = sums[key] else {
                sums[key] = row
                continue
            }
            sum.requests += row.requests
            sum.tokens += row.tokens
            if let cost = row.reportedCost {
                sum.reportedCost = (sum.reportedCost ?? 0) + cost
            }
            sums[key] = sum
        }
        return sorted(Array(sums.values))
    }
}
