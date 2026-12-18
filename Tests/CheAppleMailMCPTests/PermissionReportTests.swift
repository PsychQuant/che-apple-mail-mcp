import XCTest
import MailSQLite
@testable import CheAppleMailMCP

/// #817 — the `--print-tcc-path` report: each grant maps to a state, each
/// compose path to its availability, and the text says whose states they are.
final class PermissionReportTests: XCTestCase {

    private func report(fda: FDAStatus.Probe = .granted,
                        automation: AutomationStatus.State = .granted,
                        accessibility: AccessibilityStatus.Probe = .granted) -> PermissionReport {
        PermissionReport(binaryPath: "/opt/test/CheAppleMailMCP", version: "9.9.9",
                         fda: fda, automation: automation, accessibility: accessibility)
    }

    private func line(_ text: String, startingWith prefix: String,
                      file: StaticString = #filePath, line: UInt = #line) -> String {
        let found = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init).first { $0.trimmingCharacters(in: .whitespaces).hasPrefix(prefix) }
        XCTAssertNotNil(found, "no line starting with \(prefix) in:\n\(text)", file: file, line: line)
        return found ?? ""
    }

    // MARK: grant states

    func testGrantStatesFollowTheDecisionTable() {
        XCTAssertEqual(PermissionReport.state(of: FDAStatus.Probe.granted), .granted)
        XCTAssertEqual(PermissionReport.state(of: FDAStatus.Probe.denied), .notGranted)
        XCTAssertEqual(PermissionReport.state(of: FDAStatus.Probe.noMailData), .cannotTell)
        XCTAssertEqual(PermissionReport.state(of: FDAStatus.Probe.undetermined), .cannotTell)

        XCTAssertEqual(PermissionReport.state(of: AutomationStatus.State.granted), .granted)
        XCTAssertEqual(PermissionReport.state(of: AutomationStatus.State.denied), .notGranted)
        XCTAssertEqual(PermissionReport.state(of: AutomationStatus.State.notDetermined), .cannotTell)
        XCTAssertEqual(PermissionReport.state(of: AutomationStatus.State.targetNotRunning), .cannotTell)
        XCTAssertEqual(PermissionReport.state(of: AutomationStatus.State.unknown(-50)), .cannotTell)

        XCTAssertEqual(PermissionReport.state(of: AccessibilityStatus.Probe.granted), .granted)
        XCTAssertEqual(PermissionReport.state(of: AccessibilityStatus.Probe.denied), .notGranted)
        XCTAssertEqual(PermissionReport.state(of: AccessibilityStatus.Probe.unsupported), .cannotTell)
    }

    // MARK: compose paths

    // spec-example: permission-check / All paths available
    func testAllPathsAvailable() {
        let r = report()
        XCTAssertEqual(r.availability(of: .directWriteDraft), .available)
        XCTAssertEqual(r.availability(of: .guiCompose), .available)
        XCTAssertEqual(r.availability(of: .openMailto), .available)
        let text = r.text
        XCTAssertTrue(line(text, startingWith: "Direct-write draft").contains("available"))
        XCTAssertFalse(line(text, startingWith: "Direct-write draft").contains("not available"))
        XCTAssertFalse(line(text, startingWith: "GUI compose").contains("not available"))
        XCTAssertTrue(line(text, startingWith: "open_mailto").contains("available"))
    }

    // spec-example: permission-check / Accessibility denied
    func testAccessibilityDenied() {
        let r = report(accessibility: .denied)
        XCTAssertEqual(r.availability(of: .guiCompose), .notAvailable([.accessibility]))
        XCTAssertEqual(r.availability(of: .directWriteDraft), .available)
        XCTAssertEqual(r.availability(of: .openMailto), .available)
        let gui = line(r.text, startingWith: "GUI compose")
        XCTAssertTrue(gui.contains("not available"), gui)
        XCTAssertTrue(gui.contains("Accessibility"), gui)
    }

    // spec-example: permission-check / Mail not running
    func testMailNotRunning() {
        let r = report(automation: .targetNotRunning)
        XCTAssertEqual(r.availability(of: .directWriteDraft), .cannotTell([.automation]))
        XCTAssertEqual(r.availability(of: .guiCompose), .cannotTell([.automation]))
        XCTAssertEqual(r.availability(of: .openMailto), .available)
        let direct = line(r.text, startingWith: "Direct-write draft")
        XCTAssertTrue(direct.contains("cannot tell"), direct)
        XCTAssertTrue(direct.contains("Automation"), direct)
        XCTAssertFalse(direct.contains("not available"), direct)
    }

    // spec-example: permission-check / Denial outranks cannot tell
    func testDenialOutranksCannotTell() {
        let r = report(fda: .denied, automation: .notDetermined)
        XCTAssertEqual(r.availability(of: .directWriteDraft), .notAvailable([.fullDiskAccess]))
        let direct = line(r.text, startingWith: "Direct-write draft")
        XCTAssertTrue(direct.contains("not available"), direct)
        XCTAssertTrue(direct.contains("Full Disk Access"), direct)
        XCTAssertFalse(direct.contains("Automation"), direct)
    }

    func testTheReportNamesTheConditionsItCannotSee() {
        let text = report().text
        XCTAssertTrue(text.contains("CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1"), text)
        XCTAssertTrue(text.contains("CHE_MAIL_APP_ACCESS"), text)
        XCTAssertTrue(text.contains("never"), text)
    }

    // MARK: whose states

    // spec-example: permission-check / Report names the check tools
    func testReportNamesTheCheckTools() {
        for r in [report(), report(fda: .denied, automation: .targetNotRunning, accessibility: .unsupported)] {
            let text = r.text
            XCTAssertTrue(text.contains("check_fda"), text)
            XCTAssertTrue(text.contains("check_automation"), text)
            XCTAssertTrue(text.contains("check_accessibility"), text)
            XCTAssertTrue(text.contains("this binary's own grant"), text)
            XCTAssertTrue(text.contains("/opt/test/CheAppleMailMCP"), text)
        }
    }
}
