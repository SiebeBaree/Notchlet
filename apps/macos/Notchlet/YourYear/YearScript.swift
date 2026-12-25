import Foundation

/// The scenes of the show, in order, with the words and sentences in them.
/// A scene the year has nothing for is not in it.
nonisolated struct YearScript {
    enum Name: String {
        case drop, year, count, tokens, model, projects, biggestDay, row, streak, agents
        case paid, atAPIPrices, multiple, please, thankYou, swear, ball, profile
        case lastDay, newYear, zero, thanks, gone
    }

    enum Shape: Equatable {
        /// Hangs from the notch and falls.
        case drop
        case word(String)
        /// A drop per project, sized by its share.
        case projects([YearFacts.Project])
        /// One drop, to read a name from.
        case ball
        /// A bead per day.
        case beads(Int)
        /// Back into the notch.
        case gone
    }

    struct Scene {
        let name: Name
        let shape: Shape
        /// When it starts to change into this, and how long it lasts.
        var start = 0.0
        let length: Double
        /// How long the change takes.
        var change = 1.25
        var width = 1.4
        var y = 0.46
        var palette = LiquidPalette.hot
        var seed = 0.0
        var material = LiquidMaterial.ink
        var light = YearScript.brightLight
        var splash = 0
        /// The size of the drop that falls out of the notch to set it off.
        var fallingDrop: Double?
        /// Only its last digit changes.
        var swapsLastDigit = false
        /// The arrow keys land on it.
        var isStop = true
        /// The settled moment that stands for it with Reduce Motion, when it
        /// is not the last second.
        var still: Double?

        var word: String? {
            if case let .word(text) = shape { text } else { nil }
        }

        var end: Double { start + length }
    }

    struct Sentence: Equatable {
        let scene: Name
        let text: String
        let start: Double
        let end: Double
        /// Second lines are 1.
        let row: Int
        let isWhite: Bool
    }

    private static let darkLight = LiquidFrame.Light(1.75, 0.3)
    private static let brightLight = LiquidFrame.Light(1.74, 0.8)
    /// When the first drop bursts into the year.
    static let burst = 1.84
    /// Nothing may touch the drop before this.
    static let free = 2.4

    private(set) var scenes: [Scene] = []
    private(set) var sentences: [Sentence] = []

    var end: Double { scenes.last?.end ?? 0 }

    /// Where the arrow keys go.
    var stops: [Double] { scenes.filter(\.isStop).map(\.start) }

    /// One settled moment per scene, for Reduce Motion.
    var stills: [Double] {
        scenes.filter { ![.drop, .count, .row, .lastDay, .gone].contains($0.name) }
            .map { $0.start + ($0.still ?? $0.length - 1) }
    }

    func start(of name: Name) -> Double? {
        scenes.first { $0.name == name }?.start
    }

    /// Each word once, with the one it has to line up with.
    var words: [(text: String, like: String?)] {
        var seen: Set<String> = []
        return scenes.compactMap { scene in
            guard let word = scene.word, seen.insert(word).inserted else { return nil }
            return (word, scene.swapsLastDigit ? scenes.first { $0.name == .lastDay }?.word : nil)
        }
    }

    init(_ facts: YearFacts, calendar: Calendar) {
        let year = String(facts.year), nextYear = String(facts.year + 1)
        let tokens = Self.tokens(facts.tokens)
        scenes = [Scene(name: .drop, shape: .drop, length: Self.burst, isStop: false)]

        add(Scene(name: .year, shape: .word(year), length: 2.86, change: 1, width: 1.52, y: 0.5, palette: .hot,
                  seed: 0.3, splash: 16))
        let counts = Self.countUp(to: tokens.word)
        let palettes = [LiquidPalette.blue, .aqua, .lime, .gold].prefix(max(counts.count - 1, 0)) + [.pink]
        for (index, (count, palette)) in zip(counts, palettes).enumerated() {
            let part = Double(index) / Double(max(counts.count - 1, 1)), length = [0.65, 0.55, 0.5, 0.48, 0.48][index]
            add(Scene(name: .count, shape: .word(count), length: length, change: length - 0.03,
                      width: mix(0.92, 1.26, t: part), palette: palette, seed: 1.1 + 1.7 * Double(index), splash: 6,
                      fallingDrop: 0.034, isStop: index == 0))
        }
        add(Scene(name: .tokens, shape: .word(tokens.word), length: 3.2, change: 0.8, width: 1.52, y: 0.43,
                  palette: .blue, seed: 1.1, splash: 10, fallingDrop: 0.034, isStop: counts.isEmpty))
        say(tokens.unit, after: 0.6, isWhite: true)
        if let model = facts.topModel {
            add(Scene(name: .model, shape: .word(model), length: 3.7, width: 1.6, y: 0.44, palette: .lime, seed: 2.4))
            say("was your top model", after: 1.1)
        }
        if let most = facts.projects.first {
            var dimmed = LiquidMaterial.ink
            dimmed.key *= 0.34
            add(Scene(name: .projects, shape: .projects(facts.projects), length: 4.6, palette: .pink, seed: 0.9,
                      material: dimmed))
            say("You mostly worked on \(most.name)", after: 1.3, isWhite: true)
        }
        add(Scene(name: .biggestDay, shape: .word(HistoryCopy.shortDay(facts.biggestDay, calendar: calendar)),
                  length: 3.9, change: 0.9, width: 1.58, y: 0.44, palette: .red, seed: 3.3, splash: 22,
                  fallingDrop: 0.075))
        say("was your biggest day", after: 0.9, isWhite: true)
        if let streak = facts.streak {
            add(Scene(name: .row, shape: .beads(streak), length: 2.5, change: 1.1, palette: .aqua, seed: 5.1))
            add(Scene(name: .streak, shape: .word(String(streak)), length: 2.9, change: 1, width: 1.5, y: 0.43,
                      palette: .aqua, seed: 5.1, splash: 10, isStop: false))
            say("days in a row", after: 0.8)
        }
        if let agents = facts.agentsAtOnce {
            // A splash for every one of them, as far as there is room.
            add(Scene(name: .agents, shape: .word(String(agents)), length: 3.7, change: 1, width: 1.5, y: 0.43,
                      palette: .violet, seed: 2.2, splash: min(agents, 26), fallingDrop: 0.075))
            say("agents worked for you at once", after: 0.9, isWhite: true)
        }
        if let worth = facts.worth {
            add(Scene(name: .paid, shape: .word(Self.dollars(worth.paid)), length: 3.4, width: 0.86, y: 0.45,
                      palette: .ice, seed: 1.9))
            let month = HistoryCopy.monthName(worth.since, calendar: calendar)
            say("is what you paid \(worth.since.month == 1 ? "in \(year)" : "since \(month)")", after: 1.1)
            add(Scene(name: .atAPIPrices, shape: .word(Self.dollars(worth.atAPIPrices)), length: 4, change: 1.15,
                      width: 1.6, y: 0.43, palette: .dark, seed: 2.4, material: .gold, light: Self.darkLight,
                      splash: 20, fallingDrop: 0.06))
            say("is what the API would have charged", after: 1, isWhite: true)
            add(Scene(name: .multiple, shape: .word(worth.multiple), length: 3.6, change: 0.95, width: 1.42, y: 0.44,
                      palette: .gold, seed: 1.2, splash: 20, fallingDrop: 0.075))
            say("your money's worth", after: 0.9)
        }
        for word in facts.words {
            add(Self.scene(for: word, please: facts.words.first { $0.word == .please }?.count ?? 0))
            say("You said it \(Self.times(word.count))", after: 0.75, isWhite: ChatWord.swears.contains(word.word))
        }
        if let profile = facts.profile {
            add(Scene(name: .ball, shape: .ball, length: 2.9, y: 0.42, palette: .night, seed: 0.9, material: .chrome,
                      light: Self.darkLight))
            say("Your agents call you the", after: 0.8, isWhite: true)
            let look = profile.look, lines = profile.lines
            add(Scene(name: .profile, shape: .word(profile.name), length: lines.count > 1 ? 5.6 : 4.4, change: 0.95,
                      width: look.width, y: 0.41, palette: look.palette, seed: 1.2, material: look.material,
                      light: look.isDark ? Self.darkLight : Self.brightLight, splash: 26, fallingDrop: 0.075))
            for (row, line) in lines.enumerated() {
                say(line, after: 1 + 1.7 * Double(row), row: row, isWhite: look.isDark)
            }
        }
        add(night(.lastDay, year, length: 2.6))
        var turn = night(.newYear, nextYear, length: 7.7)
        turn.change = 0.7
        turn.splash = 12
        turn.swapsLastDigit = facts.year % 10 != 9
        turn.isStop = false
        // While the fireworks still hang there.
        turn.still = 6.35
        add(turn)
        say("Happy new year", after: 0.95, isWhite: true)
        if facts.nextYearIsUntouched {
            var zero = night(.zero, "0", length: 6.3)
            zero.width = 1.1
            zero.y = 0.385
            zero.seed = 2.9
            zero.change = 1.25
            add(zero)
            say("tokens in \(nextYear) so far,", after: 1.1, isWhite: true)
            say("so you better start prompting", after: 2.9, row: 1, isWhite: true)
        }
        add(Scene(name: .thanks, shape: .word("Thanks"), length: 4.4, change: 0.95, width: 1.5, y: 0.43, palette: .hot,
                  seed: 0.3, splash: 20, fallingDrop: 0.075))
        say("for using Notchlet", after: 1.05)
        add(Scene(name: .gone, shape: .gone, length: 1.7, change: 1.2, isStop: false))
    }

    private static func scene(for said: YearFacts.Word, please: Int) -> Scene {
        switch said.word {
        case .please:
            Scene(name: .please, shape: .word("please"), length: 2.7, change: 1, width: 1.5, y: 0.45, palette: .sweet,
                  seed: 0.3)
        case .thanks:
            // Said much less often, it is much smaller.
            Scene(name: .thankYou, shape: .word("thank you"), length: 2.4, change: 0.95,
                  width: said.count * 5 < please ? 0.8 : 1.5, y: 0.45, palette: .ice, seed: 1.9)
        default:
            Scene(name: .swear, shape: .word(said.word.rawValue), length: 2.9, change: 0.8, width: 1.42, y: 0.44,
                  palette: .red, seed: 3.3, splash: 26, fallingDrop: 0.075)
        }
    }

    private func night(_ name: Name, _ word: String, length: Double) -> Scene {
        Scene(name: name, shape: .word(word), length: length, width: 1.52, y: 0.45, palette: .night, seed: 0.4,
              material: .chrome, light: Self.darkLight)
    }

    private mutating func add(_ scene: Scene) {
        var scene = scene
        scene.start = scenes.last?.end ?? 0
        scenes.append(scene)
    }

    private mutating func say(_ text: String, after delay: Double, row: Int = 0, isWhite: Bool = false) {
        guard let scene = scenes.last else { return }
        sentences.append(Sentence(
            scene: scene.name, text: text, start: scene.start + delay, end: scene.end, row: row, isWhite: isWhite
        ))
    }

    /// "4.1" and "billion tokens".
    static func tokens(_ count: Int) -> (word: String, unit: String) {
        let short = HistoryCopy.tokens(count)
        let units: [Character: String] = ["K": "thousand", "M": "million", "B": "billion"]
        guard let last = short.last, let unit = units[last] else { return (short, "tokens") }
        return (String(short.dropLast()), "\(unit) tokens")
    }

    /// Three to five even steps on the way: 5, 10, 15, 20 and 25 before 28.4,
    /// and 1, 2 and 3 before 4.1, because 4 is too close to it.
    static func countUp(to word: String) -> [String] {
        guard let value = Double(word) else { return [] }
        let tenths = Int((value * 10).rounded())
        let steps = [1, 10, 100, 1000, 10000].flatMap { size in [1, 2, 3, 5].map { $0 * size } }
        guard tenths > 3, let step = steps.first(where: { (tenths - 1) / $0 <= 5 }) else { return [] }
        var counts = (1 ... (tenths - 1) / step).map { $0 * step }
        if counts.count > 3, let last = counts.last, (tenths - last) * 4 < step {
            counts.removeLast()
        }
        return counts.map { $0 % 10 == 0 ? String($0 / 10) : "\($0 / 10).\($0 % 10)" }
    }

    /// Whole dollars.
    static func dollars(_ amount: Double) -> String {
        "$" + number(Int(amount.rounded()))
    }

    static func number(_ count: Int) -> String {
        count.formatted(.number.locale(Locale(identifier: "en_US")))
    }

    static func times(_ count: Int) -> String {
        switch count {
        case 1: "once"
        case 2: "twice"
        default: "\(number(count)) times"
        }
    }
}

nonisolated extension YearProfile {
    struct Look {
        let palette: LiquidPalette
        /// Of its name on the screen.
        let width: Double
        var material = LiquidMaterial.ink
        var isDark = false
    }

    /// In the show and on the image.
    var look: Look {
        switch self {
        case .tokenmaxxer: Look(palette: .dark, width: 1.4, material: .gold, isDark: true)
        case .sailor: Look(palette: .aqua, width: 1.55)
        case .nightOwl: Look(palette: .night, width: 1.52, material: .chrome, isDark: true)
        case .twoTimer: Look(palette: .duo, width: 1.44)
        case .saint: Look(palette: .ice, width: 1.42)
        case .freeloader: Look(palette: .lime, width: 1.44)
        case .micromanager: Look(palette: .red, width: 1.38)
        case .novelist: Look(palette: .gold, width: 1.5)
        case .caveman: Look(palette: .fire, width: 1.5, material: .chrome, isDark: true)
        }
    }
}
