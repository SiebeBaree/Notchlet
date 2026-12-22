import Foundation
@testable import Notchlet
import Testing

struct MainViewLayoutTests {
    private typealias Limit = MainViewLayout.Limit
    private typealias Slot = MainViewLayout.Slot

    private let claude = provider("claude-code", windows: ["session", "weekly", "weekly-fable"])
    private let codex = provider("codex", windows: ["primary", "secondary"])

    private static func provider(
        _ id: String, kind: String? = nil, windows: [String]
    ) -> MainViewLayout.Provider {
        // Shortest first, the order `primaryWindow` goes by.
        let windows = windows.enumerated().map { index, id in
            UsageWindow(id: id, label: id, duration: Double(index + 1) * 3600, usedFraction: 0.5)
        }
        return .init(
            id: id, kind: kind ?? id, snapshot: windows.isEmpty ? nil : UsageSnapshot(windows: windows, fetchedAt: .now)
        )
    }

    private func layout(_ limits: [(String, String)], from providerIDs: Set<String>) -> MainViewLayout {
        MainViewLayout(limits: limits.map { Limit(providerID: $0.0, windowID: $0.1) }, providerIDs: providerIDs)
    }

    private func names(_ slots: [Slot]) -> [String] {
        slots.map { "\($0.providerID)/\($0.windowID ?? "-")" }
    }

    @Test func defaultsToOneLimitEachAndToAllOfALoneProvider() {
        #expect(names(MainViewLayout.slots(nil, of: [claude, codex])) == ["claude-code/session", "codex/primary"])
        #expect(names(MainViewLayout.slots(nil, of: [codex])) == ["codex/primary", "codex/secondary"])
    }

    @Test func keepsThePickedOrderWithAProvidersLimitsSideBySide() {
        let picked = layout(
            [("codex", "secondary"), ("claude-code", "weekly-fable"), ("claude-code", "weekly"), ("codex", "primary")],
            from: ["claude-code", "codex"]
        )
        #expect(names(MainViewLayout.slots(picked, of: [claude, codex])) == [
            "codex/secondary", "codex/primary", "claude-code/weekly-fable", "claude-code/weekly",
        ])
    }

    @Test func accountsOfOneProviderStayTogether() {
        let work = Self.provider("claude-code@work", kind: "claude-code", windows: ["session"])
        let picked = layout(
            [("claude-code", "weekly"), ("codex", "primary"), ("claude-code@work", "session")],
            from: ["claude-code", "claude-code@work", "codex"]
        )
        #expect(names(MainViewLayout.slots(picked, of: [claude, work, codex])) == [
            "claude-code/weekly", "claude-code@work/session", "codex/primary",
        ])
    }

    @Test func aHiddenProviderStaysHiddenAndANewOneJoins() {
        let picked = layout([("claude-code", "weekly")], from: ["claude-code", "codex"])
        let antigravity = Self.provider("antigravity", windows: ["pro"])
        #expect(names(MainViewLayout.slots(picked, of: [claude, codex, antigravity])) == [
            "claude-code/weekly", "antigravity/pro",
        ])
    }

    @Test func aProviderWithoutNumbersKeepsOnePlace() {
        let picked = layout([("claude-code", "session"), ("claude-code", "weekly")], from: ["claude-code"])
        let empty = Self.provider("claude-code", windows: [])
        #expect(names(MainViewLayout.slots(picked, of: [empty])) == ["claude-code/-"])
    }

    @Test func aLimitThePlanNoLongerHasFallsBackToTheProvidersFirst() {
        let picked = layout([("claude-code", "gone"), ("codex", "secondary")], from: ["claude-code", "codex"])
        #expect(names(MainViewLayout.slots(picked, of: [claude, codex])) == [
            "codex/secondary", "claude-code/session",
        ])
    }

    @Test func nothingPickedShowsTheDefault() {
        let picked = layout([], from: ["claude-code", "codex"])
        #expect(MainViewLayout.slots(picked, of: [claude, codex]) == MainViewLayout.defaultSlots(of: [claude, codex]))
        #expect(MainViewLayout.pickedSlots(picked, of: [claude, codex]).isEmpty)
    }

    @Test func anEditKeepsThePicksOfAProviderThatHadNoNumbers() {
        let picked = layout([("codex", "secondary"), ("claude-code", "weekly")], from: ["claude-code", "codex"])
        let signedOut = Self.provider("codex", windows: [])

        let edited = MainViewLayout.edited(
            picked, to: [Limit(providerID: "claude-code", windowID: "session")], of: [claude, signedOut]
        )
        #expect(names(MainViewLayout.slots(edited, of: [claude, codex])) == ["claude-code/session", "codex/secondary"])

        let emptied = MainViewLayout.edited(picked, to: [], of: [claude, signedOut])
        #expect(names(MainViewLayout.pickedSlots(emptied, of: [claude, signedOut])) == ["codex/-"])
    }
}
