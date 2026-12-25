import Foundation

/// The scenes of the show, in order, with the words and sentences in them.
/// A scene the year has nothing for is not in it.
nonisolated struct YearScript {
    enum Name: String {
        case drop, year, count, tokens, model, projects, biggestDay, row, streak
        case paid, atAPIPrices, multiple, lastDay, newYear, zero, thanks, gone
    }

    enum Shape: Equatable {
        /// Hangs from the notch and falls.
        case drop
        case word(String)
        /// A drop per project, sized by its share.
        case projects([YearFacts.Project])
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
        var light = LiquidFrame.Light(1.74, 0.8)
        var splash = 0
        /// The size of the drop that falls out of the notch to set it off.
        var fallingDrop: Double?
        /// Numbers it runs through at the end, faster and faster.
        var race: [String] = []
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

        /// How far the race is, from 0 to 1.
        func raced(at time: Double) -> Double {
            race.isEmpty ? 0 : clamp((time - end) / YearScript.raceLength(race.count) + 1)
        }

        /// The number of the race it is at, or its own word.
        func word(at time: Double) -> String? {
            // One more than there are, so the last one is seen before it melts.
            let passed = min(race.count, Int(Double(race.count + 1) * pow(raced(at: time), 1.6)))
            return passed > 0 ? race[passed - 1] : word
        }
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
        let shown: [(text: String, like: String?)] = scenes.compactMap { scene in
            scene.word.map { ($0, scene.swapsLastDigit ? scenes.first { $0.name == .lastDay }?.word : nil) }
        }
        // The first digit stands still while the ones after it run.
        let raced: [(text: String, like: String?)] = scenes.flatMap(\.race).map { number in
            (number, String(number.prefix(1) + number.dropFirst().map { $0 == "." ? "." : "0" }))
        }
        var seen: Set<String> = []
        return (shown + raced).filter { seen.insert($0.text).inserted }
    }

    init(_ facts: YearFacts, calendar: Calendar) {
        let year = String(facts.year), nextYear = String(facts.year + 1)
        let tokens = Self.tokens(facts.tokens)
        scenes = [Scene(name: .drop, shape: .drop, length: Self.burst, isStop: false)]

        add(Scene(name: .year, shape: .word(year), length: 2.86, change: 1, width: 1.52, y: 0.5, palette: .hot,
                  seed: 0.3, splash: 16))
        let count = Self.countUp(to: tokens.word)
        let countLooks: [(palette: LiquidPalette, seed: Double, width: Double, change: Double)] = [
            (.blue, 1.1, 0.92, 0.62), (.aqua, 4.2, 1.08, 0.52), (.pink, 2.2, 1.26, 0.48),
        ]
        for (index, number) in count.steps.enumerated() {
            let look = countLooks[index], race = index == 2 ? count.race : []
            add(Scene(name: .count, shape: .word(number),
                      length: [0.65, 0.55, 0.5][index] + (race.isEmpty ? 0 : Self.raceLength(race.count)),
                      change: look.change, width: look.width, palette: look.palette, seed: look.seed,
                      splash: 7 + index, fallingDrop: 0.034, race: race, isStop: index == 0))
        }
        add(Scene(name: .tokens, shape: .word(tokens.word), length: 3.2, change: 0.8, width: 1.52, y: 0.43,
                  palette: .blue, seed: 1.1, splash: 10, fallingDrop: 0.034, isStop: count.steps.isEmpty))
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

    /// 1, 2 and 3, then a race through what is left: every number up to 27
    /// before 28.4, and bigger and bigger steps up to 311 before 312. Less
    /// than 4 counts in tenths.
    static func countUp(to word: String) -> (steps: [String], race: [String]) {
        guard let value = Double(word) else { return ([], []) }
        let isTenths = value < 4, last = (isTenths ? Int((value * 10).rounded()) : Int(value)) - 1
        guard last >= 3 else { return ([], []) }
        func text(_ number: Int) -> String {
            isTenths ? "\(number / 10).\(number % 10)" : String(number)
        }
        let count = min(last - 3, 24), skipped = Double(last - 3 - count)
        let race = (0 ..< count).map { index in
            let part = Double(index + 1) / Double(count)
            return text(4 + index + Int(skipped * part * part))
        }
        return ((1 ... 3).map(text), race)
    }

    static func raceLength(_ count: Int) -> Double {
        0.3 + Double(count) / 30
    }

    /// Whole dollars.
    static func dollars(_ amount: Double) -> String {
        "$" + Int(amount.rounded()).formatted(.number.locale(Locale(identifier: "en_US")))
    }
}
