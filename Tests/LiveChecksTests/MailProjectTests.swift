import XCTest
@testable import LiveChecks

/// This project's columns and lists (#816).
final class MailProjectTests: XCTestCase {

    static func row(_ changes: [String: String]) -> LiveCheckRow {
        var row = LiveCheckRow(pairs: MailLiveChecks.header.map { ($0, "") })
        row["tool"] = "list_accounts"; row["variant"] = "default"
        row["when"] = "2026-12-19T03:00:00+08:00"; row["result"] = "not run"; row["issue"] = "#900"
        for (key, value) in changes { row[key] = value }
        return row
    }

    static let passed: [String: String] = [
        "result": "passed", "issue": "", "account_type": "iCloud", "duration_s": "1.2",
        "environment": "macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234)",
        "evidence": "https://example.org/issues/1#c", "input_scale": "1 account", "difficulty": "single",
        "paths": "path0", "steps": "1",
    ]

    // spec-example: live-check-record / project column cells and their outcomes
    func testProjectColumnCellsAndTheirOutcomes() {
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row([:])), [])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(["account_type": "iCloud"])),
                       ["account_type is filled in a not run row"])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed)), [])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed.merging(["account_type": ""]) { $1 })),
                       ["account_type"])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed.merging(["account_type": "Yahoo"]) { $1 })),
                       ["account_type"])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(["variant": "smtp"])), ["variant"])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed.merging(
            ["account_type": "none", "difficulty": "no-account"]) { $1 })), [])
        // The project's paths and build component are the ones the shared checks use.
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed.merging(["paths": "imap"]) { $1 })), ["paths"])
        XCTAssertEqual(MailLiveChecks.rowProblems(Self.row(Self.passed.merging(
            ["environment": "macOS 27.0; app 6.0.0 (abc1234)"]) { $1 })), ["environment"])
    }

    func testTheProjectListsAreTheSpecifiedOnes() {
        XCTAssertEqual(MailLiveChecks.header, ["tool", "variant", "account_type"] + LiveCheckFormat.sharedColumns)
        XCTAssertEqual(MailLiveChecks.project.subjectColumns, ["tool", "variant"])
        XCTAssertEqual(MailLiveChecks.project.buildComponent, "che-apple-mail-mcp")
        XCTAssertEqual(MailLiveChecks.project.osNames, ["macOS"])
        XCTAssertEqual(MailLiveChecks.project.tiers, ["no-account", "single", "several", "across"])
        XCTAssertEqual(MailLiveChecks.project.paths, ["path0", "path1", "path2a", "path2b", "path3", "path4", "no-path"])
        XCTAssertEqual(MailLiveChecks.variants, ["default", "mail", "imap", "direct-write"])
        XCTAssertEqual(MailLiveChecks.accountTypes, ["Gmail", "iCloud", "Exchange", "other IMAP", "none"])
    }

    func testARecordWithProjectProblemsNamesTheirLines() {
        let header = MailLiveChecks.header.joined(separator: ",")
        let text = header + "\nlist_accounts,smtp,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
        XCTAssertEqual(MailLiveChecks.recordProblems(text), ["line 2: variant"])
        let wrongOrder = "variant,tool," + MailLiveChecks.header.dropFirst(2).joined(separator: ",") + "\n"
        XCTAssertEqual(MailLiveChecks.recordProblems(wrongOrder), ["the header row is not in the project's order"])
    }
}
