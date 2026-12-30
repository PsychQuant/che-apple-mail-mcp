import XCTest
import LiveChecks
@testable import CheAppleMailMCP

/// The guard of the live-check record (#816), the five checks of the shared `live-checks` skill
/// (claude-code-logos f24cb45, "The project's guard test"):
/// 1. the header row; 2. every row and every subject; 3. every registered subject has a row, the expected
/// subjects coming from the code and never from the record; 4. a subject whose latest row is not `passed`
/// has a tracking issue in that row and its tool carries a caveat in its description (whether the issue is
/// open needs the network: `swift run LiveChecksTool open-issues`, run by scripts/release.sh); 5. the
/// generated page matches what its command produces.
final class LiveCheckRecordGuardTests: XCTestCase {

    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The record as read from its bytes (strict UTF-8; a byte order mark is kept and reported).
    static func recordText() throws -> String {
        try XCTUnwrap(MailLiveChecks.read(Data(contentsOf: repoRoot.appendingPathComponent(MailLiveChecks.recordPath))),
                      "\(MailLiveChecks.recordPath) is not UTF-8")
    }

    // spec-example: live-check-record / the expected subjects of three tools
    func testTheExpectedSubjectsOfThreeTools() {
        let expected = LiveCheckSubjects.expected
        func subjects(_ tool: String) -> [LiveCheckSubject] { expected.filter { $0.tool == tool } }
        XCTAssertEqual(subjects("list_accounts"), [LiveCheckSubject(tool: "list_accounts", variant: "default")])
        XCTAssertEqual(subjects("move_email"), [LiveCheckSubject(tool: "move_email", variant: "mail"),
                                                LiveCheckSubject(tool: "move_email", variant: "imap")])
        XCTAssertEqual(subjects("create_draft"), [LiveCheckSubject(tool: "create_draft", variant: "mail"),
                                                  LiveCheckSubject(tool: "create_draft", variant: "imap"),
                                                  LiveCheckSubject(tool: "create_draft", variant: "direct-write")])
        // Every registered tool has at least one subject, and no subject names an unregistered tool.
        let registered = Set(CheAppleMailMCPServer.defineTools().map(\.name))
        XCTAssertEqual(Set(expected.map(\.tool)), registered)
        XCTAssertEqual(Set(expected).count, expected.count, "a subject is listed twice")
        XCTAssertTrue(expected.allSatisfy { MailLiveChecks.variants.contains($0.variant) })
        // The library's list, which LiveChecksTool record reads, is the route-derived list (#816 verify r3).
        XCTAssertEqual(Set(MailLiveChecks.expectedSubjects.map { LiveCheckSubject(tool: $0[0], variant: $0[1]) }), Set(expected))
        XCTAssertEqual(MailLiveChecks.expectedSubjects.count, expected.count)
    }
}

extension LiveCheckRecordGuardTests {

    /// The record, or nil after a test failure that names its problems (lines and columns, never values):
    /// the checks below read cells, and their messages must not print what the format check rejected.
    static func cleanRecord(file: StaticString = #filePath, line: UInt = #line) throws -> String? {
        let text = try recordText()
        let problems = MailLiveChecks.recordProblems(text)
        guard problems.isEmpty else {
            XCTFail("\(MailLiveChecks.recordPath) has problems:\n" + problems.joined(separator: "\n"), file: file, line: line)
            return nil
        }
        return text
    }

    /// The expected subjects without a row, named from the code.
    static func coverageGap(_ text: String) -> [String] {
        let recorded = Set(MailLiveChecks.rows(text).map {
            LiveCheckSubject(tool: $0.row.value("tool"), variant: $0.row.value("variant"))
        })
        return Set(LiveCheckSubjects.expected).subtracting(recorded).map { "\($0.tool)/\($0.variant)" }.sorted()
    }

    /// The lines of the rows whose subject is not an expected subject.
    static func unexpectedLines(_ text: String) -> [Int] {
        let expected = Set(LiveCheckSubjects.expected)
        return MailLiveChecks.rows(text).filter {
            !expected.contains(LiveCheckSubject(tool: $0.row.value("tool"), variant: $0.row.value("variant")))
        }.map(\.line)
    }

    // spec-example: live-check-record / the record covers exactly the expected subjects
    func testTheRecordCoversExactlyTheExpectedSubjects() throws {
        // Checks 1 and 2: the header row, every row and every subject.
        guard let text = try Self.cleanRecord() else { return }
        // Check 3: every expected subject has a row (named from the code), and no row names a subject that is not
        // expected (named by its line).
        let recorded = Set(MailLiveChecks.rows(text).map {
            LiveCheckSubject(tool: $0.row.value("tool"), variant: $0.row.value("variant"))
        })
        _ = recorded
        XCTAssertEqual(Self.coverageGap(text), [], "expected subjects without a row in \(MailLiveChecks.recordPath)")
        XCTAssertEqual(Self.unexpectedLines(text), [], "lines whose subject is not registered")
    }

