import XCTest
@testable import CheAppleMailMCP

final class McpbSidecarTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func run(_ executable: String, _ arguments: [String],
                     directory: URL, environment: [String: String] = [:]) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        // A minute is far more than any of these runs needs: a run that hangs fails instead of holding the suite.
        let limit = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
        defer { limit.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The built ReleaseTool (#900): the packager asks it for the version instead of building it.
    private var releaseTool: String {
        Bundle(for: type(of: self)).bundleURL.deletingLastPathComponent().appendingPathComponent("ReleaseTool").path
    }

    // MARK: - The packager, with a stand-in for the binary

    private var lab = URL(fileURLWithPath: "/")
    private var archive: URL { lab.appendingPathComponent("result.mcpb") }
    private let previous = Data("previous-package".utf8)

    override func setUpWithError() throws {
        lab = FileManager.default.temporaryDirectory.appendingPathComponent("mcpb-sidecar-\(UUID().uuidString)")
        for folder in ["scripts", "mcpb/server"] {
            try FileManager.default.createDirectory(at: lab.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(at: root.appendingPathComponent("scripts/package-mcpb.sh"),
                                         to: lab.appendingPathComponent("scripts/package-mcpb.sh"))
        for (file, content) in ["mcpb/manifest.json": #"{"version": "3.1.0"}"#, "mcpb/icon.png": "icon",
                                "mcpb/PRIVACY.md": "privacy", "mcpb/server/local-only.txt": "must not be bundled"] {
            try Data(content.utf8).write(to: lab.appendingPathComponent(file))
        }
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: lab)
    }

    /// Packages a binary whose `--version` runs this script; to `archive` unless another place is named.
    private func package(answering script: String, to output: [String]? = nil, allowUnsigned: String = "1",
                         tool: String? = nil) throws -> (Int32, String) {
        let binary = lab.appendingPathComponent("input")
        try Data("#!/bin/sh\n[ \"$1\" = --version ] || exit 99\n\(script)\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return try run("/bin/bash", ["scripts/package-mcpb.sh", binary.path] + (output ?? [archive.path]), directory: lab,
                       environment: ["MCPB_ALLOW_UNSIGNED": allowUnsigned, "RELEASE_TOOL": tool ?? releaseTool])
    }

    func testArchiveContainsTheVersionTheBinaryStates() throws {
        let result = try package(answering: "echo 3.1.0")
        XCTAssertEqual(result.0, 0, result.1)
        let extracted = lab.appendingPathComponent("extracted")
        XCTAssertEqual(try run("/usr/bin/ditto", ["-x", "-k", archive.path, extracted.path], directory: lab).0, 0)
        let server = extracted.appendingPathComponent("server")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: server.path).sorted(),
                       [".CheAppleMailMCP.version", "CheAppleMailMCP"], "no other file of mcpb/server is bundled")
        XCTAssertEqual(try Data(contentsOf: server.appendingPathComponent(".CheAppleMailMCP.version")), Data("3.1.0\n".utf8))
        XCTAssertEqual(try Data(contentsOf: server.appendingPathComponent("CheAppleMailMCP")),
                       try Data(contentsOf: lab.appendingPathComponent("input")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lab.appendingPathComponent("mcpb/server/.CheAppleMailMCP.version").path))
    }

    func testDefaultOutputAndChecksumUseTheVerifiedVersion() throws {
        let result = try package(answering: "echo 3.1.0", to: [])
        XCTAssertEqual(result.0, 0, result.1)
        let output = lab.appendingPathComponent("mcpb/che-apple-mail-mcp-3.1.0.mcpb")
        let sum = try run("/usr/bin/shasum", ["-a", "256", output.path], directory: lab).1.prefix(64)
        XCTAssertEqual(try String(contentsOf: URL(fileURLWithPath: output.path + ".sha256"), encoding: .utf8), sum + "\n")
    }

    // spectra-scenario: release-checks / The binary does not confirm the version / A refused version preserves the previous package
    /// Which answers are refused is tested in Tools (PackagedVersionTests); here, that a refusal leaves the previous
    /// package alone and says why.
    func testARefusedVersionPreservesThePreviousPackage() throws {
        for (script, reason) in [("echo 2.99.0", "does not match"), ("printf '3.1.0\\nextra\\n'", "invalid version"),
                                 ("echo fixture-version-error >&2; exit 1", "fixture-version-error"),
                                 ("exec /bin/sleep 30", "timed out")] {
            try previous.write(to: archive)
            let result = try package(answering: script)
            XCTAssertNotEqual(result.0, 0, script)
            XCTAssertTrue(result.1.contains(reason), result.1)
            XCTAssertEqual(try Data(contentsOf: archive), previous)
        }
    }

    func testAToolThatStatesNoVersionPackagesNothing() throws {
        try previous.write(to: archive)
        XCTAssertNotEqual(try package(answering: "echo 2.99.0", tool: "/usr/bin/true").0, 0)
        XCTAssertEqual(try Data(contentsOf: archive), previous)
    }

    func testTheManifestVersionIsNotNormalizedByTheShell() throws {
        for version in [#""3.1.0\n""#, #""3.1.\u00000""#, "3.1", "null"] {
            try Data("{\"version\": \(version)}".utf8).write(to: lab.appendingPathComponent("mcpb/manifest.json"))
            try previous.write(to: archive)
            XCTAssertNotEqual(try package(answering: "echo 3.1.0").0, 0, version)
            XCTAssertEqual(try Data(contentsOf: archive), previous)
        }
    }

    func testTheDistributionGateRefusesAnUnsignedBinary() throws {
        let result = try package(answering: "echo 3.1.0", allowUnsigned: "")
        XCTAssertNotEqual(result.0, 0)
        XCTAssertTrue(result.1.contains("refusing to package"), result.1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
    }

    // MARK: - The real binary

    func testRealPackagedSidecarFeedsTheProductionReader() throws {
        let fm = FileManager.default
        let lab = fm.temporaryDirectory.appendingPathComponent("mcpb-real-\(UUID().uuidString)")
        try fm.createDirectory(at: lab.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try fm.createDirectory(at: lab.appendingPathComponent("mcpb"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: lab) }
        for path in ["scripts/package-mcpb.sh", "mcpb/manifest.json", "mcpb/icon.png", "mcpb/PRIVACY.md"] {
            try fm.copyItem(at: root.appendingPathComponent(path), to: lab.appendingPathComponent(path))
        }
        let products = Bundle(for: type(of: self)).bundleURL.deletingLastPathComponent()
        let executable = products.appendingPathComponent("CheAppleMailMCP")
        XCTAssertTrue(fm.fileExists(atPath: executable.path), "Build the real executable before this test")
        let archive = lab.appendingPathComponent("result.mcpb")
        let packaged = try run("/bin/bash", ["scripts/package-mcpb.sh", executable.path, archive.path],
                               directory: lab, environment: ["MCPB_ALLOW_UNSIGNED": "1", "RELEASE_TOOL": releaseTool])
        XCTAssertEqual(packaged.0, 0, packaged.1)
        guard packaged.0 == 0 else { return }
        let extracted = lab.appendingPathComponent("extracted")
        let unzip = try run("/usr/bin/ditto", ["-x", "-k", archive.path, extracted.path], directory: lab)
        XCTAssertEqual(unzip.0, 0, unzip.1)
        let sidecar = extracted.appendingPathComponent("server/.CheAppleMailMCP.version")
        let installed = MailController.readVersionSidecar(at: sidecar.path)
        XCTAssertEqual(installed, AppVersion.current)
        XCTAssertNil(StalenessCheck.evaluate(compiled: AppVersion.current, sidecar: installed))
        let warning = StalenessCheck.evaluate(compiled: "0.0.0", sidecar: installed)
        XCTAssertTrue(warning?.contains("Claude Desktop") == true, "Desktop users need applicable restart guidance")
    }
}
