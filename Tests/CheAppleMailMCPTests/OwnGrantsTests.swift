import XCTest
import MailSQLite
@testable import CheAppleMailMCP

/// #772 — whether the server uses its own grants. The decision is a pure function; the real binary is
/// started only to show that a switch keeps the pid and makes it its own responsible process.
final class OwnGrantsTests: XCTestCase {

    private typealias Snapshot = OwnGrants.Snapshot
    private typealias State = PermissionReport.GrantState

    private let host = ResponsibleProcess(pid: 4242, path: "/Applications/Host.app/Contents/MacOS/Host", isSelf: false)

    private func snapshot(_ fda: State, _ automation: State, _ accessibility: State) -> Snapshot {
        Snapshot(fullDiskAccess: fda, automation: automation, accessibility: accessibility)
    }

    private func decide(mode: RunMode = .server, setting: OwnGrants.Setting = .auto, switched: Bool = false,
                        responsible: ResponsibleProcess?? = nil, host hostStates: Snapshot,
                        own: Snapshot?) -> OwnGrants.Decision {
        OwnGrants.decide(mode: mode, setting: setting, switched: switched, responsible: responsible ?? host,
                         host: { hostStates }, own: { own })
    }

    // MARK: the comparison

    // spec-example: permission-check / Gains a permission and loses none
    func testSwitchesWhenItGainsAndLosesNothing() {
        XCTAssertEqual(decide(host: snapshot(.notGranted, .granted, .notGranted),
                              own: snapshot(.notGranted, .granted, .granted)),
                       .switchToOwn(.gains([.accessibility])))
        XCTAssertEqual(decide(host: snapshot(.cannotTell, .notGranted, .notGranted),
                              own: snapshot(.granted, .notGranted, .granted)),
                       .switchToOwn(.gains([.fullDiskAccess, .accessibility])))
    }

    // spec-example: permission-check / Would lose Full Disk Access
    func testStaysWhenSwitchingWouldLoseAPermission() {
        XCTAssertEqual(decide(host: snapshot(.granted, .granted, .notGranted),
                              own: snapshot(.notGranted, .granted, .granted)),
                       .stay(.wouldLose([.fullDiskAccess])))
    }

    func testAnUnknownStateIsNotWorthAWorkingPermission() {
        XCTAssertEqual(decide(host: snapshot(.notGranted, .granted, .granted),
                              own: snapshot(.granted, .cannotTell, .granted)),
                       .stay(.wouldLose([.automation])))
    }

    // spec-example: permission-check / Mail is closed
    func testStaysWhenMailIsClosedAndAutomationCannotBeRead() {
        XCTAssertEqual(decide(host: snapshot(.notGranted, .cannotTell, .notGranted),
                              own: snapshot(.granted, .cannotTell, .granted)),
                       .stay(.automationUnknown))
    }

    func testAutomationThatWouldPromptCountsAsNotGranted() {
        XCTAssertEqual(Snapshot.automationState(.notDetermined), .notGranted)
        XCTAssertEqual(Snapshot.automationState(.denied), .notGranted)
        XCTAssertEqual(Snapshot.automationState(.granted), .granted)
        XCTAssertEqual(Snapshot.automationState(.targetNotRunning), .cannotTell)
        XCTAssertEqual(Snapshot.automationState(.unknown(-50)), .cannotTell)
    }

    /// All 27 × 27 pairs: a switch never loses a granted permission, never risks Automation nobody could
    /// read, and always adds one.
    func testNoCombinationSwitchesAtALossOrForNothing() {
        let states: [State] = [.granted, .notGranted, .cannotTell]
        let all = states.flatMap { f in states.flatMap { a in states.map { snapshot(f, a, $0) } } }
        var switches = 0
        for hostStates in all {
            for own in all {
                let grants = PermissionReport.Grant.allCases
                let loses = grants.contains { hostStates[$0] == .granted && own[$0] != .granted }
                    || (hostStates.automation == .cannotTell && own.automation != .granted)
                let gains = grants.contains { hostStates[$0] != .granted && own[$0] == .granted }
                guard case .switchToOwn = decide(host: hostStates, own: own) else {
                    XCTAssertTrue(loses || !gains, "stayed: \(hostStates) / \(own)")
                    continue
                }
                switches += 1
                XCTAssertTrue(gains && !loses, "switched: \(hostStates) / \(own)")
            }
        }
        XCTAssertGreaterThan(switches, 0)
    }

    // MARK: what comes before the comparison