    // spec-example: live-check-record / unexpected rows are named by line
    func testUnexpectedRowsAreNamedByLine() {
        let header = MailLiveChecks.header.joined(separator: ",")
        let row = { (tool: String) in "\(tool),default,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,," }
        let text = [header, row("list_accounts"), row("someone@example.org"), row("list_mailboxes"),
                    row("not_a_tool")].joined(separator: "\n") + "\n"
        XCTAssertEqual(Self.unexpectedLines(text), [3, 5])
    }

    /// Check 4 on a record, as problems (#816 verify r1 of the second run: a function, so its test reaches it). A
    /// coverage gap comes first and stops the check: the sets are only meaningful when every expected subject has a
    /// row. Messages name registered tools and subjects from the code, never a cell.
    static func caveatProblems(_ text: String) -> [String] {
        let gap = coverageGap(text)
        guard gap.isEmpty else { return ["expected subjects without a row: " + gap.joined(separator: ", ")] }
        var problems: [String] = []
        let expected = Set(LiveCheckSubjects.expected)
        let latest = MailLiveChecks.latest(text)
        var notPassed = Set<String>()
        for (subject, row) in latest {
            let key = LiveCheckSubject(tool: subject[0], variant: subject[1])
            guard expected.contains(key), row.value("result") != "passed" else { continue }
            notPassed.insert(key.tool)
            if row.value("issue").isEmpty { problems.append("\(key.tool)/\(key.variant): a latest row that is not passed needs its issue") }
        }
        if LiveCheckCaveat.caveatedTools != notPassed {
            problems.append("LiveCheckCaveat.caveatedTools must list exactly the tools with a latest row that is not passed")
        }
        // spec-example: live-check-record / the stored passed set is compared directly
        // A tool passes when every one of its expected subjects has a passed latest row (#816 verify r4).
        func passed(_ subject: LiveCheckSubject) -> Bool {
            latest.contains { $0.subject == [subject.tool, subject.variant] && $0.row.value("result") == "passed" }
        }
        let allPassed = Set(LiveCheckSubjects.expected.map(\.tool)).filter { tool in
            LiveCheckSubjects.expected.filter { $0.tool == tool }.allSatisfy(passed)
        }
        if LiveCheckCaveat.toolsWithPassedLiveResult != allPassed {
            problems.append("LiveCheckCaveat.toolsWithPassedLiveResult must list exactly the tools whose subjects all passed")
        }
        for tool in CheAppleMailMCPServer.defineTools() {
            problems += wordingProblems(tool.name, tool.description ?? "",
                                        caveated: LiveCheckCaveat.caveatedTools.contains(tool.name))
        }
        return problems
    }

    /// The caveat problems of one registered description: a caveated tool ends with the caveat, once; any other tool
    /// does not hold it (#838: a tool without the caveat only lacks it).
    static func wordingProblems(_ tool: String, _ description: String, caveated: Bool) -> [String] {
        let count = description.components(separatedBy: LiveCheckCaveat.sentence).count - 1
        guard caveated else { return count > 0 ? ["\(tool) carries a stale caveat"] : [] }
        var problems: [String] = []
        if !description.hasSuffix(" " + LiveCheckCaveat.sentence) { problems.append("\(tool) lacks the caveat") }
        if count > 1 { problems.append("\(tool) carries the caveat more than once") }
        return problems
    }

    func testEachCaveatProblemIsReportedOnItsOwn() {
        let caveat = " " + LiveCheckCaveat.sentence
        func problems(_ description: String, _ caveated: Bool) -> [String] {
            Self.wordingProblems("list_accounts", description, caveated: caveated)
        }
        XCTAssertEqual(problems("Lists." + caveat, true), [])
        XCTAssertEqual(problems("Lists.", true), ["list_accounts lacks the caveat"])
        XCTAssertEqual(problems("Lists." + caveat + caveat, true), ["list_accounts carries the caveat more than once"])
        XCTAssertEqual(problems("Lists.", false), [])
        XCTAssertEqual(problems("Lists." + caveat, false), ["list_accounts carries a stale caveat"])
    }

    // spec-example: live-check-record / every caveated tool ends with the caveat
    func testEveryCaveatedToolEndsWithTheCaveat() throws {
        // Check 4: a tool with a subject whose latest row is not passed carries the caveat.
        guard let text = try Self.cleanRecord() else { return }
        XCTAssertEqual(Self.caveatProblems(text), [])
    }

