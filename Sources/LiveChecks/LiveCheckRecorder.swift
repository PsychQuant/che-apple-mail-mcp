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
        // Only an expected subject is recorded, a run or a not run row alike (#816 verify r3).
        guard MailLiveChecks.expectedSubjects.contains(where: { $0.map(ExactKey.init) == subject }) else {
            return .refused(["the subject is not one of MailLiveChecks.expectedSubjects"])
        }
        func sameSubject(_ row: LiveCheckRow) -> Bool {
            MailLiveChecks.project.subjectColumns.map { ExactKey(row.value($0)) } == subject
        }
        let parsed = MailLiveChecks.rows(text)
        var rows = parsed.map(\.row)
        let held = parsed.filter { sameSubject($0.row) }.map(\.line)
        if new.value("result") == "not run" {
            if !held.isEmpty {
                let lines = held.map(String.init).joined(separator: ", ")
                return .refused(["the subject already has a row on line\(held.count > 1 ? "s" : "") \(lines); "
                                 + "a not run row is only for a subject with no row"])
            }
        } else {
            // Every registered subject has a row (the guard checks it), so a run of a subject the record does not
            // hold is a mistyped or unregistered subject (#816 verify r2).
            guard !held.isEmpty else {
                return .refused(["the subject has no row in the record; every registered subject has one (the guard checks it)"])
            }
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

    /// The tools every expected subject of which has a `passed` latest row (#816 verify r3: over the expected
    /// subjects, so a subject without a row keeps its tool out).
    public static func passedTools(_ text: String) -> [String] {
        let latest = MailLiveChecks.latest(text)
        func passed(_ subject: [String]) -> Bool {
            latest.contains { $0.subject.map(ExactKey.init) == subject.map(ExactKey.init) && $0.row.value("result") == "passed" }
        }
        var byTool: [ExactKey: Bool] = [:]
        for subject in MailLiveChecks.expectedSubjects {
            let tool = ExactKey(subject[0])
            byTool[tool] = (byTool[tool] ?? true) && passed(subject)
        }
        return byTool.filter(\.value).keys.sorted().map(\.string)
    }
}
