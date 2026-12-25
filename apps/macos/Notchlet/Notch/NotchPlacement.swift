import AppKit
import Observation

/// Which display the notch is on and whether it stays over full-screen
/// apps, both set in settings.
@Observable
final class NotchPlacement {
    struct Display: Identifiable, Equatable {
        /// Survives a restart and replugging, unlike the display's number.
        let id: String
        let name: String
        let hasNotch: Bool
    }

    private static let displayDefaultsKey = "notchDisplay"
    private static let fullScreenDefaultsKey = "hidesInFullScreen"

    private(set) var displays: [Display] = []
    /// Where someone put it, kept while that display is unplugged.
    private(set) var chosenID: String?
    private(set) var hidesInFullScreen: Bool
    /// The window controller moves the notch here.
    @ObservationIgnored var didChange: () -> Void = {}
    /// False while a full-screen app hides the notch, by the window
    /// controller.
    @ObservationIgnored var isNotchShown: () -> Bool = { true }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        chosenID = defaults.string(forKey: Self.displayDefaultsKey)
        hidesInFullScreen = defaults.bool(forKey: Self.fullScreenDefaultsKey)
    }

    func show(on id: String) {
        chosenID = id
        defaults.set(id, forKey: Self.displayDefaultsKey)
        Analytics.capture(.settingChanged(
            key: "notch_display", value: displays.first { $0.id == id }?.hasNotch == true ? "notch" : "no_notch"
        ))
        didChange()
    }

    func setHidesInFullScreen(_ hides: Bool) {
        hidesInFullScreen = hides
        defaults.set(hides, forKey: Self.fullScreenDefaultsKey)
        Analytics.capture(.settingChanged(key: "hide_in_full_screen", value: String(hides)))
        didChange()
    }

    /// Nil without any display.
    var current: Display? {
        Self.display(chosen: chosenID, among: displays)
    }

    /// The chosen display, else the one with a notch, else the first, which
    /// is the one the menu bar was given in System Settings.
    static func display(chosen: String?, among displays: [Display]) -> Display? {
        displays.first { $0.id == chosen } ?? displays.first(where: \.hasNotch) ?? displays.first
    }

    /// Reads the displays again and gives the one to be on.
    func updateScreen() -> NSScreen? {
        let screens = NSScreen.screens
        let found = screens.map { screen in
            Display(
                id: screen.displayUUID ?? screen.localizedName,
                name: screen.isBuiltIn ? "Built-in" : screen.localizedName, hasNotch: screen.safeAreaInsets.top > 0
            )
        }
        if found != displays {
            displays = found
        }
        return zip(screens, found).first { $0.1 == current }?.0
    }
}

extension NSScreen {
    var displayNumber: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    fileprivate var displayUUID: String? {
        displayNumber.flatMap { CGDisplayCreateUUIDFromDisplayID($0)?.takeRetainedValue() }
            .flatMap { CFUUIDCreateString(nil, $0) as String? }
    }

    fileprivate var isBuiltIn: Bool {
        displayNumber.map { CGDisplayIsBuiltin($0) != 0 } ?? false
    }
}
