import XCTest
@testable import LiveChecks

/// The page generated from the record and the issues the open-issue check asks about (#816).
final class PageAndIssueTests: XCTestCase {

    static let header = MailLiveChecks.header.joined(separator: ",")

    static func passedRow(tool: String, inputScale: String = "1 account", when: String = "2026-12-19T03:00:00+08:00") -> String {
        "\(tool),default,iCloud,\(when),1.5,macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234),passed,"
            + "https://example.org/issues/1#c,,\(LiveCheckCSV.quote(inputScale)),single,path0,1"
    }

    // spec-example: live-check-record / a non-passed latest row needs its issue
    func testANonPassedLatestRowNeedsItsIssue() {
        let failed = "list_accounts,default,iCloud,2026-12-19T03:00:00+08:00,1.5,"
            + "macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234),failed,https://example.org/issues/1#c,,1 account,single,path0,1"
        XCTAssertEqual(MailLiveChecks.recordProblems(Self.header + "\n" + failed + "\n"), ["line 2: issue"])
    }

    // spec-example: live-check-record / a pipe in a cell is escaped in the page
    func testAPipeInACellIsEscapedInThePage() {
        let text = Self.header + "\n" + Self.passedRow(tool: "list_accounts", inputScale: "2 a|b") + "\n"
        let page = LiveCheckPage.render(text)
        XCTAssertTrue(page.contains("2 a\\|b"), page)
        for line in page.components(separatedBy: "\n") where line.hasPrefix("| list_accounts ") {
            let unescaped = line.replacingOccurrences(of: "\\|", with: "")
            XCTAssertEqual(unescaped.filter { $0 == "|" }.count, line.hasPrefix("| list_accounts | default | iCloud") ? 14 : 9,
                           line)
        }
    }

    func testThePageWithoutRunsSaysSo() {
        let text = Self.header + "\nlist_accounts,default,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
        let page = LiveCheckPage.render(text)
        XCTAssertTrue(page.contains("No run is recorded yet."))
        XCTAssertTrue(page.contains("| not run | 1 |"))
    }

    // spec-example: live-check-record / the issues to ask about
    func testTheIssuesToAskAbout() {
        let text = Self.header + "\n"
            + "list_accounts,default,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
            + "move_email,mail,,2026-12-19T03:00:00+08:00,,,not run,,#900,,,,\n"
            + Self.passedRow(tool: "list_mailboxes") + "\n"
            + "search_emails,default,iCloud,2026-12-19T03:00:00+08:00,1.5,macOS 27.0; che-apple-mail-mcp 6.0.0 (abc1234),"
            + "failed,https://example.org/issues/1#c,owner/repo#5,1 account,single,path0,1\n"
        XCTAssertEqual(LiveCheckIssues.toAsk(text), ["#900", "owner/repo#5"])
    }
}
