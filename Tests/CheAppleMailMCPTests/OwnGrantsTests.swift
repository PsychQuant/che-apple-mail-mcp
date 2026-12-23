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
        XCTAssertEqual(decide(host: snapshot(.cannotTell, .cannotTell, .notGranted),
                              own: snapshot(.granted, .cannotTell, .granted)),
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

    /// All 27 × 27 pairs: a switch never loses a granted permission and always adds one.
    func testNoCombinationSwitchesAtALossOrForNothing() {
        let states: [State] = [.granted, .notGranted, .cannotTell]
        let all = states.flatMap { f in states.flatMap { a in states.map { snapshot(f, a, $0) } } }
        var switches = 0
        for hostStates in all {
            for own in all {
                let grants = PermissionReport.Grant.allCases
                let loses = grants.contains { hostStates[$0] == .granted && own[$0] != .granted }
                let gains = grants.contains { hostStates[$0] != .granted && own[$0] == .granted }
                guard case .switchToOwn = decide(host: hostStates, own: own) else {
                    XCTAssertTrue(loses || !gains, "stayed: \(hostStates.line) / \(own.line)")
                    continue
                }
                switches += 1
                XCTAssertTrue(gains && !loses, "switched: \(hostStates.line) / \(own.line)")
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
                              .forgetDirectTransportSend(messageID: "m")] {
            XCTAssertEqual(stay(mode: mode, setting: .always, responsible: host), .stay(.modeReadsNoGrants))
        }
    }

    func testUnreadableOwnGrantsAndNothingToGainStay() {
        let none = snapshot(.notGranted, .notGranted, .notGranted)
        XCTAssertEqual(decide(host: none, own: nil), .stay(.ownGrantsUnreadable))
        XCTAssertEqual(decide(host: none, own: none), .stay(.nothingToGain))
    }

    func testAlwaysAndTheSetupWindowSwitchWithoutComparing() {
        let full = snapshot(.granted, .granted, .granted)
        XCTAssertEqual(decide(setting: .always, host: full, own: nil), .switchToOwn(.requested))
        XCTAssertEqual(decide(mode: .setup, host: full, own: nil), .switchToOwn(.setupWindow))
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
        XCTAssertTrue(kept.contains(host.path) && kept.contains("Full Disk Access"), kept)
        let switched = try XCTUnwrap(OwnGrants.note(.switchToOwn(.gains([.accessibility])), responsible: host))
        XCTAssertTrue(switched.contains("Accessibility") && switched.contains("CHE_MAIL_OWN_GRANTS=never"), switched)
        XCTAssertNil(OwnGrants.note(.stay(.hostHasEveryGrant), responsible: host))
        XCTAssertNil(OwnGrants.note(.stay(.alreadyResponsible), responsible: host))
    }

    // MARK: the probe line

    func testTheProbeLineRoundTripsAndRejectsAnythingElse() {
        let states: [State] = [.granted, .notGranted, .cannotTell]
        for f in states { for a in states { for x in states {
            let s = snapshot(f, a, x)
            XCTAssertEqual(Snapshot(line: s.line + "\n"), s)
        } } }
        for bad in ["", "own-grants/1", "own-grants/2 granted granted granted", "own-grants/1 granted granted",
                    "own-grants/1 granted granted yes", "own-grants/1 granted granted granted granted", "6.1.0"] {
            XCTAssertNil(Snapshot(line: bad), bad)
        }
    }

    func testAProbeThatHangsOrAnswersSomethingElseIsNil() throws {
        let started = Date()
        XCTAssertNil(OwnGrants.probeOwn(path: "/bin/sleep", arguments: ["600"], timeout: 0.5))
        // Not a limit on speed: it shows the 600 s child was not waited for.
        XCTAssertLessThan(Date().timeIntervalSince(started), 300)
        XCTAssertNil(OwnGrants.probeOwn(path: "/bin/echo", arguments: ["hello"], timeout: 60))
        XCTAssertNil(OwnGrants.probeOwn(path: "/nonexistent/binary", arguments: [], timeout: 60))
        XCTAssertEqual(OwnGrants.probeOwn(path: "/bin/echo", arguments: ["own-grants/1 granted cannot-tell not-granted"],
                                          timeout: 60),
                       snapshot(.granted, .cannotTell, .notGranted))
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
        let always = try run(["--print-tcc-path"], ["CHE_MAIL_OWN_GRANTS": "always"])
        let line = always.out.components(separatedBy: "\n").first { $0.hasPrefix("Responsible process: ") }
        XCTAssertTrue(line?.hasSuffix("CheAppleMailMCP (this binary)") == true, always.out)
        XCTAssertFalse(always.err.contains("could not switch"), always.err)
        if !never.out.contains("(this binary)") {
            XCTAssertEqual(always.err.components(separatedBy: "own grants: macOS is asked").count, 2, always.err)
        }
    }

    func testTheProbeFlagPrintsOneParsableLine() throws {
        let output = try run(["--own-grants"], [:]).out
        XCTAssertNotNil(Snapshot(line: output), output)
        XCTAssertEqual(output.filter { $0 == "\n" }.count, 1, output)
    }
}