    func testAHostWithEveryGrantIsKeptWithoutStartingTheProbe() {
        let decision = OwnGrants.decide(
            mode: .server, setting: .auto, switched: false, responsible: host,
            host: { self.snapshot(.granted, .granted, .granted) },
            own: { XCTFail("the probe must not start"); return nil })
        XCTAssertEqual(decision, .stay(.hostHasEveryGrant))
    }

    func testReasonsToStayThatReadNoGrant() {
        func stay(mode: RunMode = .server, setting: OwnGrants.Setting = .auto, switched: Bool = false,
                  responsible: ResponsibleProcess?) -> OwnGrants.Decision {
            OwnGrants.decide(mode: mode, setting: setting, switched: switched, responsible: responsible,
                             host: { XCTFail("host read"); return self.snapshot(.notGranted, .notGranted, .notGranted) },
                             own: { XCTFail("own read"); return nil })
        }
        let itself = ResponsibleProcess(pid: 1, path: "/b", isSelf: true)
        XCTAssertEqual(stay(responsible: itself), .stay(.alreadyResponsible))
        XCTAssertEqual(stay(responsible: nil), .stay(.responsibleProcessUnknown))
        XCTAssertEqual(stay(switched: true, responsible: host), .stay(.alreadySwitched))
        XCTAssertEqual(stay(setting: .always, switched: true, responsible: host), .stay(.alreadySwitched))
        XCTAssertEqual(stay(setting: .never, responsible: host), .stay(.turnedOff))
        XCTAssertEqual(stay(mode: .setup, setting: .never, responsible: host), .stay(.turnedOff))
        for mode: RunMode in [.version, .ownGrants, .usageError("x"), .setDirectTransportCredential(address: "a"),
                              .forgetDirectTransportSend(messageID: "m"), .draftReview([]),
                              .archiveRegistry([]), .archiveDistribution([])] {
            XCTAssertEqual(stay(mode: mode, setting: .always, responsible: host), .stay(.modeReadsNoGrants))
        }
    }

    func testUnreadableGrantsAndNothingToGainStay() {
        let none = snapshot(.notGranted, .notGranted, .notGranted)
        XCTAssertEqual(decide(host: none, own: nil), .stay(.grantsUnreadable))
        XCTAssertEqual(OwnGrants.decide(mode: .server, setting: .auto, switched: false, responsible: host,
                                        host: { nil }, own: { XCTFail("own read"); return nil }),
                       .stay(.grantsUnreadable))
        XCTAssertEqual(decide(host: none, own: none), .stay(.nothingToGain))
    }

    func testAlwaysAndTheModesAboutThisBinarySwitchWithoutComparing() {
        let full = snapshot(.granted, .granted, .granted)
        XCTAssertEqual(decide(setting: .always, host: full, own: nil), .switchToOwn(.requested))
        XCTAssertEqual(decide(mode: .setup, host: full, own: nil), .switchToOwn(.modeShowsOwnGrants))
        XCTAssertEqual(decide(mode: .checkInstalls, host: full, own: nil), .switchToOwn(.modeShowsOwnGrants))
    }

    func testSettingValues() {
        XCTAssertEqual(OwnGrants.Setting(nil), .auto)
        XCTAssertEqual(OwnGrants.Setting(""), .auto)
        XCTAssertEqual(OwnGrants.Setting("auto"), .auto)
        XCTAssertEqual(OwnGrants.Setting("always"), .always)
        XCTAssertEqual(OwnGrants.Setting("never"), .never)
        XCTAssertEqual(OwnGrants.Setting("1"), .unrecognized)
    }

    // MARK: text

    func testTheNoteNamesTheHostAndWhatWouldBeLost() throws {
        let kept = try XCTUnwrap(OwnGrants.note(.stay(.wouldLose([.fullDiskAccess])), responsible: host))
        XCTAssertTrue(kept.contains(host.path) && kept.contains("under Full Disk Access in System Settings"), kept)
        XCTAssertFalse(kept.contains("--setup"), kept)
        // System Settings has no way to add an Automation entry by hand.
        let automation = try XCTUnwrap(OwnGrants.note(.stay(.wouldLose([.automation])), responsible: host))
        XCTAssertTrue(automation.contains("--setup") && !automation.contains("in System Settings"), automation)
        let closed = try XCTUnwrap(OwnGrants.note(.stay(.automationUnknown), responsible: host))
        XCTAssertTrue(closed.contains("Open Mail"), closed)
        let switched = try XCTUnwrap(OwnGrants.note(.switchToOwn(.gains([.accessibility])), responsible: host))
        XCTAssertTrue(switched.contains("Accessibility") && switched.contains("CHE_MAIL_OWN_GRANTS=never"), switched)
        XCTAssertNil(OwnGrants.note(.stay(.hostHasEveryGrant), responsible: host))
        XCTAssertNil(OwnGrants.note(.stay(.alreadyResponsible), responsible: host))
    }

