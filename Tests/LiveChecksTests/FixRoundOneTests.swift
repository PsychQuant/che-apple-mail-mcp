import XCTest
@testable import LiveChecks

/// The round-1 verify findings of #816 (change idd-816-fix1).
final class FixRoundOneTests: XCTestCase {

    static let header = MailLiveChecks.header.joined(separator: ",")
    static let notRun: @Sendable (String) -> String = { tool in "\(tool),default,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,," }

    static func arguments(_ changes: [String: String] = [:]) -> [String] {
        var cells: [String: String] = [
            "tool": "list_accounts", "variant": "default", "account_type": "none",
            "when": "2026-12-19T04:00:00+08:00", "duration_s": "0.8",
            "environment": "macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234)", "result": "passed",
            "evidence": "https://github.com/PsychQuant/che-apple-mail-mcp/issues/834#issuecomment-1",
            "issue": "", "input_scale": "1 call", "difficulty": "no-account", "paths": "path0", "steps": "1",
        ]
        for (key, value) in changes { cells[key] = value }
        return MailLiveChecks.header.map { "\($0)=\(cells[$0]!)" }
    }

    // spec-example: live-check-record / recording a passed run replaces the placeholder
    func testRecordingAPassedRunReplacesThePlaceholder() {
        let text = Self.header + "\n" + Self.notRun("list_accounts") + "\n" + Self.notRun("list_mailboxes") + "\n"
        switch LiveCheckRecorder.record(text, arguments: Self.arguments()) {
        case .refused(let problems):
            XCTFail("refused: \(problems)")
        case .written(let new, let passedTools):
            let lines = new.components(separatedBy: "\n").filter { !$0.isEmpty }
            XCTAssertEqual(lines.count, 3)
            XCTAssertEqual(lines[1], Self.notRun("list_mailboxes"))
            XCTAssertTrue(lines[2].hasPrefix("list_accounts,default,none,2026-12-19T04:00:00+08:00,0.8,"))
            XCTAssertEqual(passedTools, ["list_accounts"])
            XCTAssertEqual(MailLiveChecks.recordProblems(new), [])
        }
        // A not run row for a subject that already has a row is refused.
        let refused = LiveCheckRecorder.record(text, arguments: Self.arguments(
            ["result": "not run", "account_type": "", "duration_s": "", "environment": "", "evidence": "",
             "issue": "#900", "input_scale": "", "difficulty": "", "paths": "", "steps": ""]))
        guard case .refused(let problems) = refused else { return XCTFail("a second not run row was written") }
        XCTAssertEqual(problems, ["the subject already has a row on line 2; a not run row is only for a subject with no row"])
    }

    // spec-example: live-check-record / a malformed run writes nothing
    func testAMalformedRunWritesNothing() {
        let text = Self.header + "\n" + Self.notRun("list_accounts") + "\n"
        guard case .refused(let steps) = LiveCheckRecorder.record(text, arguments: Self.arguments(["steps": "0"])) else {
            return XCTFail("written")
        }
        XCTAssertEqual(steps, ["line 2: steps"])
        guard case .refused(let unknown) = LiveCheckRecorder.record(
            text, arguments: Self.arguments() + ["owner=someone@example.org"]) else { return XCTFail("written") }
        XCTAssertEqual(unknown, ["argument 14 is not one of the header columns"])
        XCTAssertFalse(unknown.joined().contains("someone"))
        guard case .refused(let missing) = LiveCheckRecorder.record(
            text, arguments: Array(Self.arguments().dropLast())) else { return XCTFail("written") }
        XCTAssertEqual(missing, ["steps is missing"])
        guard case .refused(let twice) = LiveCheckRecorder.record(
            text, arguments: Self.arguments() + ["steps=1"]) else { return XCTFail("written") }
        XCTAssertEqual(twice, ["argument 14 repeats a column"])
    }

    // spec-example: live-check-record / scalar comparisons and separators
    func testScalarComparisonsAndSeparators() {
        let project = SharedFormatTests.exampleProject
        let composed = SharedFormatTests.firstRow(["tool": "caf\u{e9}"])
        let decomposed = SharedFormatTests.firstRow(["tool": "cafe\u{301}"])
        let (latest, problems) = LiveCheckFormat.subjectProblems([composed, decomposed], keys: ["tool", "account_type"])
        XCTAssertEqual(problems, [])
        XCTAssertEqual(latest.count, 2)
        XCTAssertEqual(LiveCheckFormat.rowProblems(SharedFormatTests.firstRow(["input_scale": "1 mail\u{1c}messages"]),
                                                   project: project), ["input_scale"])
        for scalar in [0x1C, 0x1D, 0x1E, 0x1F] {
            let cell = "1 mail" + String(Unicode.Scalar(UInt8(scalar))) + "messages"
            XCTAssertEqual(LiveCheckFormat.rowProblems(SharedFormatTests.firstRow(["input_scale": cell]), project: project),
                           ["input_scale"])
        }
        // Header names compare by scalars too: a decomposed twin is not a repeat of a composed name.
        let twelve = "tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps"
        XCTAssertEqual(LiveCheckFormat.headerProblems((twelve + ",caf\u{e9},cafe\u{301}").components(separatedBy: ","),
                                                      subjectColumns: ["tool", "account_type"]), [])
    }

