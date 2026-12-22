import AppKit
import Carbon.HIToolbox
import Observation

/// A key with the modifiers held for it. The label is what was on the key
/// when it was recorded, since a key code alone depends on the layout.
nonisolated struct KeyShortcut: Codable, Equatable {
    let keyCode: UInt16
    let modifiers: UInt
    let key: String

    private static let symbols: [(flag: NSEvent.ModifierFlags, symbol: String, carbon: Int)] = [
        (.control, "⌃", controlKey), (.option, "⌥", optionKey), (.shift, "⇧", shiftKey), (.command, "⌘", cmdKey),
    ]
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    /// Nil for a key that would be missed while typing: one without
    /// command, option or control.
    init?(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String?) {
        guard !modifiers.isDisjoint(with: [.command, .option, .control]),
              let key = Self.names[Int(keyCode)] ?? characters?.uppercased().trimmingCharacters(in: .whitespaces),
              !key.isEmpty
        else { return nil }
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection([.command, .option, .control, .shift]).rawValue
        self.key = key
    }

    private var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }

    var label: String {
        (Self.symbols.filter { flags.contains($0.flag) }.map(\.symbol) + [key]).joined(separator: " ")
    }

    var carbonModifiers: UInt32 {
        UInt32(Self.symbols.filter { flags.contains($0.flag) }.reduce(0) { $0 | $1.carbon })
    }
}

/// Opens the notch from the keyboard. A Carbon hot key, the one kind that
/// needs no permission and never sees what else is typed.
@Observable
final class OpenShortcut {
    private static let defaultsKey = "openShortcut"

    private(set) var shortcut: KeyShortcut?
    private(set) var isRecording = false
    /// The notch is open without the pointer in it, until the shortcut is
    /// pressed again, the pointer comes and goes or a click lands elsewhere.
    private(set) var isHoldingOpen = false
    private let defaults: UserDefaults
    @ObservationIgnored private var hotKey: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var recorder: Any?
    @ObservationIgnored private var clicks: Any?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shortcut = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(KeyShortcut.self, from: $0) }
    }

    func start() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<OpenShortcut>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { shortcut.hold(!shortcut.isHoldingOpen) }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        register(shortcut)
    }

    func hold(_ open: Bool) {
        guard open != isHoldingOpen else { return }
        isHoldingOpen = open
        if let clicks {
            NSEvent.removeMonitor(clicks)
        }
        clicks = open ? NSEvent.addGlobalMonitorForEvents(matching: [
            .leftMouseDown,
            .rightMouseDown,
        ]) { [weak self] _ in
            self?.hold(false)
        } : nil
    }

    // MARK: - Settings

    /// Takes the next key pressed in the notch. Escape keeps what was there.
    func record() {
        guard !isRecording else { return stopRecording() }
        isRecording = true
        // Pressing the current shortcut again has to reach the recorder.
        unregister()
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if Int(event.keyCode) == kVK_Escape {
                stopRecording()
            } else if let shortcut = KeyShortcut(
                keyCode: event.keyCode, modifiers: event.modifierFlags,
                characters: event.characters(byApplyingModifiers: [])
            ) {
                set(shortcut)
            }
            return nil
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        if let recorder {
            NSEvent.removeMonitor(recorder)
        }
        recorder = nil
        register(shortcut)
    }

    /// Keys that macOS refuses change nothing, so recording waits for others.
    func set(_ shortcut: KeyShortcut?) {
        guard register(shortcut) else { return }
        self.shortcut = shortcut
        defaults.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.defaultsKey)
        Analytics.capture(.settingChanged(key: "open_shortcut", value: shortcut == nil ? "off" : "on"))
        stopRecording()
    }

    /// False when macOS refuses the keys.
    @discardableResult
    private func register(_ shortcut: KeyShortcut?) -> Bool {
        unregister()
        guard let shortcut else { return true }
        return RegisterEventHotKey(
            UInt32(shortcut.keyCode), shortcut.carbonModifiers, EventHotKeyID(signature: 0x4E54_4348, id: 1),
            GetApplicationEventTarget(), 0, &hotKey
        ) == noErr
    }

    private func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
        }
        hotKey = nil
    }
}
