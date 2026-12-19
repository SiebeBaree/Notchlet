import Foundation

/// What changed since the version this Mac last showed notes for, read
/// from the `CHANGELOG.md` bundled into the app so GitHub and the notch
/// share one text. Each entry shows as its first sentence.
nonisolated struct ReleaseNotes: Equatable, Sendable {
    static let seenVersionDefaultsKey = "releaseNotesSeenVersion"
    /// The newest ones, so a long gap between updates still fits the notch;
    /// the rest are a link away.
    static let maxHeadlines = 8
    static let changelogURL = URL(string: "https://github.com/SiebeBaree/Notchlet/blob/main/CHANGELOG.md")!

    let version: String
    let headlines: [String]
    let moreCount: Int

    /// Nil when no release after `seen`, up to `version`, has entries.
    init?(changelog: String, after seen: String, through version: String) {
        var entries: [String] = []
        var inRange = false
        for line in changelog.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") {
                let title = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                // "Unreleased" never shows.
                inRange = title.first?.isNumber == true
                    && title.compare(seen, options: .numeric) == .orderedDescending
                    && title.compare(version, options: .numeric) != .orderedDescending
            } else if inRange, line.hasPrefix("- ") {
                entries.append(String(line.dropFirst(2)))
            } else if inRange, line.hasPrefix("  "), !entries.isEmpty {
                entries[entries.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            }
        }
        guard !entries.isEmpty else { return nil }
        self.version = version
        headlines = entries.prefix(Self.maxHeadlines).map(Self.firstSentence)
        moreCount = entries.count - headlines.count
    }

    private static func firstSentence(_ entry: String) -> String {
        guard let end = entry.range(of: ". ") else { return entry }
        return String(entry[..<end.lowerBound]) + "."
    }
}
