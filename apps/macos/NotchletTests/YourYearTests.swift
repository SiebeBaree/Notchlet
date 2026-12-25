import Foundation
@testable import Notchlet
import simd
import Testing

private nonisolated let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

struct YearFactsTests {
    private static let claude = "claude-code"

    private static func row(
        _ day: String, provider: String = claude, model: String? = "claude-opus-5", output: Int = 1_000_000,
        project: String? = nil
    ) -> DailyUsage {
        DailyUsage(
            day: TestSupport.day(day), providerID: provider, model: model, requests: 1,
            tokens: TokenCount(output: output), project: project
        )
    }

    private func plans(_ prices: [(day: String, provider: String, price: Double?)]) -> PlanLog {
        var plans = PlanLog()
        for (day, provider, price) in prices {
            _ = plans.note(UsagePlan(name: "Plan", monthlyPrice: price), of: provider, on: TestSupport.day(day))
        }
        return plans
    }

    private func yearFacts(
        _ rows: [DailyUsage], chats: [ChatDay] = [], since start: String = "2026-09-02", plans: PlanLog = PlanLog(),
        today: String = "2026-12-31"
    ) -> YearFacts? {
        let ledger = UsageLedger(rows: rows)
        return YearFacts(
            year: 2026, ledger: ledger, thisMac: ledger, chats: chats, coverageStart: TestSupport.day(start),
            plans: plans, today: TestSupport.day(today), calendar: calendar
        )
    }

