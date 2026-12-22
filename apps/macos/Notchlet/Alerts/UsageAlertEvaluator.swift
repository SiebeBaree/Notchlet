import Foundation

/// What fires on a fresh snapshot: the marks someone set, and the news
/// about a limit that needs no setting. Pure, so every rule has a test.
enum UsageAlertEvaluator {
    /// Endpoints round or jitter the reset time between fetches.
    static let cycleTolerance: TimeInterval = 60

    private static let day: TimeInterval = 24 * 3600

    /// A mark fires when its window is at or past it, once per window
    /// cycle, the cycle being the window's reset time. A window without a
    /// reset time fires on the crossing only (previous fetch below, this one
    /// at or past), so it can never repeat.
    static func marks(
        rules: Set<UsageAlertRule>,
        providerID: String,
        previous: UsageSnapshot?,
        current: UsageSnapshot,
        firedCycles: [String: Date],
        now: Date
    ) -> [UsageAlertNotice] {
        rules.filter { $0.providerID == providerID }.sorted { $0.percent < $1.percent }.compactMap { rule in
            guard let window = current.windows.first(where: { $0.id == rule.windowID }), rule.matches(window)
            else { return nil }
            let notice = UsageAlertNotice(
                providerID: providerID, kind: .mark(percent: rule.percent), window: window, firedAt: now
            )
            if window.resetsAt == nil {
                guard let before = previous?.windows.first(where: { $0.id == rule.windowID }), !rule.matches(before)
                else { return nil }
            }
            return hasFired(notice, in: firedCycles) ? nil : notice
        }
    }

    /// `stoppedProjects` are the agents one of this provider's limits
    /// stopped, nil when there are none.
    static func news(
        providerID: String,
        previous: UsageSnapshot?,
        current: UsageSnapshot,
        stoppedProjects: [String]?,
        firedCycles: [String: Date],
        now: Date
    ) -> [UsageAlertNotice] {
        [
            unused(in: current, now: now),
            savedReset(in: current, now: now),
            previous.flatMap { paying(after: $0, in: current) },
            previous.flatMap { limitBack(after: $0, in: current, stoppedProjects: stoppedProjects, now: now) },
        ]
        .compactMap(\.self)
        .map { UsageAlertNotice(providerID: providerID, kind: $0.kind, window: $0.window, firedAt: now) }
        .filter { !hasFired($0, in: firedCycles) }
    }

    /// Whether an unread notice has nothing left to say.
    static func isOver(_ notice: UsageAlertNotice, current: UsageSnapshot, now: Date) -> Bool {
        let resets = notice.window?.resetsAt.map { $0 <= now } ?? false
        switch notice.kind {
        case let .mark(percent):
            guard let window = current.windows.first(where: { $0.id == notice.window?.id }) else { return false }
            return window.usedFraction < Double(percent) / 100
        case .limitBack, .backEarly, .paying, .unused:
            return resets
        case let .useReset(reset):
            return resets || !reset.isUsable(at: now) || current.savedResets?.contains(reset) == false
        case let .resetExpires(reset):
            return !reset.isUsable(at: now) || current.savedResets?.contains(reset) == false
        }
    }

    private typealias News = (kind: UsageAlertNotice.Kind, window: UsageWindow?)

    /// A limit that stopped an agent has room again, or the provider reset
    /// one before it was due. A saved reset someone just used is no news.
    private static func limitBack(
        after previous: UsageSnapshot, in current: UsageSnapshot, stoppedProjects: [String]?, now: Date
    ) -> News? {
        if let stoppedProjects, let stopping = previous.stoppingWindow, current.stoppingWindow == nil,
           let window = current.windows.first(where: { $0.id == stopping.id })
        {
            return (.limitBack(projects: stoppedProjects), window)
        }
        // Another plan means another account signed in there.
        guard previous.plan == current.plan, previous.savedResets?.count ?? 0 <= current.savedResets?.count ?? 0
        else { return nil }
        return current.windows.compactMap { window -> (dueAt: Date, window: UsageWindow)? in
            guard let before = previous.windows.first(where: { $0.id == window.id }),
                  let dueAt = before.resetsAt, dueAt.timeIntervalSince(now) > 3600,
                  window.usedFraction <= 0.1, before.usedFraction - window.usedFraction >= 0.3
            else { return nil }
            return (dueAt, window)
        }
        .max { $0.window.duration < $1.window.duration }
        .map { (.backEarly(dueAt: $0.dueAt), $0.window) }
    }

    private static func paying(after previous: UsageSnapshot, in current: UsageSnapshot) -> News? {
        guard let extra = current.extraUsage, extra.hasCharged(since: previous.extraUsage) else { return nil }
        return current.windows.filter { $0.remainingFraction < 0.005 && $0.resetsAt != nil }
            .max { $0.duration < $1.duration }
            .map { (.paying(extra), $0) }
    }

    /// On the last day of a weekly or longer limit, when at the average burn
    /// so far a good part of it is left at the reset. Not for a provider
    /// that was barely used, whose week was never going to be full.
    private static func unused(in current: UsageSnapshot, now: Date) -> News? {
        guard let window = current.windows.first(where: { $0.duration >= 6 * day }),
              let resetsAt = window.resetsAt, resetsAt > now, resetsAt.timeIntervalSince(now) <= day,
              window.usedFraction >= 0.1
        else { return nil }
        let elapsed = 1 - resetsAt.timeIntervalSince(now) / window.duration
        let left = 1 - window.usedFraction / elapsed
        guard left >= 0.3 else { return nil }
        return (.unused(fraction: (left * 20).rounded(.down) / 20), window)
    }

    /// The saved reset that expires first. It is worth using once the
    /// longest limit it empties is nearly out, would run out before its own
    /// reset and is not about to get that reset anyway. Whatever happened,
    /// its last day is worth a word.
    private static func savedReset(in current: UsageSnapshot, now: Date) -> News? {
        guard let reset = (current.savedResets ?? []).filter({ $0.isUsable(at: now) })
            .min(by: { $0.expiresAt ?? .distantFuture < $1.expiresAt ?? .distantFuture })
        else { return nil }
        let window = current.windows.filter { reset.windowIDs.contains($0.id) }.max { $0.duration < $1.duration }
        if let window, let resetsAt = window.resetsAt, window.remainingFraction <= 0.1,
           resetsAt.timeIntervalSince(now) >= window.duration * 0.15,
           BurnProjection.project(window, now: now)?.verdict == .early
        {
            return (.useReset(reset), window)
        }
        guard let expiresAt = reset.expiresAt, expiresAt.timeIntervalSince(now) <= day else { return nil }
        return (.resetExpires(reset), window)
    }

    private static func hasFired(_ notice: UsageAlertNotice, in firedCycles: [String: Date]) -> Bool {
        guard let cycle = notice.cycle, let last = firedCycles[notice.id] else { return false }
        return abs(last.timeIntervalSince(cycle)) < cycleTolerance
    }
}
