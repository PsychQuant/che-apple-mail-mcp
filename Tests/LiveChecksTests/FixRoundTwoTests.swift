import XCTest
@testable import LiveChecks

/// The round-2 verify findings of #816 (change idd-816-fix2).
final class FixRoundTwoTests: XCTestCase {

    static let header = MailLiveChecks.header.joined(separator: ",")

    // spec-example: live-check-record / the recorder refuses a subject the record does not hold
    func testTheRecorderRefusesASubjectTheRecordDoesNotHold() {
        let text = Self.header + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
        guard case .refused(let unheld) = LiveCheckRecorder.record(
            text, arguments: FixRoundOneTests.arguments(["variant": "imap"])) else { return XCTFail("written") }
        XCTAssertEqual(unheld, ["the subject has no row in the record; every registered subject has one (the guard checks it)"])
        guard case .refused(let again) = LiveCheckRecorder.record(text, arguments: FixRoundOneTests.arguments(
            ["result": "not run", "account_type": "", "duration_s": "", "environment": "", "evidence": "",
             "issue": "#900", "input_scale": "", "difficulty": "", "paths": "", "steps": ""])) else {
            return XCTFail("written")
        }
        XCTAssertEqual(again, ["the subject already has a row on line 2; a not run row is only for a subject with no row"])
    }

    /// The example record with one repeated column appended: `value(row)` gives each data row's extra cell.
    static func repeated(_ name: String, edit: (inout [[String]]) -> Void) -> [String] {
        var rows = LiveCheckCSV.split(SharedFormatTests.exampleText).rows
        let at = rows[0].firstIndex(of: name)!
        for i in rows.indices { rows[i].append(rows[i][at]) }
        edit(&rows)
        return rows.map { $0.map(LiveCheckCSV.quote).joined(separator: ",") }
    }

    // spec-example: live-check-record / each physical copy is checked on its own
    func testEachPhysicalCopyIsCheckedOnItsOwn() {
        let result = SharedFormatTests.record(Self.repeated("result") { rows in rows[1][12] = "" })
        XCTAssertTrue(result.contains("line 2: column 13: result"), "\(result)")

        let at = SharedFormatTests.record(Self.repeated("result") { rows in
            rows[1][5] = "pass@ed"; rows[1][12] = "pass@ed"
        })
        XCTAssertTrue(at.contains("line 2: column 6 contains @"), "\(at)")
        XCTAssertTrue(at.contains("line 2: column 13 contains @"), "\(at)")

        let steps = SharedFormatTests.record(Self.repeated("steps") { rows in
            rows[1][5] = "skipped"; rows[1][11] = ""; rows[1][12] = ""
        })
        XCTAssertTrue(steps.contains("line 2: column 12: steps"), "\(steps)")
        XCTAssertTrue(steps.contains("line 2: column 13: steps"), "\(steps)")
    }

    // spec-example: live-check-record / a header out of the project's order names columns by number
    func testAHeaderOutOfTheProjectsOrderNamesColumnsByNumber() {
        let swapped = ["variant", "tool"] + MailLiveChecks.header.dropFirst(2)
        let row = FixRoundOneTests.arguments(["steps": "0"]).map {
            String($0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[1])
        }
        let cells = [row[1], row[0]] + row.dropFirst(2)
        let text = swapped.joined(separator: ",") + "\n" + cells.map(LiveCheckCSV.quote).joined(separator: ",") + "\n"
        let problems = MailLiveChecks.recordProblems(text)
        XCTAssertTrue(problems.contains("the header row is not in the project's order"), "\(problems)")
        XCTAssertTrue(problems.contains("line 2: column 13: steps"), "\(problems)")
        XCTAssertFalse(problems.contains("line 2: steps"), "\(problems)")
    }

    // spec-example: live-check-record / a byte order mark in the file is reported
    func testAByteOrderMarkInTheFileIsReported() throws {
        let text = Self.header + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
        let read = try XCTUnwrap(MailLiveChecks.read(Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)))
        XCTAssertEqual(MailLiveChecks.recordProblems(read), ["the file starts with a byte order mark"])
        XCTAssertNil(MailLiveChecks.read(Data([0x74, 0xFF, 0x0A])), "invalid UTF-8 is not read")
        // The guard and the tool read the file through this function.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("live-checks-bom-\(UUID().uuidString).csv")
        try (Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(MailLiveChecks.recordProblems(try XCTUnwrap(MailLiveChecks.read(Data(contentsOf: url)))),
                       ["the file starts with a byte order mark"])
    }

    // spec-example: live-check-record / a control character shows as its code point
    func testAControlCharacterShowsAsItsCodePoint() {
        let row = FixRoundOneTests.arguments(["input_scale": "1 a\u{0}b"]).map {
            String($0.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[1])
        }
        let text = Self.header + "\n" + row.map(LiveCheckCSV.quote).joined(separator: ",") + "\n"
        let page = LiveCheckPage.render(text)
        XCTAssertTrue(page.contains("<td>1 a[U+0000]b</td>"), page)
        XCTAssertFalse(page.unicodeScalars.contains("\u{0}"))
    }

    // spec-example: live-check-record / one issue under two spellings is asked once
    func testOneIssueUnderTwoSpellingsIsAskedOnce() {
        let text = Self.header + "\n" + FixRoundOneTests.notRun("list_accounts").replacingOccurrences(of: "#900", with: "#834")
            + "\n" + FixRoundOneTests.notRun("list_mailboxes").replacingOccurrences(of: "#900", with: "PsychQuant/che-apple-mail-mcp#834")
            + "\n"
        XCTAssertEqual(LiveCheckIssues.toAsk(text).count, 1)
    }
}
