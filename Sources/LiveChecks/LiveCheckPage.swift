import Foundation

/// The page docs/live-checks.md, generated from docs/live-checks.csv and never edited by hand (#816). It holds
/// the generator's fixed text and the cells of the record, nothing else: the record can be public, and so can
/// the page. The two record tables are HTML tables with escaped cells, so a cell shows the recorded text and is
/// never read as Markdown (#816 verify r1).
public enum LiveCheckPage {

    public static let firstLine =
        "<!-- Generated from \(MailLiveChecks.recordPath) by \(MailLiveChecks.pageCommand). Do not edit by hand. -->"

    static let latestColumns: [(String, String)] = [
        ("Tool", "tool"), ("Variant", "variant"), ("Result", "result"), ("When", "when"),
        ("Account type", "account_type"), ("Paths", "paths"), ("Issue", "issue"), ("Evidence", "evidence"),
    ]
    static let runColumns: [(String, String)] = [
        ("Tool", "tool"), ("Variant", "variant"), ("Account type", "account_type"), ("When", "when"),
        ("Duration (s)", "duration_s"), ("Result", "result"), ("Environment", "environment"),
        ("Input scale", "input_scale"), ("Difficulty", "difficulty"), ("Paths", "paths"), ("Steps", "steps"),
        ("Issue", "issue"), ("Evidence", "evidence"),
    ]

    public static func render(_ text: String) -> String {
        let rows = MailLiveChecks.rows(text).map(\.row)
        let latest = MailLiveChecks.latest(text)
            .sorted { $0.subject.map(ExactKey.init).lexicographicallyPrecedes($1.subject.map(ExactKey.init)) }
        var out: [String] = [
            firstLine,
            "",
            "# Live checks",
            "",
            "The live (runtime) checks of this server: runs of its tools against the real thing, a real Mail, a real mail",
            "server or a real account, or the built server on its own for a tool that needs none of them.",
            "Each row of `\(MailLiveChecks.recordPath)` is one run, or a `not run` row for a subject (a tool and a variant)",
            "that has no run in this record yet. The format is the shared `live-checks` format; the latest row of a subject",
            "is the one with the latest `when`.",
            "",
            "## Latest result of each subject",
            "",
            "| Result | Subjects |",
            "| --- | --- |",
        ]
        for result in LiveCheckFormat.results {
            out.append("| \(result) | \(latest.filter { $0.row.value("result") == result }.count) |")
        }
        out.append("")
        out += table(latestColumns, latest.map(\.row))
        out += ["", "## Runs", ""]
        let runs = rows.filter { $0.value("result") != "not run" }
        if runs.isEmpty {
            out.append("No run is recorded yet.")
        } else {
            out += table(runColumns, runs)
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// An HTML table, one line per row and no blank line inside, so the whole table is one HTML block.
    static func table(_ columns: [(String, String)], _ rows: [LiveCheckRow]) -> [String] {
        var lines = ["<table>", "<tr>" + columns.map { "<th>\(escape($0.0))</th>" }.joined() + "</tr>"]
        for row in rows {
            lines.append("<tr>" + columns.map { "<td>\(escape(row.value($0.1)))</td>" }.joined() + "</tr>")
        }
        lines.append("</table>")
        return lines
    }

    /// HTML-escaped cell text; a line break becomes a space, so a cell never ends the HTML block.
    static func escape(_ value: String) -> String {
        var out = ""
        var previous: Unicode.Scalar?
        for scalar in value.unicodeScalars {
            defer { previous = scalar }
            // A CRLF is one line break and becomes one space (#816 verify r3).
            if scalar == "\n" && previous == "\r" { continue }
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\r", "\n": out += " "
            // Another control character cannot be shown in HTML; it shows as its code point (#816 verify r2).
            case _ where scalar.properties.generalCategory == .control:
                out += String(format: "[U+%04X]", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

/// The tracking issues the open-issue check asks about: the issue of every subject whose latest row is not
/// `passed`, each once, in the order of the subjects (#816).
public enum LiveCheckIssues {
    /// Each issue once, after `#N` is resolved to this repository (owner and repository compare case-insensitively,
    /// as on GitHub) (#816 verify r2).
    public static func toAsk(_ text: String, repository: String = MailLiveChecks.repository) -> [String] {
        var seen = Set<ExactKey>()
        var issues: [String] = []
        let latest = MailLiveChecks.latest(text)
            .sorted { $0.subject.map(ExactKey.init).lexicographicallyPrecedes($1.subject.map(ExactKey.init)) }
        for (_, row) in latest {
            let issue = row.value("issue")
            let target = issue.hasPrefix("#") ? repository + issue : issue
            guard row.value("result") != "passed", !issue.isEmpty,
                  seen.insert(ExactKey(target.lowercased())).inserted else { continue }
            issues.append(issue)
        }
        return issues
    }

    /// The argument list of `gh issue view` for one issue: `#N` asks this repository, `owner/repo#N` another, always
    /// on github.com, whatever host gh is configured for (#816 verify r1).
    public static func ghArguments(for issue: String, repository: String) -> [String]? {
        guard let hash = issue.lastIndex(of: "#") else { return nil }
        let number = String(issue[issue.index(after: hash)...])
        let repo = hash == issue.startIndex ? repository : String(issue[..<hash])
        guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }), !repo.isEmpty else { return nil }
        return ["issue", "view", number, "--repo", "github.com/" + repo, "--json", "state", "--jq", ".state"]
    }
}

