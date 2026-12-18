import XCTest
@testable import LiveChecks

/// The shared format of the live-check record (#816), checked against the Example tables of the
/// capability `live-check-record` of PsychQuantAgent/claude-code-logos at f24cb45. The fixture
/// `Fixtures/example.csv` is that plugin's example record, copied unchanged (its tools, issue numbers
/// and links are made up; the links are on example.org).
final class SharedFormatTests: XCTestCase {

    static let exampleProject = LiveCheckProject(
        subjectColumns: ["tool", "account_type"], buildComponent: "app", osNames: ["macOS"],
        tiers: LiveCheckFormat.defaultTiers, paths: ["local", "imap", "smtp"])

    static var exampleText: String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/example.csv")
        return try! String(contentsOf: url, encoding: .utf8)
    }

    static var exampleLines: [String] { exampleText.components(separatedBy: "\n").filter { !$0.isEmpty } }

    static func record(_ lines: [String], project: LiveCheckProject = exampleProject) -> [String] {
        LiveCheckFormat.recordProblems(lines.joined(separator: "\n") + "\n", project: project)
    }

    /// The first data row of the example record, as an ordered row.
    static func firstRow(_ changes: [String: String] = [:]) -> LiveCheckRow {
        let header = exampleLines[0].components(separatedBy: ",")
        let cells = LiveCheckCSV.split(exampleLines[1] + "\n").rows[0]
        var row = LiveCheckRow(pairs: Array(zip(header, cells)))
        for (key, value) in changes { row[key] = value }
        return row
    }

    static func notRunRow(_ changes: [String: String] = [:]) -> LiveCheckRow {
        var row = LiveCheckRow(pairs: LiveCheckFormat.sharedColumns.map { ($0, "") })
        row["tool"] = "send_draft"; row["account_type"] = "iCloud"
        row["when"] = "2026-12-18T15:22:00+08:00"; row["result"] = "not run"; row["issue"] = "#816"
        for (key, value) in changes { row[key] = value }
        return row
    }

    // spec-example: live-check-record / the shared example record has no problem
    func testTheSharedExampleRecordHasNoProblem() {
        XCTAssertEqual(LiveCheckFormat.recordProblems(Self.exampleText, project: Self.exampleProject), [])
        let rows = LiveCheckCSV.split(Self.exampleText).rows
        let result = rows[0].firstIndex(of: "result")!
        XCTAssertEqual(Set(rows.dropFirst().map { $0[result] }), Set(LiveCheckFormat.results))
    }

    // spec-example: live-check-record / header rows of the shared spec
    func testHeaderRowsOfTheSharedSpec() {
        let twelve = "tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps"
        let cases: [(String, [String])] = [
            (twelve, []),
            ("when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps,account_type,tool", []),
            ("tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths",
             ["steps is missing"]),
            ("tool,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps",
             ["account_type is missing"]),
            ("tool,account_type,when,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps",
             ["the header name in column 4 appears twice"]),
            ("tool,tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps",
             ["the header name in column 2 appears twice"]),
            (twelve + ",note ", ["the header name in column 13 has surrounding whitespace"]),
            (twelve + ",no\nte", ["the header name in column 13 holds a line break or control character"]),
            (twelve + ",no\u{2028}te", ["the header name in column 13 holds a line break or control character"]),
            (twelve + ",", ["the header name in column 13 is empty"]),
            (twelve + ",someone@example.org", ["the header name in column 13 contains @"]),
        ]
        for (header, expected) in cases {
            XCTAssertEqual(LiveCheckFormat.headerProblems(header.components(separatedBy: ","),
                                                         subjectColumns: ["tool", "account_type"]),
                           expected, header)
        }
        // A quoted header line break, read through the parser.
        var lines = Self.exampleLines
        lines[0] += ",\"no\nte\""
        for i in 1..<lines.count { lines[i] += "," }
        XCTAssertTrue(Self.record(lines).contains(
            "the header name in column 13 holds a line break or control character"))
    }

    func testQuotingOfTheSharedSpec() {
        let cases: [(String, String?)] = [
            ("\"send, then retry\"", nil),
            ("\"a \"\"quoted\"\" word\"", nil),
            ("send\"draft", "tool: a quote in a cell that is not enclosed in quotes"),
            ("\"send\"draft", "tool: text after the closing quote"),
        ]
        for (cell, problem) in cases {
            var lines = Self.exampleLines
            lines[1] = cell + lines[1][lines[1].firstIndex(of: ",")!...]
            let problems = Self.record(lines)
            if let problem { XCTAssertTrue(problems.contains("line 2: \(problem)"), "\(cell): \(problems)") }
            else { XCTAssertEqual(problems, [], cell) }
        }
    }

    // spec-example: live-check-record / cell formats of the shared spec
    func testCellFormatsOfTheSharedSpec() {
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.firstRow(), project: Self.exampleProject), [])
        let cases: [(String, String, Bool)] = [
            ("when", "2026-12-18T15:22:00+08:00", true),
            ("when", "2026-12-18T15:22:00.250-05:00", true),
            ("when", "2026-12-18T15:22:00.1234567+00:00", false),
            ("when", "2026-12-18T15:22:00+00:60", false),
            ("when", "2026-12-18T15:22:00+24:00", false),
            ("when", "2026-12-18T15:22:00Z", false),
            ("when", "2026-12-18T15:22:00", false),
            ("when", "2026-12-18", false),
            ("when", "2026-12-18T15:22:00,250+08:00", false),
            ("when", "2026-12-18T15:22:00+0800", false),
            ("when", "20261218T152200+0800", false),
            ("when", "2016-12-31T23:59:60+00:00", false),
            ("when", "2026-12-18T15:22:00-00:00", false),
            ("when", "2026-12-18T15:22:00+00:00", true),
            ("when", "2026-352T15:22:00+08:00", false),
            ("when", "2026-W51-5T15:22:00+08:00", false),
            ("when", "2026-12-18T24:00:00+00:00", false),
            ("when", "2026-12-18T15:22:00.1+08:00", true),
            ("when", "2026-02-30T15:22:00+08:00", false),
            ("duration_s", "12.5", true),
            ("duration_s", "", true),
            ("duration_s", "-1", false),
            ("duration_s", "about 10", false),
            ("duration_s", ".5", false),
            ("duration_s", "0.5", true),
            ("environment", "macOS 27.0; app 6.0.0 (abc1234)", true),
            ("environment", "macOS 27.0; app 6.0.0 (commit unknown)", false),
            ("environment", "macOS 27.0; app 6.0.0 (unknown)", true),
            ("environment", "macOS 27.0; app 6.0.0", false),
            ("environment", "macOS 27.0; app (abc1234)", false),
            ("environment", "macOS 27.0 (abc1234); app 6.0.0", false),
            ("environment", "app 6.0.0 (abc1234)", false),
            ("environment", "Mail 17.0; app 6.0.0 (abc1234)", false),
            ("environment", "macOS \u{0662}\u{0667}.\u{0660}; app 6.0.0 (abc1234)", false),
            ("environment", "macOS", false),
            ("evidence", "http://example.org/x", false),
            ("evidence", "https:///log", false),
            ("evidence", "https://#fragment", false),
            ("evidence", "https://-.-/log", false),
            ("evidence", "https://example.org:8443/log", true),
            ("evidence", "https://example.org#log", true),
            ("evidence", "https://logs.example.org?run=42", true),
            ("evidence", "https://example.org:65536/log", false),
            ("evidence", "https://example.org:0/log", false),
            ("evidence", "https://example.org/issues/1\u{7}x", false),
            ("evidence", "https://example.org/issues/1\u{9b}x", false),
            ("issue", "owner/repo#12", true),
            ("issue", "my_org/repo.name-2#5", true),
            ("issue", "\u{e9}quipe/projet#12", false),
            ("issue", "#012", false),
            ("issue", "12", false),
            ("issue", "#1\u{0662}", false),
            ("input_scale", "120 messages; 3 recipients", true),
            ("input_scale", "120 messages;3 recipients", false),
            ("input_scale", "many messages", false),
            ("input_scale", "120 mail  messages", false),
            ("input_scale", "120 mail messages", true),
            ("input_scale", "120 mail\tmessages", false),
            ("difficulty", "several", true),
            ("difficulty", "hard", false),
            ("paths", "imap; smtp", true),
            ("paths", "imap,smtp", false),
            ("steps", "0", false),
            ("steps", "3", true),
            ("steps", "03", false),
            ("steps", "3 ", false),
            ("result", "Passed", false),
            ("result", "not-run", false),
            ("result", "skipped", false),
        ]
        for (column, cell, ok) in cases {
            let problems = LiveCheckFormat.rowProblems(Self.firstRow([column: cell]), project: Self.exampleProject)
            if ok { XCTAssertEqual(problems, [], "\(column)=\(cell)") }
            else {
                XCTAssertTrue(problems.contains { $0 == column || $0.hasPrefix("\(column):") || $0.hasPrefix("\(column) ") },
                              "\(column)=\(cell): \(problems)")
            }
        }
        // The build component and the operating-system list are the project's.
        let mailmcp = Self.firstRow(["environment": "macOS 27.0; mailmcp 6.0.0 (abc1234)"])
        var build = Self.exampleProject; build.buildComponent = "mailmcp"
        XCTAssertEqual(LiveCheckFormat.rowProblems(mailmcp, project: build), [])
        XCTAssertEqual(LiveCheckFormat.rowProblems(mailmcp, project: Self.exampleProject), ["environment"])
        var macOSBuild = Self.exampleProject; macOSBuild.buildComponent = "macOS"
        XCTAssertEqual(LiveCheckFormat.rowProblems(
            Self.firstRow(["environment": "macOS 6.0.0 (abc1234); Mail 17.0"]), project: macOSBuild), ["environment"])
        XCTAssertEqual(LiveCheckFormat.rowProblems(
            Self.firstRow(["environment": "macOS 27.0; macOS 6.0.0 (abc1234)"]), project: macOSBuild), [])
        // An unknown result does not stop the other checks.
        let unknown = LiveCheckFormat.rowProblems(Self.firstRow(["result": "skipped", "when": "2026-12-18"]),
                                                  project: Self.exampleProject)
        XCTAssertTrue(unknown.contains("result") && unknown.contains("when"), "\(unknown)")
        // Addresses: any cell but evidence.
        XCTAssertTrue(LiveCheckFormat.rowProblems(Self.firstRow(["tool": "send_draft for someone@example.org"]),
                                                  project: Self.exampleProject).contains("tool contains @"))
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.firstRow(["evidence": "https://example.org/@user/log"]),
                                                   project: Self.exampleProject), [])
        // A path list that names a path holding `;`.
        var semicolon = Self.exampleProject; semicolon.paths = ["local", "imap", "smtp", "local; imap"]
        XCTAssertTrue(LiveCheckFormat.recordProblems(Self.exampleText, project: semicolon)
            .contains("the path list names a path holding ;"))
    }

    // spec-example: live-check-record / not run and tie problems of the shared spec
    func testNotRunAndTieProblemsOfTheSharedSpec() {
        let p = Self.exampleProject
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow(), project: p), [])
        for (column, cell) in [("duration_s", "4"), ("environment", "macOS 27.0; app 6.0.0 (abc1234)"),
                               ("evidence", "https://example.org/x"), ("input_scale", "1 message"),
                               ("difficulty", "single"), ("paths", "imap"), ("steps", "1")] {
            XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow([column: cell]), project: p),
                           ["\(column) is filled in a not run row"])
        }
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow(["issue": ""]), project: p), ["issue"])
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow(["result": "passed"]), project: p),
                       ["environment", "evidence", "input_scale", "difficulty", "paths", "steps"])
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow(["result": "unknown"]), project: p), [])
        XCTAssertEqual(LiveCheckFormat.rowProblems(Self.notRunRow(["result": "unknown", "steps": "0"]), project: p),
                       ["steps"])
        for result in ["failed", "unknown"] {
            XCTAssertEqual(LiveCheckFormat.rowProblems(Self.firstRow(["result": result, "issue": ""]), project: p),
                           ["issue"])
        }
        // The whole record: a tie and a placeholder that is not alone.
        var lines = Self.exampleLines
        let move = lines.first { $0.hasPrefix("move_email,Exchange,") }!
        let passed = lines.first { $0.hasPrefix("append_draft,") }!
        lines.append(move)
        lines.append(passed.replacingOccurrences(of: "append_draft,iCloud,", with: "create_smart_mailbox,Gmail,"))
        let problems = Self.record(lines)
        XCTAssertTrue(problems.contains("two rows of one subject at the same instant: lines 4, 7"), "\(problems)")
        XCTAssertTrue(problems.contains("a not run row is not the only row of its subject: lines 5, 8"), "\(problems)")
        XCTAssertFalse(problems.contains { $0.contains("move_email") || $0.contains("Gmail") })
    }

    // spec-example: live-check-record / a problem after a quoted line break names the physical line
    func testAProblemAfterAQuotedLineBreakNamesThePhysicalLine() {
        for (lineBreak, secondRow, expected) in [("\n", "steps", "line 4: steps"), ("\r", "steps", "line 4: steps"),
                                                 ("\n", "quote", "line 4: tool: text after the closing quote")] {
            var lines = Self.exampleLines
            lines[1] = "\"append\(lineBreak)draft\"" + lines[1][lines[1].firstIndex(of: ",")!...]
            if secondRow == "steps" {
                var cells = lines[2].components(separatedBy: ",")
                cells[cells.count - 1] = "0"
                lines[2] = cells.joined(separator: ",")
            } else {
                lines[2] = "\"send\ndraft\"x" + lines[2][lines[2].firstIndex(of: ",")!...]
            }
            XCTAssertTrue(Self.record(lines).contains(expected), "\(expected): \(Self.record(lines))")
        }
    }

    // spec-example: live-check-record / a header problem does not stop the cell checks
    func testAHeaderProblemDoesNotStopTheCellChecks() {
        var lines = Self.exampleLines
        lines[0] += ",note "
        for i in 1..<lines.count { lines[i] += "," }
        var cells = lines[1].components(separatedBy: ",")
        cells[11] = "0"
        lines[1] = cells.joined(separator: ",")
        let problems = Self.record(lines)
        XCTAssertTrue(problems.contains("the header name in column 13 has surrounding whitespace"), "\(problems)")
        XCTAssertTrue(problems.contains("line 2: column 12: steps"), "\(problems)")

        // A repeated shared header still checks its cells.
        lines = Self.exampleLines
        lines[0] += ",steps"
        for i in 1..<lines.count { lines[i] += ",1" }
        lines[1] = String(lines[1].dropLast()) + "0"
        let repeated = Self.record(lines)
        XCTAssertTrue(repeated.contains("the header name in column 13 appears twice"), "\(repeated)")
        XCTAssertTrue(repeated.contains("line 2: column 13: steps"), "\(repeated)")
        XCTAssertTrue(repeated.contains("line 5: column 13: steps is filled in a not run row"), "\(repeated)")
        XCTAssertFalse(repeated.contains { $0.hasPrefix("line 3:") }, "\(repeated)")

        // Width problems.
        lines = Self.exampleLines
        var short = Array(lines[1].components(separatedBy: ",").dropLast())
        short[2] = "2026-12-18"
        lines[1] = short.joined(separator: ",")
        let width = Self.record(lines)
        XCTAssertTrue(width.contains("line 2: 11 cells, header has 12") && width.contains("line 2: when"), "\(width)")
        lines = Self.exampleLines
        lines.append(lines.first { $0.hasPrefix("move_email,Exchange,") }! + ",x")
        let extra = Self.record(lines)
        XCTAssertTrue(extra.contains("line 7: 13 cells, header has 12"), "\(extra)")
        XCTAssertTrue(extra.contains("two rows of one subject at the same instant: lines 4, 7"), "\(extra)")
        lines = Self.exampleLines
        lines[0] += ",note"
        for i in 1..<lines.count { lines[i] += "," }
        lines[1] = String(lines[1].dropLast()) + ", padded,x"
        XCTAssertTrue(Self.record(lines).contains("line 2: note: leading or trailing whitespace"))
        lines = Self.exampleLines
        lines[0] = lines[0].replacingOccurrences(of: "tool,", with: "Tool Name,") + ",note "
        for i in 1..<lines.count { lines[i] += "," }
        lines[1] = " " + lines[1]
        var renamed = Self.exampleProject; renamed.subjectColumns = ["Tool Name", "account_type"]
        XCTAssertTrue(Self.record(lines, project: renamed).contains("line 2: column 1: leading or trailing whitespace"))
    }

    // spec-example: live-check-record / the latest row is chosen by instant
    func testTheLatestRowIsChosenByInstant() {
        let cases: [([String], String?)] = [
            (["2026-12-18T10:00:00+08:00", "2026-12-18T09:00:00+00:00"], "2026-12-18T09:00:00+00:00"),
            (["2026-12-18T10:00:00+08:00", "2026-12-18T11:00:00+08:00"], "2026-12-18T11:00:00+08:00"),
            (["2026-12-18T11:00:00+08:00", "2026-12-18T10:00:00+08:00"], "2026-12-18T11:00:00+08:00"),
            (["2026-12-18T10:00:00+08:00", "2026-12-18T02:00:00+00:00"], nil),
            (["2026-12-18T11:00:00+08:00", "2026-12-18T10:00:00+08:00", "2026-12-18T10:00:00+08:00"], nil),
        ]
        for (whens, expected) in cases {
            let rows = whens.map { Self.firstRow(["tool": "send_draft", "account_type": "iCloud", "when": $0]) }
            let (latest, problems) = LiveCheckFormat.subjectProblems(rows, keys: ["tool", "account_type"])
            if let expected {
                XCTAssertEqual(problems, [])
                XCTAssertEqual(latest.count, 1)
                XCTAssertEqual(latest.first?.row["when"], expected)
            } else {
                XCTAssertEqual(problems.count, 1)
                XCTAssertTrue(problems[0].hasPrefix("two rows of one subject at the same instant: lines "), "\(problems)")
            }
        }
    }

    func testRecordLevelChecks() {
        XCTAssertEqual(LiveCheckFormat.recordProblems("\u{feff}" + Self.exampleText, project: Self.exampleProject),
                       ["the file starts with a byte order mark"])
        XCTAssertEqual(LiveCheckFormat.recordProblems("", project: Self.exampleProject), ["the file has no header row"])
    }
}
