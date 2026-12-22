import SwiftUI

/// Picks what the main view shows, in place: the gauges on it above the
/// rule, every other limit below. A click moves one across, a drag sorts.
/// Everything is saved as it happens, so leaving the notch loses nothing.
struct MainViewEditor: View {
    let store: UsageStore
    /// The notch must not close under a drag that strays out of it.
    @Binding var isDragging: Bool
    let done: () -> Void

    private typealias Limit = MainViewLayout.Limit

    private struct Tile: Identifiable {
        let id: MainViewLayout.Limit
        let entry: UsageStore.Entry
        let window: UsageWindow
        let label: TileLabel
    }

    private struct Drag {
        let limit: MainViewLayout.Limit
        /// The order as it would be if the drag ended now.
        var order: [MainViewLayout.Limit]
        /// Where in the tile it was picked up.
        let grip: CGSize
        var location: CGPoint
    }

    private nonisolated static let space = "editor"
    private static let columns = [GridItem(.adaptive(minimum: 70), spacing: 8, alignment: .top)]

    @State private var drag: Drag?
    /// Where every shown tile belongs, whatever is being dragged over it.
    @State private var frames: [MainViewLayout.Limit: CGRect] = [:]

    var body: some View {
        let tiles = allTiles
        let shown = shownLimits
        let hidden = tiles.filter { !shown.contains($0.id) }
        VStack(alignment: .leading, spacing: 12) {
            if shown.isEmpty {
                hint("Click a limit below to add it")
            } else {
                LazyVGrid(columns: Self.columns, spacing: 8) {
                    ForEach(shown.compactMap { limit in tiles.first { $0.id == limit } }) { tile in
                        shownTile(tile)
                    }
                }
            }
            NotchRule()
            if hidden.isEmpty {
                hint("Everything is on the main view")
            } else {
                LazyVGrid(columns: Self.columns, spacing: 8) {
                    ForEach(hidden) { tile in
                        HiddenTile(label: tile.label, remainingFraction: tile.window.remainingFraction) {
                            change { $0.append(tile.id) }
                        }
                        .disabled(shown.count >= MainViewLayout.maxLimits)
                    }
                }
            }
            HStack(spacing: 14) {
                if shown.count >= MainViewLayout.maxLimits {
                    hint("This is the most that fits")
                } else if shown.count > 1 {
                    hint("Drag to reorder")
                }
                Spacer()
                if store.mainView != nil {
                    HoverTextButton("Use default") {
                        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                            store.mainView = nil
                        }
                    }
                }
                NotchPillButton("Done", action: done)
            }
        }
        .coordinateSpace(.named(Self.space))
        .onDisappear {
            isDragging = false
            Analytics.capture(.settingChanged(
                key: "main_view", value: store.mainView == nil ? "default" : "\(shownLimits.count)"
            ))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.55))
    }

    // MARK: - Limits

    /// Every limit of every provider that is on, in settings order.
    private var allTiles: [Tile] {
        let entries = UsagePane.shownEntries(in: store)
        return entries.flatMap { entry in
            let isAccount = entries.filter { $0.provider.kind == entry.provider.kind }.count > 1
            return (entry.snapshot?.windows ?? []).map { window in
                Tile(
                    id: Limit(providerID: entry.id, windowID: window.id), entry: entry, window: window,
                    label: TileLabel(
                        window: window.label, account: isAccount ? entry.accountName : nil,
                        logoAssetName: entry.provider.logoAssetName
                    )
                )
            }
        }
    }

    /// Not through the slots when nothing is picked: those fall back to the
    /// default, and an emptied row has to look empty here.
    private var shownLimits: [MainViewLayout.Limit] {
        if let drag {
            return drag.order
        }
        if store.mainView?.limits.isEmpty == true {
            return []
        }
        return store.mainViewSlots.compactMap { slot in
            slot.windowID.map { Limit(providerID: slot.providerID, windowID: $0) }
        }
    }

    private func change(_ edit: (inout [MainViewLayout.Limit]) -> Void) {
        var limits = shownLimits
        edit(&limits)
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            store.setMainView(limits)
        }
    }

    // MARK: - Dragging

    private func shownTile(_ tile: Tile) -> some View {
        let isDragged = drag?.limit == tile.id
        return ShownTile(label: tile.label, window: tile.window)
            .contentShape(.rect)
            .onTapGesture {
                change { $0.removeAll { $0 == tile.id } }
            }
            .accessibilityLabel("Remove \(tile.entry.provider.name) \(tile.window.label)")
            .accessibilityAddTraits(.isButton)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[tile.id] = $0 }
            .offset(offset(of: tile.id))
            // Its place in the grid jumps as the others make room, and the
            // offset makes up for it in the same frame.
            .transaction { transaction in
                if isDragged {
                    transaction.animation = nil
                }
            }
            .zIndex(isDragged ? 1 : 0)
            .gesture(reorder(tile.id))
    }

    private func offset(of limit: MainViewLayout.Limit) -> CGSize {
        guard let drag, drag.limit == limit, let frame = frames[limit] else { return .zero }
        return CGSize(
            width: drag.location.x - drag.grip.width - frame.minX,
            height: drag.location.y - drag.grip.height - frame.minY
        )
    }

    private func reorder(_ limit: MainViewLayout.Limit) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { move(limit, from: $0.startLocation, to: $0.location) }
            .onEnded { _ in drop() }
    }

    private func move(_ limit: MainViewLayout.Limit, from start: CGPoint, to location: CGPoint) {
        if drag == nil, let frame = frames[limit] {
            isDragging = true
            drag = Drag(
                limit: limit, order: shownLimits,
                grip: CGSize(width: start.x - frame.minX, height: start.y - frame.minY), location: location
            )
        }
        drag?.location = location
        guard let order = drag?.order, let from = order.firstIndex(of: limit),
              let target = order.firstIndex(where: { frames[$0]?.contains(location) == true }), target != from
        else { return }
        withAnimation(.spring(duration: 0.25, bounce: 0.1)) {
            drag?.order.move(fromOffsets: [from], toOffset: target > from ? target + 1 : target)
        }
    }

    private func drop() {
        let order = drag?.order ?? []
        // Reads the slots again, so a limit dropped between another
        // provider's ones is seen to go back beside its own.
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            drag = nil
            store.setMainView(order)
        }
        isDragging = false
    }
}

