import XCTest
@testable import LiveChecks

/// The round-3 verify findings of #816 (change idd-816-fix3).
final class FixRoundThreeTests: XCTestCase {

    static let header = MailLiveChecks.header.joined(separator: ",")

    static func notRun(_ subject: [String]) -> String {
        "\(subject[0]),\(subject[1]),,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,"
    }

    // spec-example: live-check-record / the recorder works from the expected subjects
    func testTheRecorderWorksFromTheExpectedSubjects() {
        let all = ([Self.header] + MailLiveChecks.expectedSubjects.map(Self.notRun)).joined(separator: "\n") + "\n"
        XCTAssertEqual(MailLiveChecks.recordProblems(all), [])
        guard case .refused(let unexpected) = LiveCheckRecorder.record(all, arguments: FixRoundOneTests.arguments(
            ["variant": "imap", "result": "not run", "account_type": "", "duration_s": "", "environment": "",
             "evidence": "", "issue": "#900", "input_scale": "", "difficulty": "", "paths": "", "steps": ""])) else {
            return XCTFail("written")
        }
        XCTAssertEqual(unexpected, ["the subject is not one of MailLiveChecks.expectedSubjects"])

        // create_draft has three expected subjects: two passed runs do not make the tool passed, even in a record
        // that lacks the third subject's row.
        var text = Self.header + "\n" + Self.notRun(["create_draft", "mail"]) + "\n" + Self.notRun(["create_draft", "imap"]) + "\n"
        for variant in ["mail", "imap"] {
            guard case .written(let new, let passed) = LiveCheckRecorder.record(text, arguments: FixRoundOneTests.arguments(
                ["tool": "create_draft", "variant": variant, "account_type": "iCloud", "difficulty": "single",
                 "paths": variant == "mail" ? "path3; path2b" : "path4"])) else { return XCTFail("refused") }
            text = new
            XCTAssertFalse(passed.contains("create_draft"))
        }
    }

    // spec-example: live-check-record / project cells in malformed rows are still checked
    func testProjectCellsInMalformedRowsAreStillChecked() {
        let wide = Self.header + "\n" + Self.notRun(["list_accounts", "smtp"]) + ",x\n"
        XCTAssertTrue(MailLiveChecks.recordProblems(wide).contains("line 2: column 2: variant"), "\(MailLiveChecks.recordProblems(wide))")
        let swapped = (["variant", "tool"] + MailLiveChecks.header.dropFirst(2)).joined(separator: ",") + "\n"
            + "smtp,list_accounts,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
        let problems = MailLiveChecks.recordProblems(swapped)
        XCTAssertTrue(problems.contains("line 2: column 1: variant"), "\(problems)")
    }

    // spec-example: live-check-record / copies that need a run keep the run rules
    func testCopiesThatNeedARunKeepTheRunRules() {
        let steps = SharedFormatTests.record(FixRoundTwoTests.repeated("steps") { rows in rows[4][12] = "0" })
        XCTAssertTrue(steps.contains("line 5: column 13: steps is filled in a not run row"), "\(steps)")
        XCTAssertTrue(steps.contains("line 5: column 13: steps"), "\(steps)")

        let results = SharedFormatTests.record(FixRoundTwoTests.repeated("result") { rows in
            rows[1][5] = "skipped"; rows[1][12] = "cancelled"; rows[1][7] = ""; rows[1][11] = ""
        })
        XCTAssertTrue(results.contains("line 2: column 8: issue"), "\(results)")
        XCTAssertTrue(results.contains("line 2: column 12: steps"), "\(results)")
    }

    // spec-example: live-check-record / a CRLF in a cell becomes one space
    func testACRLFInACellBecomesOneSpace() {
        let row = FixRoundOneTests.arguments(["input_scale": "1 a\r\nb"]).map {
            String($0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[1])
        }
        let page = LiveCheckPage.render(Self.header + "\n" + row.map(LiveCheckCSV.quote).joined(separator: ",") + "\n")
        XCTAssertTrue(page.contains("<td>1 a b</td>"), page)
    }
}
