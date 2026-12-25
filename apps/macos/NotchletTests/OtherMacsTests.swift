import Foundation
@testable import Notchlet
import Testing

/// Other Macs' rows filed under this Mac's accounts, and the iCloud Drive
/// folder they travel through, faked as a temporary folder.
struct OtherMacsTests {
    private let day = DayKey(year: 2026, month: 12, day: 18)

    private func row(_ provider: String, _ account: String?, model: String = "m", tokens: Int) -> MacFile.Row {
        MacFile.Row(
            day: day, provider: provider, account: account, model: model,
            requests: 1, tokens: TokenCount(input: tokens), reportedCost: nil
        )
    }

    @Test func rowsGoToTheAccountWithTheSameLogin() {
        let providers = [
            LocalProvider(id: "claude-code", kind: "claude-code", account: "personal"),
            LocalProvider(id: "claude-code-1a2b3c4d", kind: "claude-code", account: "work"),
            LocalProvider(id: "opencode", kind: "opencode", account: nil),
        ]
        let air = MacFile(mac: "air", name: "MacBook Air", rows: [
            row("claude-code", "work", tokens: 1),
            row("claude-code", "personal", tokens: 2),
            row("claude-code", "signed-in-only-there", tokens: 3),
            row("claude-code", nil, tokens: 4),
            row("opencode", nil, tokens: 5),
        ])

        let mine = MacFile(mac: "pro", name: "MacBook Pro", rows: [])
        let merged = OtherMacs.merge([air], mine: mine, providers: providers)

        #expect(merged.map(\.name) == ["MacBook Air"])
        #expect(merged[0].rows.map(\.providerID) == [
            "claude-code-1a2b3c4d", "claude-code", "claude-code", "claude-code", "opencode",
        ])
    }

    @Test func sharedRowsNameNoProject() throws {
        let rows = ["app", "web", nil].map { project in
            DailyUsage(
                day: day, providerID: "codex", model: "m", requests: 1, tokens: TokenCount(input: 2),
                project: project
            )
        }
        let shared = OtherMacs.rows(rows, of: LocalProvider(id: "codex", kind: "codex", account: nil))

        #expect(shared.map(\.requests) == [3])
        #expect(shared.map(\.tokens.input) == [6])
        #expect(try !String(decoding: JSONEncoder().encode(shared), as: UTF8.self).contains("web"))
    }

    /// Migration Assistant copies the archive, so the new Mac and the old
    /// one's file hold the same sealed days.
    @Test func usageReachedTwiceCountsOnce() {
        let providers = [LocalProvider(id: "codex", kind: "codex", account: nil)]
        let copied = row("codex", nil, tokens: 412)
        let chats = ChatDay(day: day, prompts: [4, 12], said: [.please: 1])
        let mine = MacFile(mac: "new", name: "New Mac", rows: [copied], chats: [chats])
        let more = ChatDay(day: day, prompts: [9])
        let old = MacFile(
            mac: "old", name: "Old Mac", rows: [copied, row("codex", nil, tokens: 7)], chats: [chats, more]
        )
        let other = MacFile(mac: "other", name: "Mac mini", rows: [row("codex", nil, tokens: 7)])

        let merged = OtherMacs.merge([other, old], mine: mine, providers: providers)

        #expect(merged.map(\.name) == ["Old Mac"])
        #expect(merged[0].rows.map(\.tokens.input) == [7])
        #expect(merged[0].chats == [more])
    }

    @Test func tradesFilesThroughTheFolder() async throws {
        let drive = FileManager.default.temporaryDirectory.appending(path: "notchlet-drive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: drive) }
        let folder = MacFolder(directory: drive.appending(path: "Notchlet"))
        let mine = MacFile(mac: "pro", name: "MacBook Pro", rows: [row("codex", nil, tokens: 1)])

        await #expect(throws: MacFolder.Problem.noICloudDrive) { try await folder.exchange(mine) }

        try FileManager.default.createDirectory(at: folder.directory, withIntermediateDirectories: true)
        let air = MacFile(mac: "air", name: "MacBook Air", rows: [row("codex", nil, tokens: 2)])
        try JSONEncoder().encode(air).write(to: folder.directory.appending(path: "air.json"))
        try JSONEncoder().encode(air).write(to: folder.directory.appending(path: "air 2.json"))
        var newer = MacFile(mac: "mini", name: "Mac mini", rows: [])
        newer.version = MacFile.currentVersion + 1
        try JSONEncoder().encode(newer).write(to: folder.directory.appending(path: "mini.json"))

        let exchange = try await folder.exchange(mine)

        #expect(exchange.files == [air])
        #expect(exchange.macs == ["air", "mini"])
        #expect(exchange.outdated == ["Mac mini"])
        let written = try Data(contentsOf: folder.directory.appending(path: "pro.json"))
        #expect(try JSONDecoder().decode(MacFile.self, from: written) == mine)
    }
}
