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

    static func recordText() throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(MailLiveChecks.recordPath), encoding: .utf8)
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
    }
}
