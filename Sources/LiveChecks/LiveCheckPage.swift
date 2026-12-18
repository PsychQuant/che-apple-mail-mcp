import Foundation

/// The page docs/live-checks.md, generated from docs/live-checks.csv and never edited by hand (#816). It holds
/// the generator's fixed text and the cells of the record, nothing else: the record can be public, and so can
/// the page.
public enum LiveCheckPage {

    public static let firstLine =
        "<!-- Generated from \(MailLiveChecks.recordPath) by \(MailLiveChecks.pageCommand). Do not edit by hand. -->"

    public static func render(_ text: String) -> String {
        let rows = MailLiveChecks.rows(text).map(\.row)
        let latest = MailLiveChecks.latest(text)
        var out: [String] = [
            firstLine,
            "",
            "# Live checks",
            "",
            "The live (runtime) checks of this server: runs against a real Mail, a real mail server or a real account.",
            "Each row of `\(MailLiveChecks.recordPath)` is one run, or a `not run` row for a subject (a tool and a variant)",
            "that has no run yet. The format is the shared `live-checks` format; the latest row of a subject is the one",
            "with the latest `when`.",
            "",
            "## Latest result of each subject",
            "",
            "| Result | Subjects |",
            "| --- | --- |",
        ]
        for result in LiveCheckFormat.results {
            out.append("| \(result) | \(latest.values.filter { $0.value("result") == result }.count) |")
        }
        out += ["", "| Tool | Variant | Result | When | Account type | Paths | Issue | Evidence |",
                "| --- | --- | --- | --- | --- | --- | --- | --- |"]
        for key in latest.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let row = latest[key]!
            out.append(line(["tool", "variant", "result", "when", "account_type", "paths", "issue", "evidence"]
                .map { row.value($0) }))
        }
        out += ["", "## Runs", ""]
        let runs = rows.filter { $0.value("result") != "not run" }
        if runs.isEmpty {
            out.append("No run is recorded yet.")
        } else {
            out += ["| Tool | Variant | Account type | When | Duration (s) | Result | Environment | Input scale | Difficulty | Paths | Steps | Issue | Evidence |",
                    "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
            for row in runs {
                out.append(line(["tool", "variant", "account_type", "when", "duration_s", "result", "environment",
                                 "input_scale", "difficulty", "paths", "steps", "issue", "evidence"].map { row.value($0) }))
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// One table row; a `|` in a cell is escaped and a line break becomes a space, so the row keeps its columns.
    static func line(_ cells: [String]) -> String {
        "| " + cells.map(cell).joined(separator: " | ") + " |"
    }

    static func cell(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
    }
}

/// The tracking issues the open-issue check asks about: the issue of every subject whose latest row is not
/// `passed`, each once, in the order of the subjects (#816).
public enum LiveCheckIssues {
    public static func toAsk(_ text: String) -> [String] {
        let latest = MailLiveChecks.latest(text)
        var seen = Set<String>()
        var issues: [String] = []
        for key in latest.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let row = latest[key]!
            let issue = row.value("issue")
            guard row.value("result") != "passed", !issue.isEmpty, seen.insert(issue).inserted else { continue }
            issues.append(issue)
        }
        return issues
    }

    /// The argument list of `gh issue view` for one issue: `#N` asks this repository, `owner/repo#N` another.
    public static func ghArguments(for issue: String, repository: String) -> [String]? {
        guard let hash = issue.lastIndex(of: "#") else { return nil }
        let number = String(issue[issue.index(after: hash)...])
        let repo = hash == issue.startIndex ? repository : String(issue[..<hash])
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return ["issue", "view", number, "--repo", repo, "--json", "state", "--jq", ".state"]
    }
}
