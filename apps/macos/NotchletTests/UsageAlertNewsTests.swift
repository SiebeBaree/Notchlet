import Foundation
@testable import Notchlet
import Testing

/// The notifications nobody has to set up.
struct UsageAlertNewsTests {
    private let now = Date(timeIntervalSince1970: 1_787_990_000)
    private let hour: TimeInterval = 3600
    private let week: TimeInterval = 7 * 24 * 3600

    private func session(used: Double, resetsIn: TimeInterval = 2 * 3600) -> UsageWindow {
        UsageWindow(
            id: "session", label: "5h", duration: 5 * hour, usedFraction: used,
            resetsAt: now.addingTimeInterval(resetsIn)
        )
    }

    private func weekly(used: Double, resetsIn: TimeInterval) -> UsageWindow {
        UsageWindow(
            id: "weekly", label: "Weekly", duration: week, usedFraction: used,
            resetsAt: now.addingTimeInterval(resetsIn)
        )
    }

    private func snapshot(
        _ windows: UsageWindow..., resets: [SavedReset]? = nil, extra: ExtraUsage? = nil
    ) -> UsageSnapshot {
        UsageSnapshot(windows: windows, fetchedAt: now, savedResets: resets, extraUsage: extra)
    }

    private func news(
        _ previous: UsageSnapshot? = nil, _ current: UsageSnapshot, freed: FreedAgents? = nil,
        fired: [String: Date] = [:]
    ) -> [UsageAlertNotice] {
        UsageAlertEvaluator.news(
            providerID: "claude-code", previous: previous, current: current, freed: freed,
            firedCycles: fired, now: now
        )
    }

    @Test func aLimitIsOnlyBackWhenItHadStoppedAnAgent() {
        let empty = snapshot(session(used: 1, resetsIn: 30), weekly(used: 0.5, resetsIn: 4 * 24 * hour))
        let back = snapshot(session(used: 0), weekly(used: 0.5, resetsIn: 4 * 24 * hour))

        #expect(news(empty, back).isEmpty)
        let notice = news(empty, back, freed: FreedAgents(limit: session(used: 0), projects: ["boat"])).first
        #expect(notice?.kind == .limitBack(projects: ["boat"]))
        #expect(notice?.window?.id == "session")
    }

    @Test func anEarlyResetIsNewsUnlessASavedOneCausedIt() throws {
        let reset = SavedReset(windowIDs: ["weekly"])
        let used = weekly(used: 0.8, resetsIn: 3 * 24 * hour)
        let fresh = weekly(used: 0.02, resetsIn: week)

        #expect(try news(snapshot(used), snapshot(fresh)).first?.kind == .backEarly(dueAt: #require(used.resetsAt)))
        #expect(news(snapshot(used, resets: [reset]), snapshot(fresh, resets: [])).isEmpty)
        // A fetch that cannot count them keeps the count from before.
        #expect(news(snapshot(used, resets: [reset]), snapshot(fresh, resets: [reset])).isEmpty)
        // On time, or barely used before it.
        #expect(news(snapshot(weekly(used: 0.8, resetsIn: 60)), snapshot(fresh)).isEmpty)
        #expect(news(snapshot(weekly(used: 0.2, resetsIn: 3 * 24 * hour)), snapshot(fresh)).isEmpty)
    }

