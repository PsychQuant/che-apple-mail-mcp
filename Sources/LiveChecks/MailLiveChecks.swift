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
        tiers: tiers,
        // The access paths of .claude/rules/access-paths.md, and no-path for a run that touches no mail data.
        paths: ["path0", "path1", "path2a", "path2b", "path3", "path4", "no-path"])

    /// This project's own closed tier list (#816 verify r1): the shared default tiers have no tier for a run with no
    /// account, which some tools make (extract_address, check_compose_length). `no-account` is no account and one
    /// step; `single` one account and one step; `several` several accounts or several steps; `across` across servers,
    /// or recovering from a failure. A run takes the highest that applies: across > several > single > no-account.
    public static let tiers = ["no-account", "single", "several", "across"]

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
        let split = LiveCheckCSV.split(text)
        // A header out of the project's order names no column by name (#816 verify r2).
        let ordered = split.rows.first.map { $0.map(ExactKey.init) == header.map(ExactKey.init) } ?? false
        var problems = LiveCheckFormat.recordProblems(text, project: project, trustHeader: ordered)
        guard let names = split.rows.first, !text.unicodeScalars.starts(with: ["\u{feff}"]) else { return problems }
        if !ordered {
            problems.append("the header row is not in the project's order")
            return problems
        }
        // The project's columns are checked by name only under a header row with no problem (#816 verify r1): a
        // quoting problem can leave the decoded names equal to the expected ones.
        guard !split.problems.contains(where: { $0.row == 0 }),
              LiveCheckFormat.headerProblems(names, subjectColumns: project.subjectColumns).isEmpty else { return problems }
        for (line, row) in rows(split) {
            problems += projectRowProblems(row).map { "line \(line): \($0)" }
        }
        return problems
    }

    /// The record decoded from its bytes as strict UTF-8; nil when they are not UTF-8. A byte order mark is kept as
    /// U+FEFF, so the checker reports it (#816 verify r2: Foundation's UTF-8 readers drop it).
    public static func read(_ data: Data) -> String? {
        String(validating: data, as: UTF8.self)
    }

    /// The repository a bare `#N` issue refers to.
    public static let repository = "PsychQuant/che-apple-mail-mcp"

    /// The rows that have exactly one cell per header name, with the line each starts on.
    public static func rows(_ text: String) -> [(line: Int, row: LiveCheckRow)] { rows(LiveCheckCSV.split(text)) }

    static func rows(_ split: LiveCheckCSV.Result) -> [(line: Int, row: LiveCheckRow)] {
        guard let names = split.rows.first else { return [] }
        return zip(split.starts.dropFirst(), split.rows.dropFirst())
            .filter { $0.1.count == names.count }
            .map { ($0.0, LiveCheckRow(pairs: Array(zip(names, $0.1)))) }
    }

    /// The latest row of every subject ([tool, variant]), in the order of each subject's first row.
    public static func latest(_ text: String) -> [(subject: [String], row: LiveCheckRow)] {
        let parsed = rows(text)
        return LiveCheckFormat.subjectProblems(parsed.map(\.row), keys: project.subjectColumns,
                                               lines: parsed.map(\.line)).latest
    }
}
