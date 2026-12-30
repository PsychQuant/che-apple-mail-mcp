import XCTest

/// #900: the server binary that was built, called the way the commands of the plugin call it.
final class PluginToolBinaryTests: XCTestCase {

    private var home = URL(filePath: "/")

    override func setUpWithError() throws {
        let server = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appending(path: "CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path), "server executable not built next to the test bundle")
        home = FileManager.default.temporaryDirectory.appending(path: "plugin-tool-\(UUID())")
        addTeardownBlock { [home] in try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: server, to: home.appending(path: "bin/CheAppleMailMCP"))
    }

    private func file(_ name: String, _ text: String) throws -> String {
        let url = home.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func run(_ arguments: String...) throws -> (status: Int32, output: String, error: String) {
        let process = Process(), output = Pipe(), error = Pipe()
        process.executableURL = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../plugin/scripts/mail-tool.sh").standardized
        process.arguments = arguments
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        (process.standardOutput, process.standardError) = (output, error)
        try process.run()
        // Both hold a few lines, less than a pipe takes.
        let texts = [output, error].map { String(decoding: $0.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
        process.waitUntilExit()
        return (process.terminationStatus, texts[0], texts[1])
    }

    // spectra-scenario: plugin-mail-tools / A binary with the tool
    func testDraftReview() throws {
        let one = try file("one.eml", "Subject: a\r\n\r\none"), two = try file("two.eml", "Subject: a\r\n\r\ntwo")
        let bad = try file("bad.eml", "no mail"), review = home.appending(path: "review").path
        let prepared = try run("--draft-review", "prepare", "--source", one, "--output", review)
        XCTAssertEqual(prepared.status, 0, prepared.error)
        XCTAssertTrue(prepared.output.contains(#""status":"pending_client_review""#), prepared.output)
        let differs = try run("--draft-review", "compare", "--review", review, "--current-source", one, "--received", two)
        XCTAssertEqual(differs.status, 2, differs.error)
        XCTAssertTrue(differs.output.contains(#""status":"content_differs""#), differs.output)
        let refused = try run("--draft-review", "prepare", "--source", bad, "--output", home.appending(path: "other").path)
        XCTAssertEqual(refused.status, 1)
        XCTAssertTrue(refused.output.isEmpty && refused.error.hasPrefix("RENDER_REVIEW_UNAVAILABLE: "), refused.error)
        XCTAssertEqual(try run("--draft-review", "send").status, 64)
    }

    func testTheArchiveHelpers() throws {
        let absent = try run("--archive-registry", "match", "--workspace", home.path, "--output-dir", home.path)
        XCTAssertEqual(absent.status, 0, absent.error)
        XCTAssertEqual(absent.output, "{\n  \"registered\": false,\n  \"reason\": \"registry_absent\"\n}\n")
        let registry = try file("archives.json", #"{"version": 1, "targets": []}"#)
        XCTAssertEqual(try run("--archive-registry", "--registry", registry, "list").output, "{\n  \"targets\": []\n}\n")
        let own = home.appending(path: ".claude/.mail")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try FileManager.default.moveItem(atPath: registry, toPath: own.appending(path: "archives.json").path)
        XCTAssertTrue(try run("--archive-registry", "match", "--workspace", home.path, "--output-dir", home.path).output.contains("target_unregistered"))
        XCTAssertEqual(try run("--archive-registry", "lists").status, 64)
        let closed = Process()
        (closed.executableURL, closed.arguments) = (URL(filePath: "/bin/sh"), ["-c", "\"$0\" --archive-registry list 2>&- >/dev/null", home.appending(path: "bin/CheAppleMailMCP").path])
        closed.environment = ["HOME": home.path]
        try closed.run()
        closed.waitUntilExit()
        XCTAssertEqual(closed.terminationStatus, 0, "nothing had to be written to the closed standard error")
        let resumed = try run("--archive-distribution", "resume", "--job-id", String(repeating: "0", count: 32))
        XCTAssertEqual(resumed.status, 2)
        XCTAssertTrue(resumed.output.isEmpty && resumed.error.contains("job missing or ambiguous"), resumed.error)
        XCTAssertEqual(try run("--archive-distribution").status, 64)
    }
}
