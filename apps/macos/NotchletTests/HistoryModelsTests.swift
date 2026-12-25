import Foundation
@testable import Notchlet
import Testing

struct HistoryModelsTests {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    @Test func tokenCountSumsEveryBucket() {
        let a = TokenCount(input: 1, cacheRead: 10, cacheWrite5m: 100, cacheWrite1h: 1000, output: 10000)
        let b = TokenCount(input: 1, output: 1)
        #expect((a + b).promptTokens == 1112)
        #expect((a + b).total == 11113)
    }

    @Test func dayKeyRoundTripsAndCompares() throws {
        let day = try #require(DayKey("2026-09-03"))
        #expect(day.string == "2026-09-03")
        #expect(day < DayKey(year: 2026, month: 9, day: 4))
        #expect(day < DayKey(year: 2026, month: 10, day: 1))
        #expect(day > DayKey(year: 2025, month: 12, day: 31))
        #expect(DayKey("2026-13-01") == nil)
        #expect(DayKey("2026-02-30") == nil)
        #expect(DayKey("2026-02-29") == nil)
        #expect(DayKey("2028-02-29") != nil)
        #expect(DayKey("2026-04-31") == nil)
        #expect(DayKey("yesterday") == nil)
    }

    @Test func dayKeyBucketsInTheGivenCalendar() throws {
        var brussels = Calendar(identifier: .gregorian)
        brussels.timeZone = try #require(TimeZone(identifier: "Europe/Brussels"))
        let lateEvening = date("2026-09-03T22:30:00Z")
        #expect(DayKey(lateEvening, calendar: utc).string == "2026-09-03")
        #expect(DayKey(lateEvening, calendar: brussels).string == "2026-09-04")
    }

    @Test func theHistoryCalendarIsGregorianInTheLocalZone() {
        let calendar = Calendar.localGregorian
        #expect(calendar.identifier == .gregorian)
        #expect(calendar.timeZone == Calendar.current.timeZone)
        #expect(DayKey(date("2026-02-28T12:00:00Z"), calendar: calendar).year == 2026)
    }

