import AppKit

/// A word the liquid can turn into, measured on its mask: 1 wide, half as
/// high, with 0 in the middle.
nonisolated struct LiquidWord: Sendable {
    static let maskWidth = 1024
    static let maskHeight = 512
    static let dropCount = 41

    /// Circles that together fill the word, left to right: where the liquid
    /// goes when it melts.
    var drops: [SIMD3<Double>]
    var minX: Double
    var maxX: Double
    var maxY: Double

    /// `distances` holds how far each pixel is from the edge, negative
    /// inside, as a part of the mask's width.
    init(distances: [Float]) {
        let width = Self.maskWidth, height = Self.maskHeight
        var minColumn = width, maxColumn = 0, maxRow = 0
        var candidates: [SIMD3<Double>] = []
        for row in 0 ..< height {
            for column in 0 ..< width {
                let distance = distances[row * width + column]
                guard distance < 0 else { continue }
                minColumn = min(minColumn, column)
                maxColumn = max(maxColumn, column)
                maxRow = row
                if row % 4 == 0, column % 4 == 0, distance < -0.004 {
                    candidates.append(SIMD3(
                        Double(column) / Double(width) - 0.5, (Double(row) / Double(height) - 0.5) / 2,
                        -Double(distance)
                    ))
                }
            }
        }
        minX = Double(minColumn) / Double(width) - 0.5
        maxX = Double(maxColumn) / Double(width) - 0.5
        maxY = (Double(maxRow) / Double(height) - 0.5) / 2
        drops = Self.filling(candidates.sorted { $0.z > $1.z })
    }

    /// The biggest circles first, closer together until there are enough.
    private static func filling(_ candidates: [SIMD3<Double>]) -> [SIMD3<Double>] {
        var chosen: [SIMD3<Double>] = []
        for gap in [1.05, 0.8, 0.6, 0.45] {
            for candidate in candidates where chosen.count < dropCount {
                let isFree = chosen.allSatisfy { other in
                    let x = other.x - candidate.x, y = other.y - candidate.y, room = gap * other.z * 0.98
                    return x * x + y * y > room * room
                }
                if isFree {
                    chosen.append(candidate)
                }
            }
        }
        if chosen.isEmpty {
            chosen = [SIMD3(0, 0, 0.02)]
        }
        return (0 ..< dropCount).map { chosen[$0 % chosen.count] }.sorted { $0.x < $1.x }
    }

    /// White on black. `like` places the word where another one would sit,
    /// so 2026 can turn into 2027 without moving.
    static func mask(_ text: String, like placed: String?) -> [UInt8] {
        let reference = placed ?? text
        let trial = CTLineGetBoundsWithOptions(line(reference, size: 200), .useGlyphPathBounds)
        let size = 200 * min(900 / trial.width, 400 / trial.height)
        let bounds = CTLineGetBoundsWithOptions(line(reference, size: size), .useGlyphPathBounds)
        var pixels = [UInt8](repeating: 0, count: maskWidth * maskHeight)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: maskWidth, height: maskHeight, bitsPerComponent: 8,
                bytesPerRow: maskWidth, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return }
            context.textPosition = CGPoint(
                x: (CGFloat(maskWidth) - bounds.width) / 2 - bounds.minX,
                y: (CGFloat(maskHeight) - bounds.height) / 2 - bounds.minY
            )
            CTLineDraw(line(text, size: size), context)
        }
        return pixels
    }

    /// Numbers sit closer together than letters.
    private static func line(_ text: String, size: CGFloat) -> CTLine {
        let tracking = text.first?.isLetter == true ? -0.015 : text.count > 5 ? -0.02 : -0.03
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.rounded(size: size, weight: .black),
            .kern: size * tracking,
            .foregroundColor: NSColor.white,
        ]))
    }
}

nonisolated extension NSFont {
    static func rounded(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? font
    }
}
