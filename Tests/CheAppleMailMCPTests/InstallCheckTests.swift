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
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "no temporary folder"])
        }
        var template = Array((base + "/install-check-tests.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "mkdtemp failed"])
        }
        home = String(cString: made)
    }

    override func tearDownWithError() throws {
        guard !home.isEmpty else { return }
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
    private func recorder(at path: String, name: String, version: String = "6.1.0", capable: Bool = true) -> String {
        let log = home + "/\(name).log"
        let report = PermissionReport(binaryPath: path, version: version, fda: .granted, automation: .granted,
                                      accessibility: .granted).text
        let marker = capable ? "# \(InstallCapability.marker)" : "# no marker"
        let script = """
        #!/bin/sh
        \(marker)
        { printf '[%s]' "$@"; echo; } >> '\(log)'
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
        InstallCheck.check(home: home, selfPath: selfPath, selfIdentity: nil, selfReport: {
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

    // spec-example: permission-check / A new binary's report is read
    func testANewBinarysReportIsRead() {
        let text = PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                    accessibility: .granted).text
        let run = SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data())
        guard case .report(let version, let grants, let paths) = InstallCheck.classify(run) else { return XCTFail("not a report") }
        XCTAssertEqual(version, "6.1.0")
        XCTAssertEqual(grants.map(\.state), ["granted", "granted", "granted"])
        XCTAssertEqual(paths.map(\.availability), ["available", "available", "available"])
    }

    func testABareVersionFromAnInstallWithTheMarkerIsAFailedRun() {
        let run = SupervisedRun(outcome: .exited(0), stdout: Data("6.0.0\n".utf8), stderr: Data())
        guard case .failed = InstallCheck.classify(run) else { return XCTFail("a bare version was accepted") }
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

    private func report(_ edit: (String) -> String) -> InstallCheck.Classification {
        let text = edit(PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                         accessibility: .denied).text)
        return InstallCheck.classify(SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data()))
    }

    // spec-example: permission-check / A contradictory pair is a failed run
    func testAContradictoryPairIsAFailedRun() {
        let classification = report { $0.replacingOccurrences(of: "Accessibility: not granted [denied]",
                                                               with: "Accessibility: granted [denied]") }
        guard case .failed = classification else { return XCTFail("accepted a contradictory pair") }
    }

    // spec-example: permission-check / A path that the grants cannot give is a failed run
    func testAPathThatTheGrantsCannotGiveIsAFailedRun() {
        guard case .report = report({ $0 }) else { return XCTFail("the unedited report was refused") }
        let gui = report { text in
            text.split(separator: "\n", omittingEmptySubsequences: false).map {
                $0.hasPrefix("  GUI compose: ") ? "  GUI compose: available" : String($0)
            }.joined(separator: "\n")
        }
        guard case .failed = gui else { return XCTFail("accepted GUI compose available with Accessibility denied") }
        let mailto = report { text in
            text.split(separator: "\n", omittingEmptySubsequences: false).map {
                $0.hasPrefix("  open_mailto: ") ? "  open_mailto: not available — x" : String($0)
            }.joined(separator: "\n")
        }
        guard case .failed = mailto else { return XCTFail("accepted open_mailto not available") }
    }

    func testUnknownAutomationCodesMustBeCanonical() {
        XCTAssertEqual(InstallCheck.automationState("unknown -50"), .unknown(-50))
        for code in ["unknown -0", "unknown 000", "unknown +5", "unknown  5", "unknown 99999999999"] {
            XCTAssertNil(InstallCheck.automationState(code), code)
        }
    }

    func testVersionsThatAreNotPlainAreNotOldReleases() {
        for text in ["6.01.0", "6.0.0-rc.1", "6.0.0 ", "v6.0.0", "6.0"] {
            XCTAssertNil(InstallCheck.plainVersion(text), text)
        }
    }

    // spec-example: permission-check / A declared version is parsed strictly
    func testADeclaredVersionIsParsedStrictly() {
        XCTAssertEqual(DeclaredVersion.manifest("6.0.1"), "6.0.1")
        for value in ["v6.0.1", "6.0.1\n", " 6.0.1", "6.0. 1", "6.01.0"] {
            XCTAssertNil(DeclaredVersion.manifest(value), value)
        }
        XCTAssertEqual(DeclaredVersion.sidecar("  v6.0.1\r\n"), "6.0.1")
        XCTAssertEqual(DeclaredVersion.sidecar("6.0.1\n"), "6.0.1")
        for text in ["6.0. 1", "6.0.\n1", "vv6.0.1", "6.0.1 x"] {
            XCTAssertNil(DeclaredVersion.sidecar(text), text)
        }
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

    // spec-example: permission-check / An extension entry resolving outside the extensions folder is not run
    func testAnExtensionEntryResolvingOutsideTheExtensionsFolderIsNotRun() {
        makeFolder(extensions)
        let outside = home + "/elsewhere/local.mcpb.x.che-apple-mail-mcp"
        makeFolder(outside + "/server")
        let manifest = try! JSONSerialization.data(withJSONObject: ["name": "che-apple-mail-mcp", "version": "6.1.0"])
        XCTAssertTrue(FileManager.default.createFile(atPath: outside + "/manifest.json", contents: manifest))
        let log = recorder(at: outside + "/server/CheAppleMailMCP", name: "outside")
        XCTAssertEqual(symlink(outside, extensions + "/local.mcpb.x.che-apple-mail-mcp"), 0)
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "not-run")
        XCTAssertTrue(result.installs.first?.reason?.contains("outside the extensions folder") == true)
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
        XCTAssertEqual(calls(log), ["[--version][--print-tcc-path]"])
        XCTAssertEqual(result.installs.first?.status, "checked")
        XCTAssertEqual(result.installs.first?.grants?.count, 3)
    }

    // spec-example: permission-check / A newer declaration beside a binary without the marker is not run
    func testANewerDeclarationBesideABinaryWithoutTheMarkerIsNotRun() {
        let folder = extensionFolder(version: "6.0.1")
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop", capable: false)
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "needs-update")
        XCTAssertEqual(result.installs.first?.version, "6.0.1")
    }

    // spec-example: permission-check / A binary with the marker is run whatever it declares
    func testABinaryWithTheMarkerIsRunWhateverItDeclares() {
        let folder = extensionFolder(version: nil)
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        let result = check()
        XCTAssertEqual(calls(log), ["[--version][--print-tcc-path]"])
        XCTAssertEqual(result.installs.first?.status, "checked")
        XCTAssertEqual(result.installs.first?.version, "6.1.0")
    }

    func testTheMarkerIsFoundAcrossAReadBoundary() {
        let needle = Array(InstallCapability.marker.utf8)
        XCTAssertTrue(InstallCapability.contains(Array("xx".utf8) + needle + Array("yy".utf8), needle))
        XCTAssertFalse(InstallCapability.contains(Array(needle.dropLast()), needle))
    }

    // spec-example: permission-check / Paths are compared as bytes
    func testPathsAreComparedAsBytes() {
        let composed = "/x/\u{E9}"            // é as one scalar
        let decomposed = "/x/e\u{301}"        // e and a combining acute
        XCTAssertTrue(decomposed + "/server/b" == composed + "/server/b", "Swift strings compare canonically")
        // The predicate desktopEntry uses for "directly inside the extensions folder".
        XCTAssertFalse(InstallLocator.isDirectlyInside(decomposed + "/ext", root: composed))
        XCTAssertTrue(InstallLocator.isDirectlyInside(composed + "/ext", root: composed))
        XCTAssertFalse(InstallLocator.isDirectlyInside(composed + "/a/ext", root: composed))
        XCTAssertTrue(InstallLocator.isDirectlyInside("/root/\u{301}x", root: "/root"),
                      "a separator followed by a combining mark is still a separator")
    }

    // spec-example: permission-check / The home is the one the wrapper uses
    func testTheHomeIsTheOneTheWrapperUses() {
        XCTAssertEqual(InstallCheck.homeFolder(environment: ["HOME": "/tmp/somewhere"]), "/tmp/somewhere")
        XCTAssertEqual(InstallCheck.homeFolder(environment: ["HOME": "relative"]), NSHomeDirectory())
        XCTAssertEqual(InstallCheck.homeFolder(environment: [:]), NSHomeDirectory())
        XCTAssertEqual(InstallCheck.homeFolder(environment: ["HOME": "/\u{301}home"]), "/\u{301}home",
                       "a slash followed by a combining mark is still an absolute path")
    }

    // spec-example: permission-check / A name that is not UTF-8 is not decoded
    func testANameThatIsNotUTF8IsNotDecoded() {
        XCTAssertNil(InstallLocator.decodedName([0x61, 0xFF, 0x62]))
        let decomposed = Array("e\u{301}".utf8)
        XCTAssertEqual(InstallLocator.decodedName(decomposed).map { Array($0.utf8) }, decomposed,
                       "the decoded name keeps its bytes (not a canonically equivalent spelling)")
    }

    // spec-example: permission-check / A dangling search root is a search failure
    func testADanglingSearchRootIsASearchFailure() {
        XCTAssertEqual(symlink(home + "/nowhere-bin", home + "/bin"), 0)
        makeFolder(home + "/Library/Application Support/Claude")
        XCTAssertEqual(symlink(home + "/nowhere-ext", extensions), 0)
        let result = check()
        XCTAssertEqual(Set(result.searchFailures.map(\.place)), ["~/bin", "the Claude Desktop extensions folder"])
        XCTAssertTrue(result.installs.isEmpty)
    }

    // spec-example: permission-check / A repeated section header is a failed run
    func testARepeatedSectionHeaderIsAFailedRun() {
        let split = report { text in
            text.replacingOccurrences(of: "  Accessibility:", with: "Grants:\n  Accessibility:")
        }
        guard case .failed = split else { return XCTFail("accepted a report with two Grants: sections") }
    }

    // spec-example: permission-check / The marker is found across a read boundary
    func testTheMarkerIsFoundAcrossAReadBoundaryInAFile() throws {
        let path = home + "/split"
        let marker = Array(InstallCapability.marker.utf8)
        var bytes = [UInt8](repeating: 0x2E, count: InstallCapability.chunkSize - 5)
        bytes += marker
        bytes += [UInt8](repeating: 0x2E, count: 100)
        try Data(bytes).write(to: URL(fileURLWithPath: path))
        let identity = try FileIdentity.read(path).get()
        XCTAssertEqual(InstallCapability.evidence(at: path, expected: identity), .supported)
    }

    func testVerticalTabAndFormFeedAreTrimmedFromTheSidecar() {
        XCTAssertEqual(DeclaredVersion.sidecar("\u{0B}6.0.1\u{0C}"), "6.0.1")
    }

    // spec-example: permission-check / A running binary replaced while another install runs is reported as changed
    func testARunningBinaryReplacedWhileAnotherInstallRunsIsReportedAsChanged() throws {
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "old")
        let started = try FileIdentity.read(path).get()
        let folder = extensionFolder()
        recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        let replacementLog = recorder(at: home + "/new", name: "new")
        let text = PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                    accessibility: .granted).text
        let result = InstallCheck.check(home: home, selfPath: path, selfIdentity: started, selfReport: {
            PermissionReport(binaryPath: path, version: "x", fda: .granted, automation: .granted, accessibility: .granted)
        }, runOther: { _, _ in
            XCTAssertEqual(rename(self.home + "/new", path), 0)
            return SupervisedRun(outcome: .exited(0), stdout: Data(text.utf8), stderr: Data())
        })
        XCTAssertEqual(calls(replacementLog), [])
        let code = try XCTUnwrap(result.installs.first { $0.install == "claude-code" })
        XCTAssertEqual(code.status, "changed")
        XCTAssertFalse(code.ranInProcess)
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

    /// A `sleep` with a duration no other process uses, and a teardown that kills any such process left.
    private func uniqueSleep() -> String {
        let duration = "60.\(Int.random(in: 100_000...999_999))"
        addTeardownBlock {
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-KILL", "-f", "^sleep \(duration.replacingOccurrences(of: ".", with: "\\."))$"]
            try? killer.run()
            killer.waitUntilExit()
        }
        return "sleep \(duration)"
    }

    // spec-example: permission-check / A timeout kills the group
    func testATimeoutKillsTheGroup() {
        let pidFile = home + "/helper.pid"
        write("#!/bin/sh\n\(uniqueSleep()) &\necho $! > '\(pidFile)'\nwait\n", to: home + "/slow")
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
        write("#!/bin/sh\n\(uniqueSleep()) &\necho $! > '\(pidFile)'\nexit 3\n", to: home + "/quick")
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
    func testOutputPast64KiBIsCut() throws {
        var limit = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &limit), 0)
        try XCTSkipIf(limit.rlim_cur < 81_920, "the inherited file-size limit is below the test output")
        write("#!/bin/sh\n/usr/bin/head -c 81920 /dev/zero | /usr/bin/tr '\\000' x\n", to: home + "/loud")
        let run = InstallSupervisor.run(path: home + "/loud", arguments: [], timeout: 10, precheck: { true })
        XCTAssertEqual(run.stdout.count, 65_536)
        XCTAssertNotEqual(run.outcome, .exited(0))
        if case .spawnFailed = run.outcome { XCTFail("the binary was not started") }
    }

    // spec-example: permission-check / A stricter inherited limit is kept
    func testAStricterInheritedLimitIsKept() {
        write("#!/bin/sh\n/usr/bin/head -c 8192 /dev/zero | /usr/bin/tr '\\000' x\n", to: home + "/loud")
        var previous = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &previous), 0)
        var strict = previous
        strict.rlim_cur = 1024
        XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &strict), 0)
        defer { _ = setrlimit(RLIMIT_FSIZE, &previous) }
        let run = InstallSupervisor.run(path: home + "/loud", arguments: [], timeout: 10, precheck: { true })
        var after = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &after), 0)
        XCTAssertEqual(after.rlim_cur, 1024, "the stricter limit was not kept in the checking process")
        XCTAssertEqual(run.stdout.count, 1024)
    }

    // spec-example: permission-check / A looser limit is restored after the run
    func testALooserLimitIsRestoredAfterTheRun() throws {
        write("#!/bin/sh\n/usr/bin/head -c 81920 /dev/zero | /usr/bin/tr '\\000' x\n", to: home + "/loud")
        var previous = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &previous), 0)
        var loose = previous
        loose.rlim_cur = min(previous.rlim_max, 10 * 1_048_576)
        try XCTSkipIf(loose.rlim_cur <= 81_920, "the hard file-size limit does not allow a looser limit than the test output")
        XCTAssertEqual(setrlimit(RLIMIT_FSIZE, &loose), 0)
        defer { _ = setrlimit(RLIMIT_FSIZE, &previous) }
        let run = InstallSupervisor.run(path: home + "/loud", arguments: [], timeout: 10, precheck: { true })
        var after = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_FSIZE, &after), 0)
        XCTAssertEqual(after.rlim_cur, loose.rlim_cur, "the checking process's limit was not restored")
        XCTAssertEqual(run.stdout.count, 65_536)
    }

    // spec-example: permission-check / A server folder replaced by a link to the moved original is not run
    func testAServerFolderReplacedByALinkToTheMovedOriginalIsNotRun() throws {
        let folder = extensionFolder()
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "inside")
        let locator = InstallLocator(home: home)
        guard case .candidate(let candidate)? = locator.claudeDesktop().first else { return XCTFail("no candidate") }
        var fired = false
        InstallLocator.afterServerOpened = {
            guard !fired else { return }
            fired = true
            XCTAssertEqual(rename(folder + "/server", self.home + "/moved-server"), 0)
            XCTAssertEqual(symlink(self.home + "/moved-server", folder + "/server"), 0)
        }
        defer { InstallLocator.afterServerOpened = nil }
        let run = InstallCheck.runSupervised(candidate, locator)
        XCTAssertTrue(fired)
        XCTAssertEqual(run.outcome, .changed, "the same file was run through a symbolic link")
        XCTAssertEqual(calls(log), [])
    }

    // spec-example: permission-check / A server folder replaced after it is opened is not run
    func testAServerFolderReplacedAfterItIsOpenedIsNotRun() throws {
        let folder = extensionFolder()
        recorder(at: folder + "/server/CheAppleMailMCP", name: "inside")
        let outsideLog = recorder(at: home + "/outside/CheAppleMailMCP", name: "outside")
        let locator = InstallLocator(home: home)
        guard case .candidate(let candidate)? = locator.claudeDesktop().first else { return XCTFail("no candidate") }
        var fired = false
        InstallLocator.afterServerOpened = {
            guard !fired else { return }
            fired = true
            XCTAssertEqual(rename(folder + "/server", folder + "/server-old"), 0)
            XCTAssertEqual(symlink(self.home + "/outside", folder + "/server"), 0)
        }
        defer { InstallLocator.afterServerOpened = nil }
        let run = InstallCheck.runSupervised(candidate, locator)
        XCTAssertTrue(fired)
        XCTAssertEqual(run.outcome, .changed)
        XCTAssertEqual(calls(outsideLog), [])
    }

    // spec-example: permission-check / A precheck that outlives the deadline starts nothing
    func testAPrecheckThatOutlivesTheDeadlineStartsNothing() {
        let log = recorder(at: home + "/slow-check", name: "slow")
        let started = InstallSupervisor.spawnCount
        let run = InstallSupervisor.run(path: home + "/slow-check", arguments: [], timeout: 0.2,
                                        precheck: { usleep(400_000); return true })
        XCTAssertEqual(run.outcome, .timedOut)
        XCTAssertEqual(InstallSupervisor.spawnCount, started, "a child was started after the deadline")
        XCTAssertEqual(calls(log), [])
    }

    // spec-example: permission-check / The capture leaves nothing on disk
    func testTheCaptureLeavesNothingOnDisk() throws {
        let base = home + "/captures"
        makeFolder(base)
        func captures() -> Set<String> {
            Set(((try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []).filter { $0.hasPrefix("check-installs.") })
        }
        let before = captures()
        write("#!/bin/sh\necho out\necho err >&2\n", to: home + "/talker")
        let run = InstallSupervisor.run(path: home + "/talker", arguments: [], timeout: 10, captureBase: base,
                                        precheck: { true })
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), "out\n")
        XCTAssertEqual(String(decoding: run.stderr, as: UTF8.self), "err\n")
        XCTAssertEqual(captures().subtracting(before), [])
    }

    func testStandardInputIsClosed() {
        write("#!/bin/sh\nif read line; then echo \"got $line\"; else echo none; fi\n", to: home + "/reader")
        let run = InstallSupervisor.run(path: home + "/reader", arguments: [], timeout: 10, precheck: { true })
        XCTAssertEqual(String(decoding: run.stdout, as: UTF8.self), "none\n")
    }

    // MARK: search failures

    // spec-example: permission-check / An unreadable extensions folder is a search failure
    func testAnUnreadableExtensionsFolderIsASearchFailure() throws {
        makeFolder(extensions)
        chmod(extensions, 0)
        try XCTSkipIf(access(extensions, R_OK) == 0, "the runner can still read the folder (privileged)")
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1)
        XCTAssertTrue(result.searchFailures.first?.place.contains("extensions folder") == true)
    }

    // spec-example: permission-check / An unsearchable candidate folder is a search failure
    func testAnUnsearchableCandidateFolderIsASearchFailure() throws {
        let folder = extensionFolder()
        recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        chmod(folder, 0o600)
        try XCTSkipIf(access(folder + "/manifest.json", R_OK) == 0, "the runner can still search the folder (privileged)")
        let codeLog = codeInstall()
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1, "\(result)")
        XCTAssertEqual(result.installs.map(\.install), ["claude-code"])
        XCTAssertEqual(calls(codeLog), ["[--version][--print-tcc-path]"])
    }

    func testADanglingEntryDoesNotHideAValidExtension() {
        let folder = extensionFolder()
        let log = recorder(at: folder + "/server/CheAppleMailMCP", name: "desktop")
        XCTAssertEqual(symlink(home + "/nowhere", extensions + "/a.che-apple-mail-mcp"), 0)
        let result = check()
        XCTAssertEqual(result.searchFailures.count, 1)
        XCTAssertEqual(calls(log), ["[--version][--print-tcc-path]"])
    }

    func testAnUnsearchableBinFolderIsASearchFailure() throws {
        recorder(at: home + "/bin/CheAppleMailMCP", name: "code")
        chmod(home + "/bin", 0o600)
        try XCTSkipIf(access(home + "/bin/CheAppleMailMCP", F_OK) == 0, "the runner can still search the folder (privileged)")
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
            capability: InstallCapability.marker, checkedBy: "a\nb", checkerVersion: "x",
            installs: [InstallCheck.InstallResult(install: "claude-code", extensionName: nil, binary: nil,
                                                  status: "run-failed", reason: "x\u{85}y\u{2028}z\u{2029}w\u{7F}v\u{90}",
                                                  version: nil, ranInProcess: false, grants: nil, paths: nil)],
            searchFailures: [], note: "")
        let text = InstallCheck.json(result)
        for scalar: Unicode.Scalar in ["\u{85}", "\u{2028}", "\u{2029}", "\u{7F}", "\u{90}"] {
            XCTAssertFalse(text.unicodeScalars.contains(scalar), "unescaped U+\(String(scalar.value, radix: 16))")
        }
        XCTAssertTrue(text.contains("a\\nb"))
        // The escapes keep the values: decoding gives back exactly what was encoded.
        let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        let installs = object?["installs"] as? [[String: Any]]
        XCTAssertEqual(installs?.first?["reason"] as? String, "x\u{85}y\u{2028}z\u{2029}w\u{7F}v\u{90}")
        XCTAssertEqual(object?["checked_by"] as? String, "a\nb")
    }

    // spec-example: permission-check / A replaced running binary is reported as changed
    func testAReplacedRunningBinaryIsReportedAsChanged() {
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "old")
        let started = try? FileIdentity.read(path).get()
        XCTAssertNotNil(started)
        let log = recorder(at: home + "/new", name: "new")
        XCTAssertEqual(rename(home + "/new", path), 0)
        let result = InstallCheck.check(home: home, selfPath: path, selfIdentity: started, selfReport: {
            XCTFail("the old image reported for the new file")
            return PermissionReport(binaryPath: path, version: "x", fda: .granted, automation: .granted, accessibility: .granted)
        })
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "changed")
        XCTAssertEqual(result.installs.first?.ranInProcess, false)
    }

    // spec-example: permission-check / A running binary replaced while its readings are taken is reported as changed
    func testARunningBinaryReplacedWhileItsReadingsAreTakenIsReportedAsChanged() throws {
        let path = home + "/bin/CheAppleMailMCP"
        recorder(at: path, name: "old")
        let started = try FileIdentity.read(path).get()
        recorder(at: home + "/new", name: "new")
        let result = InstallCheck.check(home: home, selfPath: path, selfIdentity: started, selfReport: {
            XCTAssertEqual(rename(self.home + "/new", path), 0)
            return PermissionReport(binaryPath: path, version: "x", fda: .granted, automation: .granted, accessibility: .granted)
        })
        XCTAssertEqual(result.installs.first?.status, "changed")
        XCTAssertNil(result.installs.first?.grants)
    }

    // spec-example: permission-check / A symlinked server folder is not run, even inside the extension
    func testASymlinkedServerFolderIsNotRunEvenInsideTheExtension() {
        let folder = extensionFolder()
        let log = recorder(at: folder + "/real-server/CheAppleMailMCP", name: "inside")
        try? FileManager.default.removeItem(atPath: folder + "/server")
        XCTAssertEqual(symlink(folder + "/real-server", folder + "/server"), 0)
        let result = check()
        XCTAssertEqual(calls(log), [])
        XCTAssertEqual(result.installs.first?.status, "not-run")
    }

    // spec-example: permission-check / The running binary reports itself in process
    func testTheRunningBinaryReportsItselfInProcess() {
        let path = home + "/bin/CheAppleMailMCP"
        let log = recorder(at: path, name: "self")
        let result = InstallCheck.check(home: home, selfPath: path,
                                        selfIdentity: try? FileIdentity.read(path).get(), selfReport: {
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

    private func fixtureHome(stub script: String) throws -> String {
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "no temporary folder"])
        }
        var template = Array((base + "/install-check-alarm.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "mkdtemp failed"])
        }
        let home = String(cString: made)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: home) }
        let folder = home + "/Library/Application Support/Claude/Claude Extensions/local.mcpb.test.che-apple-mail-mcp"
        try FileManager.default.createDirectory(atPath: folder + "/server", withIntermediateDirectories: true)
        try Data(#"{"name":"che-apple-mail-mcp","version":"6.0.1"}"#.utf8).write(to: URL(fileURLWithPath: folder + "/manifest.json"))
        let stub = folder + "/server/CheAppleMailMCP"
        try Data(script.replacingOccurrences(of: "HOME_DIR", with: home).utf8).write(to: URL(fileURLWithPath: stub))
        chmod(stub, 0o755)
        return home
    }

    private func uniqueSleep() -> String {
        let duration = "60.\(Int.random(in: 100_000...999_999))"
        addTeardownBlock {
            let killer = Process()
            killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            killer.arguments = ["-KILL", "-f", "^sleep \(duration.replacingOccurrences(of: ".", with: "\\."))$"]
            try? killer.run()
            killer.waitUntilExit()
        }
        return "sleep \(duration)"
    }

    private func checker(_ server: URL, home: String, perl: String) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", perl, server.path, "--version", "--check-installs"]
        process.environment = ["CFFIXED_USER_HOME": home, "HOME": home, "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        return process
    }

    // spec-example: permission-check / An alarm kills the supervised group
    func testAnAlarmKillsTheSupervisedGroup() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let server = products.appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path),
                          "server executable not built next to the test bundle")
        let sleeper = uniqueSleep()
        let home = try fixtureHome(stub: "#!/bin/sh\n# \(InstallCapability.marker)\n\(sleeper) &\necho $! > 'HOME_DIR/helper.pid'\nwait\n")
        let pidFile = home + "/helper.pid"
        let process = checker(server, home: home, perl: "exec { $ARGV[0] } @ARGV or exit 127")
        try process.run()
        // The helper is ready before the signal is sent, so the check is supervising the install.
        var text: String?
        for _ in 0..<300 where text == nil {
            if let read = try? String(contentsOfFile: pidFile, encoding: .utf8), read.hasSuffix("\n") { text = read }
            else { usleep(20_000) }
        }
        let pid = try XCTUnwrap(text.flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        kill(process.processIdentifier, SIGALRM)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 130, "the handler did not end the check")
        usleep(300_000)
        XCTAssertNotEqual(kill(pid, 0), 0, "the helper of the supervised install outlived the alarm")
    }

    // spec-example: permission-check / An inherited alarm ends the check with status 130
    func testAnInheritedAlarmEndsTheCheckWithStatus130() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let server = products.appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path),
                          "server executable not built next to the test bundle")
        let home = try fixtureHome(stub: "#!/bin/sh\n# \(InstallCapability.marker)\nexec \(uniqueSleep())\n")
        let process = checker(server, home: home, perl: "alarm 2; exec { $ARGV[0] } @ARGV or exit 127")
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 130, "the alarm set before the exec was not handled")
    }

    // spec-example: permission-check / A closed standard input does not take the capture
    func testAClosedStandardInputDoesNotTakeTheCapture() throws {
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let server = products.appendingPathComponent("CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path),
                          "server executable not built next to the test bundle")
        guard case .success(let base) = resolvedPath(NSTemporaryDirectory()) else { return XCTFail("no temp folder") }
        var template = Array((base + "/install-check-stdin.XXXXXX").utf8CString)
        guard let made = mkdtemp(&template) else { return XCTFail("mkdtemp failed") }
        let home = String(cString: made)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let folder = home + "/Library/Application Support/Claude/Claude Extensions/local.mcpb.test.che-apple-mail-mcp"
        try FileManager.default.createDirectory(atPath: folder + "/server", withIntermediateDirectories: true)
        try Data(#"{"name":"che-apple-mail-mcp","version":"6.0.1"}"#.utf8).write(to: URL(fileURLWithPath: folder + "/manifest.json"))
        let report = PermissionReport(binaryPath: "/x", version: "6.1.0", fda: .granted, automation: .granted,
                                      accessibility: .granted).text
        let stub = folder + "/server/CheAppleMailMCP"
        try Data("#!/bin/sh\n# \(InstallCapability.marker)\ncat <<'REPORT'\n\(report)\nREPORT\n".utf8)
            .write(to: URL(fileURLWithPath: stub))
        chmod(stub, 0o755)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = ["-e", "close STDIN; exec { $ARGV[0] } @ARGV or exit 127", server.path, "--version", "--check-installs"]
        process.environment = ["CFFIXED_USER_HOME": home, "HOME": home, "PATH": "/usr/bin:/bin"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let installs = try XCTUnwrap(json["installs"] as? [[String: Any]])
        let desktop = try XCTUnwrap(installs.first { $0["install"] as? String == "claude-desktop" })
        XCTAssertEqual(desktop["status"] as? String, "checked", "\(desktop)")
    }
}