    @Test func dayKeyWalksAcrossMonths() {
        let day = DayKey(year: 2026, month: 3, day: 1)
        #expect(day.advanced(by: -1, calendar: utc).string == "2026-02-28")
        #expect(day.advanced(by: 31, calendar: utc).string == "2026-04-01")
        #expect(day.days(through: day.advanced(by: 2, calendar: utc)).map(\.string)
            == ["2026-03-01", "2026-03-02", "2026-03-03"])
        #expect(day.days(through: day.advanced(by: -1, calendar: utc)).isEmpty)
    }

    /// Over a leap year and into the next.
    @Test func nextIsTheCalendarsNextDay() {
        let first = DayKey(year: 2027, month: 12, day: 30)
        let days = first.days(through: DayKey(year: 2029, month: 1, day: 2))
        #expect(days == (0 ..< 370).map { first.advanced(by: $0, calendar: utc) })
    }

    @Test func dayKeyEncodesAsAString() throws {
        let encoded = try JSONEncoder().encode([DayKey(year: 2026, month: 1, day: 9)])
        #expect(String(decoding: encoded, as: UTF8.self) == #"["2026-01-09"]"#)
        let decoded = try JSONDecoder().decode([DayKey].self, from: encoded)
        #expect(decoded == [DayKey(year: 2026, month: 1, day: 9)])
    }

    @Test func deduplicationKeepsTheFullestRecording() {
        let stamp = date("2026-09-03T10:00:00Z")
        let events = [
            UsageEvent(id: "msg_1", model: "m", timestamp: stamp, tokens: TokenCount(output: 5)),
            UsageEvent(id: "msg_1", model: "m", timestamp: stamp, tokens: TokenCount(output: 9)),
            UsageEvent(id: "msg_1", model: "m", timestamp: stamp, tokens: TokenCount(output: 9)),
            UsageEvent(id: nil, model: "m", timestamp: stamp, tokens: TokenCount(output: 1)),
            UsageEvent(id: nil, model: "m", timestamp: stamp, tokens: TokenCount(output: 1)),
        ]
        let kept = UsageRollup.deduplicated(events)
        #expect(kept.count == 3)
        #expect(kept.map(\.tokens.output).sorted() == [1, 1, 9])
    }

    @Test func deduplicationPrefersTheCostedVariantOnATokenTie() {
        let stamp = date("2026-09-03T10:00:00Z")
        let events = [
            UsageEvent(id: "msg_1", model: "m", timestamp: stamp, tokens: TokenCount(output: 9)),
            UsageEvent(
                id: "msg_1",
                model: "m",
                timestamp: stamp,
                tokens: TokenCount(output: 9),
                reportedCost: 0.25
            ),
        ]
        let kept = UsageRollup.deduplicated(events)
        #expect(kept.count == 1)
        #expect(kept[0].reportedCost == 0.25)
    }

    @Test func deduplicationKeepsUnkeyedEventsAsTheyAre() {
        let stamp = date("2026-09-03T10:00:00Z")
        let events = [
            UsageEvent(model: "m", timestamp: stamp, tokens: TokenCount(output: 1)),
            UsageEvent(model: "m", timestamp: stamp, tokens: TokenCount(output: 1)),
        ]
        let kept = UsageRollup.deduplicated(events)
        #expect(kept.count == 2)
    }

    @Test func deduplicationKeepsTheFirstOfEquallyCostfulTies() {
        let stamp = date("2026-09-03T10:00:00Z")
        let events = [
            UsageEvent(
                id: "msg_1",
                model: "m",
                timestamp: stamp,
                tokens: TokenCount(output: 9),
                reportedCost: 0.25
            ),
            UsageEvent(
                id: "msg_1",
                model: "m",
                timestamp: stamp,
                tokens: TokenCount(output: 9),
                reportedCost: 0.30
            ),
        ]
        let kept = UsageRollup.deduplicated(events)
        #expect(kept.count == 1)
        #expect(kept[0].reportedCost == 0.25)
    }

    @Test func rollupBucketsByDayAndModel() {
        let events = [
            UsageEvent(model: "opus", timestamp: date("2026-09-03T01:00:00Z"), tokens: TokenCount(input: 1, output: 2)),
            UsageEvent(model: "opus", timestamp: date("2026-09-03T23:00:00Z"), tokens: TokenCount(input: 3, output: 4)),
            UsageEvent(
                model: "haiku",
                timestamp: date("2026-09-03T12:00:00Z"),
                tokens: TokenCount(output: 1),
                reportedCost: 0.5
            ),
            UsageEvent(model: "opus", timestamp: date("2026-09-04T00:00:00Z"), tokens: TokenCount(output: 7)),
        ]
        let rows = UsageRollup.daily(events, providerID: "p", calendar: utc)

        #expect(rows.map { "\($0.day.string) \($0.model!)" } == [
            "2026-09-03 haiku",
            "2026-09-03 opus",
            "2026-09-04 opus",
        ])
        #expect(rows[1].requests == 2)
        #expect(rows[1].tokens == TokenCount(input: 4, output: 6))
        #expect(rows[1].reportedCost == nil)
        #expect(rows[0].reportedCost == 0.5)
        #expect(rows.allSatisfy { $0.providerID == "p" })
    }

    @Test func aReportedCostNeverCoversUnpricedEventsOfTheSameDay() {
        let events = [
            UsageEvent(
                model: "m",
                timestamp: date("2026-09-03T01:00:00Z"),
                tokens: TokenCount(output: 1),
                reportedCost: 0.2
            ),
            UsageEvent(model: "m", timestamp: date("2026-09-03T02:00:00Z"), tokens: TokenCount(output: 2)),
            UsageEvent(
                model: "m",
                timestamp: date("2026-09-03T03:00:00Z"),
                tokens: TokenCount(output: 4),
                reportedCost: 0.3
            ),
        ]
        let rows = UsageRollup.daily(events, providerID: "p", calendar: utc)

        #expect(rows.count == 2)
        #expect(rows[0].reportedCost == nil)
        #expect(rows[0].tokens.output == 2)
        #expect(rows[1].reportedCost == 0.5)
        #expect(rows[1].tokens.output == 5)
    }

    private func row(_ project: String?, model: String = "opus", requests: Int = 1, output: Int) -> DailyUsage {
        DailyUsage(
            day: DayKey(year: 2026, month: 9, day: 3), providerID: "p", model: model,
            requests: requests, tokens: TokenCount(output: output), project: project
        )
    }

    @Test func projectsSplitADayAndAddUpAgainWithoutThem() {
        let events = [("web", 1), ("app", 2), ("web", 4), (nil, 8)].map { project, output in
            UsageEvent(
                model: "opus", timestamp: date("2026-09-03T12:00:00Z"), tokens: TokenCount(output: output),
                project: project
            )
        }
        let rows = UsageRollup.daily(events, providerID: "p", calendar: utc)

        #expect(rows == [row(nil, output: 8), row("app", output: 2), row("web", requests: 2, output: 5)])
        #expect(UsageRollup.withoutProjects(rows) == [row(nil, requests: 4, output: 15)])
    }

    @Test func sealedDaysOnlySplitWhenTheLogsStillAddUp() {
        let sealed = [
            row(nil, model: "opus", requests: 2, output: 5),
            row(nil, model: "haiku", requests: 2, output: 5),
        ]
        let read = [
            row("app", model: "opus", output: 2), row("web", model: "opus", output: 3),
            // The other transcript of that day was deleted.
            row("web", model: "haiku", output: 3),
        ]

        #expect(UsageRollup.addingProjects(to: sealed, from: read) == [
            row(nil, model: "haiku", requests: 2, output: 5),
            row("app", model: "opus", output: 2), row("web", model: "opus", output: 3),
        ])
    }
}
