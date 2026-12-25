import AppKit
import Observation

/// Your 2026: asks to play it at the end of the year, plays it over the
/// whole screen and hands back an image. Everything it draws with is made
/// for one showing and let go after it.
@Observable
final class YourYear {
    enum Stage: Equatable {
        case closed
        case asking(YearQuestion, picture: CGImage)
        case playing
        case finished(image: CGImage)
    }

    private struct Showing {
        let year: Int
        let window: YearWindow
        let screenFrame: CGRect
        let picture: CGImage
        let image: CGImage
        /// Fired by hand, so nothing about it is kept.
        var isTest = false
    }

    private static let askedYearKey = "yourYear.askedYear"
    private static let doneYearKey = "yourYear.doneYear"
    private static let plansKey = "yourYear.plans"
    /// How soon to look again when the question has to wait for someone.
    private static let retryDelay: TimeInterval = 60

    private(set) var stage = Stage.closed
    /// Set for a moment after a copy, so the button can say it worked.
    private(set) var copied = false
    /// Drawing failed, which another try would not change.
    private var cannotDraw = !LiquidRenderer.isSupported
    @ObservationIgnored private var showing: Showing?
    @ObservationIgnored private var isPreparing = false
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private var plans: PlanLog
    private let history: UsageHistory
    private let placement: NotchPlacement
    private let defaults: UserDefaults

    init(history: UsageHistory, placement: NotchPlacement, defaults: UserDefaults = .standard) {
        self.history = history
        self.placement = placement
        self.defaults = defaults
        plans = defaults.data(forKey: Self.plansKey)
            .flatMap { try? JSONDecoder().decode(PlanLog.self, from: $0) } ?? PlanLog()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenDidChange), name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    /// The notch stays closed over the show.
    var isPlaying: Bool { stage == .playing }

    /// The question and the image are in the notch, which stays open for them.
    var isInNotch: Bool { stage != .closed && stage != .playing }

    /// The year the historic view has a button for.
    var offeredYear: Int? {
        // Before the first read the other Macs are missing.
        guard !cannotDraw, history.lastIngestAt != nil, let year = YearQuestion.offeredYear(on: history.today),
              YearFacts.days(
                  of: year, ledger: history.ledger(.all), coverageStart: history.coverageStart(.all),
                  today: history.today, calendar: history.calendar
              ) != nil
        else { return nil }
        return year
    }

    // MARK: Asking

    private var memory: YearQuestion.Memory {
        get {
            YearQuestion.Memory(
                askedYear: defaults.integer(forKey: Self.askedYearKey),
                doneYear: defaults.integer(forKey: Self.doneYearKey)
            )
        }
        set {
            defaults.set(newValue.askedYear, forKey: Self.askedYearKey)
            defaults.set(newValue.doneYear, forKey: Self.doneYearKey)
        }
    }

    var nextQuestionAt: Date? {
        cannotDraw
            ? nil
            : YearQuestion.next(after: .now, memory: memory, calendar: history.calendar).map { max($0, retryAt) }
    }

    /// Only for someone who is at the Mac, can see the notch and has
    /// nothing else to look at in it.
    func askIfDue(isNotchBusy: () -> Bool) async {
        guard !cannotDraw, Date.now >= retryAt,
              let question = YearQuestion.due(at: .now, memory: memory, calendar: history.calendar) else { return }
        retryAt = .now.addingTimeInterval(Self.retryDelay)
        guard stage == .closed, !isNotchBusy(), placement.isNotchShown(),
              UserPresence.idleSeconds < Self.retryDelay, history.lastIngestAt != nil
        else { return }
        guard let facts = await facts(question.year) else {
            // On January 1 there can be enough of it.
            remember(question)
            return
        }
        guard await prepare(facts) else { return }
        // Preparing takes long enough for someone to open the notch.
        guard !isNotchBusy() else {
            showing = nil
            return
        }
        ask(question)
        remember(question)
        Analytics.capture(.yourYear(action: question.isLast ? "asked_last" : "asked"))
    }

    private func remember(_ question: YearQuestion) {
        if question.isLast {
            memory.doneYear = question.year
        } else {
            memory.askedYear = question.year
        }
    }

    private func ask(_ question: YearQuestion) {
        guard let showing else { return }
        stage = .asking(question, picture: showing.picture)
        showing.window.light()
    }

