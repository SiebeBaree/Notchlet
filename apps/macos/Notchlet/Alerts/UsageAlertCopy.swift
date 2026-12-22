import Foundation

/// A notification in words: a headline, a quiet line and, when it costs
/// money, one that stands out.
struct UsageAlertCopy: Equatable {
    var headline: String
    var detail: String?
    var cost: String?

    /// `window` is the live one when there is one.
    init(_ notice: UsageAlertNotice, window: UsageWindow?, providerKind: String, now: Date = .now) {
        let name = window?.nameInText ?? "saved"
        switch notice.kind {
        case let .mark(percent):
            headline = UsageCopy.alertHeadline(windowLabel: window?.label ?? "", percent: percent)
            detail = UsageCopy.resetText(for: window?.resetsAt, now: now)
        case let .limitBack(projects):
            headline = "Your \(name) limit is back"
            detail = projects.isEmpty ? "Your agents can go on" : "\(UsageCopy.list(projects)) can go on"
        case let .backEarly(dueAt):
            headline = "Your \(name) limit is back early"
            detail = "It was due to reset \(Self.moment(dueAt, now: now))"
        case let .paying(extra):
            headline = "You are now paying"
            detail = "\(window?.label ?? "The") limit is empty"
                + (window?.resetsAt.map { ", resets \(Self.moment($0, now: now))" } ?? "")
            cost = Self.cost(extra)
        case let .unused(fraction):
            headline = "About \(Int((fraction * 100).rounded()))% will go unused"
            detail = window.flatMap { window in
                window.resetsAt.map { "\(window.label) limit resets \(Self.dayAndTime($0, now: now))" }
            }
        case let .useReset(reset):
            headline = "Use your \(name) reset today"
            detail = if let expiresAt = reset.expiresAt {
                "You are almost out and it expires \(Self.day(expiresAt, now: now))"
            } else {
                "You are almost out" + (window?.resetsAt.map { " until \(Self.day($0, now: now))" } ?? "")
            }
        case let .resetExpires(reset):
            headline = "Your \(name) reset expires \(reset.expiresAt.map { Self.day($0, now: now) } ?? "soon")"
            detail = Self.whereToReset(providerKind)
        }
    }

    /// "2 saved, the first expires Friday" for the provider's settings; nil
    /// without any.
    static func savedResets(_ resets: [SavedReset], now: Date = .now) -> String? {
        let usable = resets.filter { $0.isUsable(at: now) }
        guard !usable.isEmpty else { return nil }
        guard let first = usable.compactMap(\.expiresAt).min() else { return "\(usable.count) saved" }
        return "\(usable.count) saved, \(usable.count > 1 ? "the first " : "")expires \(day(first, now: now))"
    }

    /// The provider's own button. Notchlet never uses a reset itself.
    private static func whereToReset(_ providerKind: String) -> String? {
        switch providerKind {
        case AgentCLI.claudeCode.rawValue: "Use it in Claude, Settings, Usage"
        case AgentCLI.codex.rawValue: "Use it in Codex"
        default: nil
        }
    }

    private static func cost(_ extra: ExtraUsage) -> String? {
        if let spent = extra.spent {
            let amount = spent.currency == "USD"
                ? HistoryCopy.cost(spent.amount)
                : spent.amount.formatted(.currency(code: spent.currency))
            return "\(amount) extra this month"
        }
        return extra.creditsLeft.map { "\(Int($0.rounded(.down)).formatted()) credits left" }
    }

    /// "today", "tomorrow", "Friday" within a week and "Jan 14" past it: a
    /// weekday a month out reads as this coming one.
    private static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
        ).day ?? 0
        return switch days {
        case ...0: "today"
        case 1: "tomorrow"
        case 2 ..< 7: date.formatted(.dateTime.weekday(.wide))
        default: date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    /// "tomorrow at 09:00".
    private static func dayAndTime(_ date: Date, now: Date) -> String {
        "\(day(date, now: now)) at \(date.formatted(date: .omitted, time: .shortened))"
    }

    /// "at 16:20" today and the day after that.
    private static func moment(_ date: Date, now: Date) -> String {
        let day = day(date, now: now)
        return day == "today" ? "at \(date.formatted(date: .omitted, time: .shortened))" : day
    }
}
