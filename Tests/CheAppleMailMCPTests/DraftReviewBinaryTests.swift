import XCTest

/// #900: the server binary that was built, called the way `/review-draft-render` calls it.
final class DraftReviewBinaryTests: XCTestCase {

    // spectra-scenario: plugin-mail-tools / A binary with the tool
    func testThePluginScriptRunsTheBuiltBinary() throws {
        let server = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appending(path: "CheAppleMailMCP")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: server.path), "server executable not built next to the test bundle")
        let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../plugin/scripts/mail-tool.sh").standardized
        let home = FileManager.default.temporaryDirectory.appending(path: "draft-review-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appending(path: "bin"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: server, to: home.appending(path: "bin/CheAppleMailMCP"))

        func file(_ name: String, _ text: String) throws -> String {
            let url = home.appending(path: name)
            try Data(text.utf8).write(to: url)
            return url.path
        }
        func run(_ arguments: String...) throws -> (status: Int32, output: String, error: String) {
            let process = Process(), output = Pipe(), error = Pipe()
            process.executableURL = script
            process.arguments = ["--draft-review"] + arguments
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            (process.standardOutput, process.standardError) = (output, error)
            try process.run()
            // Both hold a line or two, less than a pipe takes.
            let texts = [output, error].map { String(decoding: $0.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
            process.waitUntilExit()
            return (process.terminationStatus, texts[0], texts[1])
        }

        let one = try file("one.eml", "Subject: a\r\n\r\none"), two = try file("two.eml", "Subject: a\r\n\r\ntwo")
        let bad = try file("bad.eml", "no mail"), review = home.appending(path: "review").path
        let prepared = try run("prepare", "--source", one, "--output", review)
        XCTAssertEqual(prepared.status, 0, prepared.error)
        XCTAssertTrue(prepared.output.contains(#""status":"pending_client_review""#), prepared.output)
        let differs = try run("compare", "--review", review, "--current-source", one, "--received", two)
        XCTAssertEqual(differs.status, 2, differs.error)
        XCTAssertTrue(differs.output.contains(#""status":"content_differs""#), differs.output)
        let refused = try run("prepare", "--source", bad, "--output", home.appending(path: "other").path)
        XCTAssertEqual(refused.status, 1)
        XCTAssertTrue(refused.output.isEmpty && refused.error.hasPrefix("RENDER_REVIEW_UNAVAILABLE: "), refused.error)
        XCTAssertEqual(try run("send").status, 64)
    }
}