    // spec-example: live-check-record / every copy of a repeated column keeps its rules
    func testEveryCopyOfARepeatedColumnKeepsItsRules() {
        let rows = LiveCheckCSV.split(SharedFormatTests.exampleText).rows
        let issue = rows[0].firstIndex(of: "issue")!
        var lines = SharedFormatTests.exampleLines
        lines[0] += ",issue"
        for i in 1..<lines.count { lines[i] += "," + rows[i][issue] }
        var notRun = LiveCheckCSV.split(lines[4] + "\n").rows[0]
        notRun[issue] = ""; notRun[12] = ""
        lines[4] = notRun.joined(separator: ",")
        let issues = SharedFormatTests.record(lines)
        XCTAssertTrue(issues.contains("line 5: column \(issue + 1): issue"), "\(issues)")
        XCTAssertTrue(issues.contains("line 5: column 13: issue"), "\(issues)")

        let when = rows[0].firstIndex(of: "when")!
        lines = SharedFormatTests.exampleLines
        lines[0] += ",when"
        for i in 1..<lines.count { lines[i] += "," + rows[i][when] }
        var first = LiveCheckCSV.split(lines[1] + "\n").rows[0]
        first[when] = "2026-12-18"; first[12] = "2026-12-18"
        lines[1] = first.joined(separator: ",")
        let whens = SharedFormatTests.record(lines)
        XCTAssertTrue(whens.contains("line 2: column \(when + 1): when"), "\(whens)")
        XCTAssertTrue(whens.contains("line 2: column 13: when"), "\(whens)")
    }

    // spec-example: live-check-record / cell text shows as recorded in the page
    func testCellTextShowsAsRecordedInThePage() {
        let row = Self.arguments(["input_scale": "2 a\\|b **c** [d](e) <f>"]).map { String($0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[1]) }
        let text = Self.header + "\n" + row.map(LiveCheckCSV.quote).joined(separator: ",") + "\n"
        XCTAssertEqual(MailLiveChecks.recordProblems(text), [])
        let page = LiveCheckPage.render(text)
        XCTAssertTrue(page.contains("<td>2 a\\|b **c** [d](e) &lt;f&gt;</td>"), page)
        XCTAssertFalse(page.components(separatedBy: "\n").contains { $0.hasPrefix("| Tool") })
        XCTAssertTrue(page.contains("<table>"))
        // The HTML block has no blank line inside it, so no cell is read as Markdown.
        for block in page.components(separatedBy: "<table>").dropFirst() {
            let table = block.components(separatedBy: "</table>")[0]
            XCTAssertFalse(table.contains("\n\n"))
        }
    }

    func testHeaderWithAProblemIsNotTrustedForProjectColumns() {
        // `"to"ol` decodes to `tool` with a quoting problem: the project columns are not checked by name.
        let header = "\"to\"ol," + MailLiveChecks.header.dropFirst().joined(separator: ",")
        let text = header + "\nlist_accounts,smtp,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
        let problems = MailLiveChecks.recordProblems(text)
        XCTAssertTrue(problems.contains("the header name in column 1: text after the closing quote"), "\(problems)")
        XCTAssertFalse(problems.contains("line 2: variant"), "\(problems)")
    }

    func testTheGhArgumentsPinGitHubCom() {
        XCTAssertEqual(LiveCheckIssues.ghArguments(for: "#900", repository: "PsychQuant/che-apple-mail-mcp"),
                       ["issue", "view", "900", "--repo", "github.com/PsychQuant/che-apple-mail-mcp", "--json", "state", "--jq", ".state"])
        XCTAssertEqual(LiveCheckIssues.ghArguments(for: "owner/repo#5", repository: "PsychQuant/che-apple-mail-mcp")?[4],
                       "github.com/owner/repo")
        XCTAssertNil(LiveCheckIssues.ghArguments(for: "#", repository: "x/y"))
    }
}
