import XCTest
@testable import LiveChecks

/// The findings the #816 verify left for later (#838).
final class VerifyFollowUpTests: XCTestCase {

    // MARK: - A misquoted `result` copy

    // spec-example: live-check-record / a misquoted result copy keeps a cell from being required
    func testAMisquotedResultCopyKeepsACellFromBeingRequired() {
        /// The problems of the first data row with empty `issue` and `steps`, `first` under `result` and `second`
        /// under a 13th header name `"res"ult` (`bothMisquoted` writes the first name that way too).
        func problems(_ first: String, _ second: String, bothMisquoted: Bool = false) -> [String] {
            var lines = FixRoundTwoTests.repeated("result") { rows in
                rows[1][5] = first; rows[1][12] = second; rows[1][7] = ""; rows[1][11] = ""
            }
            lines[0] = String(lines[0].dropLast("result".count)) + "\"res\"ult"
            if bothMisquoted { lines[0] = lines[0].replacingOccurrences(of: ",result,", with: ",\"res\"ult,") }
            let problems = SharedFormatTests.record(lines)
            XCTAssertTrue(problems.contains("the header name in column 13: text after the closing quote"), "\(problems)")
            return problems.filter { $0.hasPrefix("line 2:") }
        }
        XCTAssertEqual(problems("failed", "passed"), ["line 2: column 12: steps"])
        XCTAssertEqual(problems("failed", "unknown"), ["line 2: column 8: issue"])
        XCTAssertEqual(problems("passed", "not run"), [])
        // A misquoted copy never makes a cell required that the well-quoted copy does not.
        XCTAssertEqual(problems("passed", "failed"), ["line 2: column 12: steps"])
        XCTAssertEqual(problems("failed", "failed"), ["line 2: column 8: issue", "line 2: column 12: steps"])
        XCTAssertEqual(problems("failed", ""), ["line 2: column 8: issue", "line 2: column 12: steps"])
        // Misquoted copies alone require nothing, as before.
        XCTAssertEqual(problems("failed", "failed", bothMisquoted: true), [])
    }

    // MARK: - `record` as a process

    static let listed = "tools whose every subject has a passed latest row"
    static let saved = "the run is saved in docs/live-checks.csv, but docs/live-checks.md could not be written"

    /// Runs `LiveChecksTool record` for a passed run of list_accounts in a directory of its own, whose record holds
    /// that tool's not run row. `pageFails` puts a directory where the page belongs, so the page cannot be written.
    /// Returns the ended process and that directory.
    func runRecord(output: Any, errors: Pipe, pageFails: Bool) throws -> (process: Process, docs: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-checks-record-\(UUID().uuidString)")
        let docs = directory.appendingPathComponent("docs")
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let text = MailLiveChecks.header.joined(separator: ",") + "\n" + FixRoundOneTests.notRun("list_accounts") + "\n"
        try Data(text.utf8).write(to: docs.appendingPathComponent("live-checks.csv"))
        if pageFails {
            try FileManager.default.createDirectory(at: docs.appendingPathComponent("live-checks.md/in-the-way"),
                                                    withIntermediateDirectories: true)
        }
        let process = Process()
        process.executableURL = FixRoundSixTests.tool
        process.arguments = ["record"] + FixRoundOneTests.arguments()
        process.currentDirectoryURL = directory
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        process.waitUntilExit()   // the few lines it writes fit in a pipe's buffer
        return (process, docs)
    }

    func text(_ pipe: Pipe) -> String { String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }

    func recordedLines(_ docs: URL) throws -> [String] {
        try String(contentsOf: docs.appendingPathComponent("live-checks.csv"), encoding: .utf8)
            .components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    // spec-example: live-check-record / the passed list reaches the caller before the page is written
    func testThePassedListReachesTheCallerBeforeThePageIsWritten() throws {
        // One pipe for both streams, so what it holds is in the order it was written: a list still in the buffer of
        // standard output when the page fails would come after the failure.
        let both = Pipe()
        let (process, docs) = try runRecord(output: both, errors: both, pageFails: true)
        let said = text(both)
        XCTAssertEqual(process.terminationStatus, 1, said)
        let list = try XCTUnwrap(said.range(of: Self.listed), said)
        let failure = try XCTUnwrap(said.range(of: Self.saved), said)
        XCTAssertTrue(list.lowerBound < failure.lowerBound, said)
        XCTAssertTrue(said.contains("the guard test checks it): list_accounts\n"), said)
        XCTAssertTrue(said.contains("run `swift run LiveChecksTool page`"), said)
        XCTAssertTrue(try recordedLines(docs)[1].hasPrefix("list_accounts,default,none,"))
    }

    // spec-example: live-check-record / a closed standard output does not stop the recording
    func testAClosedStandardOutputDoesNotStopTheRecording() throws {
        for pageFails in [false, true] {
            let output = Pipe(), errors = Pipe()
            try output.fileHandleForReading.close()   // nobody reads standard output
            let (process, docs) = try runRecord(output: output, errors: errors, pageFails: pageFails)
            let said = text(errors)
            XCTAssertEqual(process.terminationReason, .exit, "ended by signal \(process.terminationStatus)")
            XCTAssertEqual(process.terminationStatus, pageFails ? 1 : 0, said)
            XCTAssertTrue(try recordedLines(docs)[1].hasPrefix("list_accounts,default,none,"))
            // The list goes to standard error instead.
            XCTAssertTrue(said.contains("the guard test checks it): list_accounts\n"), said)
            XCTAssertEqual(said.contains(Self.saved), pageFails, said)
            if !pageFails {
                let record = try String(contentsOf: docs.appendingPathComponent("live-checks.csv"), encoding: .utf8)
                XCTAssertEqual(try String(contentsOf: docs.appendingPathComponent("live-checks.md"), encoding: .utf8),
                               LiveCheckPage.render(record))
            }
        }
    }

    /// On a terminal every line is written at once. When that write has failed, the flush after it has nothing left to
    /// write and may succeed, so only the stream's error says that the list was lost.
    func testAListLostBeforeTheFlushGoesToStandardErrorToo() throws {
        // A terminal whose other end is closed: every write to it fails.
        var master: Int32 = -1, terminal: Int32 = -1
        XCTAssertEqual(openpty(&master, &terminal, nil, nil, nil), 0)
        close(master)
        let output = FileHandle(fileDescriptor: terminal, closeOnDealloc: true), errors = Pipe()
        let (process, docs) = try runRecord(output: output, errors: errors, pageFails: false)
        let said = text(errors)
        XCTAssertEqual(process.terminationReason, .exit, "ended by signal \(process.terminationStatus)")
        XCTAssertEqual(process.terminationStatus, 0, said)
        XCTAssertTrue(try recordedLines(docs)[1].hasPrefix("list_accounts,default,none,"))
        XCTAssertTrue(said.contains("the guard test checks it): list_accounts\n"), said)
    }
}