    @Test func payingStartsWhenAFullLimitCostsMoneyAndOncePerCycle() throws {
        let before = ExtraUsage(isOn: true, spent: .init(amount: 12, currency: "USD"))
        let after = ExtraUsage(isOn: true, spent: .init(amount: 12.4, currency: "USD"))
        let full = weekly(used: 1, resetsIn: 3 * 24 * hour)

        let notice = news(snapshot(full, extra: before), snapshot(full, extra: after)).first
        #expect(notice?.kind == .paying(after))
        #expect(try news(
            snapshot(full, extra: before), snapshot(full, extra: after),
            fired: ["claude-code/weekly/paying": #require(full.resetsAt)]
        ).isEmpty)
        #expect(news(snapshot(full, extra: after), snapshot(full, extra: after)).isEmpty)
        #expect(news(nil, snapshot(full, extra: after)).isEmpty)
        let room = weekly(used: 0.7, resetsIn: 3 * 24 * hour)
        #expect(news(snapshot(room, extra: before), snapshot(room, extra: after)).isEmpty)
    }

    @Test(arguments: [
        // Six of seven days gone, 45% used: 52% by the end.
        (0.45, 24.0, 0.45),
        (0.7, 24.0, nil),
        (0.45, 40.0, nil),
        (0.05, 24.0, nil),
    ] as [(Double, Double, Double?)])
    func aWeekThatEndsHalfEmptyIsToldOnItsLastDay(used: Double, hoursLeft: Double, unused: Double?) {
        let kinds = news(nil, snapshot(weekly(used: used, resetsIn: hoursLeft * hour))).map(\.kind)
        #expect(kinds == (unused.map { [.unused(fraction: $0)] } ?? []))
    }

    @Test func aSavedResetIsForWhenTheLongestLimitRunsOutEarly() {
        let reset = SavedReset(windowIDs: ["session", "weekly"], expiresAt: now.addingTimeInterval(6 * 24 * hour))
        func kind(_ windows: UsageWindow..., resets: [SavedReset]) -> UsageAlertNotice.Kind? {
            news(nil, UsageSnapshot(windows: windows, fetchedAt: now, savedResets: resets)).first?.kind
        }
        let nearlyOut = weekly(used: 0.94, resetsIn: 3 * 24 * hour)

        #expect(kind(session(used: 0.2), nearlyOut, resets: [reset]) == .useReset(reset))
        #expect(kind(session(used: 0.2), nearlyOut, resets: []) == nil)
        // Only the short limit is empty, or the week is nearly over anyway.
        #expect(kind(session(used: 1), weekly(used: 0.4, resetsIn: 3 * 24 * hour), resets: [reset]) == nil)
        #expect(kind(weekly(used: 0.94, resetsIn: 20 * hour), resets: [reset]) == nil)
    }

    @Test func aSavedResetOnItsLastDayIsToldOnce() throws {
        let reset = SavedReset(windowIDs: ["weekly"], expiresAt: now.addingTimeInterval(20 * hour))
        let current = snapshot(weekly(used: 0.5, resetsIn: 3 * 24 * hour), resets: [reset])

        let notice = news(nil, current).first
        #expect(notice?.kind == .resetExpires(reset))
        #expect(try news(nil, current, fired: ["claude-code/weekly/reset_expires": #require(reset.expiresAt)]).isEmpty)
        // Also when the limit is nearly out by then, and after the word to
        // use it.
        let nearlyOut = snapshot(weekly(used: 0.94, resetsIn: 3 * 24 * hour), resets: [reset])
        let fired = try ["claude-code/weekly/use_reset": #require(nearlyOut.windows[0].resetsAt)]
        #expect(news(nil, nearlyOut, fired: fired).map(\.kind) == [.resetExpires(reset)])
        let gone = SavedReset(windowIDs: ["weekly"], expiresAt: now.addingTimeInterval(-60))
        #expect(news(nil, snapshot(weekly(used: 0.5, resetsIn: 3 * 24 * hour), resets: [gone])).isEmpty)
    }

    @Test func aNoticeGoesOnceItIsOver() throws {
        let reset = SavedReset(windowIDs: ["weekly"], expiresAt: now.addingTimeInterval(6 * 24 * hour))
        let window = weekly(used: 0.94, resetsIn: 3 * 24 * hour)
        let notice = try #require(news(nil, snapshot(window, resets: [reset])).first)

        #expect(!UsageAlertEvaluator.isOver(notice, current: snapshot(window, resets: [reset]), now: now))
        // Someone used it, or the week reset by itself.
        #expect(UsageAlertEvaluator.isOver(notice, current: snapshot(window, resets: []), now: now))
        #expect(try UsageAlertEvaluator.isOver(notice, current: snapshot(window), now: #require(window.resetsAt)))

        let mark = UsageAlertNotice(providerID: "claude-code", kind: .mark(percent: 80), window: window, firedAt: now)
        #expect(!UsageAlertEvaluator.isOver(mark, current: snapshot(window), now: now))
        let fresh = snapshot(weekly(used: 0, resetsIn: week))
        #expect(UsageAlertEvaluator.isOver(mark, current: fresh, now: now))
    }
}

