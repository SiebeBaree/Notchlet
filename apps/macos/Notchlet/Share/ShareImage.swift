import AppKit
import SwiftUI

/// The shared image at 1200 by 675 points. The share view shows it scaled
/// down and `ShareRenderer` draws it at 2x, so there is one layout.
/// `ImageRenderer` has no window behind the view, so nothing here may use a
/// material or a blur.
struct ShareImage: View {
    static let size = CGSize(width: 1200, height: 675)

    let content: ShareContent
    let look: ShareChoices.Look
    let palette: ShareChoices.Palette
    let calendar: Calendar

    var body: some View {
        let style = ShareStyle(look: look, palette: palette)
        ZStack {
            style.background
            switch look {
            case .notch:
                NotchLook(content: content, style: style, calendar: calendar)
            case .poster:
                PosterLook(content: content, style: style, calendar: calendar)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipped()
        .environment(\.colorScheme, style.isDark ? .dark : .light)
    }
}

/// The opened notch hanging from the top edge, with the footer on the
/// background below it.
private struct NotchLook: View {
    let content: ShareContent
    let style: ShareStyle
    let calendar: Calendar

    /// The slab's body, between its ears.
    private static let slabWidth: CGFloat = 960
    private static let padding: CGFloat = 50
    private static let innerWidth = slabWidth - 2 * padding

    var body: some View {
        VStack(spacing: 0) {
            slab
            Spacer(minLength: 0)
            ShareFooter(text: content.footer, ink: style.ink, inkMuted: style.inkMuted)
                .padding(.horizontal, 48)
                .padding(.bottom, 32)
        }
    }

    private var slab: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShareHeader(content: content, text: .white, muted: .white.opacity(0.55), size: 17)
            headline
                .padding(.top, 26)
            block
        }
        .frame(width: Self.innerWidth, alignment: .leading)
        .padding(.horizontal, Self.padding)
        .padding(.top, 30)
        .padding(.bottom, 44)
        .padding(.horizontal, NotchSlab.ear)
        .background {
            NotchSlab()
                .fill(.black)
                .overlay { NotchSlab().stroke(style.slabRim, lineWidth: 1) }
                .shadow(color: style.slabShadow, radius: 24, y: 24)
        }
    }

