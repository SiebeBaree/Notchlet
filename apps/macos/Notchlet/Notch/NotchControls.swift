import SwiftUI

enum NotchPalette {
    /// Attention: a leaked key, a rate-limited provider.
    static let amber = Color(red: 0.85, green: 0.64, blue: 0.26)
    /// The activity graph's blue, for a chosen chip.
    static let blue = ActivityPalette.levels[2]
    static let rule = Color.white.opacity(0.15)

    static func pace(_ verdict: BurnProjection.Verdict?) -> Color {
        switch verdict {
        case .early: Color(red: 1.0, green: 0.42, blue: 0.34)
        case .onPace: Color(red: 1.0, green: 0.84, blue: 0.04)
        case .plenty: Color(red: 0.2, green: 0.84, blue: 0.29)
        case nil: .white
        }
    }
}

struct NotchRule: View {
    var body: some View {
        Rectangle()
            .fill(NotchPalette.rule)
            .frame(height: 1)
    }
}

/// `muted` is the settings list's quieter row.
struct BrandRow: View {
    let name: String
    let logoAssetName: String
    var muted = false

    init(provider: any UsageProvider, muted: Bool = false) {
        self.init(name: provider.name, logoAssetName: provider.logoAssetName, muted: muted)
    }

    init(name: String, logoAssetName: String, muted: Bool = false) {
        self.name = name
        self.logoAssetName = logoAssetName
        self.muted = muted
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(logoAssetName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: muted ? 12 : 13, height: muted ? 12 : 13)
            // A second Claude account's name ("Claude personal") just fits
            // a gauge column once it may shrink a little.
            Text(name)
                .font(.system(size: muted ? 11.5 : 12, weight: muted ? .regular : .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(.white.opacity(muted ? 0.85 : 1))
    }
}

struct UsageRing: View {
    static let timeMarkerDefaultsKey = "showGaugeTimeMarker"

    @AppStorage(UsageRing.timeMarkerDefaultsKey) private var showTimeMarker = false

    let remainingFraction: Double
    var expectedRemainingFraction: Double?
    let color: Color
    let diameter: CGFloat
    /// Off where the gauge is too small to read it and the number sits
    /// beside it instead.
    var showsNumber = true

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.17), lineWidth: diameter / 12)
            Circle()
                .trim(from: 0, to: remainingFraction)
                .stroke(color, style: StrokeStyle(lineWidth: diameter / 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showTimeMarker, let expectedRemainingFraction {
                Capsule()
                    .fill(.white)
                    .background(Capsule().stroke(.black, lineWidth: 2))
                    .frame(width: 3, height: diameter / 12 + 6)
                    .offset(y: -diameter / 2)
                    .rotationEffect(.degrees(expectedRemainingFraction * 360))
            }
            if showsNumber {
                VStack(spacing: -2) {
                    Text("\(Int((remainingFraction * 100).rounded()))%")
                        .font(.system(size: diameter * 0.23, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("left")
                        .font(.system(size: diameter * 0.11))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Brightens on hover, or stays bright while it is the active choice.
struct HoverTextButton: View {
    let title: String
    var isActive = false
    let action: () -> Void

    @State private var isHovering = false

    init(_ title: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(isActive || isHovering ? 0.85 : 0.45))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// A switch with its label and, when there is more to say, an info icon
/// whose explanation drops in under the row while hovered. Drawn inside
/// the notch rather than as a system tooltip, which is its own window and
/// slow to appear. The tip is always in the tree and only fades: inserting
/// a view rebuilds the hover tracking under the cursor, which ended the
/// hover the moment it began.
struct ToggleRow: View {
    let label: String
    var tip: String?
    let isOn: Binding<Bool>

    @State private var showsTip = false
    @State private var rowHeight: CGFloat = 0

    var body: some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.85))
            if tip != nil {
                Image(systemName: "info.circle")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(showsTip ? 0.85 : 0.4))
                    .frame(width: 14, height: 14)
                    .contentShape(.rect)
                    .onHover { showsTip = $0 }
            }
            Spacer()
            Toggle(label, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0 }
        .overlay(alignment: .topLeading) {
            if let tip {
                Text(tip)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(width: 300, alignment: .leading)
                    .background(Color(white: 0.16), in: .rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.14)))
                    .opacity(showsTip ? 1 : 0)
                    .animation(.easeOut(duration: 0.12), value: showsTip)
                    .allowsHitTesting(false)
                    // An offset rather than an alignment guide: the guide
                    // held for the first row and not the second, which hung
                    // its tip upward over the rows above.
                    .offset(y: rowHeight + 6)
            }
        }
    }
}

/// The one action on an alert. `isMain` is the one to press where there
/// are more.
struct NotchPillButton: View {
    let title: String
    let isMain: Bool
    let action: () -> Void

    @State private var isHovering = false

    init(_ title: String, isMain: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.action = action
    }

    private var isFilled: Bool { isMain || isHovering }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isFilled ? .black : .white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    .white.opacity(isMain && isHovering ? 1 : isFilled ? 0.9 : 0.14), in: .capsule
                )
                .overlay(Capsule().strokeBorder(.white.opacity(isFilled ? 0 : 0.18), lineWidth: 1))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) {
                isHovering = hovering
            }
        }
    }
}

/// A tint keeps its colour at every opacity, for the one icon that has to
/// be noticed.
struct NotchIconButton: View {
    let systemName: String
    var isActive = false
    var tint: Color = .white
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(isActive || isHovering ? 0.85 : tint == .white ? 0.35 : 0.7))
                .frame(width: 18, height: 18)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

struct ScopeChips: View {
    let providers: [any UsageProvider]
    @Binding var scope: UsageHistory.Scope
    var size: CGFloat = 10.5

    var body: some View {
        HStack(spacing: 4) {
            chip("All", scope: .all)
            ForEach(providers, id: \.id) { provider in
                chip(provider.name, scope: .provider(provider.id))
            }
        }
    }

    private func chip(_ title: String, scope: UsageHistory.Scope) -> some View {
        let isOn = self.scope == scope
        return Button {
            withAnimation(.spring(duration: 0.25, bounce: 0.1)) {
                self.scope = scope
            }
        } label: {
            Text(title)
                .font(.system(size: size))
                .foregroundStyle(isOn ? .white : .white.opacity(0.55))
                .padding(.horizontal, size * 0.8)
                .padding(.vertical, size * 0.2)
                .background(isOn ? .white.opacity(0.12) : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