    @Test func leavesOutOtherYears() throws {
        let facts = try #require(yearFacts([
            Self.row("2025-12-30", output: 9_000_000),
            Self.row("2026-11-17", output: 3_000_000),
            Self.row("2026-11-18", output: 1_000_000),
            Self.row("2027-01-01", output: 5),
        ], since: "2025-12-01", today: "2027-01-01"))
        #expect(facts.tokens == 4_000_000)
        #expect(facts.biggestDay == TestSupport.day("2026-11-17"))
        #expect(!facts.nextYearIsUntouched)
    }

    @Test func needsAWeekOfHistory() {
        let rows = [Self.row("2026-12-28")]
        #expect(yearFacts(rows, since: "2026-12-26") == nil)
        #expect(yearFacts(rows, since: "2026-12-25") != nil)
        #expect(yearFacts([], since: "2026-09-02") == nil)
    }

    @Test func leavesOutAStreakUnderFiveDaysAndASingleProject() throws {
        let four = (1 ... 4).map { Self.row("2026-10-0\($0)", project: "app") }
        #expect(try #require(yearFacts(four)).streak == nil)
        #expect(try #require(yearFacts(four)).projects.isEmpty)

        let five = four + [Self.row("2026-10-05", output: 2_000_000, project: "web")]
        #expect(try #require(yearFacts(five)).streak == 5)
        #expect(try #require(yearFacts(five)).projects == [
            .init(name: "app", share: 1),
            .init(name: "web", share: 0.5),
        ])
    }

    /// A million tokens of Opus 5 output is $25.
    @Test func paidIsThePlanTimesTheMonthsItCounts() throws {
        let rows = ["2026-09-20", "2026-10-01", "2026-12-04"].map { Self.row($0, output: 10_000_000) }
        let facts = try #require(yearFacts(rows, plans: plans([("2026-12-29", Self.claude, 100)])))
        let worth = try #require(facts.worth)
        #expect(worth.paid == 400)
        #expect(abs(worth.atAPIPrices - 750) < 0.01)
        #expect(worth.since == TestSupport.day("2026-09-20"))
        #expect(worth.multiple == "1.9x")
    }

    @Test func aNewPlanCountsFromItsOwnMonth() throws {
        let log = plans([
            ("2026-10-10", Self.claude, 20), ("2026-11-12", Self.claude, 200), ("2026-12-29", Self.claude, 200),
        ])
        let facts = try #require(yearFacts([Self.row("2026-10-01", output: 50_000_000)], plans: log))
        #expect(facts.worth?.paid == 420)
    }

    @Test func aPlanStopsCountingAfterTheMonthItWasLastSeen() throws {
        let log = plans([("2026-09-20", Self.claude, 100), ("2026-10-31", Self.claude, 100)])
        let rows = [Self.row("2026-09-20", output: 10_000_000), Self.row("2026-12-01", output: 100_000)]
        let facts = try #require(yearFacts(rows, plans: log))
        let worth = try #require(facts.worth)
        #expect(worth.paid == 200)
        #expect(abs(worth.atAPIPrices - 250) < 0.01)
    }

    @Test func aPlanWithoutAPriceStaysOutOfBothAmounts() throws {
        let rows = [
            Self.row("2026-12-01", output: 10_000_000),
            Self.row("2026-12-01", provider: "codex", model: "gpt-5.5", output: 100_000),
        ]
        let log = plans([("2026-12-29", Self.claude, 100), ("2026-12-29", "codex", nil)])
        let facts = try #require(yearFacts(rows, plans: log))
        let worth = try #require(facts.worth)
        #expect(worth.paid == 100)
        #expect(abs(worth.atAPIPrices - 250) < 0.01)
    }

    @Test func noAmountsWhenAPlanBehindMuchOfTheUsageIsUnknown() throws {
        let rows = [
            Self.row("2026-12-01", output: 10_000_000),
            Self.row("2026-12-01", provider: "codex", model: "gpt-5.5", output: 10_000_000),
        ]
        #expect(try #require(yearFacts(rows, plans: plans([("2026-12-29", "codex", 20)]))).worth == nil)
        let both = plans([("2026-12-29", "codex", 20), ("2026-12-29", Self.claude, 200)])
        #expect(try #require(yearFacts(rows, plans: both)).worth?.paid == 220)
    }

    @Test func gettingLessThanYouPaidIsNotMentioned() throws {
        let log = plans([("2026-12-29", Self.claude, 200)])
        #expect(try #require(yearFacts([Self.row("2026-12-01")], plans: log)).worth == nil)
        #expect(try #require(yearFacts([Self.row("2026-12-01")])).worth == nil)
    }

    @Test func countsTheWordsOfTheYear() throws {
        let chats = [
            ChatDay(day: TestSupport.day("2025-12-31"), said: [.please: 100], agentsAtOnce: 50),
            ChatDay(day: TestSupport.day("2026-02-01"), said: [.please: 2, .fuck: 3, .shit: 1], agentsAtOnce: 4),
            ChatDay(day: TestSupport.day("2026-12-01"), said: [.please: 1, .shit: 4, .sorry: 8], agentsAtOnce: 6),
        ]
        let facts = try #require(yearFacts([Self.row("2026-12-01")], chats: chats))
        #expect(facts.words == [.init(word: .please, count: 3), .init(word: .shit, count: 5)])
        #expect(facts.agentsAtOnce == 6)
        #expect(try #require(yearFacts([Self.row("2026-12-01")], chats: Array(chats[..<2]))).agentsAtOnce == nil)
    }

    /// A new Mac next to one with a whole year.
    @Test func startsAtTheFirstDayAnyMacKnows() throws {
        let rows = [Self.row("2026-03-01"), Self.row("2026-12-28")]
        #expect(try #require(yearFacts(rows, since: "2026-12-26")).tokens == 2_000_000)
    }

    /// The last day it plays in the longest year.
    @Test func otherMacsShareTheWholeYear() {
        let since = TestSupport.day("2029-01-31").advanced(by: -OtherMacs.sharedDays, calendar: calendar)
        #expect(since <= TestSupport.day("2028-01-01"))
    }

    @Test func aPlanIsSavedOnceAMonth() throws {
        var log = PlanLog()
        let plan = UsagePlan(name: "Claude Pro", monthlyPrice: 20)
        let saves = ["2026-11-29", "2026-11-30", "2026-12-01"].map {
            log.note(plan, of: Self.claude, on: TestSupport.day($0))
        }
        #expect(saves == [true, false, true])
        #expect(try JSONDecoder().decode(PlanLog.self, from: JSONEncoder().encode(log)) == log)
    }

    /// Upgraded in July, back in October, without a plan in November. The
    /// threads of August are gone.
    @Test func plansFromTheLogsFillTheMonthsNotchletDidNotSee() {
        var log = plans([("2026-12-29", "codex", 20)])
        let logged = [
            ("2026-10-09", 20), ("2026-10-07", 100), ("2026-05-28", 20), ("2026-07-12", 100), ("2026-09-28", 100),
            ("2026-11-23", nil), ("2026-12-10", 100),
        ].map { day, price in
            LoggedPlan(
                date: TestSupport.date("\(day)T12:00:00Z"), plan: UsagePlan(name: "Plan", monthlyPrice: price)
            )
        }
        log.fill(with: logged, of: "codex", calendar: calendar)
        let prices = (4 ... 12).map { log.price(of: "codex", year: 2026, month: $0) }
        #expect(prices == [20, 20, 20, 100, 100, 100, 20, nil, 20])
    }
}

