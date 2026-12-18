import Darwin
import Foundation
import XCTest
import MailSQLite
@testable import CheAppleMailMCP

/// #817 — `--check-installs`: the locator, the identity check, the supervisor and the classification.
/// Fixtures live under the resolved temporary folder, so no path in them goes through `/var`.
final class InstallCheckTests: XCTestCase {

    private var home = ""

    override func setUpWithError() throws {
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else { return XCTFail("no temp folder") }
        var template = Array((base + "/install-check-tests.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return XCTFail("mkdtemp failed") }
        home = String(cString: made)
    }

    override func tearDownWithError() throws {
        // Restore permissions so the fixture can be removed.
        if let walker = FileManager.default.enumerator(atPath: home) {
            for case let relative as String in walker { chmod(home + "/" + relative, 0o755) }
        }
        chmod(home, 0o755)
        try? FileManager.default.removeItem(atPath: home)
    }

    // MARK: fixtures

    private var extensions: String { home + "/Library/Application Support/Claude/Claude Extensions" }

    private func makeFolder(_ path: String) {
        XCTAssertNoThrow(try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true))
    }

    /// A script that records each argument list in `<name>.log` and answers like the binary.
    @discardableResult
    private func recorder(at path: String, name: String, version: String = "6.1.0") -> String {
        let log = home + "/\(name).log"
        let report = PermissionReport(binaryPath: path, version: version, fda: .granted, automation: .granted,
                                      accessibility: .granted).text
        let script = """
        #!/bin/sh
        printf '%s\\n' "$*" >> '\(log)'
        cat <<'REPORT'
        \(report)
        REPORT
        """
        write(script, to: path)
        return log
    }

    private func write(_ text: String, to path: String, mode: mode_t = 0o755) {
        makeFolder((path as NSString).deletingLastPathComponent)
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data(text.utf8)))
        chmod(path, mode)
    }

    private func calls(_ log: String) -> [String] {
        guard let text = try? String(contentsOfFile: log, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    private func extensionFolder(_ name: String = "local.mcpb.che-cheng.che-apple-mail-mcp",
                                 manifestName: String = "che-apple-mail-mcp", version: String? = "6.1.0") -> String {
        let folder = extensions + "/" + name
        makeFolder(folder + "/server")
        var fields = ["name": manifestName]
        if let version { fields["version"] = version }
        let manifest = try! JSONSerialization.data(withJSONObject: fields)
        XCTAssertTrue(FileManager.default.createFile(atPath: folder + "/manifest.json", contents: manifest))
        return folder
    }

    /// A Claude Code install: the recording binary in `~/bin` and the wrapper's version file.
    @discardableResult
    private func codeInstall(name: String = "code", declared: String? = "6.1.0") -> String {
        let log = recorder(at: home + "/bin/CheAppleMailMCP", name: name)
        if let declared { write(declared + "\n", to: home + "/bin/.CheAppleMailMCP.version", mode: 0o644) }
        return log
    }

    private func check(selfPath: String = "/nonexistent/CheAppleMailMCP") -> InstallCheck.Result {
        InstallCheck.check(home: home, selfPath: selfPath, selfReport: {
            PermissionReport(binaryPath: selfPath, version: "x", fda: .granted, automation: .granted, accessibility: .granted)
        })
    }

    private func processExists(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    private func waitForFile(_ path: String) -> String? {
        for _ in 0..<100 {
            if let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty { return text }
            usleep(20_000)
        }
        return nil
    }

    // MARK: classification

    // spec-example: permission-check / An old binary is reported as needing an update
    func testAnOldBinaryIsReportedAsNeedingAnUpdate() {
        let run = SupervisedRun(outcome: .exited(0), stdout: Data("6.0.0\n".utf8), stderr: Data())
        XCTAssertEqual(InstallCheck.classify(run), .needsUpdate(version: "6.0.0"))
    }

    // spec-example: permission-check / A new binary's report is read
    func testANewBinarysReportIsRead() {
        let text = PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                    accessibility: .granted).text
        let run = SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data())
        guard case .report(let grants, let paths) = InstallCheck.classify(run) else { return XCTFail("not a report") }
        XCTAssertEqual(grants.map(\.state), ["granted", "granted", "granted"])
        XCTAssertEqual(paths.map(\.availability), ["available", "available", "available"])
    }

    func testEveryPairThePermissionReportPrintsIsAccepted() {
        let reports = [
            PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .undetermined, automation: .unknown(-50),
                             accessibility: .unsupported),
            PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .noMailData, automation: .targetNotRunning,
                             accessibility: .denied),
            PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .denied, automation: .notDetermined,
                             accessibility: .granted),
        ]
        for report in reports {
            let run = SupervisedRun(outcome: .exited(0), stdout: Data(report.text.utf8), stderr: Data())
            guard case .report = InstallCheck.classify(run) else { return XCTFail(report.text) }
        }
    }

    // spec-example: permission-check / A contradictory pair is a failed run
    func testAContradictoryPairIsAFailedRun() {
        let text = PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                    accessibility: .granted).text
            .replacingOccurrences(of: "Accessibility: granted [granted]", with: "Accessibility: granted [denied]")
        let run = SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data())
        guard case .failed = InstallCheck.classify(run) else { return XCTFail("accepted a contradictory pair") }
    }

    func testVersionsThatAreNotPlainAreNotOldReleases() {
        for text in ["6.1.0\n", "6.01.0\n", "6.0.0-rc.1\n", "6.0.0 \n", "6.0.0\n\n", "v6.0.0\n"] {
            let run = SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data())
            if case .needsUpdate = InstallCheck.classify(run) { XCTFail("\(text.debugDescription) read as an old release") }
        }
        let withStderr = SupervisedRun(outcome: .exited(0), stdout: Data("6.0.0\n".utf8), stderr: Data("x".utf8))
        if case .needsUpdate = InstallCheck.classify(withStderr) { XCTFail("stderr ignored") }
    }

    // MARK: locating

    // spec-example: permission-check / A symlinked Claude Code binary is not run
    func testASymlinkedClaudeCodeBinaryIsNotRun() {
        let log = recorder(at: home + "/elsewhere/CheAppleMailMCP", name: "target")
        makeFolder(home + "/bin")
        XCTAssertEqual(symlink(home + "/elsewhere/CheAppleMailMCP", home + "/bin/CheAppleMailMCP"), 0)
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "not-run")
        XCTAssertTrue(result.installs.first?.reason?.contains("symbolic link") == true)
    }

    // spec-example: permission-check / A binary resolving outside the extension is not run
    func testABinaryResolvingOutsideTheExtensionIsNotRun() {
        let log = recorder(at: home + "/elsewhere/CheAppleMailMCP", name: "outside")
        let folder = extensionFolder()
        XCTAssertEqual(symlink(home + "/elsewhere/CheAppleMailMCP", folder + "/server/CheAppleMailMCP"), 0)
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "not-run")
        XCTAssertTrue(result.installs.first?.reason?.contains("outside the extension") == true)
    }

    // spec-example: permission-check / A lookalike extension is skipped
    func testALookalikeExtensionIsSkipped() {
        let lookalike = extensionFolder("local.mcpb.someone.che-apple-mail-mcp-tools")
        let lookalikeLog = recorder(at: lookalike + "/server/CheAppleMailMCP", name: "lookalike")
        let other = extensionFolder("local.mcpb.someone.che-apple-mail-mcp", manifestName: "something-else")
        let otherLog = recorder(at: other + "/server/CheAppleMailMCP", name: "other")
        let result = check()
        XCTAssertEqual(calls(lookalikeLog), [])
        XCTAssertEqual(calls(otherLog), [])
        XCTAssertTrue(result.installs.isEmpty)
    }

    func testAManifestNameWithATrailingNewlineIsSkipped() {
        let folder = extensionFolder(manifestName: "che-apple-mail-mcp\n")
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        XCTAssertTrue(check().installs.isEmpty)
        XCTAssertEqual(calls(log), [])
    }

    func testAFifoManifestDoesNotStallTheSearch() {
        let folder = extensions + "/local.mcpb.che-cheng.che-apple-mail-mcp"
        makeFolder(folder + "/server")
        XCTAssertEqual(mkfifo(folder + "/manifest.json", 0o600), 0)
        recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        let started = Date()
        XCTAssertTrue(check().installs.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testAValidDesktopInstallIsRunWithBothFlags() {
        let folder = extensionFolder()
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        let result = check()
        XCTAssertEqual(calls(log), ["--version --print-tcc-path"])
        XCTAssertEqual(result.installs.first?.status, "checked")
        XCTAssertEqual(result.installs.first?.grants?.count, 3)
    }

    // spec-example: permission-check / An install declaring 6.0.0 is not run
    func testAnInstallDeclaring600IsNotRun() {
        let log = codeInstall(declared: "6.0.0")
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "needs-update")
        XCTAssertEqual(result.installs.first?.version, "6.0.0")
    }

    // spec-example: permission-check / An install without a declared version is not run
    func testAnInstallWithoutADeclaredVersionIsNotRun() {
        let folder = extensionFolder(version: nil)
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "not-run")
    }

    func testAnOldExtensionManifestVersionIsNotRun() {
        let folder = extensionFolder(version: "1.0.0")
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        XCTAssertEqual(check().installs.first?.status, "needs-update")
        XCTAssertEqual(calls(log), [])
    }

    // MARK: identity

    // spec-example: permission-check / A replaced binary is not run
    func testAReplacedBinaryIsNotRun() {
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "first")
        let locator = InstallLocator(home: home)
        guard case .candidate(let candidate)? = locator.claudeCode().first else { return XCTFail("no candidate") }
        let replacementLog = recorder(at: home + "/replacement", name: "replacement")
        XCTAssertEqual(rename(home + "/replacement", path), 0)
        let run = InstallCheck.runSupervised(candidate, locator)
        XCTAssertEqual(run.outcome, .changed)
        XCTAssertEqual(calls(replacementLog), [])
    }

    func testASameSizeRewriteInPlaceIsSeen() throws {
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "code")
        let locator = InstallLocator(home: home)
        guard case .candidate(let candidate)? = locator.claudeCode().first else { return XCTFail("no candidate") }
        let handle = try XCTUnwrap(FileHandle(forUpdatingAtPath: path))
        try handle.seek(toOffset: 2)
        try handle.write(contentsOf: Data("/".utf8))
        try handle.close()
        XCTAssertFalse(locator.stillTheSame(candidate))
    }

    // spec-example: permission-check / An identity read failure is not a match
    func testAnIdentityReadFailureIsNotAMatch() {
        guard case .failure = FileIdentity.read(home + "/missing") else { return XCTFail("read a missing file") }
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "code")
        let locator = InstallLocator(home: home)
        guard case .candidate(let candidate)? = locator.claudeCode().first else { return XCTFail("no candidate") }
        XCTAssertEqual(unlink(path), 0)
        XCTAssertFalse(locator.stillTheSame(candidate))
    }

    // MARK: supervisor

    // spec-example: permission-check / A timeout kills the group
    func testATimeoutKillsTheGroup() {
        let pidFile = home + "/helper.pid"
        write("#!/bin/sh\nsleep 60 &\necho $! > '\(pidFile)'\nsleep 60\n", to: home + "/slow")
        let run = InstallSupervisor.run(path: home + "/slow", arguments: [], timeout: 1, precheck: { true })
        XCTAssertEqual(run.outcome, .timedOut)
        guard let text = waitForFile(pidFile), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return XCTFail("no helper pid") }
        usleep(200_000)
        XCTAssertFalse(processExists(pid))
    }

    // spec-example: permission-check / A helper left by an exited leader is killed
    func testAHelperLeftByAnExitedLeaderIsKilled() {
        let pidFile = home + "/helper.pid"
        write("#!/bin/sh\nsleep 60 &\necho $! > '\(pidFile)'\nexit 3\n", to: home + "/quick")
        let run = InstallSupervisor.run(path: home + "/quick", arguments: [], timeout: 10, precheck: { true })
        XCTAssertEqual(run.outcome, .exited(3))
        guard let text = waitForFile(pidFile), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return XCTFail("no helper pid") }
        usleep(200_000)
        XCTAssertFalse(processExists(pid))
    }

    // spec-example: permission-check / Exit status 124 is an exit status
    func testExitStatus124IsAnExitStatus() {
        write("#!/bin/sh\nexit 124\n", to: home + "/exit124")
        let run = InstallSupervisor.run(path: home + "/exit124", arguments: [], timeout: 10, precheck: { true })
        XCTAssertEqual(run.outcome, .exited(124))
    }

    // spec-example: permission-check / Output past 64 KiB is cut
    func testOutputPast64KiBIsCut() {
        write("#!/bin/sh\n/usr/bin/head -c 81920 /dev/zero | /usr/bin/tr '\\000' x\n", to: home + "/loud")
        let run = InstallSupervisor.run(path: home + "/loud", arguments: [], timeout: 10, precheck: { true })
        XCTAssertLessThanOrEqual(run.stdout.count, 65_536)
        XCTAssertNotEqual(run.outcome, .exited(0))
    }

    func testStandardInputIsClosed() {
        write("#!/bin/sh\nif read line; then echo \"got $line\"; else echo none; fi\n", to: home + "/reader")
        let run = InstallSupervisor.run(path: home + "/reader", arguments: [], timeout: 10, precheck: { true })
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), "none\n")
    }

    // MARK: search failures

    // spec-example: permission-check / An unreadable extensions folder is a search failure
    func testAnUnreadableExtensionsFolderIsASearchFailure() {
        makeFolder(extensions)
        chmod(extensions, 0)
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1)
        XCTAssertTrue(result.searchFailures.first?.place.contains("extensions folder") == true)
    }

    // spec-example: permission-check / An unsearchable candidate folder is a search failure
    func testAnUnsearchableCandidateFolderIsASearchFailure() {
        let folder = extensionFolder()
        recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        chmod(folder, 0o600)
        let codeLog = codeInstall()
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1, "\(result)")
        XCTAssertEqual(result.installs.map(\.install), ["claude-code"])
        XCTAssertEqual(calls(codeLog), ["--version --print-tcc-path"])
    }

    func testADanglingEntryDoesNotHideAValidExtension() {
        let folder = extensionFolder()
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        XCTAssertEqual(symlink(home + "/nowhere", extensions + "/a.che-apple-mail-mcp"), 0)
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1)
        XCTAssertEqual(calls(log), ["--version --print-tcc-path"])
    }

    func testAnUnsearchableBinFolderIsASearchFailure() {
        recorder(at: home + "/bin/CheAppleMailMCP", name: "code")
        chmod(home + "/bin", 0o600)
        let result = check()
        XCTAssertEqual(result.searchFailures.map(\.place), ["~/bin/CheAppleMailMCP"])
    }

    // spec-example: permission-check / An empty home has no installs
    func testAnEmptyHomeHasNoInstalls() {
        let result = check()
        XCTAssertTrue(result.installs.isEmpty)
        XCTAssertTrue(result.searchFailures.isEmpty)
    }

    // MARK: output and self

    // spec-example: permission-check / Line separators are escaped in the JSON
    func testLineSeparatorsAreEscapedInTheJSON() {
        let result = InstallCheck.Result(
            checkedBy: "a\nb", checkerVersion: "x",
            installs: [InstallCheck.InstallResult(install: "claude-code", extensionName: nil, binary: nil,
                                                  status: "run-failed", reason: "x\u{85}y\u{2028}z\u{2029}w\u{7F}v\u{90}",
                                                  version: nil, ranInProcess: false, grants: nil, paths: nil)],
            searchFailures: [], note: "")
        let text = InstallCheck.json(result)
        for scalar: Unicode.Scalar in ["\u{85}", "\u{2028}", "\u{2029}", "\u{7F}", "\u{90}"] {
            XCTAssertFalse(text.unicodeScalars.contains(scalar), "unescaped U+\(String(scalar.value, radix: 16))")
        }
        XCTAssertTrue(text.contains("a\\nb"))
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(text.utf8)))
    }

    // spec-example: permission-check / The running binary reports itself in process
    func testTheRunningBinaryReportsItselfInProcess() {
        let path = home + "/bin/CheAppleMailMCP"
        let log = recorder(at: path, name: "self")
        let result = InstallCheck.check(home: home, selfPath: path, selfReport: {
            PermissionReport(binaryPath: path, version: "x", fda: .denied, automation: .granted, accessibility: .granted)
        }, runOther: { _, _ in
            XCTFail("the running binary was spawned")
            return SupervisedRun(outcome: .changed, stdout: Data(), stderr: Data())
        })
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.ranInProcess, true)
        XCTAssertEqual(result.installs.first?.grants?.first?.code, "denied")
    }
}

