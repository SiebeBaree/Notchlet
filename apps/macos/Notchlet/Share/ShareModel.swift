import AppKit
import SwiftUI

/// The share view's state: the choices (remembered across opens), the
/// image they produce, and what Copy, Save, Share and a drag do with it.
@Observable
final class ShareModel {
    private static let choicesKey = "share.choices"

    let history: UsageHistory
    /// For the plans behind the live limits.
    private let store: UsageStore
    var scope: UsageHistory.Scope
    var choices: ShareChoices {
        didSet { save() }
    }

    /// Set for a moment after a copy, so the button can say it worked.
    private(set) var copied = false
    private var copiedReset: Task<Void, Never>?
    /// What the share picker pops out of.
    weak var shareAnchor: NSView?

    init(history: UsageHistory, store: UsageStore, scope: UsageHistory.Scope) {
        self.history = history
        self.store = store
        self.scope = scope
        choices = UserDefaults.standard.data(forKey: Self.choicesKey)
            .flatMap { try? JSONDecoder().decode(ShareChoices.self, from: $0) } ?? ShareChoices()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(choices), forKey: Self.choicesKey)
    }

    var providers: [any UsageProvider] {
        history.providersWithHistory
    }

    /// All when the chosen provider no longer has history. Labels and data
    /// both go through this so they never disagree.
    var effectiveScope: UsageHistory.Scope {
        if case let .provider(id) = scope, !providers.contains(where: { $0.id == id }) {
            return .all
        }
        return scope
    }

    private var scopedProviders: [ShareContent.Provider] {
        let all = providers
        let chosen: [any UsageProvider] = if case let .provider(id) = effectiveScope {
            all.filter { $0.id == id }
        } else {
            all
        }
        return chosen.map { ShareContent.Provider(id: $0.id, name: $0.name, logoAssetName: $0.logoAssetName) }
    }

    /// What every provider on the image costs a month, when each has a
    /// plan with a list price.
    private var planPrice: Double? {
        let prices = scopedProviders.compactMap { provider in
            store.entries.first { $0.id == provider.id }?.snapshot?.plan?.monthlyPrice
        }
        guard prices.count == scopedProviders.count, !prices.isEmpty else { return nil }
        return prices.reduce(0, +)
    }

    /// Today and yesterday only arrive with the first read of the logs.
    var isReadingLogs: Bool {
        history.lastIngestAt == nil
    }

    var facts: ShareContent.Facts {
        ShareContent.Facts(
            choices: choices,
            ledger: history.ledger(effectiveScope),
            coverageStart: history.coverageStart(effectiveScope),
            planPrice: planPrice,
            today: history.today,
            calendar: history.calendar
        )
    }

    /// The leads the current period offers, for the picker.
    var leads: [ShareChoices.Lead] {
        choices.leads(hasCost: facts.summary.cost != nil, hasPlanPrice: planPrice != nil)
    }

    var content: ShareContent {
        ShareContent.make(
            choices: choices,
            providers: scopedProviders,
            ledger: history.ledger(effectiveScope),
            coverageStart: history.coverageStart(effectiveScope),
            planPrice: planPrice,
            macs: history.macs(effectiveScope, in: facts.span).count,
            today: history.today,
            calendar: history.calendar
        )
    }

    var canExport: Bool {
        !isReadingLogs && content.hasUsage
    }

    private func image() -> CGImage? {
        ShareRenderer.image(ShareImage(
            content: content, look: choices.look, palette: choices.palette, calendar: history.calendar
        ))
    }

    private var fileName: String {
        ShareRenderer.fileName(today: history.today, calendar: history.calendar)
    }

    func copy() {
        guard canExport, let image = image() else { return }
        ShareRenderer.copy(image)
        copied = true
        copiedReset?.cancel()
        copiedReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.copied = false
        }
        track("copy")
    }

    func save(from window: NSWindow) {
        guard canExport, let png = image().flatMap(ShareRenderer.png) else { return }
        ShareRenderer.save(png, fileName: fileName, from: window) { [weak self] in
            self?.track("save")
        }
    }

    func share() {
        guard canExport, let anchor = shareAnchor, let image = image() else { return }
        let picker = NSSharingServicePicker(items: [NSImage(cgImage: image, size: ShareImage.size)])
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        track("share")
    }

    /// The PNG as a file, so Finder, Messages and Slack all take the drop.
    func dragItem() -> NSItemProvider {
        guard canExport, let png = image().flatMap(ShareRenderer.png) else { return NSItemProvider() }
        let url = FileManager.default.temporaryDirectory.appending(path: fileName)
        guard (try? png.write(to: url)) != nil, let provider = NSItemProvider(contentsOf: url) else {
            return NSItemProvider()
        }
        track("drag")
        return provider
    }

    private func track(_ method: String) {
        let facts = facts
        Analytics.capture(.shareExported(
            method: method,
            theme: "\(choices.look.rawValue)-\(choices.palette.rawValue)",
            period: choices.period.rawValue,
            graph: facts.chart.rawValue,
            cost: facts.lead != .tokens,
            models: choices.showsModels && choices.modelsApply
        ))
    }
}
