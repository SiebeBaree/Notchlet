import SwiftUI

/// One notification at a time; Got it shows the next or hands the notch
/// back to usage.
struct AlertsPane: View {
    let alerts: UsageAlerts
    let store: UsageStore

    var body: some View {
        if let notice = alerts.current, let entry = store.entries.first(where: { $0.id == notice.providerID }) {
            // The live window when the store still has this cycle, so the
            // gauge is current rather than frozen at the moment it fired.
            let window = entry.snapshot?.windows.first { $0.id == notice.window?.id } ?? notice.window
            let copy = UsageAlertCopy(notice, window: window, providerKind: entry.provider.kind)
            VStack(alignment: .leading, spacing: 12) {
                BrandRow(provider: entry.provider)
                HStack(spacing: 16) {
                    if let window, notice.kind.showsGauge {
                        UsageRing(
                            remainingFraction: window.remainingFraction,
                            expectedRemainingFraction: window.expectedRemainingFraction(),
                            color: NotchPalette.pace(verdict(notice, window: window)),
                            diameter: 62
                        )
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(copy.headline)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Group {
                            if let detail = copy.detail {
                                Text(detail)
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            if let cost = copy.cost {
                                Text(cost)
                                    .foregroundStyle(NotchPalette.amber)
                            }
                            if case .mark = notice.kind, let window {
                                let projection = BurnProjection.project(window)
                                if let pace = UsageCopy.paceText(projection: projection, resetsAt: window.resetsAt) {
                                    Text(pace)
                                        .foregroundStyle(NotchPalette.pace(projection?.verdict))
                                }
                            }
                        }
                        .font(.system(size: 10.5))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    // Too long is the one reason to shrink, not a third line.
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    NotchPillButton("Got it") {
                        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
                            alerts.acknowledge()
                        }
                    }
                    .fixedSize()
                }
            }
            // Opens with the panel's own animation, like every other pane;
            // only the swap to the next notice after Got it is a crossfade.
            .id(notice.id)
            .transition(.opacity)
        }
    }

    /// A limit that just came back is good news, though it has no pace yet.
    private func verdict(_ notice: UsageAlertNotice, window: UsageWindow) -> BurnProjection.Verdict? {
        notice.kind.topic == .limitBack ? .plenty : BurnProjection.project(window)?.verdict
    }
}

private extension UsageAlertNotice.Kind {
    /// A reset about to expire is not about how full the limit is.
    var showsGauge: Bool {
        if case .resetExpires = self {
            return false
        }
        return true
    }
}
