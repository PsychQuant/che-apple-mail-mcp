# release-checks Specification

## Purpose

What a release of this server checks before its tag is made and its bundle is packaged, so that the tag, the changelog, the bundle manifest, the registry entry and the binary name the same version. The rules are Swift code in the `Tools` package (#900).

## Requirements

### Requirement: One definition of a released changelog header

`Changelog` in the `ReleaseTools` library SHALL be the only code that decides which lines of a changelog are released version headers; `scripts/release.sh`, `VersionTests` and `ManifestVersionTests` SHALL use it. A released header SHALL be a line `## [MAJOR.MINOR.PATCH]`, each component of 1 to 19 ASCII digits, followed by nothing or by text that starts with `-`, outside every fenced code block and every HTML comment. A version with a `-` or `+` suffix SHALL NOT be a released version. The notes of a version SHALL be the lines between its header and the next visible line that starts with `##` and a space or tab, without blank lines at either end.

#### Scenario: Examples and comments are not releases

- **WHEN** a changelog shows a version header inside a fenced code block or an HTML comment, or a prerelease header, above a released header
- **THEN** the newest released version is that of the released header

##### Example: Headers that are not releases

- **GIVEN** changelogs whose first version header stands in a backtick fence, a tilde fence, a longer fence that holds a shorter one, or a comment over several lines, or reads `## [2.27.0-rc1]`, followed by `## [2.27.0]`
- **WHEN** the newest version is read
- **THEN** it is `2.27.0`, and `9.9.9` and `2.27.0-rc1` have no released header

##### Example: Notes keep fenced headings

- **GIVEN** a section `## [2.27.0]` whose body holds a fenced `## example`, followed by a header written with a tab
- **WHEN** the notes of `2.27.0` are read
- **THEN** they hold the fenced heading and end before the next header


<!-- @trace
source: idd-900-release-checks
updated: 2026-12-27
code:
  - Tools/Tests/ReleaseToolsTests/ChangelogTests.swift
  - Tools/Tests/ReleaseToolsTests/ReleaseToolTests.swift
  - Tests/CheAppleMailMCPTests/McpbSidecarTests.swift
  - Tools/Tests/ReleaseToolsTests/VersionTests.swift
-->

---
### Requirement: The tag is made only when every stated version agrees

Before it creates the tag, `scripts/release.sh` SHALL stop unless the tag is `v` and three components of 1 to 19 ASCII digits that fit in Int64, `CHANGELOG.md` has a released header for the version, `mcpb/manifest.json` states it, and `server.json` states it in the entry's `version`, in every package's `version`, in the release tag of every package's download address, and in every `MAJOR.MINOR.PATCH` its file name carries, together with a suffix that starts with `-alpha`, `-beta` or `-rc`. The values SHALL be compared byte for byte inside `ReleaseTool` and SHALL NOT pass through a shell variable. A `version`, `packages` or `identifier` member that is written twice, and a download address that is not `https://HOST/OWNER/REPO/releases/download/vVERSION/FILE` whose HOST is a name of ASCII letters, digits, `.` and `-` with an optional port, or that holds white space or a control character before its query or fragment, SHALL count as not agreeing; the fragment and the query of an address SHALL NOT be read. A file that cannot be read SHALL stop the release.

#### Scenario: A file names another version

- **WHEN** one of the files names another version than the release
- **THEN** the release stops before the tag, and the message names the place and shows the value with its invisible characters escaped

##### Example: release.sh stops before the tag

- **GIVEN** the checks as `release.sh` holds them, and files that name `9.8.6`, or a tag `v9.8.7-rc1`
- **WHEN** version `9.8.7` is released
- **THEN** each check ends the script before the line that creates the tag, and passes when the files name `9.8.7`

##### Example: Bytes that a shell would drop

- **GIVEN** a manifest whose version is `9.8.7` followed by a line feed or a NUL
- **WHEN** it is compared with `9.8.7`
- **THEN** it does not agree

##### Example: Every place that states the version

- **GIVEN** `server.json` entries of which one place each names another version, no version, or two versions
- **WHEN** they are compared with `9.8.7`
- **THEN** exactly that place is reported


<!-- @trace
source: idd-900-release-checks
updated: 2026-12-27
code:
  - Tools/Tests/ReleaseToolsTests/ChangelogTests.swift
  - Tools/Tests/ReleaseToolsTests/ReleaseToolTests.swift
  - Tests/CheAppleMailMCPTests/McpbSidecarTests.swift
  - Tools/Tests/ReleaseToolsTests/VersionTests.swift
-->

---
### Requirement: The bundle takes its version from its binary

`scripts/package-mcpb.sh` SHALL write the version file next to the binary with the version that the packaged binary prints for `--version`, SHALL use that version in the name of the bundle when the caller gives no output path, and SHALL refuse to package when the binary fails, prints anything but one canonical version and at most one line feed, does not end its output within 5 seconds, or states another version than the packaged manifest. A refusal SHALL leave an existing bundle at the output path unchanged.

#### Scenario: The binary does not confirm the version

- **WHEN** the binary's answer is missing, malformed, late or different
- **THEN** nothing is packaged and the message says why

##### Example: A refused version preserves the previous package

- **GIVEN** a bundle at the output path, and binaries that print another version, print two lines, fail, or do not answer
- **WHEN** they are packaged
- **THEN** each run fails with its reason and the bundle at the output path keeps its bytes

<!-- @trace
source: idd-900-release-checks
updated: 2026-12-27
code:
  - Tools/Tests/ReleaseToolsTests/ChangelogTests.swift
  - Tools/Tests/ReleaseToolsTests/ReleaseToolTests.swift
  - Tests/CheAppleMailMCPTests/McpbSidecarTests.swift
  - Tools/Tests/ReleaseToolsTests/VersionTests.swift
-->