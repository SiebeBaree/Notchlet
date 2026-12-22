import Foundation

/// Which limits the main view shows and in what order, once someone
/// changed it. Until then it follows `defaultLimits`.
struct MainViewLayout: Codable, Equatable {
    struct Limit: Codable, Hashable {
        let providerID: String
        let windowID: String
    }

    /// One gauge. A provider that has no numbers yet still takes a place, to
    /// say why.
    struct Slot: Hashable {
        let providerID: String
        let windowID: String?
    }

    struct Provider {
        let id: String
        let kind: String
        let snapshot: UsageSnapshot?
    }

    /// As many gauges as fit side by side in the widest notch.
    static let maxLimits = 8

    var limits: [Limit]
    /// The providers these limits were picked from. One that comes later
    /// joins with its default limit instead of staying hidden.
    var providerIDs: Set<String>

    /// Every limit when there is one provider. With several, the one each
    /// runs out of first.
    static func defaultSlots(of providers: [Provider]) -> [Slot] {
        let isAlone = Set(providers.map(\.kind)).count == 1
        return providers.flatMap { provider -> [Slot] in
            let windows = isAlone
                ? provider.snapshot?.windows ?? []
                : provider.snapshot?.primaryWindow.map { [$0] } ?? []
            return windows.isEmpty
                ? [Slot(providerID: provider.id, windowID: nil)]
                : windows.map { Slot(providerID: provider.id, windowID: $0.id) }
        }
    }

    /// The gauges to draw. The default ones when nothing that was picked is
    /// there, since the main view is never empty.
    static func slots(_ layout: MainViewLayout?, of providers: [Provider]) -> [Slot] {
        let picked = pickedSlots(layout, of: providers)
        return picked.isEmpty ? defaultSlots(of: providers) : picked
    }

    /// What someone picked, a provider's side by side where its first one
    /// is, and nothing once they removed it all. `providers` are the ones
    /// that are on, in settings order.
    static func pickedSlots(_ layout: MainViewLayout?, of providers: [Provider]) -> [Slot] {
        guard let layout else { return defaultSlots(of: providers) }
        var slots: [Slot] = []
        for limit in layout.limits {
            guard let provider = providers.first(where: { $0.id == limit.providerID }) else { continue }
            let windows = provider.snapshot?.windows ?? []
            let slot = Slot(providerID: provider.id, windowID: windows.isEmpty ? nil : limit.windowID)
            if windows.isEmpty || windows.contains(where: { $0.id == limit.windowID }), !slots.contains(slot) {
                slots.append(slot)
            }
        }
        for provider in providers where !slots.contains(where: { $0.providerID == provider.id }) {
            // Hidden on purpose only when none of its limits was picked. A
            // picked one can be gone because the plan changed.
            let isHidden = layout.providerIDs.contains(provider.id)
                && !layout.limits.contains { $0.providerID == provider.id }
            if !isHidden {
                slots.append(Slot(providerID: provider.id, windowID: provider.snapshot?.primaryWindow?.id))
            }
        }
        let kinds = Dictionary(uniqueKeysWithValues: providers.map { ($0.id, $0.kind) })
        return grouped(slots) { kinds[$0.providerID] ?? $0.providerID }
    }

    /// `limits` are what the editor shows after a change. A provider that is
    /// off or has no numbers was not in it, so its picks stay as they were.
    static func edited(_ layout: MainViewLayout?, to limits: [Limit], of providers: [Provider]) -> MainViewLayout {
        let offered = providers.filter { $0.snapshot?.windows.isEmpty == false }.map(\.id)
        let kept = (layout?.limits ?? []).filter { !offered.contains($0.providerID) }
        return MainViewLayout(
            limits: Array((limits + kept).prefix(maxLimits)),
            providerIDs: (layout?.providerIDs ?? []).union(offered)
        )
    }

    /// Keeps the order, with everything of one kind moved up to the first of
    /// that kind.
    static func grouped<Item>(_ items: [Item], by kind: (Item) -> String) -> [Item] {
        var kinds: [String] = []
        for item in items where !kinds.contains(kind(item)) {
            kinds.append(kind(item))
        }
        return kinds.flatMap { name in items.filter { kind($0) == name } }
    }
}

extension UsageStore {
    private var mainViewProviders: [MainViewLayout.Provider] {
        entries.filter { isEnabled($0.id) }.map {
            MainViewLayout.Provider(id: $0.id, kind: $0.provider.kind, snapshot: $0.snapshot)
        }
    }

    var mainViewSlots: [MainViewLayout.Slot] {
        MainViewLayout.slots(mainView, of: mainViewProviders)
    }

    /// Empty once every limit was removed, for the editor to show just that.
    var pickedMainViewSlots: [MainViewLayout.Slot] {
        MainViewLayout.pickedSlots(mainView, of: mainViewProviders)
    }

    var showsDefaultMainView: Bool {
        mainViewSlots == MainViewLayout.defaultSlots(of: mainViewProviders)
    }

    func setMainView(_ limits: [MainViewLayout.Limit]) {
        mainView = MainViewLayout.edited(mainView, to: limits, of: mainViewProviders)
    }
}
