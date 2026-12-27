import Foundation
import ReleaseTools
import Testing

/// #349, #900: one definition of "a released CHANGELOG header" for release.sh and the two version guards.
struct ChangelogTests {
    // spectra-scenario: release-checks / Examples and comments are not releases / Headers that are not releases
    @Test(arguments: [
        ("a prerelease header", "## [Unreleased]\n\n## [2.27.0-rc1] - 2026-08-12\npre\n\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("a backtick fence", "```markdown\n## [9.9.9] - 2099-01-01\n```\n\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("a backtick fence inside a tilde fence", "~~~\n```\n## [9.9.9] - 2099-01-01\n~~~\n\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("a shorter fence inside a longer one", "````markdown\n```\n## [9.9.9] - 2099-01-01\n````\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("a comment over several lines", "<!--\n## [9.9.9] - 2099-01-01\n-->\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("comment markers in code", "`<!--` is literal.\n```md <!--\n## [9.9.9] - 2099-01-01\n```\n## [2.27.0] - 2026-08-10\nreal\n"),
        ("CRLF line ends", "```\r\n## [9.9.9]\r\n```\r\n## [2.27.0] - 2026-08-10\r\nreal\r\n"),
        ("fullwidth digits", "## [\u{FF19}.9.9]\n## [2.27.0]\nreal\n"),
        ("twenty digits", "## [10000000000000000000.0.0]\n## [2.27.0]\nreal\n")
    ])
    func `Only a visible plain version header is a release`(_ what: String, _ text: String) {
        let log = Changelog(text)
        #expect(log.newest == "2.27.0", "\(what)")
        #expect(log.has("2.27.0"))
        #expect(!log.has("9.9.9") && !log.has("2.27.0-rc1"))
        #expect(log.notes("2.27.0") == "real")
    }

    // spectra-scenario: release-checks / Examples and comments are not releases / Notes keep fenced headings
    @Test func `Notes end at the next level 2 header and keep fenced headings`() {
        let log = Changelog("""
            ## [Unreleased]

            pending

            ## [2.27.0] - 2026-08-10

            first
            ```md
            ## example
            ```
            last

            ##\t[2.26.0] - 2026-08-01
            old

            ## [Unreleased]
            x
            """)
        #expect(log.notes("2.27.0") == "first\n```md\n## example\n```\nlast")
        #expect(log.notes("2.26.0") == "old")
        #expect(log.entries.map(\.version) == ["2.27.0", "2.26.0"])
        #expect(log.entries.map(\.line) == [5, 13])
        #expect(log.entries.first?.header == "## [2.27.0] - 2026-08-10")
    }

    @Test func `A file without a release has no newest version and no notes`() {
        let log = Changelog("# Changelog\n\nnothing here\n")
        #expect(log.newest == nil && log.notes("1.0.0") == nil && log.entries.isEmpty)
        #expect(Changelog(Data([0x23, 0xFF])) == nil)
    }

    @Test func `The repository changelogs parse`() throws {
        for name in ["CHANGELOG.md", "plugin/CHANGELOG.md"] {
            let log = try #require(Changelog(try Data(contentsOf: Repository.root.appendingPathComponent(name))))
            #expect(log.newest != nil)
        }
    }
}
