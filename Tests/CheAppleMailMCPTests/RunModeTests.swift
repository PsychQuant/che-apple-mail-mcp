import XCTest
@testable import CheAppleMailMCP

/// #213 — `--setup` / `--check-fda` must divert before the stdio server starts,
/// and crucially the no-flag default must stay `.server` so the MCP path is
/// untouched. These pin the dispatch contract.
final class RunModeTests: XCTestCase {

    func testNoFlagsDefaultsToServer() {
        XCTAssertEqual(RunMode.parse(["/usr/bin/CheAppleMailMCP"]), .server)
        XCTAssertEqual(RunMode.parse([]), .server)
    }

    func testSetupFlagSelectsSetup() {
        XCTAssertEqual(RunMode.parse(["bin", "--setup"]), .setup)
    }

    func testCheckFdaFlagSelectsCheckFDA() {
        XCTAssertEqual(RunMode.parse(["bin", "--check-fda"]), .checkFDA)
    }

    func testSetupWinsOverCheckFda() {
        // If both are present the GUI (richer) wins — deterministic, not argv-order dependent.
        XCTAssertEqual(RunMode.parse(["bin", "--check-fda", "--setup"]), .setup)
        XCTAssertEqual(RunMode.parse(["bin", "--setup", "--check-fda"]), .setup)
    }

    func testUnknownFlagsAreIgnoredAndStayServer() {
        // An unrecognized flag must NOT divert — the stdio MCP path is the default.
        XCTAssertEqual(RunMode.parse(["bin", "--verbose", "--whatever"]), .server)
    }

    /// #772: internal, and only as the whole command line.
    func testOwnGrantsFlagIsTheWholeCommandLine() {
        XCTAssertEqual(RunMode.parse(["bin", "--own-grants"]), .ownGrants)
        XCTAssertEqual(RunMode.parse(["bin", "--own-grants", "--setup"]), .setup)
    }

    /// #900: the arguments after the flag are file names, whatever they look like.
    func testDraftReviewKeepsEverythingAfterTheFlag() {
        XCTAssertEqual(RunMode.parse(["bin", "--draft-review", "prepare", "--source", "--setup"]),
                       .draftReview(["prepare", "--source", "--setup"]))
        XCTAssertEqual(RunMode.parse(["bin", "--draft-review"]), .draftReview([]))
        XCTAssertEqual(RunMode.parse(["bin", "--archive-registry", "match", "--workspace", "--version"]), .archiveRegistry(["match", "--workspace", "--version"]))
        XCTAssertEqual(RunMode.parse(["bin", "--archive-distribution", "--check-fda"]), .archiveDistribution(["--check-fda"]))
        XCTAssertEqual(RunMode.parse(["bin", "--version", "--draft-review"]), .version)
    }

    // spec-example: permission-check / Flag wins over setup
    func testPrintTCCPathWinsOverSetup() {
        XCTAssertEqual(RunMode.parse(["bin", "--setup", "--print-tcc-path"]), .printTCCPath)
        XCTAssertEqual(RunMode.parse(["bin", "--print-tcc-path"]), .printTCCPath)
        XCTAssertEqual(RunMode.parse(["bin", "--check-fda", "--print-tcc-path"]), .printTCCPath)
        XCTAssertEqual(RunMode.parse(["bin", "--print-tcc-path", "--version"]), .printTCCPath)
    }

    // spec-example: permission-check / Check-installs wins over version
    func testCheckInstallsWinsOverVersion() {
        XCTAssertEqual(RunMode.parse(["bin", "--version", "--check-installs"]), .checkInstalls)
        XCTAssertEqual(RunMode.parse(["bin", "--check-installs", "--version"]), .checkInstalls)
        XCTAssertEqual(RunMode.parse(["bin", "--print-tcc-path", "--check-installs"]), .checkInstalls)
        XCTAssertEqual(RunMode.parse(["bin", "--check-installs"]), .checkInstalls)
        guard case .usageError = RunMode.parse(["bin", "--direct-transport-forget", "<a@x>", "--check-installs"]) else {
            return XCTFail("a direct-transport command with --check-installs should be a usage error")
        }
    }

    // spec-example: permission-check / Direct-transport command keeps its rule
    func testDirectTransportCommandKeepsItsRuleWithPrintTCCPath() {
        for argv in [["bin", "--direct-transport-forget", "<a@x>", "--print-tcc-path"],
                     ["bin", "--print-tcc-path", "--direct-transport-set-credential", "a@x"]] {
            guard case .usageError = RunMode.parse(argv) else {
                return XCTFail("\(argv) should be a usage error")
            }
        }
    }
}
