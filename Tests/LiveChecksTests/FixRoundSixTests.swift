import XCTest
@testable import LiveChecks

/// Verify round 1 of the second /idd-all #816 run (change idd-816-fix6).
final class FixRoundSixTests: XCTestCase {

    // spec-example: live-check-record / a misquoted copy stops the inference
    func testAMisquotedCopyStopsTheInference() {
        var rows = LiveCheckCSV.split(SharedFormatTests.exampleText).rows
        let when = rows[0].firstIndex(of: "when")!
        for i in rows.indices { rows[i].append(rows[i][when]) }
        let move = rows.firstIndex { $0.first == "move_email" }!
        var twin = rows[move]
        rows[move][12] = "2026-12-12T17:00:00+08:00"   // its second when differs from its first
        twin[12] = twin[when]
        rows.append(twin)                               // a second move_email / Exchange row at the first's instant
        var lines = rows.map { $0.map(LiveCheckCSV.quote).joined(separator: ",") }
        lines[0] = lines[0].replacingOccurrences(of: ",when,", with: ",when,", options: [], range: nil)
        lines[0] = String(lines[0].dropLast("when".count)) + "\"wh\"en"
        let problems = SharedFormatTests.record(lines)
        XCTAssertTrue(problems.contains("the header name in column 13: text after the closing quote"), "\(problems)")
        XCTAssertFalse(problems.contains { $0.hasPrefix("two rows of one subject at the same instant") }, "\(problems)")
    }

    /// The built LiveChecksTool, next to this test bundle.
    static var tool: URL {
        Bundle(for: FixRoundSixTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("LiveChecksTool")
    }

    // spec-example: live-check-record / the page command refuses an unregistered subject
    func testThePageCommandRefusesAnUnregisteredSubject() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-checks-page-\(UUID().uuidString)")
        let docs = directory.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = MailLiveChecks.header.joined(separator: ",") + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
            + FixRoundOneTests.notRun("mail.example.org") + "\n"
        try Data(text.utf8).write(to: docs.appendingPathComponent("live-checks.csv"))

        let process = Process()
        process.executableURL = Self.tool
        process.arguments = ["page"]
        process.currentDirectoryURL = directory
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let said = String(decoding: data, as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 1, said)
        XCTAssertTrue(said.contains("line 3: the subject is not one of the expected subjects"), said)
        XCTAssertFalse(said.contains("example.org"), said)
        XCTAssertFalse(FileManager.default.fileExists(atPath: docs.appendingPathComponent("live-checks.md").path))
    }
}