    // MARK: the probe line

    func testTheProbeLineRoundTripsAndRejectsAnythingElse() {
        let states: [State] = [.granted, .notGranted, .cannotTell]
        for f in states { for a in states { for x in states {
            for itself in [true, false] {
                let reading = OwnGrants.Reading(snapshot: snapshot(f, a, x), isSelfResponsible: itself)
                XCTAssertEqual(OwnGrants.Reading(line: reading.line + "\n"), reading)
            }
        } } }
        for bad in ["", "own-grants/1", "own-grants/2 self granted granted granted", "own-grants/1 self granted granted",
                    "own-grants/1 self granted granted yes", "own-grants/1 other granted granted granted",
                    "own-grants/1 self granted granted granted granted", "6.1.0"] {
            XCTAssertNil(OwnGrants.Reading(line: bad), bad)
        }
    }

    func testAProbeThatHangsOrAnswersSomethingElseIsNil() throws {
        let started = Date()
        XCTAssertNil(OwnGrants.probe(path: "/bin/sleep", arguments: ["600"], disclaimed: true, timeout: 0.5))
        // Not a limit on speed: it shows the 600 s child was not waited for.
        XCTAssertLessThan(Date().timeIntervalSince(started), 300)
        XCTAssertNil(OwnGrants.probe(path: "/bin/echo", arguments: ["hello"], disclaimed: true, timeout: 60))
        XCTAssertNil(OwnGrants.probe(path: "/nonexistent/binary", arguments: [], disclaimed: false, timeout: 60))
        XCTAssertEqual(OwnGrants.probe(path: "/bin/echo", arguments: ["own-grants/1 host granted cannot-tell not-granted"],
                                       disclaimed: false, timeout: 60),
                       OwnGrants.Reading(snapshot: snapshot(.granted, .cannotTell, .notGranted), isSelfResponsible: false))
    }

    // MARK: the real binary

    private func run(_ arguments: [String], _ extra: [String: String]) throws -> (pid: pid_t, out: String, err: String) {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: binary.path), "server executable not built")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["out", "err"].map { folder.appendingPathComponent($0) }
        for file in files { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment
            .filter { !$0.key.hasPrefix("CHE_MAIL_OWN_GRANTS") }.merging(extra) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = try FileHandle(forWritingTo: files[0])
        process.standardError = try FileHandle(forWritingTo: files[1])
        try process.run()
        let pid = process.processIdentifier
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return (pid, try String(contentsOf: files[0], encoding: .utf8), try String(contentsOf: files[1], encoding: .utf8))
    }

    // spec-example: permission-check / The switch makes the binary its own responsible process
    func testAlwaysMakesTheRealBinaryItsOwnResponsibleProcess() throws {
        let never = try run(["--print-tcc-path"], ["CHE_MAIL_OWN_GRANTS": "never"])
        XCTAssertTrue(never.out.contains("Responsible process: "), never.out)
        XCTAssertFalse(never.err.contains("own grants:"), never.err)
        // Some sessions make every child its own responsible process; there is nothing to switch from there.
        try XCTSkipIf(never.out.contains("(this binary)"), "no other responsible process in this session")
        let always = try run(["--print-tcc-path"], ["CHE_MAIL_OWN_GRANTS": "always"])
        let line = always.out.components(separatedBy: "\n").first { $0.hasPrefix("Responsible process: ") }
        XCTAssertTrue(line?.hasSuffix("CheAppleMailMCP (this binary)") == true, always.out)
        XCTAssertFalse(always.err.contains("could not switch"), always.err)
        XCTAssertEqual(always.err.components(separatedBy: "own grants: macOS is asked").count, 2, always.err)
    }

    /// The probe child must be its own responsible process in any session.
    func testADisclaimedProbeOfTheRealBinaryIsItsOwnResponsibleProcess() throws {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: binary.path), "server executable not built")
        let reading = try XCTUnwrap(OwnGrants.probe(path: binary.path, disclaimed: true, timeout: 60))
        XCTAssertTrue(reading.isSelfResponsible)
    }

    func testTheProbeFlagPrintsOneParsableLine() throws {
        let output = try run(["--own-grants"], [:]).out
        XCTAssertNotNil(OwnGrants.Reading(line: output), output)
        XCTAssertEqual(output.filter { $0 == "\n" }.count, 1, output)
    }
}
