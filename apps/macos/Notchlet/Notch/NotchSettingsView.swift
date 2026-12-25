import SwiftUI

/// Settings inside the expanded notch. There is no settings window and no
/// menu bar item, so quitting lives here too.
struct NotchSettingsView: View {
    private enum Page: Equatable {
        case main
        case providers
        /// A provider with several accounts.
        case accounts(kind: String)
        case provider(String)
        case alerts
    }

    let store: UsageStore
    let history: UsageHistory
    let updater: UpdateController
    let scanner: SecretScanner
    let alerts: UsageAlerts
    let waits: AgentWaits
    let placement: NotchPlacement
    let shortcut: OpenShortcut
    let year: YourYear
    let editMainView: () -> Void

    /// The keys Analytics, SecretScanner and UsageStore read.
    @AppStorage("analyticsOptOut") private var analyticsOptOut = false
    @AppStorage(SecretScanner.enabledDefaultsKey) private var secretScanEnabled = true
    @AppStorage(UsageStore.intervalDefaultsKey) private var refreshMinutes = 10
    @AppStorage(UsageRing.timeMarkerDefaultsKey) private var showGaugeTimeMarker = false
    @AppStorage(UsageHistory.countsOtherMacsDefaultsKey) private var countsOtherMacs = false
    @State private var autoChecksForUpdates: Bool
    /// Mirrors SMAppService, which the system can overrule.
    @State private var startsAtLogin = LoginItem.isEnabled
    @State private var page: Page = .main
    /// Takes the version label's slot until the pane closes.
    @State private var notice: String?

    init(
        store: UsageStore,
        history: UsageHistory,
        updater: UpdateController,
        scanner: SecretScanner,
        alerts: UsageAlerts,
        waits: AgentWaits,
        placement: NotchPlacement,
        shortcut: OpenShortcut,
        year: YourYear,
        editMainView: @escaping () -> Void
    ) {
        self.store = store
        self.history = history
        self.updater = updater
        self.scanner = scanner
        self.alerts = alerts
        self.waits = waits
        self.placement = placement
        self.shortcut = shortcut
        self.year = year
        self.editMainView = editMainView
        _autoChecksForUpdates = State(initialValue: updater.automaticallyChecksForUpdates)
    }

    var body: some View {
        switch page {
        case .main:
            mainPage
        case .providers:
            providersPage
        case let .accounts(kind):
            AccountsSettingsPage(store: store, kind: kind, open: { show(.provider($0)) }, back: { show(.providers) })
        case let .provider(id):
            ProviderSettingsPage(store: store, providerID: id) { show(page(above: id)) }
        case .alerts:
            AlertSettingsPage(store: store, alerts: alerts) { show(.main) }
        }
    }

    /// An account goes back to its provider's list of accounts.
    private func page(above providerID: String) -> Page {
        guard let kind = store.entries.first(where: { $0.id == providerID })?.provider.kind,
              store.entries.filter({ $0.provider.kind == kind }).count > 1
        else { return .providers }
        return .accounts(kind: kind)
    }

    private func show(_ page: Page) {
        withAnimation(.spring(duration: 0.3, bounce: 0.1)) {
            self.page = page
        }
    }

