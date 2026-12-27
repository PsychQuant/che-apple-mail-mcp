import XCTest

/// The real Makefile and scripts/test-plugin.sh, in a folder with stand-ins for swift and the plugin suites, so that
/// no Swift test runs recursively (#337).
final class PluginTestRunnerTests: XCTestCase {
    private let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private let hook = "plugin/tests/test-session-start-hook.sh"
    private var root = URL(fileURLWithPath: "/")
    private var path = ""

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-runner-\(UUID().uuidString)")
        for folder in ["scripts", "plugin/tests", "shim"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        for file in ["Makefile", "scripts/test-plugin.sh"] {
            try FileManager.default.copyItem(at: repository.appendingPathComponent(file), to: root.appendingPathComponent(file))
        }
        path = root.appendingPathComponent("shim").path + ":/usr/bin:/bin"
        try executable("shim/swift", event("[ \"$1\" = test ] || exit 99", "swift${3:+ $3}"))
        try executable("shim/jq", "exit 0")
        try executable(hook, event("", "hook"))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func event(_ before: String, _ name: String, _ after: String = "") -> String {
        "\(before)\necho \"\(name)\" >> \"$RUNNER_FIXTURE_ROOT/events\"\n\(after)"
    }

    private func executable(_ file: String, _ body: String) throws {
        let url = root.appendingPathComponent(file)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Exit status and output of `make target`, without the variables of a make that runs this test.
    private func make(_ target: String) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/make")
        process.arguments = [target]
        process.currentDirectoryURL = root
        process.environment = ProcessInfo.processInfo.environment
            .filter { !["MAKEFLAGS", "MFLAGS", "MAKELEVEL"].contains($0.key) }
            .merging(["PATH": path, "RUNNER_FIXTURE_ROOT": root.path]) { $1 }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        // A minute is far more than any of these runs needs: a run that hangs fails instead of holding the suite.
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
        defer { limit.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func events() -> [String] {
        let text = (try? String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init)
    }

    /// Only what test-plugin.sh needs besides bash, which it names by its path.
    private func pathWithoutTools() throws {
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("shim/dirname").path,
                                                   withDestinationPath: "/usr/bin/dirname")
        path = root.appendingPathComponent("shim").path
    }

    func testFullEntryRunsBothSwiftPackagesThenThePlugin() throws {
        let result = try make("test")
        XCTAssertEqual(result.status, 0, result.output)
        XCTAssertEqual(events(), ["swift", "swift Tools", "hook"])
    }

    func testPluginFailureReachesFullEntry() throws {
        try executable(hook, event("", "hook", "exit 7"))
        XCTAssertNotEqual(try make("test").status, 0)
        XCTAssertEqual(events(), ["swift", "swift Tools", "hook"])
    }

    func testSwiftFailureStopsBeforePlugin() throws {
        try executable("shim/swift", event("", "swift${3:+ $3}", "exit 4"))
        XCTAssertNotEqual(try make("test").status, 0)
        XCTAssertEqual(events(), ["swift"])
    }

    func testToolsFailureStopsBeforePlugin() throws {
        try executable("shim/swift", event("", "swift${3:+ $3}", "[ -z \"$3\" ] || exit 4"))
        XCTAssertNotEqual(try make("test").status, 0)
        XCTAssertEqual(events(), ["swift", "swift Tools"])
    }

    func testPythonSuiteIsDiscoveredAndFailurePropagates() throws {
        try executable("shim/python3", event("[ -f \"$1\" ] || exit 99", "python $1", "exit 9"))
        try Data("raise SystemExit(0)\n".utf8).write(to: root.appendingPathComponent("plugin/tests/test-extra.py"))
        XCTAssertNotEqual(try make("test-plugin").status, 0)
        XCTAssertEqual(events(), ["hook", "python plugin/tests/test-extra.py"])
    }

    func testMissingHookSuiteIsNotZeroTestSuccess() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent(hook))
        let result = try make("test-plugin")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("required plugin suite missing"), result.output)
    }

    func testMissingJqHasAnActionableFailure() throws {
        try FileManager.default.removeItem(at: root.appendingPathComponent("shim/jq"))
        try pathWithoutTools()
        let result = try make("test-plugin")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("require jq"), result.output)
    }

    func testMissingPythonFailsBeforeRunningSuites() throws {
        try Data("raise SystemExit(0)\n".utf8).write(to: root.appendingPathComponent("plugin/tests/test-extra.py"))
        try pathWithoutTools()
        let result = try make("test-plugin")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.output.contains("require python3"), result.output)
        XCTAssertEqual(events(), [])
    }
}
