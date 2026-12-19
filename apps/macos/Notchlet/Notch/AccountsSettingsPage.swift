import AppKit
import SwiftUI

/// A provider with several accounts: one row each, which opens that
/// account's own page, and how to add another.
struct AccountsSettingsPage: View {
    let store: UsageStore
    let kind: String
    let open: (String) -> Void
    let back: () -> Void

    var body: some View {
        let entries = store.entries.filter { $0.provider.kind == kind }
        VStack(alignment: .leading, spacing: 10) {
            HoverTextButton("Back", action: back)
            if let first = entries.first {
                HStack(spacing: 7) {
                    BrandRow(provider: first.provider)
                    Spacer()
                    KindToggle(store: store, kind: kind)
                }
            }
            ForEach(entries) { entry in
                HStack(spacing: 7) {
                    HStack(spacing: 7) {
                        AccountSummary(entry: entry)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.45))
                        Spacer()
                    }
                    .contentShape(.rect)
                    .onTapGesture { open(entry.id) }
                    ProviderToggle(store: store, entry: entry)
                }
            }
            AddAccountSection(kind: kind)
        }
        // Where someone who just signed in to another account looks for it.
        .onAppear { store.rediscover() }
    }
}

/// "work", then who signed in and on which plan, then where it lives.
private struct AccountSummary: View {
    let entry: UsageStore.Entry

    var body: some View {
        let account = entry.provider.account
        let details = [account?.email, entry.snapshot?.plan?.name].compactMap(\.self).joined(separator: " · ")
        VStack(alignment: .leading, spacing: 1) {
            Text(account?.name ?? entry.provider.name)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            if !details.isEmpty {
                Text(details)
                    .foregroundStyle(.white.opacity(0.55))
            }
            if let account {
                Text(account.displayPath)
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .font(.system(size: 10.5))
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

/// Every account of a kind on or off at once. Turning a kind on takes a
/// slot; another account of a kind already on does not.
struct KindToggle: View {
    let store: UsageStore
    let kind: String

    var body: some View {
        let entries = store.entries.filter { $0.provider.kind == kind }
        let isOn = entries.contains { store.isEnabled($0.id) }
        Toggle(kind, isOn: Binding(
            get: { isOn },
            set: { enabled in
                for entry in entries {
                    store.setEnabled(entry.id, enabled)
                }
                Analytics.capture(.settingChanged(key: "provider_\(kind)_enabled", value: String(enabled)))
            }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.mini)
        .disabled(!isOn && !store.canEnable(kind))
    }
}

/// The two lines that set up another account in its own folder. The CLI
/// does the signing in; discovery does the rest.
struct AddAccountSection: View {
    let kind: String

    var body: some View {
        if let commands = UsageCopy.addAccountCommands(kind: kind) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Add an account")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Run this once in Terminal and sign in:")
                CommandRow(command: commands.signIn)
                Text("Then start that account with:")
                CommandRow(command: commands.alias)
                Text("Notchlet finds it by itself.")
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.top, 6)
        }
    }
}

private struct CommandRow: View {
    let command: String

    @State private var copied = false

    var body: some View {
        HStack(spacing: 10) {
            Text(command)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            HoverTextButton(copied ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
            }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
