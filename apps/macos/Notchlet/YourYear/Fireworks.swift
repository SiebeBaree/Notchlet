import Foundation
import simd

/// The fireworks over the new year.
nonisolated struct Fireworks {
    private enum Kind {
        case shell
        /// Hangs in the air and falls down.
        case willow
        /// A tilted ring with a core.
        case ring
    }

    private struct Burst {
        let start: Double
        let x: Double
        let y: Double
        let size: Double
        let kind: Kind
        let hot: SIMD3<Double>
        let color: SIMD3<Double>
        let isInFront: Bool

        init(
            _ start: Double, _ x: Double, _ y: Double, _ size: Double, _ kind: Kind, _ hot: UInt32, _ color: UInt32,
            isInFront: Bool = false
        ) {
            self.start = start
            self.x = x
            self.y = y
            self.size = size
            self.kind = kind
            self.hot = LiquidPalette.linear(hot)
            self.color = LiquidPalette.linear(color)
            self.isInFront = isInFront
        }
    }

    private static let bursts = [
        Burst(0.75, 0, 0.36, 1.75, .willow, 0xFFF6DC, 0xFFAB2E), Burst(
            1.45,
            -0.56,
            0.27,
            1.25,
            .shell,
            0xD8ECFF,
            0x2F86FF
        ),
        Burst(1.95, 0.55, 0.24, 1.35, .ring, 0xFFE0EF, 0xFF2A80), Burst(
            2.5,
            -0.16,
            0.18,
            1.15,
            .shell,
            0xE2FFF0,
            0x18E6A2
        ),
        Burst(2.95, 0.36, 0.52, 1.5, .shell, 0xFFE9C4, 0xFF6A14, isInFront: true),
        Burst(3.4, -0.62, 0.4, 1.3, .ring, 0xECE2FF, 0x8650FF), Burst(
            3.85,
            0.1,
            0.22,
            1.75,
            .willow,
            0xFFF6DC,
            0xFFB63A
        ),
        Burst(4.4, 0.66, 0.34, 1.25, .shell, 0xD4F6FF, 0x18B4FF),
        Burst(4.7, -0.4, 0.55, 1.35, .shell, 0xFFDFE8, 0xFF3464, isInFront: true),
        Burst(5.15, 0.3, 0.2, 1.25, .ring, 0xE2FFF0, 0x2CF08C), Burst(
            5.45,
            -0.6,
            0.22,
            1.5,
            .willow,
            0xFFF6DC,
            0xFF9A2A
        ),
        Burst(5.8, 0, 0.3, 1.9, .shell, 0xFFFFFF, 0xFFD27A), Burst(6, 0.58, 0.26, 1.4, .shell, 0xFFE0EF, 0xFF3A9A),
    ]

    /// When the digit changes.
    let start: Double
    let spread: Double
    let scale: Double

    func isLit(at time: Double) -> Bool {
        time > start + 0.7 && time < start + 8.2
    }

    /// The light each burst throws on everything else.
    func booms(at time: Double) -> [LiquidFrame.Boom] {
        Self.bursts.compactMap { burst in
            let age = time - start - burst.start
            guard age > 0, age < 1.8 else { return nil }
            return LiquidFrame.Boom(
                place: SIMD3(burst.x * spread, burst.y - 0.12, 0.34), strength: exp(-age * 3) * burst.size * 0.62,
                color: mix(burst.hot, burst.color, t: 0.35 + 0.65 * ramp(0, 0.25, age))
            )
        }.suffix(6)
    }

    func sparks(at time: Double, inFront: Bool) -> [LiquidFrame.Spark] {
        guard time > start, time < start + 10 else { return [] }
        var sparks: [LiquidFrame.Spark] = []
        for (index, burst) in Self.bursts.enumerated() where burst.isInFront == inFront {
            let age = time - start - burst.start
            // The first one goes off where the digit changed; the others are shot up.
            if age < 0, age > -0.6, index > 0 {
                rise(burst, number: Double(index), part: 1 + age / 0.6, into: &sparks)
            } else if age >= 0 {
                burn(burst, number: Double(index), age: age, into: &sparks)
            }
        }
        return sparks
    }

    private func rise(_ burst: Burst, number: Double, part: Double, into sparks: inout [LiquidFrame.Spark]) {
        func point(_ part: Double) -> SIMD2<Double> {
            SIMD2(
                burst.x * spread + 0.03 * (1 - part) * sin(part * 7 + number),
                mix(1.06, burst.y, t: 1 - pow(1 - part, 2.2))
            )
        }
        for tail in 0 ..< 5 {
            let tail = Double(tail)
            sparks.append(spark(
                from: point(max(0, part - 0.035 * (tail + 1))), to: point(max(0, part - 0.035 * tail)),
                color: burst.hot * 5 * (1 - tail / 5) * (1 - part * 0.4), width: 0.0026 * (1 - tail / 6)
            ))
        }
    }

    private func burn(_ burst: Burst, number: Double, age: Double, into sparks: inout [LiquidFrame.Spark]) {
        let isWillow = burst.kind == .willow
        let span = isWillow ? 3.4 : 2.3
        guard age <= span else { return }
        let count = isWillow ? 300 : 380, drag = isWillow ? 1.5 : 2.3, weight = isWillow ? 0.16 : 0.1
        let tail = isWillow ? 0.42 : 0.2, segments = isWillow ? 4 : 2
        let heat = exp(-age * 4), color = mix(burst.color, burst.hot, t: heat * 0.9 + 0.08)
        let width = (0.0019 + 0.0017 * heat) * max(0.7, scale) * (isWillow ? 0.85 : 1)
        let origin = SIMD2(burst.x * spread, burst.y)
        func point(_ velocity: SIMD2<Double>, _ age: Double) -> SIMD2<Double> {
            origin + velocity * (1 - exp(-drag * age)) / drag + SIMD2(0, weight * age * age * 0.62)
        }
        for index in 0 ..< count {
            let seed = Double(index), life = span * (0.62 + 0.38 * chance(seed * 5 + number * 31)), part = age / life
            guard part < 1 else { continue }
            let isRing = burst.kind == .ring && index % 4 != 0, isCore = burst.kind == .ring && !isRing
            let angle = seed * 2.39996 + number, out = isRing ? 1 : ((seed + 0.5) / Double(count)).squareRoot()
            let speed = burst.size * (isCore ? 0.35 : 1) * (0.94 + 0.12 * chance(seed + number * 17))
            var velocity = SIMD2(cos(angle), sin(angle) * (isRing ? 0.42 : 1)) * speed * out
            if isRing {
                let turn = SIMD2(cos(number), sin(number) * 0.6)
                velocity = SIMD2(
                    velocity.x * turn.x - velocity.y * turn.y, velocity.x * turn.y + velocity.y * turn.x
                )
            }
            let flicker = part > 0.5 ? (chance(seed * 13 + floor(age * 30)) > 0.45 ? 1.7 : 0.15) : 1
            let fade = pow(1 - part, isWillow ? 1.2 : 1.5) * flicker
            var last = point(velocity, max(0, age - tail))
            for segment in 1 ... segments {
                let along = Double(segment) / Double(segments), next = point(velocity, max(0, age - tail * (1 - along)))
                sparks.append(spark(
                    from: last, to: next, color: color * fade * pow(along, 1.6) * (3.4 + 6.5 * heat),
                    width: width * (0.45 + 0.55 * along)
                ))
                last = next
            }
        }
    }

    private func spark(from: SIMD2<Double>, to: SIMD2<Double>, color: SIMD3<Double>, width: Double)
        -> LiquidFrame.Spark
    {
        LiquidFrame.Spark(
            line: SIMD4<Float>(SIMD4(from.x, from.y, to.x, to.y)), color: SIMD3<Float>(color), width: Float(width)
        )
    }
}
