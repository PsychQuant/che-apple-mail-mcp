import XCTest
import Foundation
@testable import CheAppleMailMCP

/// Link the actual app objects into an async-main probe. Only its database path,
/// its existing script runner seam and its environment differ from production;
/// SDK/stdio are real. `openURL`, the Automation probe, `/usr/bin/log` and the
/// direct-write path stay real too, which is safe only while the probe is sent
/// nothing past `initialize` (#578, tracked in #623).
/// `testTheProbeIsSentNothingPastInitialize` pins that.
final class StdioShutdownTests: XCTestCase {
    private static var probeDirectory: URL?

    override class func tearDown() {
        if let directory = probeDirectory { try? FileManager.default.removeItem(at: directory) }
        probeDirectory = nil
        super.tearDown()
    }

    private func probe() throws -> URL {
        if let directory = Self.probeDirectory { return directory.appendingPathComponent("probe") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("stdio329-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            let build = try StdioProbeBuildPlan.load(products: products)
            var objectArguments = build.objects
            if let responseContents = build.responseContents {
                let objectsURL = directory.appendingPathComponent("Objects.LinkFileList")
                try responseContents.write(to: objectsURL, atomically: true, encoding: .utf8)
                objectArguments = ["@" + objectsURL.path]
            }
            let source = directory.appendingPathComponent("Probe.swift")
            try #"""
            import Foundation
            @testable import CheAppleMailMCP

            /// #578 canary: how many cooperative-pool threads run blocking work at once.
            final class Width: @unchecked Sendable {
                private let lock = NSLock()
                private var active = 0, maximum = 0
                func enter() { lock.lock(); active += 1; maximum = max(maximum, active); lock.unlock() }
                func leave() { lock.lock(); active -= 1; lock.unlock() }
                var widest: Int { lock.lock(); defer { lock.unlock() }; return maximum }
            }

            @main enum Probe {
                static func main() async throws {
                    // Match production main: EPIPE must be handled, not kill us.
                    signal(SIGPIPE, SIG_IGN)
                    if CommandLine.arguments[1] == "canary" {
                        let width = Width()
                        await withTaskGroup(of: Void.self) { group in
                            for _ in 0..<4 {
                                group.addTask { width.enter(); Thread.sleep(forTimeInterval: 0.3); width.leave() }
                            }
                        }
                        FileHandle.standardError.write(Data("PROBE_POOL_WIDTH \(width.widest)\n".utf8))
                        return
                    }
                    let blocked = CommandLine.arguments[1] == "blocked"
                    await MailController.shared.setTestSeams(scriptRunner: { _ in
                        FileHandle.standardError.write(Data("PROBE_SYNC_BEGIN\n".utf8))
                        if blocked { Thread.sleep(forTimeInterval: 6) }
                        FileHandle.standardError.write(Data("PROBE_SYNC_END\n".utf8))
                        return "fixture"
                    }, refusal: { nil })
                    let server: CheAppleMailMCPServer
                    if CommandLine.arguments[1] == "default" {
                        server = try await CheAppleMailMCPServer(databasePath: CommandLine.arguments[2])
                    } else {
                        server = try await CheAppleMailMCPServer(databasePath: CommandLine.arguments[2], initialSync: true)
                    }
                    FileHandle.standardError.write(Data("PROBE_READY\n".utf8))
                    try await server.run()
                    FileHandle.standardError.write(Data("PROBE_SERVER_RETURNED\n".utf8))
                }
            }
            """#.write(to: source, atomically: true, encoding: .utf8)
            let compilerLog = directory.appendingPathComponent("compiler.log")
            FileManager.default.createFile(atPath: compilerLog.path, contents: nil)
            let output = try FileHandle(forWritingTo: compilerLog)
            defer { try? output.close() }
            let compiler = Process()
            // Use the exact compiler/SDK that produced these binary modules.
            // xcrun can select a different installed toolchain (e.g. 6.3 vs 6.2).
            compiler.executableURL = URL(fileURLWithPath: build.compiler)
            compiler.arguments = ["-parse-as-library", "-target", build.target,
                                  "-sdk", build.sdk, "-I", build.modules.path, source.path] + build.moduleMapArguments
                + objectArguments + ["-lsqlite3", "-o", directory.appendingPathComponent("probe").path]
            compiler.standardOutput = output
            compiler.standardError = output
            try compiler.run()
            let deadline = ProcessInfo.processInfo.systemUptime + 30
            while compiler.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if compiler.isRunning { kill(compiler.processIdentifier, SIGKILL) }
            compiler.waitUntilExit()
            guard compiler.terminationStatus == 0 else {
                throw NSError(domain: "StdioShutdownProbe", code: Int(compiler.terminationStatus),
                              userInfo: [NSLocalizedDescriptionKey: try String(contentsOf: compilerLog)])
            }
            Self.probeDirectory = directory
            return directory.appendingPathComponent("probe")
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    private enum Startup { case requested, standard, prohibited }

    /// What `tools/list` answered in the last `exercise(listTools: true)`: one line per tool,
    /// its name and its access annotations.
    private var listed: [String] = []

    private func exercise(blocked: Bool, strict: Bool, handshake: Bool = false, brokenStdout: Bool = false,
                          startup: Startup = .requested, access: String? = nil, listTools: Bool = false) throws {
        let executable = try probe()
        let directory = executable.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stderrURL = directory.appendingPathComponent("stderr"), stdoutURL = directory.appendingPathComponent("stdout")
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        let stderr = try FileHandle(forWritingTo: stderrURL), stdout = try FileHandle(forWritingTo: stdoutURL)
        defer { try? stderr.close(); try? stdout.close() }
        let process = Process(), stdin = Pipe()
        process.executableURL = executable
        let mode = startup == .standard ? "default" : (blocked ? "blocked" : "idle")
        process.arguments = [mode, directory.appendingPathComponent("absent-index").path]
        process.environment = Self.probeEnvironment(from: ProcessInfo.processInfo.environment, strict: strict)
        if startup == .prohibited { process.environment?["CHE_MAIL_APP_ACCESS"] = "never" }
        if let access { process.environment?["CHE_MAIL_APP_ACCESS"] = access }
        else if startup != .prohibited { process.environment?.removeValue(forKey: "CHE_MAIL_APP_ACCESS") }
        process.standardInput = stdin
        process.standardError = stderr
        let outputPipe = brokenStdout ? Pipe() : nil
        if let outputPipe {
            // Close before spawn so no inherited read descriptor can mask EPIPE.
            try outputPipe.fileHandleForReading.close()
            process.standardOutput = outputPipe
        } else {
            process.standardOutput = stdout
        }
        defer { try? outputPipe?.fileHandleForWriting.close() }
        try process.run()
        defer {
            try? stdin.fileHandleForWriting.close()
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
        let readyDeadline = ProcessInfo.processInfo.systemUptime + 5
        let signal = startup == .requested ? "PROBE_SYNC_BEGIN" : "PROBE_READY"
        while process.isRunning && ProcessInfo.processInfo.systemUptime < readyDeadline {
            if (try String(contentsOf: stderrURL)).contains(signal) { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        let ready = try String(contentsOf: stderrURL)
        // #578: stop here when the probe never started. Writing the handshake to a probe that has
        // already exited is a write to a closed pipe.
        guard ready.contains(signal) else {
            return XCTFail("startup fixture never began: \(ready)")
        }
        if blocked { XCTAssertFalse(ready.contains("PROBE_SYNC_END")) }
        if handshake || brokenStdout {
            let request = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"fixture","version":"1"}}}"# + "\n"
            try stdin.fileHandleForWriting.write(contentsOf: Data(request.utf8))
        }
        if handshake {
            let responseDeadline = ProcessInfo.processInfo.systemUptime + 2
            while process.isRunning && ProcessInfo.processInfo.systemUptime < responseDeadline {
                if (try Data(contentsOf: stdoutURL)).contains(0x0a) { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            let response = try Data(contentsOf: stdoutURL)
            let newline = try XCTUnwrap(response.firstIndex(of: 0x0a), "initialize did not produce a complete JSON-RPC frame")
            let object = try JSONSerialization.jsonObject(with: Data(response[..<newline])) as? [String: Any]
            XCTAssertEqual(object?["jsonrpc"] as? String, "2.0")
            XCTAssertEqual(object?["id"] as? Int, 1)
            XCTAssertNil(object?["error"])
            XCTAssertNotNil(object?["result"])
            if blocked {
                XCTAssertFalse((try String(contentsOf: stderrURL)).contains("PROBE_SYNC_END"),
                               "handshake must not wait for the six-second script")
            }
            if listTools {
                let frames = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"# + "\n"
                    + #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"# + "\n"
                try stdin.fileHandleForWriting.write(contentsOf: Data(frames.utf8))
                let listDeadline = ProcessInfo.processInfo.systemUptime + 5
                var lines: [Data] = []
                while process.isRunning && ProcessInfo.processInfo.systemUptime < listDeadline {
                    lines = (try Data(contentsOf: stdoutURL)).split(separator: 0x0a).map { Data($0) }
                    if lines.count >= 2 { break }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                let answer = try XCTUnwrap(lines.dropFirst().first, "tools/list did not answer")
                let reply = try JSONSerialization.jsonObject(with: answer) as? [String: Any]
                XCTAssertEqual(reply?["id"] as? Int, 2)
                let tools = ((reply?["result"] as? [String: Any])?["tools"] as? [[String: Any]]) ?? []
                listed = try tools.map { tool in
                    let notes = try JSONSerialization.data(withJSONObject: tool["annotations"] ?? [:], options: [.sortedKeys])
                    return "\(tool["name"] as? String ?? "?") \(String(decoding: notes, as: UTF8.self))"
                }.sorted()
            }
        }
        let shutdownStart = ProcessInfo.processInfo.systemUptime
        // #377: keep stdin OPEN until after all stdout-failure assertions.
        // Closing it here would let the EOF path falsely satisfy the test.
        if !brokenStdout { try stdin.fileHandleForWriting.close() }
        while process.isRunning && ProcessInfo.processInfo.systemUptime - shutdownStart < 2 {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let finalTrace = try String(contentsOf: stderrURL)
        if startup != .requested {
            XCTAssertFalse(finalTrace.contains("PROBE_SYNC_BEGIN"), finalTrace)
        }
        XCTAssertFalse(process.isRunning, "shutdown waited on Mail work: \(finalTrace)")
        if brokenStdout {
            XCTAssertEqual(finalTrace.components(separatedBy: "stdout write failed").count - 1, 1,
                           "must observe the real write-failure path exactly once")
        }
        if !process.isRunning {
            XCTAssertEqual(process.terminationReason, .exit)
            XCTAssertEqual(process.terminationStatus, 0)
            let trace = try String(contentsOf: stderrURL)
            XCTAssertTrue(trace.contains("PROBE_SERVER_RETURNED"))
            if blocked { XCTAssertFalse(trace.contains("PROBE_SYNC_END"), "must exit before startup work finishes") }
        }
    }

    /// #578: the probe gets a minimal environment, not the test runner's. A switch such as
    /// `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` or `MAIL_APP_INTEGRATION_TESTS` must not reach it.
    /// `DYLD_*` stays so the probe loads the same runtime the build used.
    static func probeEnvironment(from inherited: [String: String], strict: Bool) -> [String: String] {
        var environment = inherited.filter { key, _ in
            ["PATH", "HOME", "TMPDIR", "USER", "LOGNAME"].contains(key) || key.hasPrefix("DYLD_")
        }
        if strict { environment["LIBDISPATCH_COOPERATIVE_POOL_STRICT"] = "1" }
        return environment
    }

    func testProbeEnvironmentIsAMinimalAllowList() {
        let inherited = ["PATH": "/usr/bin", "HOME": "/h", "TMPDIR": "/t", "USER": "u", "LOGNAME": "l",
                         "DYLD_LIBRARY_PATH": "/d", "CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT": "1",
                         "MAIL_APP_INTEGRATION_TESTS": "1", "LIBDISPATCH_COOPERATIVE_POOL_STRICT": "1",
                         "XCTestConfigurationFilePath": "/x"]
        XCTAssertEqual(Self.probeEnvironment(from: inherited, strict: false),
                       ["PATH": "/usr/bin", "HOME": "/h", "TMPDIR": "/t", "USER": "u", "LOGNAME": "l",
                        "DYLD_LIBRARY_PATH": "/d"])
        XCTAssertEqual(Self.probeEnvironment(from: inherited, strict: true)["LIBDISPATCH_COOPERATIVE_POOL_STRICT"], "1")
    }

    /// #623: `HOME` stays on the allow list, so a tool call through this probe could reach the real
    /// `~/Library/Mail`. The probe is safe only while `initialize` is all it is sent. This reads the
    /// file's own source, so it is a tripwire and not a proof: a frame assembled from a variable gets
    /// past it. An interpolated method name does not, because its value reads as empty here.
    func testTheProbeIsSentNothingPastInitialize() throws {
        let source = try String(contentsOfFile: #filePath, encoding: .utf8)
        let quote = #"\\?""#   // a double quote, escaped or not
        let pattern = quote + "method" + quote + #"\s*:\s*"# + quote + #"([^"\\]*)"#
        let regex = try NSRegularExpression(pattern: pattern)
        let everything = NSRange(source.startIndex..., in: source)
        let methods = regex.matches(in: source, range: everything).compactMap { match in
            Range(match.range(at: 1), in: source).map { String(source[$0]) }
        }
        XCTAssertEqual(Set(methods), ["initialize"], """
            StdioShutdownTests must send the probe nothing past `initialize` (#623). Before it sends \
            more, inject `openURL`, the Automation probe, `/usr/bin/log` and the direct-write path, \
            whose Envelope Index ignores `databasePath`. Then drop `HOME` from `probeEnvironment` or \
            point it at a temporary directory.
            """)
    }

    /// #578: the two strict tests discriminate only if `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1` really
    /// narrows the pool to one thread. The variable is undocumented; if a macOS release ignores it,
    /// those tests would pass without the fix. Fail rather than skip, so that loss is visible.
    func testStrictCooperativePoolIsOneThreadWide() throws {
        XCTAssertEqual(try poolWidth(strict: true), 1,
                       "LIBDISPATCH_COOPERATIVE_POOL_STRICT no longer narrows the pool; the strict shutdown tests lost their meaning")
        // The canary must be able to see a wider pool, or a broken canary would always say 1.
        // The ordinary pool is one thread per CPU, so this half needs two of them.
        if ProcessInfo.processInfo.activeProcessorCount > 1 {
            XCTAssertGreaterThan(try poolWidth(strict: false), 1, "the canary cannot tell a wide pool from a narrow one")
        }
    }

    private func poolWidth(strict: Bool) throws -> Int {
        let executable = try probe()
        let stderrURL = executable.deletingLastPathComponent().appendingPathComponent("canary-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: stderrURL) }
        let stderr = try FileHandle(forWritingTo: stderrURL)
        defer { try? stderr.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["canary", "unused"]
        process.environment = Self.probeEnvironment(from: ProcessInfo.processInfo.environment, strict: strict)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderr
        try process.run()
        // The same bounded wait as the compile step: a stalled canary fails, it does not hang the suite.
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        process.waitUntilExit()
        let text = try String(contentsOf: stderrURL)
        XCTAssertEqual(process.terminationReason, .exit, "the canary did not finish: \(text)")
        XCTAssertEqual(process.terminationStatus, 0, text)
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("PROBE_POOL_WIDTH ") }, text)
        return try XCTUnwrap(Int(line.dropFirst("PROBE_POOL_WIDTH ".count)), text)
    }

    func testEOFWithBlockedStartupAndStrictCooperativePool() throws {
        try exercise(blocked: true, strict: true)
    }

    // spectra-scenario: mail-access-policy / Explicit startup work in the controlled stdio probe
    func testHandshakeWithBlockedStartupAndStrictCooperativePool() throws {
        try exercise(blocked: true, strict: true, handshake: true)
    }

    func testEOFWithBlockedStartupAndOrdinaryPool() throws {
        try exercise(blocked: true, strict: false)
    }

    func testEOFWithIdleStartup() throws {
        try exercise(blocked: false, strict: true)
    }

    // spectra-scenario: mail-access-policy / Start without any mail applications
    func testDefaultStartupDoesNotRequestMail() throws {
        try exercise(blocked: false, strict: false, handshake: true, startup: .standard)
    }

    /// The same tool names and access annotations are listed with the setting absent, `auto`
    /// and `never`, and listing them starts no Mail work (the index is absent throughout).
    // spectra-scenario: mail-access-policy / Start without any mail applications
    func testToolsAreListedAlikeUnderEverySettingWithoutMailWork() throws {
        var lists: [[String]] = []
        for access in [nil, "auto", "never"] as [String?] {
            listed = []
            try exercise(blocked: false, strict: false, handshake: true, startup: .standard, access: access, listTools: true)
            XCTAssertFalse(listed.isEmpty, "no tools listed for \(access ?? "unset")")
            lists.append(listed)
        }
        XCTAssertEqual(lists[0], lists[1])
        XCTAssertEqual(lists[0], lists[2])
        XCTAssertEqual(lists[0].map { String($0.prefix { $0 != " " }) },
                       CheAppleMailMCPServer.defineTools().map(\.name).sorted())
    }

    // spectra-scenario: mail-access-policy / Explicit startup work in the controlled stdio probe
    func testNeverSuppressesEvenAnExplicitStartupRequest() throws {
        try exercise(blocked: false, strict: false, handshake: true, startup: .prohibited)
    }

    func testBrokenStdoutExitsWithoutEOFWhileStartupBlocked() throws {
        try exercise(blocked: true, strict: true, brokenStdout: true)
    }

    func testBrokenStdoutExitsWithoutEOFWithOrdinaryPool() throws {
        try exercise(blocked: true, strict: false, brokenStdout: true)
    }

    func testMailActorStillSerializesConcurrentCalls() async throws {
        let recorder = ScriptConcurrencyRecorder()
        await MailController.shared.setTestSeams(scriptRunner: { _ in
            recorder.enter()
            defer { recorder.leave() }
            Thread.sleep(forTimeInterval: 0.005)
            return "fixture"
        }, refusal: { nil })
        do {
            try await withThrowingTaskGroup(of: String.self) { group in
                for _ in 0..<12 { group.addTask { try await MailController.shared.checkForNewMail() } }
                for try await response in group { XCTAssertEqual(response, "fixture") }
            }
        } catch {
            await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
            throw error
        }
        await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
        XCTAssertEqual(recorder.summary().calls, 12)
        XCTAssertEqual(recorder.summary().maximum, 1)
    }
}

private final class ScriptConcurrencyRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0, maximum = 0, calls = 0
    func enter() { lock.lock(); defer { lock.unlock() }; active += 1; calls += 1; maximum = max(maximum, active) }
    func leave() { lock.lock(); defer { lock.unlock() }; active -= 1 }
    func summary() -> (calls: Int, maximum: Int) {
        lock.lock(); defer { lock.unlock() }; return (calls, maximum)
    }
}
