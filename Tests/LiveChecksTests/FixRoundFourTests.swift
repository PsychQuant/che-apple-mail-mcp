import XCTest
@testable import LiveChecks

/// The round-4 verify findings of #816 (change idd-816-fix4).
final class FixRoundFourTests: XCTestCase {

    // spec-example: live-check-record / disagreeing result copies keep each rule on its own
    func testDisagreeingResultCopiesKeepEachRuleOnItsOwn() {
        func problems(_ first: String, _ second: String) -> [String] {
            SharedFormatTests.record(FixRoundTwoTests.repeated("result") { rows in
                rows[1][5] = first; rows[1][12] = second; rows[1][7] = ""; rows[1][11] = ""
            })
        }
        let blank = problems("failed", "")
        XCTAssertTrue(blank.contains("line 2: column 13: result"), "\(blank)")
        XCTAssertTrue(blank.contains("line 2: column 8: issue"), "\(blank)")
        XCTAssertTrue(blank.contains("line 2: column 12: steps"), "\(blank)")
        let passedFailed = problems("passed", "failed")
        XCTAssertTrue(passedFailed.contains("line 2: column 12: steps"), "\(passedFailed)")
        XCTAssertFalse(passedFailed.contains("line 2: column 8: issue"), "\(passedFailed)")
        let unknownFailed = problems("unknown", "failed")
        XCTAssertTrue(unknownFailed.contains("line 2: column 8: issue"), "\(unknownFailed)")
        XCTAssertFalse(unknownFailed.contains("line 2: column 12: steps"), "\(unknownFailed)")
    }

    // spec-example: live-check-record / the account type is not checked by an inferred result
    func testTheAccountTypeIsNotCheckedByAnInferredResult() {
        let header = MailLiveChecks.header.joined(separator: ",") + ",result"
        let agreed = header + "\nlist_accounts,default,iCloud,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,,not run\n"
        let problems = MailLiveChecks.recordProblems(agreed)
        XCTAssertTrue(problems.contains("the header name in column 14 appears twice"), "\(problems)")
        XCTAssertFalse(problems.contains { $0.contains("account_type is filled") }, "\(problems)")
        let disagree = header + "\nlist_accounts,default,Yahoo,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,,passed\n"
        XCTAssertTrue(MailLiveChecks.recordProblems(disagree).contains("line 2: column 3: account_type"),
                      "\(MailLiveChecks.recordProblems(disagree))")
    }

    func testThePageSaysNoRunInThisRecord() {
        let text = MailLiveChecks.header.joined(separator: ",") + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
        XCTAssertTrue(LiveCheckPage.render(text).contains("that has no run in this record"))
    }
}
