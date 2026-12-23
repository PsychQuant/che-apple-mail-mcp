import XCTest
@testable import MailSQLite

/// The advice in the FDA-denied text: grant this binary (#772), say which process macOS checks right now,
/// and mention the other permission a switch to the binary's own grants must not lose. #211 named the
/// binary when that did nothing, #214 the terminal, which is wrong for a background session.
final class FullDiskAccessHelpTests: XCTestCase {

    func testGuidanceContainsSettingsDeepLink() {
        let msg = FullDiskAccessHelp.guidance(reason: "Test reason.")
        XCTAssertTrue(
            msg.contains("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"),
            "guidance must deep-link to the Full Disk Access settings pane; got: \(msg)"
        )
    }

    func testGuidanceSaysToGrantThisBinaryAndWhichProcessIsChecked() {
        let msg = FullDiskAccessHelp.guidance(reason: "x")
        XCTAssertTrue(msg.contains("Add and enable \(FullDiskAccessHelp.binaryPath())"), msg)
        XCTAssertTrue(msg.contains("responsible process"), msg)
        XCTAssertTrue(msg.contains(ResponsibleProcess.sentence(.current())), msg)
        XCTAssertTrue(msg.contains("/mcp"), "the choice is made at start-up, so it must say to reconnect; got: \(msg)")
        XCTAssertTrue(msg.contains("Accessibility"), msg)
    }

    func testResponsibleProcessSentence() {
        let app = ResponsibleProcess(pid: 7, path: "/Applications/Host.app/Contents/MacOS/Host", isSelf: false)
        XCTAssertTrue(ResponsibleProcess.sentence(app).contains("the app that started this server: \(app.path)"))
        let itself = ResponsibleProcess(pid: 7, path: "/b/CheAppleMailMCP", isSelf: true)
        XCTAssertTrue(ResponsibleProcess.sentence(itself).contains("this server's own grant: /b/CheAppleMailMCP"))
        XCTAssertTrue(ResponsibleProcess.sentence(nil).contains("did not say"))
    }

    func testTheResponsibleProcessOfThisTestRunIsFound() throws {
        let process = try XCTUnwrap(ResponsibleProcess.current())
        XCTAssertTrue(process.path.hasPrefix("/"), process.path)
        XCTAssertEqual(process.isSelf, process.pid == getpid())
    }

    func testBinaryPathIsNonEmpty() {
        XCTAssertFalse(FullDiskAccessHelp.binaryPath().isEmpty)
    }

    /// #537 — when the grant is already in place, "grant it and reopen the app" is
    /// the wrong advice: the server may only need to retry opening the index.
    func testUnavailableSuffixPointsAtCheckFdaForAnAlreadyGrantedCase() {
        let s = FullDiskAccessHelp.unavailableSuffix()
        XCTAssertTrue(s.contains("check_fda"), "suffix should point at check_fda, which retries the open; got: \(s)")
        XCTAssertTrue(s.contains("already"), "suffix should address the already-granted case; got: \(s)")
    }

    func testUnavailableSuffixSaysToGrantThisBinary() {
        let s = FullDiskAccessHelp.unavailableSuffix()
        XCTAssertTrue(s.contains("Privacy_AllFiles"), "suffix must carry the deep-link; got: \(s)")
        XCTAssertTrue(s.contains("Full Disk Access"), "suffix must name Full Disk Access; got: \(s)")
        XCTAssertTrue(
            s.contains("reconnect"),
            "suffix must say to reconnect, because the choice is made at start-up; got: \(s)"
        )
        XCTAssertTrue(
            s.contains(FullDiskAccessHelp.binaryPath()),
            "suffix must name the binary to grant; got: \(s)"
        )
    }

    func testEnvelopeIndexReaderMissingDatabaseThrowsActionableMessage() {
        // A non-existent DB path is the FDA-denied / wrong-path failure surface.
        // Pass a non-nil accountMapping so init does not touch the real account map.
        XCTAssertThrowsError(
            try EnvelopeIndexReader(databasePath: "/nonexistent/Mail/Envelope Index",
                                    accountMapping: [:])
        ) { error in
            let desc = (error as? MailSQLiteError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(desc.contains("Privacy_AllFiles"),
                          "missing-DB error must be actionable (deep-link); got: \(desc)")
            XCTAssertTrue(desc.lowercased().contains("responsible process"),
                          "missing-DB error must name the responsible-process mechanism; got: \(desc)")
        }
    }
}