struct YearProfileTests {
    private func rows(claude: Int = 1_000_000, codex: Int = 0) -> [DailyUsage] {
        [("claude-code", claude), ("claude-code-1a2b3c4d", claude), ("codex", codex)].map { provider, tokens in
            DailyUsage(
                day: TestSupport.day("2026-12-01"), providerID: provider, model: "m", requests: 1,
                tokens: TokenCount(input: tokens)
            )
        }
    }

    /// A hundred prompts of 30 words, which is nobody in particular.
    private func chats(
        words: Int = 30, nights: Int = 0, stops: Int = 0, said: [ChatWord: Int] = [:]
    ) -> [ChatDay] {
        [ChatDay(
            day: TestSupport.day("2026-12-01"), prompts: Array(repeating: words, count: 100), nightPrompts: nights,
            stops: stops, said: said
        )]
    }

    private func worth(_ multiple: Double) -> YearFacts.Worth {
        .init(paid: 100, atAPIPrices: 100 * multiple, since: TestSupport.day("2026-12-01"))
    }

    @Test func everyHabitHasItsName() {
        #expect(YearProfile.of(rows(claude: 60_000_000_000), chats: chats(), worth: nil)
            == .tokenmaxxer(tokens: 120_000_000_000, maker: "Anthropic"))
        #expect(YearProfile.of(rows(), chats: chats(said: [.fuck: 3, .shit: 2, .sorry: 14]), worth: nil)
            == .sailor(apologies: 14))
        #expect(YearProfile.of(rows(), chats: chats(nights: 25), worth: nil) == .nightOwl(prompts: 25))
        #expect(YearProfile.of(rows(codex: 1_500_000), chats: chats(), worth: nil)
            == .twoTimer(affair: "Codex", days: 1, partner: "Claude"))
        #expect(YearProfile.of(rows(), chats: chats(said: [.please: 20, .thanks: 10]), worth: nil) == .saint)
        #expect(YearProfile.of(rows(), chats: chats(), worth: worth(12)) == .freeloader(multiple: "12x"))
        #expect(YearProfile.of(rows(), chats: chats(stops: 11), worth: nil) == .micromanager(stops: 11))
        #expect(YearProfile.of(rows(codex: 9_000_000), chats: chats(words: 214), worth: nil)
            == .novelist(words: 214, agent: "Codex"))
        #expect(YearProfile.of(rows(), chats: chats(words: 4), worth: nil) == .caveman(words: 4))
    }

    /// Swears twice what it takes, and gets twelve times what they paid.
    @Test func theHabitThatStandsOutMostWins() {
        let sailor = chats(stops: 11, said: [.fuck: 8, .please: 90])
        #expect(YearProfile.of(rows(), chats: sailor, worth: worth(12)) == .sailor(apologies: 0))
        #expect(YearProfile.of(rows(), chats: sailor, worth: worth(24)) == .freeloader(multiple: "24x"))
    }

    @Test func withoutOneItIsTheClosest() {
        #expect(YearProfile.of(rows(), chats: chats(words: 60), worth: nil) == .novelist(words: 60, agent: "Claude"))
        #expect(YearProfile.of(rows(), chats: [], worth: worth(5)) == nil)
        #expect(YearProfile.of(rows(), chats: [], worth: worth(12)) == .freeloader(multiple: "12x"))
    }
}

struct YearQuestionTests {
    private func due(_ date: String, _ memory: YearQuestion.Memory = .init()) -> YearQuestion? {
        YearQuestion.due(at: TestSupport.date(date), memory: memory, calendar: calendar)
    }

    private func next(_ date: String, _ memory: YearQuestion.Memory = .init()) -> Date? {
        YearQuestion.next(after: TestSupport.date(date), memory: memory, calendar: calendar)
    }

