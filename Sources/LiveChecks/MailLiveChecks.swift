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
        // The old path numbers (their routes are in .claude/rules/access-routes.md), and no-path for a run that touches no mail data.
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

    /// The expected subjects [tool, variant]. The guard test checks that this list equals the subjects derived from
    /// the server's routes (LiveCheckSubjects.expected), so it is never read from the record; LiveChecksTool, which
    /// cannot import the server, records only these subjects (#816 verify r3).
    public static let expectedSubjects: [[String]] = [
        ["append_draft", "default"],
        ["apply_email_classification", "default"],
        ["batch_export_emails_markdown", "default"],
        ["check_accessibility", "default"],
        ["check_automation", "default"],
        ["check_compose_length", "default"],
        ["check_fda", "default"],
        ["check_for_new_mail", "default"],
        ["classify_emails", "default"],
        ["compose_email", "default"],
        ["configure_email_classification", "default"],
        ["copy_email", "imap"],
        ["copy_email", "mail"],
        ["create_draft", "direct-write"],
        ["create_draft", "imap"],
        ["create_draft", "mail"],
        ["create_mailbox", "default"],
        ["create_rule", "default"],
        ["create_smart_mailbox", "default"],
        ["delete_email", "imap"],
        ["delete_email", "mail"],
        ["delete_mailbox", "default"],
        ["delete_rule", "default"],
        ["enable_rule", "default"],
        ["export_emails_markdown", "default"],
        ["extract_address", "default"],
        ["extract_name_from_address", "default"],
        ["flag_email", "imap"],
        ["flag_email", "mail"],
        ["forward_email", "default"],
        ["get_account_info", "default"],
        ["get_email", "default"],
        ["get_email_classification_policy", "default"],
        ["get_email_headers", "default"],
        ["get_email_metadata", "default"],
        ["get_email_source", "default"],
        ["get_emails_batch", "default"],
        ["get_mail_app_info", "default"],
        ["get_mail_log_events", "default"],
        ["get_rule_details", "default"],
        ["get_signature", "default"],
        ["get_special_mailboxes", "default"],
        ["get_unread_count", "default"],
        ["import_mailbox", "default"],
        ["list_accounts", "default"],
        ["list_attachments", "default"],
        ["list_attachments_batch", "default"],
        ["list_drafts", "default"],
        ["list_emails", "default"],
        ["list_mailboxes", "default"],
        ["list_rules", "default"],
        ["list_signatures", "default"],
        ["list_smart_mailbox_messages", "default"],
        ["list_smart_mailboxes", "default"],
        ["list_smtp_servers", "default"],
        ["list_vip_senders", "default"],
        ["mark_as_junk", "default"],
        ["mark_read", "imap"],
        ["mark_read", "mail"],
        ["move_email", "imap"],
        ["move_email", "mail"],
        ["open_mailto", "default"],
        ["redirect_email", "default"],
        ["reply_email", "default"],
        ["save_attachment", "default"],
        ["search_emails", "default"],
        ["send_draft", "default"],
        ["set_background_color", "default"],
        ["set_flag_color", "default"],
        ["synchronize_account", "default"],
        ["update_draft", "default"],
        ["update_smart_mailbox", "default"],
    ]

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
        if !ordered { problems.append("the header row is not in the project's order") }
        // The project's columns are checked by name only under a header row with no problem, in the project's order
        // (#816 verify r1, r2); otherwise, and in a row of the wrong width, by number wherever their column can be
        // identified: its header name appears once and has no problem of its own (#816 verify r3).
        let headerQuoting = Set(split.problems.filter { $0.row == 0 }.map(\.column))
        let trusted = ordered && headerQuoting.isEmpty
            && LiveCheckFormat.headerProblems(names, subjectColumns: project.subjectColumns).isEmpty
        let bad = headerQuoting.union(LiveCheckFormat.headerBadColumns(names))
        func identifiable(_ name: String) -> Int? {
            let columns = names.indices.filter { ExactKey(names[$0]) == ExactKey(name) }
            guard columns.count == 1, !bad.contains(columns[0] + 1) else { return nil }
            return columns[0]
        }
        let (variantAt, accountAt, resultAt) = (identifiable("variant"), identifiable("account_type"), identifiable("result"))
        let toolAt = identifiable("tool")
        let expected = Set(expectedSubjects.map { $0.map(ExactKey.init) })
        for (number, cells) in zip(split.starts.dropFirst(), split.rows.dropFirst()) {
            // A row whose subject is not expected is named by its line only, never by its values, so `page` and
            // `record` refuse the record and no cell of the row reaches the page (#816 verify r5).
            if let toolAt, let variantAt, toolAt < cells.count, variantAt < cells.count,
               variants.contains(cells[variantAt]),
               !expected.contains([ExactKey(cells[toolAt]), ExactKey(cells[variantAt])]) {
                problems.append("line \(number): the subject is not one of the expected subjects")
            }
            if trusted && cells.count == names.count {
                problems += projectRowProblems(LiveCheckRow(pairs: Array(zip(names, cells))))
                    .map { "line \(number): \($0)" }
                continue
            }
            var row = LiveCheckRow()
            var columnOf: [String: Int] = [:]
            for (name, at) in [("variant", variantAt), ("account_type", accountAt), ("result", resultAt)] {
                if let at, at < cells.count { row[name] = cells[at]; columnOf[name] = at + 1 }
            }
            if let column = columnOf["variant"], !variants.contains(row.value("variant")) {
                problems.append("line \(number): column \(column): variant")
            }
            // The result for the account rule comes only from a unique `result` column with no problem; it is never
            // inferred from repeated or malformed columns, which the shared header checks refuse (#816 verify r5).
            if let column = columnOf["account_type"] {
                if row.has("result") {
                    for problem in projectRowProblems(row) where problem.hasPrefix("account_type") {
                        problems.append("line \(number): column \(column): \(problem)")
                    }
                } else if !row.value("account_type").isEmpty && !accountTypes.contains(row.value("account_type")) {
                    // Invalid for a run and for a not run row alike.
                    problems.append("line \(number): column \(column): account_type")
                }
            }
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