/// #817 — the built binary under an outer `alarm`: SIGALRM survives the exec, so the binary's handler must
/// kill the supervised group before it ends.
final class InstallCheckSignalTests: XCTestCase {

    // spec-example: permission-check / An outer alarm kills the supervised group
    func testAnOuterAlarmKillsTheSupervisedGroup() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let server = products.appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path),
                          "server executable not built next to the test bundle")
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else { return XCTFail("no temp folder") }
        var template = Array((base + "/install-check-alarm.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return XCTFail("mkdtemp failed") }
        let home = String(cString: made)
        defer { try? FileManager.default.removeItem(atPath: home) }

        let folder = home + "/Library/Application Support/Claude/Claude Extensions/local.mcpb.test.che-apple-mail-mcp"
        try FileManager.default.createDirectory(atPath: folder + "/server", withIntermediateDirectories: true)
        try Data(#"{"name":"che-apple-mail-mcp","version":"6.0.1"}"#.utf8).write(to: URL(fileURLWithPath: folder + "/manifest.json"))
        let pidFile = home + "/helper.pid"
        let stub = folder + "/server/CheAppleMailMCP"
        try Data("#!/bin/sh\nsleep 60 &\necho $! > '\(pidFile)'\nsleep 60\n".utf8).write(to: URL(fileURLWithPath: stub))
        chmod(stub, 0o755)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", "alarm 2; exec { $ARGV[0] } @ARGV or exit 127", server.path, "--version", "--check-installs"]
        process.environment = ["CFFIXED_USER_HOME": home, "HOME": home, "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 130, "the handler did not end the check")
        let text = try String(contentsOfFile: pidFile, encoding: .utf8)
        let pid = try XCTUnwrap(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        usleep(300_000)
        XCTAssertNotEqual(kill(pid, 0), 0, "the helper of the supervised install outlived the alarm")
    }
}