    @Test func asksFromTheLastDaysAndOnceMoreInJanuary() {
        #expect(due("2026-12-28T12:00:00Z") == nil)
        #expect(due("2026-12-29T09:59:00Z") == nil)
        #expect(due("2026-12-29T10:00:00Z") == YearQuestion(year: 2026, isLast: false))
        #expect(due("2026-12-31T10:00:00Z") == YearQuestion(year: 2026, isLast: false))
        #expect(due("2027-01-01T10:00:00Z") == YearQuestion(year: 2026, isLast: true))
        #expect(due("2027-01-31T10:00:00Z") == YearQuestion(year: 2026, isLast: true))
        #expect(due("2027-02-01T10:00:00Z") == nil)
    }

    @Test func asksEachQuestionOnceAndNoneAfterPlaying() {
        let asked = YearQuestion.Memory(askedYear: 2026)
        #expect(due("2026-12-29T15:00:00Z", asked) == nil)
        #expect(due("2026-12-31T15:00:00Z", asked) == nil)
        #expect(due("2027-01-01T15:00:00Z", asked) != nil)
        let done = YearQuestion.Memory(askedYear: 2026, doneYear: 2026)
        #expect(due("2027-01-20T15:00:00Z", done) == nil)
        #expect(due("2027-12-31T15:00:00Z", done) == YearQuestion(year: 2027, isLast: false))
    }

    @Test func knowsWhenToLookAgain() {
        #expect(next("2026-09-01T00:00:00Z") == TestSupport.date("2026-12-29T10:00:00Z"))
        #expect(next("2026-12-30T08:00:00Z") == TestSupport.date("2026-12-30T10:00:00Z"))
        #expect(next("2026-12-31T11:00:00Z") == TestSupport.date("2026-12-31T11:00:00Z"))
        #expect(next("2026-12-31T11:00:00Z", .init(askedYear: 2026)) == TestSupport.date("2027-01-01T10:00:00Z"))
        #expect(next("2027-01-20T08:00:00Z") == TestSupport.date("2027-01-20T10:00:00Z"))
        #expect(next("2027-01-01T11:00:00Z", .init(doneYear: 2026)) == TestSupport.date("2027-12-29T10:00:00Z"))
    }

    @Test func theHistoricViewOffersItThroughJanuary() {
        #expect(YearQuestion.offeredYear(on: TestSupport.day("2026-12-28")) == nil)
        #expect(YearQuestion.offeredYear(on: TestSupport.day("2026-12-29")) == 2026)
        #expect(YearQuestion.offeredYear(on: TestSupport.day("2027-01-31")) == 2026)
        #expect(YearQuestion.offeredYear(on: TestSupport.day("2027-02-01")) == nil)
    }
}