struct UsageAlertCopyTests {
    private let now = Date.now
    private let day: TimeInterval = 24 * 3600

    private func copy(_ kind: UsageAlertNotice.Kind, label: String = "Weekly",
                      resetsIn: TimeInterval) -> UsageAlertCopy
    {
        let window = UsageWindow(
            id: "w", label: label, duration: 7 * day, usedFraction: 1, resetsAt: now.addingTimeInterval(resetsIn)
        )
        let notice = UsageAlertNotice(providerID: "claude-code", kind: kind, window: window, firedAt: now)
        return UsageAlertCopy(notice, window: window, providerKind: "claude-code", now: now)
    }

    @Test func limitsThatAreBack() {
        let back = copy(.limitBack(projects: ["website", "boat"]), label: "5h", resetsIn: day)
        #expect(back.headline == "Your 5h limit is back")
        #expect(back.detail == "website and boat can go on")
        #expect(copy(.limitBack(projects: []), resetsIn: day).detail == "Your agents can go on")
        let early = copy(.backEarly(dueAt: now.addingTimeInterval(day)), resetsIn: 7 * day)
        #expect(early.headline == "Your weekly limit is back early")
        #expect(early.detail == "It was due to reset tomorrow")
    }

    @Test func whatItCosts() {
        let spent = ExtraUsage(isOn: true, spent: .init(amount: 12.4, currency: "USD"))
        let paying = copy(.paying(spent), resetsIn: day)
        #expect(paying.headline == "You are now paying")
        #expect(paying.detail == "Weekly limit is empty, resets tomorrow")
        #expect(paying.cost == "$12.40 extra this month")
        let credits = copy(.paying(ExtraUsage(isOn: true, creditsLeft: 812.7)), resetsIn: day)
        #expect(credits.cost == "812 credits left")
    }

    @Test func whatGoesUnusedAndWhatToDoWithASavedReset() {
        #expect(copy(.unused(fraction: 0.4), resetsIn: day).headline == "About 40% will go unused")
        #expect(copy(.unused(fraction: 0.4), resetsIn: day).detail?
            .hasPrefix("Weekly limit resets tomorrow at") == true)
        let tomorrow = SavedReset(windowIDs: ["w"], expiresAt: now.addingTimeInterval(day))
        #expect(copy(.useReset(tomorrow), resetsIn: 3 * day).headline == "Use your weekly reset today")
        #expect(copy(.useReset(tomorrow), resetsIn: 3 * day).detail == "You are almost out and it expires tomorrow")
        #expect(copy(.resetExpires(tomorrow), resetsIn: 3 * day).headline == "Your weekly reset expires tomorrow")
        #expect(copy(.resetExpires(tomorrow), resetsIn: 3 * day).detail == "Use it in Claude, Settings, Usage")
    }

    @Test func savedResetsForTheSettings() {
        let tomorrow = SavedReset(windowIDs: [], expiresAt: now.addingTimeInterval(day))
        #expect(UsageAlertCopy.savedResets([], now: now) == nil)
        #expect(UsageAlertCopy.savedResets([SavedReset(windowIDs: [])], now: now) == "1 saved")
        #expect(UsageAlertCopy.savedResets([tomorrow], now: now) == "1 saved, expires tomorrow")
        #expect(UsageAlertCopy.savedResets([tomorrow, SavedReset(windowIDs: [])], now: now)
            == "2 saved, the first expires tomorrow")
    }
}
