import Foundation

/// This project's live-check record (#816): its columns and closed lists, written once here, where the guard
/// test and LiveChecksTool read them.
public enum MailLiveChecks {

    public static let recordPath = "docs/live-checks.csv"
    public static let pagePath = "docs/live-checks.md"
    public static let pageCommand = "swift run LiveChecksTool page"

    /// The subject columns are `tool` and `variant`; `account_type` is a project column outside the subject,
    /// so the first real run of a (tool, variant) is the same subject as its `not run` row and replaces it.
    public static let project = LiveCheckProject(
        subjectColumns: ["tool", "variant"],
        buildComponent: "che-apple-mail-mcp",
        osNames: ["macOS"],
        tiers: LiveCheckFormat.defaultTiers,
        // The access paths of .claude/rules/access-paths.md, and no-path for a run that touches no mail data.
        paths: ["path0", "path1", "path2a", "path2b", "path3", "path4", "no-path"])

    public static let header = ["tool", "variant", "account_type"] + LiveCheckFormat.sharedColumns

    /// `default` for every tool; `mail` and `imap` for the tools with a `transport` parameter; `direct-write`
    /// for the opt-in direct write of create_draft.
    public static let variants = ["default", "mail", "imap", "direct-write"]

    /// Account types only, never an address or a server name.
    public static let accountTypes = ["Gmail", "iCloud", "Exchange", "other IMAP", "none"]

    /// The problems of this project's own columns in one row.
    public static func projectRowProblems(_ row: LiveCheckRow) -> [String] {
        var problems: [String] = []
        if !variants.contains(row.value("variant")) { problems.append("variant") }
        let account = row.value("account_type")
        if row.value("result") == "not run" {
            if !account.isEmpty { problems.append("account_type is filled in a not run row") }
        } else if !accountTypes.contains(account) {
            problems.append("account_type")
        }
        return problems
    }

    /// The shared problems of one row, then this project's.
    public static func rowProblems(_ row: LiveCheckRow) -> [String] {
        LiveCheckFormat.rowProblems(row, project: project) + projectRowProblems(row)
    }

    /// Every problem of a record: the shared checks, the header order, and this project's columns in every
    /// row that the shared checks could read by name.
    public static func recordProblems(_ text: String) -> [String] {
        var problems = LiveCheckFormat.recordProblems(text, project: project)
        let split = LiveCheckCSV.split(text)
        guard let names = split.rows.first, !text.unicodeScalars.starts(with: ["\u{feff}"]) else { return problems }
        if names != header {
            problems.append("the header row is not in the project's order")
            return problems
        }
        for (line, row) in rows(split) {
            problems += projectRowProblems(row).map { "line \(line): \($0)" }
        }
        return problems
    }

    /// The rows that have exactly one cell per header name, with the line each starts on.
    public static func rows(_ text: String) -> [(line: Int, row: LiveCheckRow)] { rows(LiveCheckCSV.split(text)) }

    static func rows(_ split: LiveCheckCSV.Result) -> [(line: Int, row: LiveCheckRow)] {
        guard let names = split.rows.first else { return [] }
        return zip(split.starts.dropFirst(), split.rows.dropFirst())
            .filter { $0.1.count == names.count }
            .map { ($0.0, LiveCheckRow(pairs: Array(zip(names, $0.1)))) }
    }

    /// The latest row of every subject, keyed by [tool, variant].
    public static func latest(_ text: String) -> [[String]: LiveCheckRow] {
        let parsed = rows(text)
        return LiveCheckFormat.subjectProblems(parsed.map(\.row), keys: project.subjectColumns,
                                               lines: parsed.map(\.line)).latest
    }
}