/// Off the main actor. Drawing every frame takes a slow Mac seconds, and tests
/// with a time limit wait for that actor.
nonisolated struct YearShowTests {
    private static let full = YearFacts.sample
    private static let bare = YearFacts(
        year: 2026, tokens: 28_400_000, topModel: nil, projects: [], biggestDay: DayKey(year: 2026, month: 12, day: 28),
        streak: nil, agentsAtOnce: nil, words: [], profile: nil, worth: nil, nextYearIsUntouched: false
    )

    @Test func aSceneWithNothingToSayIsNotInIt() {
        let script = YearScript(Self.bare, calendar: calendar)
        #expect(script.scenes.map(\.name) == [
            .drop, .year, .count, .count, .count, .count, .count, .tokens, .biggestDay, .lastDay, .newYear, .thanks,
            .gone,
        ])
        #expect(script.sentences.map(\.text) == [
            "million tokens", "was your biggest day", "Happy new year", "for using Notchlet",
        ])
    }

    @Test func theWordsLeadUpToTheProfile() {
        let script = YearScript(Self.full, calendar: calendar)
        let names = script.scenes.map(\.name).drop { $0 != .streak }
        #expect(Array(names) == [
            .streak, .agents, .paid, .atAPIPrices, .multiple, .please, .thankYou, .swear, .ball, .profile, .lastDay,
            .newYear, .zero, .thanks, .gone,
        ])
        #expect(script.sentences.filter { [.please, .thankYou, .swear, .ball, .profile].contains($0.scene) }
            .map(\.text) == [
                "You said it 212 times", "You said it 9 times", "You said it 86 times", "Your agents call you the",
                "They said sorry 17 times.",
            ])
        #expect(YearScript.times(1) == "once")
        #expect(YearScript.times(1240) == "1,240 times")
    }

    /// With Reduce Motion the show jumps from one to the next.
    @MainActor @Test func aStillOnlyHasTheSentencesOfItsScene() {
        let show = show(Self.full), script = show.script
        let sentences = YearSentences(show: show, size: CGSize(width: 320, height: 208), scale: 1)
        for still in script.stills {
            sentences.update(to: still, isStill: true)
            let words = script.sentences.filter { $0.start <= still && still < $0.end }
                .reduce(0) { $0 + $1.text.split(separator: " ").count }
            let isProjects = script.scenes.last { $0.start <= still }?.name == .projects
            let shown = sentences.layer.sublayers?.filter { !$0.isHidden }.count
            #expect(shown == words + (isProjects ? Self.full.projects.count : 0), "at \(still)")
        }
    }

    /// 2029 to 2030 changes two digits.
    @Test func onlyALastDigitThatChangesAloneIsSwapped() {
        func swaps(_ year: Int) -> Bool? {
            let facts = YearFacts(
                year: year, tokens: 1, topModel: nil, projects: [], biggestDay: DayKey(year: year, month: 5, day: 1),
                streak: nil, agentsAtOnce: nil, words: [], profile: nil, worth: nil, nextYearIsUntouched: false
            )
            return YearScript(facts, calendar: calendar).scenes.first { $0.name == .newYear }?.swapsLastDigit
        }
        #expect(swaps(2026) == true)
        #expect(swaps(2029) == false)
    }

    @Test func countsUpInEvenSteps() {
        #expect(YearScript.countUp(to: "28.4") == ["5", "10", "15", "20", "25"])
        #expect(YearScript.countUp(to: "4.1") == ["1", "2", "3"])
        #expect(YearScript.countUp(to: "1.2") == ["0.2", "0.4", "0.6", "0.8", "1"])
        #expect(YearScript.countUp(to: "312") == ["100", "200", "300"])
        #expect(YearScript.tokens(4_100_000_000) == ("4.1", "billion tokens"))
        #expect(YearScript.countUp(to: "0").isEmpty)
        let others = (10 ... 9990).map { String(Double($0) / 10) }
            .filter { !(3 ... 5).contains(YearScript.countUp(to: $0).count) }
        #expect(others.isEmpty)
    }

    /// The shader has room for so many, and a value that is not a number
    /// blacks out the screen.
    @Test(arguments: [true, false])
    func everyFrameCanBeDrawn(isFull: Bool) {
        let show = show(isFull ? Self.full : Self.bare)
        for time in stride(from: -0.6, through: show.end, by: 0.04) {
            let frame = show.frame(at: time, pointer: SIMD3(0.2, 0.4, 1))
            #expect(frame.balls.count <= LiquidFrame.maxBalls, "at \(time)")
            #expect(frame.balls.allSatisfy { $0.sum().isFinite }, "at \(time)")
            #expect(frame.arriving.map { ($0.x + $0.y + $0.width + $0.melted).isFinite } ?? true, "at \(time)")
        }
    }

    /// It swells and falls in one motion.
    @Test func theFirstDropNeverJumps() {
        let show = show(Self.full), step = 1.0 / 60
        let bottoms = stride(from: step, to: YearScript.burst, by: step).map { time in
            show.frame(at: time).balls.map { $0.y + $0.z }.max() ?? 0
        }
        let speeds = zip(bottoms.dropFirst(), bottoms).map { ($0 - $1) / step }
        let jolts = zip(speeds.dropFirst(), speeds).map { abs($0 - $1) }
        #expect((speeds.max() ?? 0) < 2.5)
        #expect((jolts.max() ?? 0) < 0.15)
    }

    private func show(_ facts: YearFacts) -> YearShow {
        let script = YearScript(facts, calendar: calendar)
        return YearShow(
            script: script, words: Dictionary(uniqueKeysWithValues: script.words.map { ($0.text, Self.bar) }),
            screen: CGSize(width: 1512, height: 982), notch: CGSize(width: 185, height: 32)
        )
    }

    /// Stands in for every word, which the graphics card would measure.
    private static let bar: LiquidWord = {
        let width = LiquidWord.maskWidth, height = LiquidWord.maskHeight
        return LiquidWord(distances: (0 ..< width * height).map { index in
            let x = abs(Double(index % width) - 512) - 400, y = abs(Double(index / width) - 256) - 60
            return Float(max(x, y) / Double(width))
        })
    }()
}
