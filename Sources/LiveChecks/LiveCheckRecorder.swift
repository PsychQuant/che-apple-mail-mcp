import Foundation

/// Records one completed run in the record (#816 verify r1: the Decision's "small script that writes one row").
/// It never runs a check: the person or session that ran it gives every cell.
public enum LiveCheckRecorder {

    public enum Outcome: Equatable {
        /// The new record, and the tools every subject of which has a `passed` latest row
        /// (`LiveCheckCaveat.toolsWithPassedLiveResult` must equal this list).
        case written(String, passedTools: [String])
        /// Nothing written; the problems name arguments, lines and columns, never values.
        case refused([String])
    }

    /// `arguments` are `column=value`, one for each header column, each exactly once.
    public static func record(_ text: String, arguments: [String]) -> Outcome {
        let header = MailLiveChecks.header
        var cells: [ExactKey: String] = [:]
        var problems: [String] = []
        for (index, argument) in arguments.enumerated() {
            guard let equals = argument.firstIndex(of: "="),
                  header.contains(where: { ExactKey($0) == ExactKey(String(argument[..<equals])) }) else {
                problems.append("argument \(index + 1) is not one of the header columns")
                continue
            }
            let key = ExactKey(String(argument[..<equals]))
            if cells[key] != nil { problems.append("argument \(index + 1) repeats a column"); continue }
            cells[key] = String(argument[argument.index(after: equals)...])
        }
        problems += header.filter { cells[ExactKey($0)] == nil }.map { "\($0) is missing" }
        guard problems.isEmpty else { return .refused(problems) }

        let before = MailLiveChecks.recordProblems(text)
        guard before.isEmpty else { return .refused(["the record has problems before this run:"] + before) }
        let new = LiveCheckRow(pairs: header.map { ($0, cells[ExactKey($0)]!) })
        let subject = MailLiveChecks.project.subjectColumns.map { ExactKey(new.value($0)) }
        func sameSubject(_ row: LiveCheckRow) -> Bool {
            MailLiveChecks.project.subjectColumns.map { ExactKey(row.value($0)) } == subject
        }
        var rows = MailLiveChecks.rows(text).map(\.row)
        if new.value("result") == "not run" {
            if rows.contains(where: sameSubject) {
                return .refused(["the subject already has a row; a not run row is only for a subject with no row"])
            }
        } else {
            // A subject's first run replaces its `not run` row, whatever the run's result.
            rows.removeAll { sameSubject($0) && $0.value("result") == "not run" }
        }
        rows.append(new)
        let written = ([header] + rows.map { row in header.map { row.value($0) } })
            .map { $0.map(LiveCheckCSV.quote).joined(separator: ",") }
            .joined(separator: "\n") + "\n"
        let after = MailLiveChecks.recordProblems(written)
        guard after.isEmpty else { return .refused(after) }
        return .written(written, passedTools: passedTools(written))
    }

    /// The tools every subject of which has a `passed` latest row.
    public static func passedTools(_ text: String) -> [String] {
        var passed: [ExactKey: Bool] = [:]
        for (subject, row) in MailLiveChecks.latest(text) {
            let tool = ExactKey(subject[0])
            passed[tool] = (passed[tool] ?? true) && row.value("result") == "passed"
        }
        return passed.filter(\.value).keys.sorted().map(\.string)
    }
}