    private var headline: some View {
        HStack(alignment: .bottom, spacing: 30) {
            VStack(alignment: .leading, spacing: 6) {
                ShareHeadline(text: content.headline ?? "", size: 104)
                Text(content.caption)
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Grid(alignment: .leading, horizontalSpacing: 46, verticalSpacing: 14) {
                ForEach(Array(stride(from: 0, to: content.stats.count, by: 2)), id: \.self) { index in
                    GridRow {
                        ForEach(content.stats[index ..< min(index + 2, content.stats.count)], id: \.label) { stat in
                            ShareStatView(stat: stat, valueSize: 30, labelSize: 14, muted: .white.opacity(0.55))
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var block: some View {
        switch content.chart {
        case let .bars(bars):
            ShareBarsView(bars: bars, style: style, height: 150, text: .white.opacity(0.55))
                .padding(.top, 34)
            modelColumns
        case let .calendar(grid):
            ShareCalendarView(grid: grid, style: style, width: Self.innerWidth, dayHeight: 24, calendar: calendar,
                              text: .white.opacity(0.55))
                .padding(.top, 34)
            modelColumns
        case .none:
            if !content.models.isEmpty {
                modelRows
                    .padding(.top, 34)
            }
        }
    }

    /// Three side by side under a chart.
    @ViewBuilder
    private var modelColumns: some View {
        if !content.models.isEmpty {
            HStack(alignment: .top, spacing: 40) {
                ForEach(content.models) { model in
                    VStack(spacing: 9) {
                        HStack {
                            Text(model.name)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(model.cost ?? model.tokens)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        ShareMeter(share: model.share, fill: style.accent, track: .white.opacity(0.1), height: 8)
                    }
                    .frame(maxWidth: .infinity)
                }
                ForEach(content.models.count ..< 3, id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(.white)
            .monospacedDigit()
            .padding(.top, 26)
        }
    }

    /// Up to five rows when there is no chart: today, or the chart off.
    private var modelRows: some View {
        VStack(spacing: 0) {
            ForEach(content.models) { model in
                HStack(spacing: 24) {
                    Text(model.name)
                        .lineLimit(1)
                        .frame(width: 200, alignment: .leading)
                    ShareMeter(share: model.share, fill: style.accent, track: .white.opacity(0.1), height: 10)
                    Text(model.tokens)
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(width: 80, alignment: .trailing)
                    if let cost = model.cost {
                        Text(cost)
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 90, alignment: .trailing)
                    }
                }
                .frame(height: 46)
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
                }
            }
        }
        .font(.system(size: 16))
        .foregroundStyle(.white)
        .monospacedDigit()
    }
}

/// The notch opened out: flat along the top edge, ears curving into the
/// background on both sides, rounded at the bottom.
private nonisolated struct NotchSlab: Shape {
    static let ear: CGFloat = 22
    static let radius: CGFloat = 46

    func path(in rect: CGRect) -> Path {
        let ear = Self.ear
        let left = rect.minX + ear
        let right = rect.maxX - ear
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.minY + ear), control: CGPoint(x: right, y: rect.minY))
        path.addArc(
            tangent1End: CGPoint(x: right, y: rect.maxY),
            tangent2End: CGPoint(x: left, y: rect.maxY),
            radius: Self.radius
        )
        path.addArc(
            tangent1End: CGPoint(x: left, y: rect.maxY),
            tangent2End: CGPoint(x: left, y: rect.minY),
            radius: Self.radius
        )
        path.addLine(to: CGPoint(x: left, y: rect.minY + ear))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.minY), control: CGPoint(x: left, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// Big type on the background: the number, its stats in a row and the
/// chart. Without a chart the number sits in the middle.
private struct PosterLook: View {
    let content: ShareContent
    let style: ShareStyle
    let calendar: Calendar

    private static let padding: CGFloat = 64
    private static let innerWidth = ShareImage.size.width - 2 * padding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShareHeader(content: content, text: style.ink, muted: style.inkMuted, size: 17)
            Spacer(minLength: 24)
            // Smaller beside a chart, so the chart gets the room.
            ShareHeadline(text: content.headline ?? "", size: content.hasChart ? 144 : 176)
            Text(content.caption)
                .font(.system(size: 22))
                .foregroundStyle(style.inkMuted)
                .lineLimit(1)
                .padding(.top, 4)
            HStack(alignment: .top, spacing: 72) {
                ForEach(content.stats, id: \.label) { stat in
                    ShareStatView(stat: stat, valueSize: 34, labelSize: 15, muted: style.inkMuted)
                }
            }
            .padding(.top, 26)
            switch content.chart {
            case let .bars(bars):
                ShareBarsView(bars: bars, style: style, height: 110, text: style.inkMuted)
                    .padding(.top, 28)
            case let .calendar(grid):
                ShareCalendarView(grid: grid, style: style, width: Self.innerWidth, dayHeight: 20, calendar: calendar,
                                  text: style.inkMuted)
                    .padding(.top, 28)
            case .none:
                EmptyView()
            }
            Spacer(minLength: 24)
            ShareFooter(text: content.footer, ink: style.ink, inkMuted: style.inkMuted)
        }
        .foregroundStyle(style.ink)
        .frame(width: Self.innerWidth, alignment: .leading)
        .padding(.top, 48)
        .padding(.bottom, 34)
    }
}

/// The big number. Its line box is cut down to the digits, since the
/// font's ascent above them would push everything below it down.
private struct ShareHeadline: View {
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .bold))
            .tracking(-size * 0.05)
            .lineLimit(1)
            .fixedSize()
            .padding(.top, -size * 0.2)
    }
}

private struct ShareHeader: View {
    let content: ShareContent
    let text: Color
    let muted: Color
    let size: CGFloat

    var body: some View {
        // Five names leave the period no room on the notch look.
        let showsNames = content.providers.count < 5
        HStack(spacing: 18) {
            ForEach(content.providers, id: \.id) { provider in
                HStack(spacing: 8) {
                    Image(provider.logoAssetName)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                    if showsNames {
                        Text(provider.name)
                            .font(.system(size: size, weight: .semibold))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 20)
            Text(content.period)
                .font(.system(size: size - 2))
                .foregroundStyle(muted)
                .lineLimit(1)
        }
        .foregroundStyle(text)
    }
}

private struct ShareStatView: View {
    let stat: ShareContent.Stat
    let valueSize: CGFloat
    let labelSize: CGFloat
    let muted: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stat.value)
                .font(.system(size: valueSize, weight: .semibold))
                .tracking(-valueSize * 0.02)
                .monospacedDigit()
            Text(stat.label)
                .font(.system(size: labelSize))
                .foregroundStyle(muted)
        }
        .lineLimit(1)
        .fixedSize()
    }
}

private struct ShareMeter: View {
    let share: Double
    let fill: Color
    let track: Color
    let height: CGFloat

    var body: some View {
        Capsule()
            .fill(track)
            .frame(height: height)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(fill)
                        .frame(width: max(height, proxy.size.width * min(max(share, 0), 1)))
                }
            }
            .clipShape(.capsule)
    }
}