    /// One row per provider; its accounts are a level down.
    private var providersPage: some View {
        let kinds = store.entries.map(\.provider.kind).reduce(into: [String]()) { kinds, kind in
            if !kinds.contains(kind) {
                kinds.append(kind)
            }
        }
        return VStack(alignment: .leading, spacing: 10) {
            HoverTextButton("Back") { show(.main) }
            ForEach(kinds, id: \.self) { kind in
                let entries = store.entries.filter { $0.provider.kind == kind }
                HStack(spacing: 7) {
                    HStack(spacing: 7) {
                        BrandRow(provider: entries[0].provider, muted: true)
                        if entries.count > 1 {
                            Text("\(entries.count) accounts")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                    }
                    .contentShape(.rect)
                    .onTapGesture { show(entries.count > 1 ? .accounts(kind: kind) : .provider(entries[0].id)) }
                    KindToggle(store: store, kind: kind)
                }
            }
            if store.enabledKinds.count >= UsageStore.maxActiveProviders, kinds.count > store.enabledKinds.count {
                Text("Up to \(UsageStore.maxActiveProviders) at once. Turn one off to add another.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        // Where someone who just signed in to another account looks for it.
        .onAppear { store.rediscover() }
    }

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 10) {
            linkRow("Providers") { show(.providers) }
            linkRow("Main view", action: editMainView)
            linkRow("Alerts") { show(.alerts) }
            ToggleRow(
                label: "Start at login",
                isOn: Binding(
                    get: { startsAtLogin },
                    set: { enabled in
                        startsAtLogin = LoginItem.setEnabled(enabled)
                        Analytics.capture(.settingChanged(key: "start_at_login", value: String(startsAtLogin)))
                    }
                )
            )
            // System Settings owns this too, so re-read rather than trust
            // what the switch was last set to.
            .onAppear { startsAtLogin = LoginItem.isEnabled }
            ToggleRow(
                label: "Share anonymous usage stats",
                isOn: Binding(
                    get: { !analyticsOptOut },
                    set: { Analytics.setEnabled($0) }
                )
            )
            ToggleRow(
                label: "Automatically check for updates",
                isOn: Binding(
                    get: { autoChecksForUpdates },
                    set: { enabled in
                        autoChecksForUpdates = enabled
                        updater.automaticallyChecksForUpdates = enabled
                        Analytics.capture(.settingChanged(key: "auto_check_updates", value: String(enabled)))
                    }
                )
            )
            ToggleRow(
                label: "Scan chats for leaked secrets",
                tip: scanner.isAvailable ? Self
                    .secretScanTip(providerNames: scannedProviderNames) : "Needs Apple silicon",
                isOn: Binding(
                    get: { secretScanEnabled && scanner.isAvailable },
                    set: { enabled in
                        secretScanEnabled = enabled
                        scanner.setEnabled(enabled)
                    }
                )
            )
            .disabled(!scanner.isAvailable)
            // A tip drops over the rows below it, so each row with one
            // sits above the next.
            .zIndex(2)
            ToggleRow(
                label: "Show when an agent needs you",
                tip: Self.agentWaitTip,
                isOn: Binding(
                    get: { waits.isEnabled },
                    set: { waits.setEnabled($0) }
                )
            )
            .zIndex(1)
            ToggleRow(
                label: "Show time marker on gauges",
                tip: "Marks how much of your limit would be left with even usage until reset. "
                    + "Halfway through a 5-hour limit, the marker sits at 50%, at the bottom of the gauge.",
                isOn: $showGaugeTimeMarker
            )
            .zIndex(0.5)
            ToggleRow(
                label: "Count my other Macs",
                tip: history.macProblem.map(HistoryCopy.macProblem) ?? Self.otherMacsTip,
                isOn: Binding(
                    get: { countsOtherMacs },
                    set: { history.setCountsOtherMacs($0) }
                )
            )
            .zIndex(0.25)
            ToggleRow(
                label: "Hide in full screen",
                isOn: Binding(
                    get: { placement.hidesInFullScreen },
                    set: { placement.setHidesInFullScreen($0) }
                )
            )
            if placement.displays.count > 1 {
                SegmentedRow(label: "Show on", selection: Binding(
                    get: { placement.current?.id ?? "" },
                    set: { placement.show(on: $0) }
                )) {
                    ForEach(placement.displays) { display in
                        Text(display.name).tag(display.id)
                    }
                }
            }
            SegmentedRow(label: "Refresh every", selection: $refreshMinutes) {
                ForEach(UsageStore.intervalChoicesMinutes, id: \.self) { minutes in
                    Text("\(minutes)m").tag(minutes)
                }
            }
            .onChange(of: refreshMinutes) { _, minutes in
                store.reschedule()
                Analytics.capture(.settingChanged(key: "refresh_interval_minutes", value: String(minutes)))
            }
            ShortcutRow(shortcut: shortcut)

            #if DEBUG
                HStack(spacing: 10) {
                    Text("Fire")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    LazyVGrid(columns: Array(repeating: GridItem(alignment: .leading), count: 3), spacing: 4) {
                        ForEach(DebugTrigger.allCases, id: \.self) { trigger in
                            HoverTextButton(trigger.title) { fire(trigger) }
                        }
                    }
                }
            #endif

            NotchRule()

            // The only way out: the panel never activates, so Cmd+Q never
            // reaches us.
            HStack(spacing: 14) {
                if let version = updater.availableUpdateVersion {
                    Text("Version \(version) available")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white)
                    Spacer()
                    HoverTextButton("Quit") {
                        NSApp.terminate(nil)
                    }
                    Button("Install") {
                        updater.installAvailableUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                } else {
                    Text(notice ?? versionText)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.4))
                    Spacer()
                    HoverTextButton("Quit") {
                        NSApp.terminate(nil)
                    }
                    HoverTextButton("Check for updates") {
                        if DeviceInfo.isDevelopment {
                            notice = "Development builds cannot check for updates"
                        } else {
                            updater.checkForUpdates()
                        }
                    }
                }
            }
        }
    }

