import Foundation
import LiveChecks

// LiveChecksTool (#816), run from the repository root:
//   swift run LiveChecksTool page          writes docs/live-checks.md from docs/live-checks.csv
//   swift run LiveChecksTool open-issues   asks gh whether every tracking issue of a latest non-passed row is open
//   swift run LiveChecksTool record column=value ...   records one completed run (one argument per header column),
//                                          deletes the subject's not run row and regenerates the page
// scripts/release.sh runs open-issues before it creates the tag.

let repository = "PsychQuant/che-apple-mail-mcp"

func fail(_ message: String, code: Int32 = 1) -> Never {
    // fputs, not FileHandle.write: the non-throwing write aborts on a broken pipe (#346).
    fputs(message + "\n", stderr)
    exit(code)
}

func readRecord() -> String {
    guard let text = try? String(contentsOfFile: MailLiveChecks.recordPath, encoding: .utf8) else {
        fail("cannot read \(MailLiveChecks.recordPath); run from the repository root")
    }
    return text
}

func page() {
    let text = readRecord()
    let problems = MailLiveChecks.recordProblems(text)
    guard problems.isEmpty else {
        fail("\(MailLiveChecks.recordPath) has problems; the page is not written:\n" + problems.joined(separator: "\n"))
    }
    do {
        try LiveCheckPage.render(text).write(toFile: MailLiveChecks.pagePath, atomically: true, encoding: .utf8)
    } catch {
        fail("cannot write \(MailLiveChecks.pagePath): \(error.localizedDescription)")
    }
    print("wrote \(MailLiveChecks.pagePath)")
}

func state(of issue: String) -> String? {
    guard let arguments = LiveCheckIssues.ghArguments(for: issue, repository: repository) else { return nil }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["gh"] + arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func openIssues() {
    let text = readRecord()
    let problems = MailLiveChecks.recordProblems(text)
    guard problems.isEmpty else {
        fail("\(MailLiveChecks.recordPath) has problems:\n" + problems.joined(separator: "\n"))
    }
    var bad: [String] = []
    let issues = LiveCheckIssues.toAsk(text)
    for issue in issues {
        switch state(of: issue) {
        case "OPEN": continue
        case let other?: bad.append("\(issue) is \(other.isEmpty ? "in no known state" : other.lowercased())")
        case nil: bad.append("\(issue) could not be read with gh")
        }
    }
    guard bad.isEmpty else {
        fail("tracking issues of latest non-passed rows that are not open:\n" + bad.joined(separator: "\n"))
    }
    print("all \(issues.count) tracking issue(s) of latest non-passed rows are open")
}

func record(_ arguments: [String]) {
    switch LiveCheckRecorder.record(readRecord(), arguments: arguments) {
    case .refused(let problems):
        fail("nothing written:\n" + problems.joined(separator: "\n"))
    case .written(let text, let passedTools):
        do {
            try text.write(toFile: MailLiveChecks.recordPath, atomically: true, encoding: .utf8)
            try LiveCheckPage.render(text).write(toFile: MailLiveChecks.pagePath, atomically: true, encoding: .utf8)
        } catch {
            fail("cannot write the record or the page: \(error.localizedDescription)")
        }
        print("wrote \(MailLiveChecks.recordPath) and \(MailLiveChecks.pagePath)")
        print("tools whose every subject has a passed latest row (LiveCheckCaveat.toolsWithPassedLiveResult must equal "
              + "this list; the guard test checks it): " + (passedTools.isEmpty ? "(none)" : passedTools.joined(separator: ", ")))
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "page": page()
case "open-issues": openIssues()
case "record": record(Array(arguments.dropFirst()))
default: fail("usage: LiveChecksTool page | open-issues | record column=value ...", code: 64)
}