/// The app icon and the address on the left, the caveats or the tagline on
/// the right.
private struct ShareFooter: View {
    let text: String
    let ink: Color
    let inkMuted: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            Text("Notchlet")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ink)
            Text("notchlet.com")
                .font(.system(size: 15))
                .foregroundStyle(inkMuted)
            Spacer(minLength: 20)
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(ink.opacity(0.85))
                .lineLimit(1)
        }
        .frame(height: 30)
    }
}

/// One bar per day or week, coloured by quartile so a quiet stretch still
/// reads next to a heavy one.
private struct ShareBarsView: View {
    let bars: ShareContent.Bars
    let style: ShareStyle
    let height: CGFloat
    let text: Color

    var body: some View {
        let spacing: CGFloat = bars.bars.count > 40 ? 4 : bars.bars.count > 14 ? 6 : 16
        VStack(spacing: 8) {
            HStack {
                Text(bars.title)
                Spacer()
                Text(bars.peak)
            }
            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(Array(bars.bars.enumerated()), id: \.offset) { _, bar in
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(bar.level > 0 ? style.level(bar.level) : style.empty)
                        .frame(height: max(2, height * bar.height))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: height, alignment: .bottom)
            HStack {
                Text(bars.labels[0])
                Spacer()
                Text(bars.labels[1])
                Spacer()
                Text(bars.labels[2])
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(text)
        .monospacedDigit()
    }
}

/// A year is one column per week, Monday on top, like a contribution
/// graph. Thirty days read better as a month: a row per week, a column per
/// weekday, the date in each day.
private struct ShareCalendarView: View {
    let grid: ActivityGrid
    let style: ShareStyle
    let width: CGFloat
    /// A row of the month layout.
    let dayHeight: CGFloat
    let calendar: Calendar
    let text: Color

    var body: some View {
        if grid.columnCount > 8 {
            weeks
        } else {
            month
        }
    }

    private var weeks: some View {
        let gap: CGFloat = 4
        let cell = (width - CGFloat(grid.columnCount - 1) * gap) / CGFloat(grid.columnCount)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .leading) {
                ForEach(grid.monthLabels, id: \.column) { label in
                    Text(label.text)
                        .offset(x: CGFloat(label.column) * (cell + gap))
                }
            }
            .frame(width: width, height: 14, alignment: .leading)
            HStack(alignment: .top, spacing: gap) {
                ForEach(0 ..< grid.columnCount, id: \.self) { column in
                    VStack(spacing: gap) {
                        ForEach(0 ..< ActivityGrid.rows, id: \.self) { row in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(fill(grid.cell(atColumn: column, row: row)))
                                .frame(width: cell, height: cell)
                        }
                    }
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(text)
    }

    private var month: some View {
        let gap: CGFloat = 6
        let cellWidth = (width - 6 * gap) / 7
        var symbols = calendar
        symbols.locale = Locale(identifier: "en_US")
        let names = symbols.shortWeekdaySymbols
        let weekdays = (0 ..< 7).map { names[($0 + calendar.firstWeekday - 1) % 7] }
        return VStack(alignment: .leading, spacing: gap) {
            HStack(spacing: gap) {
                ForEach(weekdays, id: \.self) { name in
                    Text(name)
                        .frame(width: cellWidth, alignment: .leading)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(text)
            ForEach(0 ..< grid.columnCount, id: \.self) { week in
                HStack(spacing: gap) {
                    ForEach(0 ..< ActivityGrid.rows, id: \.self) { weekday in
                        let cell = grid.cell(atColumn: week, row: weekday)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(fill(cell))
                            .frame(width: cellWidth, height: dayHeight)
                            .overlay(alignment: .leading) {
                                if let cell, cell.fill != .unknown {
                                    Text("\(cell.day.day)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(style.cellText(cell.fill))
                                        .padding(.leading, 8)
                                }
                            }
                    }
                }
            }
        }
        .monospacedDigit()
    }

    /// Days before the period are left blank, not drawn as quiet.
    private func fill(_ cell: ActivityGrid.Cell?) -> Color {
        switch cell?.fill {
        case nil, .unknown: .clear
        case .empty: style.empty
        case let .level(level): style.level(level)
        }
    }
}

/// The colours one look takes in one palette. The notch look keeps its
/// slab black whatever the palette, so only the background, the footer and
/// the accent change there.
struct ShareStyle {
    let look: ShareChoices.Look
    let palette: ShareChoices.Palette

    /// Text on the background.
    var isDark: Bool {
        palette != .paper
    }

    var ink: Color {
        isDark ? .white : Color(hex: 0x111114)
    }

    var inkMuted: Color {
        ink.opacity(0.55)
    }

    /// Quietest to busiest.
    var levels: [Color] {
        switch (look, palette) {
        case (_, .midnight):
            [Color(hex: 0x2C2A6E), Color(hex: 0x4842AE), Color(hex: 0x7A78F2), Color(hex: 0xB7B9FF)]
        case (.notch, _):
            [Color(hex: 0x123F7A), Color(hex: 0x1F5EAD), Color(hex: 0x3887E6), Color(hex: 0x87B5F0)]
        case (.poster, .blue):
            [Color(hex: 0x1C5C9E), Color(hex: 0x2F86D8), Color(hex: 0x6CC0F2), Color(hex: 0xD6F3FF)]
        case (.poster, .paper):
            [Color(hex: 0xBFDCFF), Color(hex: 0x7DB6FF), Color(hex: 0x2F86F6), Color(hex: 0x0B5ED7)]
        }
    }

    func level(_ level: Int) -> Color {
        levels[min(max(level, 1), levels.count) - 1]
    }

    /// A day with nothing, on whatever the chart sits on.
    var empty: Color {
        look == .poster && palette == .paper ? .black.opacity(0.06) : .white.opacity(0.07)
    }

    /// The date inside a month cell, readable on its fill.
    func cellText(_ fill: ActivityGrid.Fill) -> Color {
        let lightLevels = look == .poster && palette == .paper ? 1 ... 2 : 4 ... 4
        if case let .level(level) = fill, lightLevels.contains(level) {
            return .black.opacity(0.6)
        }
        return look == .poster && palette == .paper && fill == .empty ? .black.opacity(0.45) : .white.opacity(0.75)
    }

    var accent: Color {
        palette == .midnight ? Color(hex: 0x7A78F2) : Color(hex: 0x3887E6)
    }

    var slabShadow: Color {
        switch palette {
        case .blue: Color(hex: 0x043457, opacity: 0.5)
        case .midnight: .black.opacity(0.6)
        case .paper: Color(hex: 0x2B3A55, opacity: 0.25)
        }
    }

    /// Only on midnight, where black meets near-black.
    var slabRim: Color {
        palette == .midnight ? .white.opacity(0.12) : .clear
    }

    @ViewBuilder
    var background: some View {
        let diagonal = ShareImage.size.width * 0.81
        switch (look, palette) {
        case (.notch, .blue):
            LinearGradient(
                colors: [Color(hex: 0x8CEBFF), Color(hex: 0x1FB6E8), Color(hex: 0x0A5A9C)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                stops: [
                    .init(color: .white.opacity(0.4), location: 0),
                    .init(color: .white.opacity(0.06), location: 0.45),
                    .init(color: .white.opacity(0), location: 1),
                ],
                center: UnitPoint(x: 0.25, y: 0),
                startRadius: 0,
                endRadius: diagonal * 0.9
            )
        case (.poster, .blue):
            LinearGradient(colors: [Color(hex: 0x0B3E73), Color(hex: 0x041A31)], startPoint: .top, endPoint: .bottom)
            wash(0x1FB6E8, opacity: 0.45, at: UnitPoint(x: 0.1, y: 0.05), radius: diagonal * 0.65)
            wash(0x8CEBFF, opacity: 0.16, at: UnitPoint(x: 0.95, y: 1), radius: diagonal * 0.55)
        case (_, .midnight):
            Color(hex: 0x08080C)
            wash(0x6A5BFF, opacity: 0.4, at: UnitPoint(x: 0.1, y: 0.05), radius: diagonal * 0.6)
            wash(0x22D3EE, opacity: 0.24, at: UnitPoint(x: 0.95, y: 1), radius: diagonal * 0.55)
        case (_, .paper):
            Color(hex: 0xEEF0F5)
            wash(0x9CD1FF, opacity: 0.9, at: UnitPoint(x: 0.1, y: 0), radius: diagonal * 0.7)
            wash(0xFFC9A8, opacity: 0.9, at: UnitPoint(x: 0.95, y: 1), radius: diagonal * 0.7)
        }
    }

    private func wash(_ hex: UInt, opacity: Double, at center: UnitPoint, radius: CGFloat) -> some View {
        RadialGradient(
            colors: [Color(hex: hex, opacity: opacity), Color(hex: hex, opacity: 0)],
            center: center,
            startRadius: 0,
            endRadius: radius
        )
    }

    /// The share view's swatch for a palette.
    static func swatch(_ palette: ShareChoices.Palette) -> [Color] {
        switch palette {
        case .blue: [Color(hex: 0x8CEBFF), Color(hex: 0x0A5A9C)]
        case .midnight: [Color(hex: 0x3B2F8F), Color(hex: 0x0F2A33)]
        case .paper: [Color(hex: 0xDBEEFF), Color(hex: 0xFFD9C2)]
        }
    }
}

extension Color {
    /// `Color(hex: 0x3887E6)`, sRGB.
    init(hex: UInt, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}
