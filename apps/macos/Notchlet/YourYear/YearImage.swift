import SwiftUI

/// The image at the end. Amounts and project names stay off it.
struct YearImage: View {
    static let size = CGSize(width: 1200, height: 675)

    let facts: YearFacts
    let liquid: CGImage
    let calendar: Calendar

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: liquid, scale: ShareRenderer.scale)
                .resizable()
            Text(caption)
                .font(font(facts.profile == nil ? 66 : 57))
                .tracking(-0.8)
                .offset(x: 54, y: facts.profile == nil ? 556 : 562)
            VStack(alignment: .leading, spacing: 37) {
                ForEach(stats, id: \.label) { stat in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stat.value).font(font(48)).tracking(-0.6)
                        Text(stat.label).font(font(25.5)).tracking(-0.3)
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: 230, alignment: .leading)
            .offset(x: 938, y: 40)
            Text(verbatim: "notchlet.com")
                .font(font(25.5))
                .tracking(-0.3)
                .offset(x: 938, y: 597)
        }
        .foregroundStyle(facts.profile?.look.isDark == true ? .white : .black)
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// With a profile the liquid is its name, so the tokens are down here.
    private var caption: String {
        let tokens = YearScript.tokens(facts.tokens)
        return "\(facts.profile == nil ? "" : "\(tokens.word) ")\(tokens.unit) in \(facts.year)"
    }

    private var stats: [(value: String, label: String)] {
        [
            facts.topModel.map { ($0, "top model") },
            facts.streak.map { (String($0), "days in a row") },
            (HistoryCopy.shortDay(facts.biggestDay, calendar: calendar), "biggest day"),
            facts.worth.map { ($0.multiple, "what I paid") },
        ].compactMap(\.self)
    }

    private func font(_ size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .rounded)
    }

    static func make(_ facts: YearFacts, renderer: LiquidRenderer, calendar: Calendar) async -> CGImage? {
        let word = facts.profile?.name ?? YearScript.tokens(facts.tokens).word
        guard let measured = renderer.words[word] else { return nil }
        // As big as fits left of the numbers, from the edge the text starts at.
        let height = size.height, left = (54 - size.width / 2) / height
        let width = min(1.78, 1.2 / (measured.maxX - measured.minX))
        var frame = still()
        frame.arriving = LiquidFrame.Word(text: word, x: left - measured.minX * width, y: 0.429, width: width)
        let seed = facts.profile == nil ? 2 : 0.3
        frame.seed = seed
        frame.nextSeed = seed
        if let look = facts.profile?.look {
            frame.palette = look.palette
            frame.nextPalette = look.palette
            frame.material = look.material
        }
        frame.time = 4
        let scale = ShareRenderer.scale
        let liquid = await renderer.image(frame, width: Int(size.width * scale), height: Int(size.height * scale))
        return liquid.flatMap { ShareRenderer.image(YearImage(facts: facts, liquid: $0, calendar: calendar)) }
    }

    /// The year in liquid, for the question.
    static func question(_ facts: YearFacts, renderer: LiquidRenderer) async -> CGImage? {
        var frame = still()
        frame.arriving = LiquidFrame.Word(text: String(facts.year), y: 0.5, width: 1.5)
        frame.balls = [
            SIMD3(0.69, 0.25, 0.045), SIMD3(0.78, 0.345, 0.018), SIMD3(0.6, 0.77, 0.028), SIMD3(-0.7, 0.7, 0.034),
        ]
        frame.seed = 2.15
        frame.nextSeed = 2.15
        frame.time = 2.6
        return await renderer.image(frame, width: 1100, height: 530)
    }

    private static func still() -> LiquidFrame {
        var frame = LiquidFrame()
        frame.goo = 0.006
        frame.look = SIMD2(0.02, 0)
        frame.grain = 0.012
        // Nothing of a desktop to show through.
        frame.outside = LiquidFrame.Light(2, 0)
        frame.inside = frame.outside
        return frame
    }
}
