@testable import Notchlet
import Testing

struct ReleaseNotesTests {
    private let changelog = """
    # Changelog

    ## Unreleased

    - Not out yet.

    ## 0.10.0

    - Add a thing. It does this
      and that.
    - Name `CODEX_HOME` folders.

    ## 0.9.1

    - Fix the view.

    ## 0.9.0

    - Add Antigravity.
    """

    @Test func everyReleaseSinceTheSeenOneNewestFirst() {
        let notes = ReleaseNotes(changelog: changelog, after: "0.9.0", through: "0.10.0")
        #expect(notes?.version == "0.10.0")
        #expect(notes?.headlines == ["Add a thing.", "Name `CODEX_HOME` folders.", "Fix the view."])
        #expect(notes?.moreCount == 0)
    }

    @Test func aLongGapCountsWhatDoesNotFit() {
        let entries = (1 ... 10).map { "- Change \($0)." }.joined(separator: "\n")
        let notes = ReleaseNotes(changelog: "## 1.0.0\n\n\(entries)", after: "0.9.0", through: "1.0.0")
        #expect(notes?.headlines.count == ReleaseNotes.maxHeadlines)
        #expect(notes?.headlines.last == "Change 8.")
        #expect(notes?.moreCount == 2)
    }

    @Test func nothingWhenAlreadySeenOrDowngraded() {
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.10.0") == nil)
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.9.1") == nil)
    }

    @Test func aReleaseMissingFromTheChangelogShowsNothing() {
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.10.1") == nil)
    }
}