private struct ShownTile: View {
    let label: TileLabel
    let window: UsageWindow

    @State private var isHovering = false

    var body: some View {
        VStack(spacing: 5) {
            UsageRing(
                remainingFraction: window.remainingFraction,
                color: NotchPalette.pace(BurnProjection.project(window)?.verdict),
                diameter: 50
            )
            label
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .background(Color(white: isHovering ? 0.13 : 0.08), in: .rect(cornerRadius: 10))
        .overlay(alignment: .topLeading) {
            TileBadge(systemName: "minus", color: .white)
                .offset(x: -3, y: -3)
        }
        .onHover { isHovering = $0 }
    }
}

private struct HiddenTile: View {
    let label: TileLabel
    let remainingFraction: Double
    let add: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: add) {
            VStack(spacing: 5) {
                UsageRing(
                    remainingFraction: remainingFraction, color: Color(white: 0.54), diameter: 34, showsNumber: false
                )
                .overlay(alignment: .topLeading) {
                    TileBadge(systemName: "plus", color: NotchPalette.pace(.plenty))
                        .offset(x: -9, y: -4)
                }
                label
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? isHovering ? 1 : 0.75 : 0.35)
        .onHover { isHovering = $0 }
        .accessibilityLabel("Add \(label.account ?? "") \(label.window)")
    }
}

/// The limit, and under it whose it is when a provider has more accounts.
private struct TileLabel: View {
    let window: String
    let account: String?
    let logoAssetName: String

    var body: some View {
        VStack(spacing: 1) {
            HStack(spacing: 4) {
                Image(logoAssetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 10, height: 10)
                Text(window)
                    .font(.system(size: 10.5, weight: .medium))
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            if let account {
                Text(account)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .lineLimit(1)
    }
}

private struct TileBadge: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 16, height: 16)
            .background(color, in: .circle)
    }
}
