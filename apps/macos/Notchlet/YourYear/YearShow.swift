import CoreGraphics
import Foundation
import simd

/// The show as a function of time, so any moment can be drawn. Sizes are in
/// screen heights, like `LiquidFrame`.
nonisolated struct YearShow {
    private typealias Ball = SIMD3<Double>

    let script: YearScript
    private let words: [String: LiquidWord]
    private let aspect: Double
    private let notch: SIMD2<Double>
    /// Everything shrinks on a narrow screen.
    private let scale: Double
    private let fireworks: Fireworks

    init(script: YearScript, words: [String: LiquidWord], screen: CGSize, notch: CGSize) {
        self.script = script
        self.words = words
        aspect = screen.width / screen.height
        self.notch = SIMD2(Double(notch.width / screen.height) / 2, Double(notch.height / screen.height))
        scale = min(1.12, aspect / 1.6)
        fireworks = Fireworks(
            start: script.start(of: .newYear) ?? .infinity, spread: min(1.1, aspect / 1.6), scale: scale
        )
    }

    var end: Double { script.end }

    /// The top of a scene's sentences.
    func sentenceTop(_ name: YearScript.Name) -> Double {
        guard let scene = script.scenes.first(where: { $0.name == name }) else { return 0.8 }
        guard let word = scene.word.flatMap({ words[$0] }) else { return 0.57 + 0.27 * scale }
        return middle(scene.y) + word.maxY * scene.width * scale + 0.05 * max(0.7, scale)
    }

    /// The drops of the projects, in the script's order.
    func projectDrops(at time: Double) -> [SIMD3<Double>] {
        guard let scene = script.scenes.first(where: { $0.name == .projects }),
              case let .projects(projects) = scene.shape else { return [] }
        return drops(projects, since: time - scene.start, pointer: .zero)
    }

    // MARK: Frame

    /// `pointer` is where it is and how much it counts, from 0 to 1.
    func frame(at time: Double, pointer: SIMD3<Double> = .zero) -> LiquidFrame {
        let index = script.scenes.lastIndex { time >= $0.start } ?? 0
        let scene = script.scenes[index], before = script.scenes[max(index - 1, 0)]
        let age = time - scene.start, change = index == 0 ? 1 : clamp(age / scene.change)

        var frame = LiquidFrame()
        frame.time = time
        frame.notch = notch
        frame.look = SIMD2(
            pointer.x * 0.1 * pointer.z + 0.05 * sin(time * 0.5),
            -(pointer.y - 0.5) * 0.12 * pointer.z + 0.03 * cos(time * 0.4)
        )
        frame.poke = SIMD3(
            pointer.x, pointer.y, 0.022 * pointer.z * ramp(YearScript.burst + 0.3, YearScript.burst + 1, time)
        )

        if case .drop = scene.shape {
            hang(at: time, in: &frame)
        } else if scene.swapsLastDigit {
            swapLastDigit(from: before, to: scene, change: change, age: age, in: &frame)
        } else if change < 1 {
            turn(before, into: scene, index: index, change: change, time: time, pointer: pointer, in: &frame)
        } else {
            settle(scene, time: time, pointer: pointer, in: &frame)
        }
        for scene in script.scenes {
            fall(before: scene, time: time, in: &frame)
            splash(scene, time: time, in: &frame)
        }
        light(scene, from: before, change: change, time: time, in: &frame)

        frame.sparksBehind = fireworks.sparks(at: time, inFront: false)
        frame.sparksInFront = fireworks.sparks(at: time, inFront: true)
        frame.booms = fireworks.booms(at: time)
        if fireworks.isLit(at: time) {
            frame.glow = 0.24
        }
        return frame
    }

    // MARK: Shapes

    private func middle(_ y: Double) -> Double {
        scale < 0.8 ? (0.44 + y) / 2 : y
    }

    private func place(_ scene: YearScript.Scene, time: Double, melted: Double = 0, grown: Double = 1)
        -> LiquidFrame.Word?
    {
        scene.word(at: time).map { word in
            LiquidFrame.Word(
                text: word, y: middle(scene.y) + 0.004 * sin(time * 1.1), width: width(scene, at: time) * grown,
                melted: melted
            )
        }
    }

    /// A race makes it bigger on the way.
    private func width(_ scene: YearScript.Scene, at time: Double) -> Double {
        scene.width * scale * (1 + 0.2 * scene.raced(at: time))
    }

    /// How thick a word is at most, so how much has to melt until it is gone.
    private func depth(_ scene: YearScript.Scene, at time: Double) -> Double {
        (scene.word(at: time).flatMap { words[$0]?.drops.map(\.z).max() } ?? 0) * width(scene, at: time)
    }

    private func settle(
        _ scene: YearScript.Scene, time: Double, pointer: SIMD3<Double>, in frame: inout LiquidFrame
    ) {
        let age = time - scene.start
        switch scene.shape {
        case .word:
            frame.arriving = place(scene, time: time, grown: 1 + 0.012 * age)
        case let .projects(projects):
            frame.balls += drops(projects, since: age, pointer: pointer)
        case let .beads(count):
            frame.balls += beads(count, since: age)
        case .drop, .gone:
            break
        }
    }

    /// Circles that stand in for a scene while it is moving, as many for
    /// every scene.
    private func circles(_ scene: YearScript.Scene, time: Double, pointer: SIMD3<Double>) -> [Ball] {
        let count = LiquidWord.dropCount, age = time - scene.start
        switch scene.shape {
        case .word:
            let width = width(scene, at: time)
            return (scene.word(at: time).flatMap { words[$0]?.drops } ?? []).map { drop in
                Ball(drop.x * width, middle(scene.y) + drop.y * width, drop.z * width)
            }
        case let .projects(projects):
            let drops = drops(projects, since: age, pointer: pointer)
            // More circles for a bigger drop.
            let areas = drops.map { $0.z * $0.z }, total = areas.reduce(0, +)
            let ends = areas.indices.map { areas[...$0].reduce(0, +) / total * Double(count) }
            return (0 ..< count).map { index in
                let drop = drops[ends.firstIndex { Double(index) < $0 } ?? 0]
                let angle = Double(index) * 2.4, away = drop.z * 0.42 * (index % 3 == 0 ? 0.2 : 1)
                return Ball(drop.x + cos(angle) * away, drop.y + sin(angle) * away, drop.z * 0.56)
            }
        case let .beads(days):
            let beads = beads(days, since: age)
            return (0 ..< count).map { index in
                index < beads.count ? beads[index] : Ball(beads[index % beads.count].x, beads[index % beads.count].y, 0)
            }
        case .gone:
            return (0 ..< count).map { Ball((chance(Double($0)) - 0.5) * 0.05, 0.012, 0.012) }
        case .drop:
            let drop = firstDrop(at: time).drop
            return Array(repeating: Ball(drop.x, drop.y, drop.z * 0.9), count: count)
        }
    }

    /// One shape melts into circles, they fly over and become the next.
    private func turn(
        _ before: YearScript.Scene, into scene: YearScript.Scene, index: Int, change: Double, time: Double,
        pointer: SIMD3<Double>, in frame: inout LiquidFrame
    ) {
        let isGone = scene.shape == .gone, isWord = scene.word != nil
        if ramp(0.05, 0.42, change) < 0.84 {
            frame.leaving = place(
                before, time: time, melted: depth(before, at: time) * 1.02 * ramp(0.02, 0.42, change),
                grown: 1 + 0.012 * before.length
            )
        }
        if change > 0.42 {
            // It arrives a little too full and settles.
            let full = 0.007 * sin(.pi * clamp((change - 0.72) / 0.28))
            frame.arriving = place(
                scene, time: time, melted: depth(scene, at: time) * 1.02 * (1 - ramp(0.42, 0.86, change)) - full
            )
        }
        frame.goo = 0.0045 + 0.0085 * pow(sin(.pi * clamp(change * 1.05)), 2)

        let fading = isWord ? ramp(0.8, 0.98, change) : 0
        let appearing = before.word != nil ? ramp(0, 0.16, change) : 1
        let from = circles(before, time: time, pointer: pointer), to = circles(scene, time: time, pointer: pointer)
        for (number, (start, end)) in zip(from, to).enumerated() {
            let number = Double(number)
            let delay = 0.22 * chance(number + Double(index) * 50), part = clamp((change - delay) / 0.7)
            let isLoose = if case .beads = scene.shape { true } else { isGone }
            let moved = isLoose ? ease(part) : mix(ease(part), spring(part * 1.15, damping: 0.62, speed: 8), t: 0.6)
            let way = SIMD2(end.x - start.x, end.y - start.y)
            let swing = sin(.pi * part) * (chance(number * 3 + Double(index)) - 0.5) * (isGone ? 0.25 : 0.55)
            var x = start.x + way.x * moved - way.y * swing
            var y = start.y + way.y * moved + way.x * swing
            if !isGone {
                y += 0.05 * sin(.pi * part) * (chance(number * 9) - 0.3)
            }
            var radius = mix(start.z, end.z, t: moved)
            if case .beads = scene.shape {
                let joined = ramp(0.1, 0.75, part)
                x = mix(start.x + (chance(number) - 0.5) * 0.2 * part, end.x, t: joined)
                y = mix(start.y + 0.12 * part * chance(number * 7), end.y, t: joined)
                radius = mix(start.z, end.z, t: ramp(0.05, 0.55, part))
            } else if !isGone {
                radius = max(radius, 0.55 * max(start.z, end.z) * sin(.pi * part))
            }
            if before.shape == .drop {
                radius = mix(start.z * (1 - 0.45 * ramp(0, 0.25, part)), end.z, t: ramp(0.1, 0.7, part))
            }
            frame.balls.append(Ball(x, y, radius * appearing * (1 - fading) * 0.94))
        }
        if case let .projects(projects) = scene.shape, change > 0.6 {
            frame.balls += drops(projects, since: time - scene.start, pointer: pointer).map { drop in
                Ball(drop.x, drop.y, drop.z * ramp(0.6, 1, change))
            }
        }
    }

    /// The rest of the year stays where it is.
    private func swapLastDigit(
        from before: YearScript.Scene, to scene: YearScript.Scene, change: Double, age: Double,
        in frame: inout LiquidFrame
    ) {
        guard change < 1 else {
            frame.arriving = place(scene, time: frame.time, grown: 1 + 0.002 * age)
            return
        }
        let deep = depth(before, at: frame.time) * 1.05, width = before.width * scale, swell = sin(.pi * change)
        frame.split = 0.213 * width
        if ramp(0, 0.55, change) < 0.9 {
            frame.leaving = place(before, time: frame.time, melted: deep * ramp(0, 0.55, change))
        }
        frame.arriving = place(scene, time: frame.time, melted: deep * (1 - ramp(0.4, 0.92, change)))
        frame.goo = 0.0045 + 0.006 * swell
        for number in 0 ..< 7 {
            let number = Double(number)
            frame.balls.append(Ball(
                0.325 * width + (chance(number) - 0.5) * 0.1 * width * swell,
                middle(scene.y) + (number / 6 - 0.5) * 0.24 * width,
                (0.026 + 0.018 * chance(number * 5)) * width * swell
            ))
        }
    }

    /// The projects' drops, drifting, and stepping aside for the pointer.
    private func drops(_ projects: [YearFacts.Project], since age: Double, pointer: SIMD3<Double>) -> [Ball] {
        let places: [Ball] = switch projects.count {
        case 2: [Ball(-0.26, 0.43, 0.25), Ball(0.33, 0.47, 0.21)]
        case 3: [Ball(-0.33, 0.42, 0.245), Ball(0.19, 0.35, 0.19), Ball(0.46, 0.6, 0.135)]
        default: [Ball(-0.33, 0.42, 0.245), Ball(0.18, 0.33, 0.19), Ball(0.47, 0.585, 0.128), Ball(0.205, 0.655, 0.082)]
        }
        return zip(projects, places).enumerated().map { index, item in
            let (project, place) = item, number = Double(index)
            // Never too small for its name.
            let radius = min(place.z, max(0.245 * project.share.squareRoot(), 0.075)) * scale
            let x = place.x * scale + sin(age * 0.7 + number * 2) * 0.008
            let y = 0.5 + (place.y - 0.5) * scale + cos(age * 0.9 + number * 1.7) * 0.01
            let away = SIMD2(x - pointer.x, y - pointer.y), distance = length(away) + 1e-4
            let push = away / distance * pointer.z * 0.07 * exp(-distance * distance * 9)
            return Ball(x + push.x, y + push.y, radius)
        }
    }

    /// One long curve through the screen, measured, so beads can slide in
    /// along it like a train.
    private static let curve: [(distance: Double, point: SIMD2<Double>, part: Double)] = {
        func point(_ part: Double) -> SIMD2<Double> {
            SIMD2((part - 0.5) * 1.5, 0.475 + 0.25 * sin(part * .pi * 3.2 + 0.5) * (1 - 0.2 * part))
        }
        var last = point(-1.2), distance = 0.0
        return (0 ... 1600).map { index in
            let part = -1.2 + 2.3 * Double(index) / 1600, next = point(part)
            distance += length(next - last)
            last = next
            return (distance, next, part)
        }
    }()

    private static func alongCurve(_ distance: Double) -> SIMD2<Double> {
        var low = 0, high = curve.count - 1
        let distance = min(max(distance, 0), curve[high].distance)
        while high - low > 1 {
            let half = (low + high) / 2
            if curve[half].distance < distance { low = half } else { high = half }
        }
        let gap = curve[high].distance - curve[low].distance
        return mix(curve[low].point, curve[high].point, t: gap > 0 ? (distance - curve[low].distance) / gap : 0)
    }

    /// A short streak keeps its beads together in the middle.
    private func beads(_ days: Int, since age: Double) -> [Ball] {
        let count = min(days, LiquidWord.dropCount)
        let tail = Self.curve.first { $0.part >= 0.01 }?.distance ?? 0
        let head = Self.curve.first { $0.part >= 0.99 }?.distance ?? 1
        let gap = min((head - tail) / Double(count - 1), 0.13), length = gap * Double(count - 1)
        let last = (head + tail + length) / 2
        let front = last - (1 - easeOut((age - 0.3) / 1.7)) * (head - tail) * 1.05
        return (0 ..< count).map { index in
            let point = Self.alongCurve(front - Double(count - 1 - index) * gap)
            return Ball(point.x * scale, 0.5 + (point.y - 0.5) * max(scale, 0.8), gap * 0.43 * scale)
        }
    }

    // MARK: Drops

    private static let letGo = 1.34
    private static let neckCount = 20

    /// The first drop is one motion: it swells out of the notch, sags on a
    /// neck that gets thinner, lets go once and pulls its tail in while it
    /// falls. Nothing appears or disappears on the way, and the speed it
    /// sags with is the speed it starts to fall with.
    private func firstDrop(at time: Double) -> (drop: Ball, neck: [Ball], goo: Double) {
        let letGo = Self.letGo, burst = YearScript.burst, small = min(1, scale * 1.1)
        let full = 0.082 * small, sag = 0.085 * small, edge = notch.y
        let grown = ramp(0, 1.15, time), radius = full * grown, falling = max(0, time - letGo)
        let fallTime = burst - letGo, speed = 4 * sag / letGo
        let hanging = edge - 0.014 + full * mix(-0.25, 0.72, t: grown)
        let released = edge - 0.014 + full * 0.72 + sag
        let y = time < letGo
            ? hanging + sag * pow(clamp(time / letGo), 4)
            : released + speed * falling + (0.5 - released - speed * fallTime) * pow(falling / fallTime, 2)

        let thin = ramp(0.4, 1.12, time)
        let waist = mix(radius * 0.86, 0.015 * small, t: thin) - 0.0145 * small * ramp(1, letGo, time)
        let pulled = 1 - pow(1 - clamp(falling / 0.24), 2)
        let top = mix(edge - 0.004, y - radius * 0.42, t: pulled)
        let tip = mix(waist, radius * 0.3, t: pulled * pulled)
        let neck = (0 ..< Self.neckCount).map { index in
            let part = Double(index) / Double(Self.neckCount)
            let curve = pow(part, mix(1, 2.2, t: thin) * mix(1, 0.6, t: pulled))
            return Ball(0, mix(top, y, t: part), mix(tip, radius * 0.8, t: curve))
        }
        let goo = 0.0045 + 0.0135 * small * ramp(0, 0.4, time) * (1 - ramp(0.5, letGo, time) * 0.72)
            * (1 - ramp(letGo, burst - 0.05, time))
        return (Ball(0, y, radius), neck, goo)
    }

    private func hang(at time: Double, in frame: inout LiquidFrame) {
        frame.wobble = 0.002
        guard time > 0 else { return }
        let first = firstDrop(at: time)
        frame.balls.append(first.drop)
        frame.balls += first.neck
        frame.goo = first.goo
    }

    /// The drop that falls out of the notch and sets a scene off.
    private func fall(before scene: YearScript.Scene, time: Double, in frame: inout LiquidFrame) {
        guard let size = scene.fallingDrop else { return }
        let length = 0.34, age = (time - (scene.start + 0.1 - length)) / length, part = min(1, age)
        guard age > 0, age < 1.4 else { return }
        let y = mix(notch.y - 0.02, middle(scene.y) - 0.06, t: part * part)
        let radius = size * scale * ramp(0, 0.3, age) * (1 - ramp(1, 1.4, age))
        let tail = radius * part * (1 - ramp(0.8, 1.3, age))
        frame.balls += [
            Ball(0, y, radius), Ball(0, y - 1.1 * tail, radius * 0.66), Ball(0, y - 2.1 * tail, radius * 0.32),
        ]
    }

    private func splash(_ scene: YearScript.Scene, time: Double, in frame: inout LiquidFrame) {
        guard scene.splash > 0 else { return }
        let hit = scene.name == .year ? scene.start : scene.start + 0.12
        let age = time - hit, x = scene.swapsLastDigit ? 0.49 * scale : 0, y = middle(scene.y)
        if age > 0.3, age < 2.6 {
            frame.ripples.append(SIMD4(x, y, age - 0.1, scene.fallingDrop.map { $0 > 0.07 } == true ? 0.5 : 0.32))
        }
        guard age > 0, age <= 1.5 else { return }
        for number in 0 ..< scene.splash {
            let number = Double(number), seed = scene.start
            let angle = chance(number + seed) * 2 * .pi, speed = 0.35 + 0.75 * chance(number * 3 + seed)
            let radius = (0.007 + 0.016 * chance(number * 7 + seed)) * (1 - ramp(0.5, 1.4, age))
            let away = speed * (1 - exp(-age * 2.2)) / 2
            frame.balls.append(Ball(
                x + cos(angle) * away * 1.47 * scale, y + sin(angle) * away - 0.1 * age + 0.62 * age * age, radius
            ))
        }
    }

    // MARK: Light

    /// A wave leaves from where the drop landed and brings the next colours.
    private func light(
        _ scene: YearScript.Scene, from before: YearScript.Scene, change: Double, time: Double,
        in frame: inout LiquidFrame
    ) {
        let reach = max(1, aspect / 1.6), untouched = LiquidFrame.Light(0, 1)
        let isFirst = before.shape == .drop
        let age = time - scene.start - (isFirst ? 0 : 0.12)
        frame.palette = before.palette
        frame.nextPalette = scene.palette
        frame.seed = before.seed
        frame.nextSeed = scene.seed
        frame.outside = isFirst ? untouched : before.light
        frame.inside = scene.light
        frame.material = before.material == scene.material
            ? scene.material : before.material.mixed(with: scene.material, ramp(0.15, 0.75, change))
        frame.blur = 1

        switch scene.shape {
        case .drop:
            frame.inside = untouched
            frame.halo = SIMD4(0, 0.03, 0.05 + 0.42 * ramp(0, 1.2, time), 0.85 * ramp(0.05, 1.1, time))
            frame.blur = 0
        case .gone:
            // Back into the notch, and the desktop comes out from behind it.
            let part = ease((time - scene.start - 0.15) / 1.25)
            frame.nextPalette = before.palette
            frame.nextSeed = before.seed
            frame.material = before.material
            frame.outside = untouched
            frame.inside = mix(before.light, LiquidFrame.Light(0.9, 0.8), t: part)
            frame.wave = SIMD4(0, 0.02, mix(1.5 * reach, -0.3, t: part), 0.34)
            frame.waveColor = LiquidPalette.hot.lamps[1] * 0.5 * sin(.pi * part)
            frame.blur = 1 - ramp(0.3, 0.9, part)
        default:
            if scene.swapsLastDigit {
                let part = easeOut((age - 0.08) / 1.3)
                frame.wave = SIMD4(0.49 * scale, 0.45, mix(0, 1.7 * reach, t: part), 0.3)
                frame.waveColor = age > 0.08 ? SIMD3(0.45, 0.6, 1) * pow(1 - part, 1.6) : .zero
                return
            }
            let part = easeOut(age / (isFirst ? 1.5 : 1.15))
            frame.wave = SIMD4(
                0, middle(scene.y), age < 0 ? -1 : mix(0, 1.35 * reach, t: part), mix(0.1, 0.55, t: part)
            )
            let isDark = scene.light.y < 0.5
            frame.waveColor = age > 0
                ? mix(scene.palette.lamps[3], scene.palette.lamps[1], t: 0.4) * (isDark ? 0.55 : 1.5)
                * pow(1 - part, 1.3) : .zero
            if isFirst {
                frame.halo = SIMD4(0, 0.03, 0.47, 0.85 * (1 - ramp(0, 0.7, age)))
                frame.blur = ramp(0, 0.7, age)
            }
        }
    }
}