    private var versionText: String {
        DeviceInfo.isDevelopment ? "Notchlet Development" : "Notchlet \(DeviceInfo.appVersion)"
    }

    private var scannedProviderNames: [String] {
        store.entries.filter { $0.provider.secrets != nil }.map(\.provider.name)
    }

    static func secretScanTip(providerNames: [String]) -> String {
        let hours = Int(SecretScanSchedule.interval / 3600)
        let cadence = hours == 1 ? "every hour" : "every \(hours) hours"
        let chats = providerNames.isEmpty ? "your chats" : "your \(UsageCopy.list(providerNames)) chats"
        return "Runs betterleaks over \(chats) on this Mac, once the Mac has been idle for two minutes and then "
            + "\(cadence) over what changed. Nothing leaves the Mac."
    }

    static let otherMacsTip = "Turn it on on each Mac. Each writes its daily totals to iCloud Drive and the "
        + "historic view adds them up. Prompts and file names never leave the Mac."

    static let agentWaitTip = "Draws a line around the notch while an agent waits on you. Blue means it is done, "
        + "amber means it is asking something and red means a limit ran out. Hover to see which agent it is and "
        + "click to go there."

    #if DEBUG
        /// Three seconds is time to move the mouse out: a notification
        /// waits for the hover to end, and a wait only outlines a closed
        /// notch.
        private func fire(_ trigger: DebugTrigger) {
            notice = "\(trigger.title) fires in 3s, move the mouse out"
            let targets = DebugTrigger.Targets(
                store: store, scanner: scanner, alerts: alerts, waits: waits, year: year
            )
            Task {
                try? await Task.sleep(for: .seconds(3))
                trigger.fire(targets)
            }
        }
    #endif

    private func linkRow(_ label: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
        .contentShape(.rect)
        .onTapGesture(perform: action)
    }
}

/// Segmented, not a menu: a popup menu is its own window, and the notch
/// reads the cursor moving into it as leaving the panel, which collapses it
/// and drops the settings pane.
private struct SegmentedRow<Value: Hashable, Options: View>: View {
    let label: String
    @Binding var selection: Value
    @ViewBuilder let options: Options

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Picker(label, selection: $selection) { options }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
        }
    }
}

private struct ShortcutRow: View {
    let shortcut: OpenShortcut

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text("Open with a shortcut")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            if shortcut.shortcut != nil, !shortcut.isRecording {
                HoverTextButton("Remove") { shortcut.set(nil) }
            }
            Button(action: shortcut.record) {
                Text(shortcut.isRecording ? "Press the keys" : shortcut.shortcut?.label ?? "Record")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(shortcut.isRecording ? 0.55 : 0.85))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(.white.opacity(isHovering ? 0.2 : 0.12), in: .rect(cornerRadius: 5))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
        }
        .onDisappear(perform: shortcut.stopRecording)
    }
}

/// Locked when the cap is reached.
struct ProviderToggle: View {
    let store: UsageStore
    let entry: UsageStore.Entry

    var body: some View {
        Toggle(entry.provider.name, isOn: Binding(
            get: { store.isEnabled(entry.id) },
            set: { enabled in
                store.setEnabled(entry.id, enabled)
                Analytics.capture(.settingChanged(key: "provider_\(entry.id)_enabled", value: String(enabled)))
            }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .disabled(!store.isEnabled(entry.id) && !store.canEnable(entry.provider.kind))
    }
}
