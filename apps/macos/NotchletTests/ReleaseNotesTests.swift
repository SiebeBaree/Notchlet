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
    }

    @Test func nothingWhenAlreadySeenOrDowngraded() {
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.10.0") == nil)
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.9.1") == nil)
    }

    @Test func aReleaseMissingFromTheChangelogShowsNothing() {
        #expect(ReleaseNotes(changelog: changelog, after: "0.10.0", through: "0.10.1") == nil)
    }
}
