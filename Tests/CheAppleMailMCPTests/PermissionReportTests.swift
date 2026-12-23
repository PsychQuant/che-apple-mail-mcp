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
        XCTAssertEqual(line(text, startingWith: "Direct-write draft").trimmingCharacters(in: .whitespaces),
                       "Direct-write draft: available")
        XCTAssertEqual(line(text, startingWith: "GUI compose").trimmingCharacters(in: .whitespaces),
                       "GUI compose: available")
        XCTAssertEqual(line(text, startingWith: "open_mailto").trimmingCharacters(in: .whitespaces),
                       "open_mailto: available — needs no permission")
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

    // MARK: probe result codes

    // spec-example: permission-check / Unexpected open error is not missing Mail data
    func testUnexpectedOpenErrorIsNotMissingMailData() {
        let unexpected = line(report(fda: .undetermined).text, startingWith: "Full Disk Access:")
        let missing = line(report(fda: .noMailData).text, startingWith: "Full Disk Access:")
        XCTAssertTrue(unexpected.contains("cannot tell [undetermined]"), unexpected)
        XCTAssertTrue(missing.contains("cannot tell [no-mail-data]"), missing)
    }

    // spec-example: permission-check / Mail not running has its own code
    func testMailNotRunningHasItsOwnCode() {
        let automation = line(report(automation: .targetNotRunning).text, startingWith: "Automation (Mail):")
        XCTAssertTrue(automation.contains("cannot tell [mail-not-running]"), automation)
    }

    func testEveryProbeResultHasADistinctCode() {
        let fda: [FDAStatus.Probe] = [.granted, .denied, .noMailData, .undetermined]
        let automation: [AutomationStatus.State] = [.granted, .denied, .notDetermined, .targetNotRunning, .unknown(-50)]
        let accessibility: [AccessibilityStatus.Probe] = [.granted, .denied, .unsupported]
        XCTAssertEqual(Set(fda.map { report(fda: $0).code(.fullDiskAccess) }).count, fda.count)
        XCTAssertEqual(Set(automation.map { report(automation: $0).code(.automation) }).count, automation.count)
        XCTAssertEqual(Set(accessibility.map { report(accessibility: $0).code(.accessibility) }).count,
                       accessibility.count)
        XCTAssertEqual(report(automation: .unknown(-50)).code(.automation), "unknown -50")
    }

    // spec-example: permission-check / A newline in the binary path is escaped
    func testANewlineInTheBinaryPathIsEscaped() {
        let r = PermissionReport(binaryPath: "/opt/a\nb/CheAppleMailMCP", version: "9.9.9",
                                 fda: .granted, automation: .granted, accessibility: .granted)
        let text = r.text
        XCTAssertTrue(text.contains("Binary: /opt/a\\u{000A}b/CheAppleMailMCP"), text)
        XCTAssertFalse(text.split(separator: "\n").contains { $0.hasPrefix("b/") }, text)
    }

    // MARK: whose states

    // spec-example: permission-check / Responsible process is not ruled out
    func testResponsibleProcessIsNotRuledOut() {
        let text = report().text
        XCTAssertFalse(text.contains("not this binary"), text)
        XCTAssertEqual(text.components(separatedBy: "this binary only when it is its own responsible process").count - 1,
                       1, text)
    }

    // spec-example: permission-check / Report names the responsible process
    func testReportNamesTheResponsibleProcess() {
        var r = report()
        XCTAssertFalse(r.text.contains("Responsible process:"), r.text)
        r.responsible = ResponsibleProcess(pid: 7, path: "/Applications/H\nost", isSelf: false)
        XCTAssertTrue(r.text.contains("\nResponsible process: /Applications/H\\u{000A}ost\n"), r.text)
        r.responsible = ResponsibleProcess(pid: 7, path: "/b/CheAppleMailMCP", isSelf: true)
        XCTAssertTrue(r.text.contains("\nResponsible process: /b/CheAppleMailMCP (this binary)\n"), r.text)
        XCTAssertNotNil(InstallCheck.parseReport(r.text), "--check-installs must still read the report")
    }

    // spec-example: permission-check / Report names the check tools
    func testReportNamesTheCheckTools() {
        for r in [report(), report(fda: .denied, automation: .targetNotRunning, accessibility: .unsupported)] {
            let text = r.text
            XCTAssertTrue(text.contains("check_fda"), text)
            XCTAssertTrue(text.contains("check_automation"), text)
            XCTAssertTrue(text.contains("check_accessibility"), text)
            XCTAssertTrue(text.contains("all three are judged for the process macOS holds responsible"), text)
            XCTAssertFalse(text.contains("own grant"), "Automation is not always this binary's own: \(text)")
            XCTAssertTrue(text.contains("/opt/test/CheAppleMailMCP"), text)
        }
    }
}
