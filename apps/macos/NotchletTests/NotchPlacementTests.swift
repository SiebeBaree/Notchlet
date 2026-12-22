import AppKit
import Carbon.HIToolbox
@testable import Notchlet
import Testing

struct NotchPlacementTests {
    private let studio = NotchPlacement.Display(id: "studio", name: "Studio Display", hasNotch: false)
    private let builtIn = NotchPlacement.Display(id: "mac", name: "Built-in", hasNotch: true)

    @Test func prefersTheChosenDisplayThenTheOneWithANotch() {
        #expect(NotchPlacement.display(chosen: nil, among: [studio, builtIn]) == builtIn)
        #expect(NotchPlacement.display(chosen: "studio", among: [builtIn, studio]) == studio)
        // Unplugged for now.
        #expect(NotchPlacement.display(chosen: "studio", among: [builtIn]) == builtIn)
        #expect(NotchPlacement.display(chosen: "mac", among: [studio]) == studio)
        #expect(NotchPlacement.display(chosen: "mac", among: []) == nil)
    }

    @Test func aShortcutReadsTheWayMacOSWritesIt() throws {
        let shortcut = try #require(KeyShortcut(
            keyCode: UInt16(kVK_ANSI_N), modifiers: [.command, .option, .capsLock], characters: "n"
        ))
        #expect(shortcut.label == "⌥ ⌘ N")
        #expect(shortcut.carbonModifiers == UInt32(cmdKey | optionKey))
        #expect(KeyShortcut(keyCode: UInt16(kVK_Space), modifiers: .control, characters: " ")?.label == "⌃ Space")
        #expect(try JSONDecoder().decode(KeyShortcut.self, from: JSONEncoder().encode(shortcut)) == shortcut)
    }

    @Test func aKeyThatIsAlsoTypedIsNoShortcut() {
        #expect(KeyShortcut(keyCode: UInt16(kVK_ANSI_N), modifiers: [], characters: "n") == nil)
        #expect(KeyShortcut(keyCode: UInt16(kVK_ANSI_N), modifiers: .shift, characters: "n") == nil)
    }
}
