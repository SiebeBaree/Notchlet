import SwiftUI

extension AgentWait.Kind {
    /// The row's dot and the line around the closed notch.
    var color: Color {
        switch self {
        case .needsInput: NotchPalette.amber
        case .stopped: NotchPalette.pace(.early)
        case .canGoOn, .finished: Color(nsColor: .systemBlue)
        }
    }
}

/// The agents waiting on someone, above the gauges. Clicking one brings the
/// app it runs in to the front.
struct WaitList: View {
    private static let maxRows = 4

    let waits: AgentWaits
    let store: UsageStore

    var body: some View {
        let listed = AgentWait.listed(waits.waits)
        if !listed.isEmpty {
            // Only exists while the notch is open, like `FetchAge`.
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(listed.prefix(Self.maxRows)) { wait in
                        WaitRow(
                            wait: wait,
                            limit: wait.kind == .stopped
                                ? wait.stoppedBy ?? store.stoppingWindow(of: wait.providerID) : nil,
                            now: context.date
                        ) {
                            waits.open(wait)
                        }
                    }
                    if listed.count > Self.maxRows {
                        Text("\(listed.count - Self.maxRows) more")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.4))
                            .padding(.leading, 15)
                            .padding(.top, 3)
                    }
                }
            }
            NotchRule()
        }
    }
}

private struct WaitRow: View {
    let wait: AgentWait
    let limit: UsageWindow?
    let now: Date
    let open: () -> Void

    @State private var isHovering = false

    var body: some View {
        let hostName = wait.host.flatMap(HostApp.name)
        let showsHost = isHovering && hostName != nil
        Button(action: open) {
            HStack(spacing: 8) {
                Circle()
                    .fill(wait.kind.color)
                    .frame(width: 7, height: 7)
                Text(WaitCopy.title(wait))
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                Text(WaitCopy.detail(wait, limit: limit))
                    .foregroundStyle(.white.opacity(0.55))
                    .layoutPriority(1)
                Spacer(minLength: 8)
                Group {
                    if showsHost, let hostName {
                        HStack(spacing: 4) {
                            Text("Open \(hostName)")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                    } else {
                        Text(WaitCopy.time(wait, limit: limit, now: now))
                            .foregroundStyle(.white.opacity(0.55))
                            .monospacedDigit()
                    }
                }
                .layoutPriority(2)
            }
            .font(.system(size: 11.5))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(showsHost ? .white.opacity(0.1) : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(hostName == nil)
        .onHover { isHovering = $0 }
        // The text lines up with the gauges' edge, the highlight hangs over.
        .padding(.horizontal, -8)
    }
}
