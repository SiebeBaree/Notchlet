import Foundation
import simd

/// Everything the renderer needs to draw one moment. The screen is 1 high,
/// x is 0 in the middle and y goes down.
nonisolated struct LiquidFrame {
    /// A word somewhere on the screen. `melted` is how much of its edge is
    /// gone, `width` that of its whole mask.
    struct Word {
        var text: String
        var x = 0.0
        var y: Double
        var width: Double
        var melted = 0.0
    }

    /// The light of one firework.
    struct Boom {
        var place: SIMD3<Double>
        var strength: Double
        var color: SIMD3<Double>
    }

    /// From where a spark was to where it is.
    struct Spark {
        var line: SIMD4<Float>
        var color: SIMD3<Float>
        var width: Float
    }

    /// What the light does to the desktop: flooding it past 1 also covers
    /// what the lamps leave open, `desktop` is how bright it stays.
    typealias Light = SIMD2<Double>

    static let maxBalls = 72

    var time = 0.0
    /// The word going and the word coming.
    var leaving: Word?
    var arriving: Word?
    /// x, y and radius.
    var balls: [SIMD3<Double>] = []
    /// How far apart shapes start to melt together.
    var goo = 0.0045
    var wobble = 0.004
    /// Words only melt right of this.
    var split = -99.0
    /// Half its width and its height; zero draws none.
    var notch = SIMD2<Double>.zero
    /// The pointer, and how hard it pushes.
    var poke = SIMD3<Double>.zero
    var material = LiquidMaterial.ink
    /// Shifts the reflections.
    var look = SIMD2<Double>.zero
    /// x, y, age and strength.
    var ripples: [SIMD4<Double>] = []

    var palette = LiquidPalette.hot
    var nextPalette = LiquidPalette.hot
    var seed = 0.0
    var nextSeed = 0.0
    /// The wave that brings the next palette: x, y, radius and softness.
    var wave = SIMD4(0, 0.5, 9, 0.5)
    var waveColor = SIMD3<Double>.zero
    var outside = Light(0, 1)
    var inside = Light(0, 1)
    /// The light around the notch: x, y, size and strength.
    var halo = SIMD4<Double>(0, 0, 1, 0)
    /// How much of the system's blur lies over the desktop.
    var blur = 0.0

    var sparksBehind: [Spark] = []
    var sparksInFront: [Spark] = []
    var booms: [Boom] = []
    var glow = 0.16
    var grain = 0.022
}

/// What the liquid is made of.
nonisolated struct LiquidMaterial: Equatable {
    var base: SIMD3<Double>
    /// The reflection seen head-on.
    var mirror: SIMD3<Double>
    var key = SIMD3<Double>(repeating: 1)
    var tint = SIMD3<Double>(repeating: 1)
    var film: Double
    var shadow: Double
    /// How much of the light around it wraps the edge.
    var wrap: Double
    var metal: Double

    static let ink = LiquidMaterial(
        base: [0.002, 0.002, 0.003], mirror: [0.055, 0.055, 0.06], film: 0.5, shadow: 0.5, wrap: 1.5, metal: 0
    )
    static let gold = LiquidMaterial(
        base: [0.03, 0.008, 0], mirror: [1, 0.6, 0.17], key: [1, 0.95, 0.85], tint: [1, 0.45, 0.12],
        film: 0, shadow: 0.7, wrap: 0.4, metal: 1
    )
    static let chrome = LiquidMaterial(
        base: .zero, mirror: [0.86, 0.89, 0.95], tint: [0.55, 0.7, 1], film: 0.16, shadow: 0.55, wrap: 0.7, metal: 0.85
    )

    func mixed(with other: LiquidMaterial, _ amount: Double) -> LiquidMaterial {
        LiquidMaterial(
            base: mix(base, other.base, t: amount), mirror: mix(mirror, other.mirror, t: amount),
            key: mix(key, other.key, t: amount), tint: mix(tint, other.tint, t: amount),
            film: mix(film, other.film, t: amount), shadow: mix(shadow, other.shadow, t: amount),
            wrap: mix(wrap, other.wrap, t: amount), metal: mix(metal, other.metal, t: amount)
        )
    }
}

/// Five lamps, in linear light.
nonisolated struct LiquidPalette: Equatable {
    let lamps: [SIMD3<Double>]

    private init(_ colors: UInt32...) {
        lamps = colors.map(Self.linear)
    }

    static func linear(_ hex: UInt32) -> SIMD3<Double> {
        let channels = SIMD3(Double(hex >> 16 & 255), Double(hex >> 8 & 255), Double(hex & 255)) / 255
        return SIMD3(pow(channels.x, 2.2), pow(channels.y, 2.2), pow(channels.z, 2.2))
    }

    static let hot = LiquidPalette(0xFF3D1F, 0xFF7A00, 0xFF2F7D, 0xFFC145, 0x7A2BFF)
    static let blue = LiquidPalette(0x1F49FF, 0x00A4FF, 0x5A4BFF, 0x2FC4FF, 0xFF5A2D)
    static let lime = LiquidPalette(0xD8FF2E, 0x33E08A, 0x00C2B8, 0xF7FF9C, 0x0A7DFF)
    static let pink = LiquidPalette(0xFF3F9B, 0xFF86C8, 0xFF5A4F, 0xFFC9E4, 0xA45BFF)
    static let red = LiquidPalette(0xFF1A12, 0xFF4A12, 0xFFB300, 0xFF1F55, 0xFF8A5A)
    static let aqua = LiquidPalette(0x00E2C4, 0x4DFFB8, 0x0092FF, 0xC4FFF2, 0x1450FF)
    static let ice = LiquidPalette(0xB9B4FF, 0x8FD0FF, 0xFFC7E8, 0xFFF0CF, 0x6F7BFF)
    static let gold = LiquidPalette(0xFFAE00, 0xFF8A00, 0xFFC400, 0xFFD000, 0xFF4A14)
    static let dark = LiquidPalette(0x3A1204, 0x6A2606, 0x14060F, 0x8A3C08, 0x1A0A22)
    static let night = LiquidPalette(0x060C48, 0x180A58, 0x031C40, 0x340A40, 0x01030F)
    static let violet = LiquidPalette(0x7A2BFF, 0xC03DFF, 0xFF4FB4, 0xB48CFF, 0x2A1FFF)
    static let sweet = LiquidPalette(0xFFB3D1, 0xFF8FB8, 0xFFD9B8, 0xFFF0F5, 0xFF6F9F)
    static let duo = LiquidPalette(0xFF5A2D, 0xFF7A3D, 0x1F6BFF, 0xFFB08A, 0x0A3CFF)
    static let fire = LiquidPalette(0xFF5A00, 0x7A1C00, 0x2A0800, 0xFFA21F, 0x120200)
}