    // MARK: Facts

    /// Called with every fetch, so a change of plan is known from the month
    /// it happened.
    func note(_ snapshot: UsageSnapshot, of providerID: String) {
        guard let plan = snapshot.plan else { return }
        if plans.note(plan, of: providerID, on: DayKey(snapshot.fetchedAt, calendar: history.calendar)) {
            defaults.set(try? JSONEncoder().encode(plans), forKey: Self.plansKey)
        }
    }

    private func facts(_ year: Int) async -> YearFacts? {
        await history.catchUp()
        var plans = plans
        for (providerID, logged) in await history.loggedPlans() {
            plans.fill(with: logged, of: providerID, calendar: history.calendar)
        }
        return YearFacts(
            year: year, ledger: history.ledger(.all), thisMac: history.thisMacLedger(.all),
            chats: history.chats, coverageStart: history.coverageStart(.all), plans: plans, today: history.today,
            calendar: history.calendar
        )
    }

    // MARK: Showing

    /// From the historic view, which has no question to answer first.
    func open(_ year: Int) {
        guard stage == .closed else { return }
        Task {
            if let facts = await facts(year), await prepare(facts) {
                play()
            }
        }
    }

    func play() {
        guard let showing, !isPlaying else { return }
        if !showing.isTest {
            memory.doneYear = max(memory.doneYear, showing.year)
        }
        stage = .playing
        Analytics.capture(.yourYear(action: "played"))
        showing.window.play { [weak self] ended in
            guard let self else { return }
            guard ended else { return close() }
            stage = .finished(image: showing.image)
            showing.window.light()
            Analytics.capture(.yourYear(action: "finished"))
        }
    }

    func close() {
        stage = .closed
        copied = false
        showing?.window.fadeOut()
        showing = nil
    }

    /// Reads the words, draws both pictures and makes the window. False
    /// when there is nothing to show.
    private func prepare(_ facts: YearFacts) async -> Bool {
        guard !cannotDraw, !isPreparing, showing == nil else { return false }
        isPreparing = true
        defer { isPreparing = false }
        guard let renderer = await LiquidRenderer() else {
            cannotDraw = true
            return false
        }
        let script = YearScript(facts, calendar: history.calendar)
        await withTaskGroup(of: Void.self) { group in
            for word in script.words {
                group.addTask { await renderer.read(word.text, like: word.like) }
            }
        }
        guard let picture = await YearImage.question(facts, renderer: renderer),
              let image = await YearImage.make(facts, renderer: renderer, calendar: history.calendar)
        else {
            cannotDraw = true
            return false
        }
        // Not before the drawing: a display can come or go during it.
        guard let screen = placement.updateScreen() else { return false }
        let notchSize = NotchWindowController.notchSize(of: screen)
        let show = YearShow(script: script, words: renderer.words, screen: screen.frame.size, notch: notchSize)
        let window = YearWindow(
            show: show, renderer: renderer, screen: screen, notchSize: notchSize,
            hidesInFullScreen: placement.hidesInFullScreen
        )
        showing = Showing(
            year: facts.year, window: window, screenFrame: screen.frame, picture: picture, image: image
        )
        return true
    }

    /// Everything was made for the display the notch was on. The Dock
    /// posts this too, without changing any of it.
    @objc private func screenDidChange() {
        guard let showing, placement.updateScreen()?.frame != showing.screenFrame else { return }
        close()
    }

    // MARK: Image

    private var image: CGImage? {
        if case let .finished(image) = stage { image } else { nil }
    }

    func copy() {
        guard let image else { return }
        ShareRenderer.copy(image)
        copied = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            self?.copied = false
        }
        Analytics.capture(.yourYear(action: "copied"))
    }

    func save() {
        guard let showing, let png = image.flatMap(ShareRenderer.png) else { return }
        ShareRenderer.save(png, fileName: "Notchlet \(showing.year).png", from: nil) {
            Analytics.capture(.yourYear(action: "saved"))
        }
    }

    #if DEBUG
        /// The question with this year so far, or made-up numbers when
        /// there is too little of it.
        func showTestQuestion() {
            Task {
                let facts = await facts(history.today.year) ?? .sample
                guard stage == .closed, await prepare(facts) else { return }
                showing?.isTest = true
                ask(YearQuestion(year: facts.year, isLast: false))
            }
        }
    #endif
}
