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

extension LiveCheckRecordGuardTests {

    // spec-example: live-check-record / the record covers exactly the expected subjects
    func testTheRecordCoversExactlyTheExpectedSubjects() throws {
        let text = try Self.recordText()
        // Checks 1 and 2: the header row, every row and every subject.
        XCTAssertEqual(MailLiveChecks.recordProblems(text), [])
        // Check 3: every expected subject has a row, and no row names a subject that is not expected.
        let recorded = Set(MailLiveChecks.rows(text).map {
            LiveCheckSubject(tool: $0.row.value("tool"), variant: $0.row.value("variant"))
        })
        let expected = Set(LiveCheckSubjects.expected)
        XCTAssertEqual(expected.subtracting(recorded).map { "\($0.tool)/\($0.variant)" }.sorted(), [],
                       "expected subjects without a row in \(MailLiveChecks.recordPath)")
        XCTAssertEqual(recorded.subtracting(expected).map { "\($0.tool)/\($0.variant)" }.sorted(), [],
                       "rows whose subject is not registered")
    }

    // spec-example: live-check-record / every caveated tool ends with the caveat
    func testEveryCaveatedToolEndsWithTheCaveat() throws {
        // Check 4: a tool with a subject whose latest row is not passed carries the caveat.
        let latest = MailLiveChecks.latest(try Self.recordText())
        let notPassed = Set(latest.filter { $0.value.value("result") != "passed" }.map { $0.key[0] })
        for (subject, row) in latest where row.value("result") != "passed" {
            XCTAssertFalse(row.value("issue").isEmpty, "\(subject): a latest row that is not passed needs its issue")
        }
        XCTAssertEqual(LiveCheckCaveat.caveatedTools, notPassed,
                       "LiveCheckCaveat.caveatedTools must list exactly the tools with a latest row that is not passed")
        for tool in CheAppleMailMCPServer.defineTools() {
            let description = tool.description ?? ""
            if LiveCheckCaveat.caveatedTools.contains(tool.name) {
                XCTAssertTrue(description.hasSuffix(" " + LiveCheckCaveat.sentence), "\(tool.name) lacks the caveat")
                XCTAssertEqual(description.components(separatedBy: LiveCheckCaveat.sentence).count, 2,
                               "\(tool.name) carries the caveat more than once")
            } else {
                XCTAssertFalse(description.contains(LiveCheckCaveat.sentence), "\(tool.name) carries a stale caveat")
            }
        }
    }

    // spec-example: live-check-record / the page first line and the comparison
    func testThePageFirstLineAndTheComparison() throws {
        // Check 5: the committed page is what the generator produces.
        let page = LiveCheckPage.render(try Self.recordText())
        XCTAssertTrue(page.hasPrefix(LiveCheckPage.firstLine + "\n"))
        XCTAssertEqual(LiveCheckPage.firstLine,
                       "<!-- Generated from docs/live-checks.csv by swift run LiveChecksTool page. Do not edit by hand. -->")
        let committed = try String(contentsOf: Self.repoRoot.appendingPathComponent(MailLiveChecks.pagePath),
                                   encoding: .utf8)
        XCTAssertEqual(committed, page, "\(MailLiveChecks.pagePath) is stale: run `\(MailLiveChecks.pageCommand)`")
    }
}

extension LiveCheckRecordGuardTests {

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
    }
}
