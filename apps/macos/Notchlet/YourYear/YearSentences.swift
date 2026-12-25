import AppKit
import CoreImage

/// The sentences under the liquid and the names on the projects' drops, as
/// layers over it so they stay sharp at the screen's own resolution.
final class YearSentences {
    /// One word, sharp and blurred on top of each other.
    private final class Word {
        let layer = CALayer()
        private let blurred = CALayer()
        private let sharp = CALayer()

        init(_ picture: Picture, scale: CGFloat) {
            layer.bounds.size = picture.size
            layer.isHidden = true
            for (sublayer, image) in [(blurred, picture.blurred), (sharp, picture.sharp)] {
                sublayer.contents = image
                sublayer.contentsScale = scale
                sublayer.frame = layer.bounds
                layer.addSublayer(sublayer)
            }
        }

        /// `clarity` goes from a blur to the word itself.
        func show(at position: CGPoint, scale: CGFloat, opacity: Double, clarity: Double) {
            layer.isHidden = opacity <= 0
            guard opacity > 0 else { return }
            layer.position = position
            layer.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            layer.opacity = Float(opacity)
            sharp.opacity = Float(clarity)
            blurred.opacity = Float(1 - clarity)
        }
    }

    private struct Picture {
        let sharp: CGImage
        let blurred: CGImage
        let size: CGSize
    }

    private struct Sentence {
        let start: Double
        let end: Double
        /// Of one letter's em.
        let em: CGFloat
        /// Each word and its middle when it stands still.
        let words: [(word: Word, middle: CGPoint)]
    }

    private static let space = 0.27
    private static let baseline = 0.8
    private static let lineHeight = 1.24

    let layer = CALayer()
    private let show: YearShow
    private let size: CGSize
    private var sentences: [Sentence] = []
    private var names: [Word] = []

    init(show: YearShow, size: CGSize, scale: CGFloat) {
        self.show = show
        self.size = size
        layer.frame = CGRect(origin: .zero, size: size)
        let context = CIContext()

        for (scene, lines) in Dictionary(grouping: show.script.sentences, by: \.scene) {
            // The lines of a scene share the size of the widest one.
            let widest = lines.map { Self.width($0.text) }.max() ?? 1
            let em = min(0.078 * size.height, 0.88 * size.width / widest)
            for line in lines {
                let top = show.sentenceTop(scene) * size.height + CGFloat(line.row) * em * Self.lineHeight
                let baseline = size.height - top - em * Self.baseline
                var x = (size.width - Self.width(line.text) * em) / 2
                let words = line.text.split(separator: " ").compactMap { text -> (Word, CGPoint)? in
                    let text = String(text), width = Self.wordWidth(text) * em
                    defer { x += width + Self.space * em }
                    guard let picture = Self.picture(
                        text, em: em, color: line.isWhite ? .white : .black, scale: scale, context: context
                    ) else { return nil }
                    let word = Word(picture, scale: scale)
                    layer.addSublayer(word.layer)
                    return (word, CGPoint(x: x + width / 2, y: baseline + Self.rise * em))
                }
                sentences.append(Sentence(start: line.start, end: line.end, em: em, words: words))
            }
        }
        addNames(scale: scale, context: context)
    }

    private func addNames(scale: CGFloat, context: CIContext) {
        guard let scene = show.script.scenes.first(where: { $0.name == .projects }),
              case let .projects(projects) = scene.shape else { return }
        for (project, drop) in zip(projects, show.projectDrops(at: scene.start)) {
            let em = min(drop.z * 0.46, drop.z * 1.5 / Self.wordWidth(project.name)) * size.height
            guard let picture = Self.picture(project.name, em: em, color: .white, scale: scale, context: context)
            else { continue }
            let word = Word(picture, scale: scale)
            layer.addSublayer(word.layer)
            names.append(word)
        }
    }

    /// With Reduce Motion the words are simply there.
    func update(to time: Double, isStill: Bool) {
        for sentence in sentences {
            let isOn = time >= sentence.start && time < sentence.end
            let leaving = isStill ? 0 : ramp(0, 0.26, time - sentence.end)
            for (index, (word, middle)) in sentence.words.enumerated() {
                let part = isStill
                    ? (isOn ? 1 : 0) : clamp((time - sentence.start - Double(index) * 0.075) / 0.62)
                let arrived = 1 - pow(1 - part, 3.2)
                word.show(
                    at: CGPoint(
                        x: middle.x, y: middle.y - ((1 - arrived) * 0.42 - leaving * 0.12) * sentence.em
                    ),
                    scale: 0.94 + 0.06 * arrived, opacity: arrived * (1 - leaving),
                    clarity: arrived * arrived * (1 - leaving)
                )
            }
        }
        guard let scene = show.script.scenes.first(where: { $0.name == .projects }) else { return }
        let opacity = ramp(1.15, 1.65, time - scene.start) * (1 - ramp(0, 0.18, time - scene.end))
        for (name, drop) in zip(names, show.projectDrops(at: time)) {
            name.show(
                at: CGPoint(
                    x: size.width / 2 + drop.x * size.height, y: size.height * (1 - drop.y - drop.z * 0.05)
                ),
                scale: 1, opacity: opacity, clarity: 1
            )
        }
    }

    // MARK: Words

    /// From the baseline to the middle of a small letter.
    private static let rise = 0.26

    private static func line(_ text: String, em: CGFloat, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.rounded(size: em, weight: .bold), .kern: -0.012 * em, .foregroundColor: color,
        ]))
    }

    /// In ems.
    private static func wordWidth(_ text: String) -> Double {
        CTLineGetTypographicBounds(line(text, em: 100, color: .black), nil, nil, nil) / 100
    }

    private static func width(_ text: String) -> Double {
        let words = text.split(separator: " ").map { wordWidth(String($0)) }
        return words.reduce(0, +) + space * Double(words.count - 1)
    }

    /// With room around it for the blur.
    private static func picture(
        _ text: String, em: CGFloat, color: NSColor, scale: CGFloat, context: CIContext
    ) -> Picture? {
        let width = wordWidth(text) * em, room = em * 0.5
        let size = CGSize(width: (width + 2 * room).rounded(.up), height: (em * 2).rounded(.up))
        guard let canvas = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        canvas.scaleBy(x: scale, y: scale)
        canvas.textPosition = CGPoint(x: (size.width - width) / 2, y: size.height / 2 - rise * em)
        CTLineDraw(line(text, em: em, color: color), canvas)
        guard let sharp = canvas.makeImage() else { return nil }
        let image = CIImage(cgImage: sharp)
        let soft = image.applyingGaussianBlur(sigma: 0.1 * em * scale)
        guard let blurred = context.createCGImage(soft, from: image.extent) else { return nil }
        return Picture(sharp: sharp, blurred: blurred, size: size)
    }
}
