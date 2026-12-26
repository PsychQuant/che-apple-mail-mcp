import Foundation
import LiveChecks

// LiveChecksTool (#816), run from the repository root:
//   swift run LiveChecksTool page          writes docs/live-checks.md from docs/live-checks.csv
//   swift run LiveChecksTool open-issues   asks gh whether every tracking issue of a latest non-passed row is open
//   swift run LiveChecksTool record column=value ...   records one completed run (one argument per header column),
//                                          deletes the subject's not run row and regenerates the page
// scripts/release.sh runs open-issues before it creates the tag.

let repository = MailLiveChecks.repository

func fail(_ message: String, code: Int32 = 1) -> Never {
    // fputs, not FileHandle.write: the non-throwing write aborts on a broken pipe (#346).
    fputs(message + "\n", stderr)
    exit(code)
}

func readRecord() -> String {
    guard let data = FileManager.default.contents(atPath: MailLiveChecks.recordPath) else {
        fail("cannot read \(MailLiveChecks.recordPath); run from the repository root")
    }
    guard let text = MailLiveChecks.read(data) else { fail("\(MailLiveChecks.recordPath) is not UTF-8") }
    return text
}

func page() {
    lockDocs()   // the same lock as record, so a page is never written from a record record has replaced (#816 verify r3)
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

/// An exclusive lock on the docs directory for the whole read-modify-write, so two recordings never lose a row
/// (#816 verify r2). The lock goes when the process ends.
func lockDocs() {
    let directory = (MailLiveChecks.recordPath as NSString).deletingLastPathComponent
    let fd = open(directory, O_RDONLY)
    guard fd >= 0, flock(fd, LOCK_EX) == 0 else { fail("cannot lock \(directory): errno \(errno)") }
}

func record(_ arguments: [String]) {
    // When nobody reads standard output any more, a write to it fails instead of ending the process between the record
    // and the page (#838). Only here: open-issues starts gh, which would inherit an ignored signal.
    signal(SIGPIPE, SIG_IGN)
    lockDocs()
    switch LiveCheckRecorder.record(readRecord(), arguments: arguments) {
    case .refused(let problems):
        fail("nothing written:\n" + problems.joined(separator: "\n"))
    case .written(let text, let passedTools):
        do {
            try text.write(toFile: MailLiveChecks.recordPath, atomically: true, encoding: .utf8)
        } catch {
            fail("nothing written: cannot write \(MailLiveChecks.recordPath): \(error.localizedDescription)")
        }
        // Printed as soon as the record is saved, so it is not lost when the page write fails (#816 verify r5).
        print("wrote \(MailLiveChecks.recordPath)")
        let list = "tools whose every subject has a passed latest row (LiveCheckCaveat.toolsWithPassedLiveResult must equal "
            + "this list; the guard test checks it): " + (passedTools.isEmpty ? "(none)" : passedTools.joined(separator: ", "))
        print(list)
        // Flushed, so it reaches the caller before the page write, also when stdout is a pipe or a file (#816). When
        // stdout cannot be written, the list goes to stderr (#838).
        if fflush(stdout) != 0 || ferror(stdout) != 0 { fputs(list + "\n", stderr) }
        do {
            try LiveCheckPage.render(text).write(toFile: MailLiveChecks.pagePath, atomically: true, encoding: .utf8)
        } catch {
            fail("the run is saved in \(MailLiveChecks.recordPath), but \(MailLiveChecks.pagePath) could not be written "
                 + "(\(error.localizedDescription)); do not record the run again: run `\(MailLiveChecks.pageCommand)`")
        }
        print("wrote \(MailLiveChecks.pagePath)")
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "page": page()
case "open-issues": openIssues()
case "record": record(Array(arguments.dropFirst()))
default: fail("usage: LiveChecksTool page | open-issues | record column=value ...", code: 64)
}