    // spec-example: live-check-record / the page first line and the comparison
    func testThePageFirstLineAndTheComparison() throws {
        // Check 5: the committed page is what the generator produces, byte for byte. The message holds neither page.
        guard let text = try Self.cleanRecord() else { return }
        let page = LiveCheckPage.render(text)
        XCTAssertTrue(page.hasPrefix(LiveCheckPage.firstLine + "\n"))
        XCTAssertEqual(LiveCheckPage.firstLine,
                       "<!-- Generated from docs/live-checks.csv by swift run LiveChecksTool page. Do not edit by hand. -->")
        let committed = try Data(contentsOf: Self.repoRoot.appendingPathComponent(MailLiveChecks.pagePath))
        XCTAssertTrue(committed == Data(page.utf8),
                      "\(MailLiveChecks.pagePath) differs from the generator's output: run `\(MailLiveChecks.pageCommand)`")
    }
}

extension LiveCheckRecordGuardTests {

    /// The lines of the branch taken when the `if ! ...` on line `check` fails: from that line up to the first line
    /// whose first word is `fi`, `else` or `elif`, whatever follows the word (`else # success`, `fi;`). nil when there
    /// is no such line (#838).
    static func failureBranch(_ lines: [String], check: Int) -> [String]? {
        let end = lines[check...].firstIndex { line in
            let word = line.trimmingCharacters(in: .whitespaces).prefix { $0.isLetter || $0.isNumber || $0 == "_" }
            return ["fi", "else", "elif"].contains(String(word))
        }
        return end.map { Array(lines[check..<$0]) }
    }

    static func callsDie(_ branch: [String]) -> Bool {
        branch.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("die ") }
    }

    func testTheFailureBranchEndsAtAnyFormOfElse() {
        for end in ["else", "else # success", "else  :", "elif true; then", "fi", "fi # done", "fi;"] {
            let wrong = ["if ! check; then", "    echo failed", end, "    die \"in the wrong branch\"", "fi"]
            XCTAssertEqual(Self.failureBranch(wrong, check: 0), Array(wrong[0..<2]), end)
            XCTAssertFalse(Self.callsDie(Self.failureBranch(wrong, check: 0) ?? []), end)
            let right = ["if ! check; then", "    die \"stop\"", end, "fi"]
            XCTAssertTrue(Self.callsDie(Self.failureBranch(right, check: 0) ?? []), end)
        }
        // A word that only starts like one of them, or stands inside the text, ends nothing.
        let inside = ["if ! check; then", "    find . -name fi", "    die \"or else\"", "fi"]
        XCTAssertEqual(Self.failureBranch(inside, check: 0), Array(inside[0..<3]))
        XCTAssertNil(Self.failureBranch(["if ! check; then", "    die \"stop\""], check: 0))
    }

    // spec-example: live-check-record / release.sh runs the check before tagging
    func testReleaseShRunsTheCheckBeforeTagging() throws {
        let script = try String(contentsOf: Self.repoRoot.appendingPathComponent("scripts/release.sh"), encoding: .utf8)
        let lines = script.components(separatedBy: "\n")
        let check = lines.firstIndex { $0.contains("swift run LiveChecksTool open-issues")
            && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        let tag = lines.firstIndex { $0.hasPrefix("git tag -a ") }
        XCTAssertNotNil(check, "scripts/release.sh does not run LiveChecksTool open-issues")
        XCTAssertNotNil(tag)
        if let check, let tag { XCTAssertLessThan(check, tag, "the open-issue check must run before the tag is created") }
        XCTAssertTrue(lines[check ?? 0].contains("if ! "), "a failing open-issue check must stop the release")
        // The branch taken on failure calls die, which exits the script (#816 verify r5).
        // The failure branch is the one before any `else` (#816 verify r1 of the second run).
        if let check, let branch = Self.failureBranch(lines, check: check) {
            XCTAssertTrue(Self.callsDie(branch), "the failure branch of the open-issue check must call die")
        } else {
            XCTFail("the open-issue check has no closing fi")
        }
        XCTAssertTrue(script.contains("die() {"), "release.sh defines die")
    }
}

extension LiveCheckRecordGuardTests {

    // spec-example: live-check-record / a coverage gap stops the caveat check first
    func testACoverageGapStopsTheCaveatCheckFirst() {
        let header = MailLiveChecks.header.joined(separator: ",")
        let row = { (variant: String) in
            "create_draft,\(variant),iCloud,2026-12-19T03:00:00+08:00,1.0,macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234),"
                + "passed,https://example.org/issues/1#c,,1 message,single,path4,1"
        }
        let text = header + "\n" + row("mail") + "\n" + row("imap") + "\n"
        XCTAssertEqual(MailLiveChecks.recordProblems(text), [])
        XCTAssertTrue(Self.coverageGap(text).contains("create_draft/direct-write"))
        // The caveat check returns the gap alone and compares no set.
        let problems = Self.caveatProblems(text)
        XCTAssertEqual(problems.count, 1, "\(problems)")
        XCTAssertTrue(problems.first?.hasPrefix("expected subjects without a row: ") ?? false)
        XCTAssertTrue(problems.first?.contains("create_draft/direct-write") ?? false)
    }
}
