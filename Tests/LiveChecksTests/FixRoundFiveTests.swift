import XCTest
@testable import LiveChecks

/// The round-5 verify findings of #816 (change idd-816-fix5, second /idd-all run).
final class FixRoundFiveTests: XCTestCase {

    static let header = MailLiveChecks.header.joined(separator: ",")

    // spec-example: live-check-record / an unregistered subject is named by its line
    func testAnUnregisteredSubjectIsNamedByItsLine() throws {
        let text = Self.header + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
            + FixRoundOneTests.notRun("mail.example.org") + "\n"
        let problems = MailLiveChecks.recordProblems(text)
        XCTAssertEqual(problems, ["line 3: the subject is not one of the expected subjects"])
        XCTAssertFalse(problems.joined().contains("example.org"))
        // The tool's page command refuses it: page() writes only a record with no problem.
        guard case .refused = LiveCheckRecorder.record(text, arguments: FixRoundOneTests.arguments()) else {
            return XCTFail("a record holding an unregistered subject was rewritten")
        }
    }

    // spec-example: live-check-record / a run fills a missing subject and the list is printed first
    func testARunFillsAMissingSubjectAndTheListIsPrintedFirst() {
        let text = Self.header + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
        guard case .written(let new, let passed) = LiveCheckRecorder.record(
            text, arguments: FixRoundOneTests.arguments(["tool": "list_mailboxes"])) else { return XCTFail("refused") }
        XCTAssertTrue(new.components(separatedBy: "\n").contains { $0.hasPrefix("list_mailboxes,default,none,") })
        XCTAssertEqual(passed, ["list_mailboxes"])
        // LiveChecksTool prints the list right after the record is saved, before it writes the page.
        let main = try! String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LiveChecksTool/main.swift"),
            encoding: .utf8)
        let body = String(main[try! XCTUnwrap(main.range(of: "func record(_ arguments: [String])")).lowerBound...])
        let saved = try! XCTUnwrap(body.range(of: "try text.write(toFile: MailLiveChecks.recordPath"))
        let printed = try! XCTUnwrap(body.range(of: "print(\"tools whose every subject has a passed latest row"))
        let page = try! XCTUnwrap(body.range(of: "try LiveCheckPage.render(text).write(toFile: MailLiveChecks.pagePath"))
        XCTAssertTrue(saved.lowerBound < printed.lowerBound && printed.lowerBound < page.lowerBound)
    }

    func testThePageIntroCoversChecksWithoutMailOrAccount() {
        let page = LiveCheckPage.render(Self.header + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n")
        XCTAssertTrue(page.contains("or the built server on its own"), page)
    }
}
