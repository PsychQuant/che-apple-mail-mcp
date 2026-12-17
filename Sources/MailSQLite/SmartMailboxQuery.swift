import Foundation
import SQLite3

// add-smart-mailboxes (#763) task 2.2: decide whether a smart mailbox's messages can be
// evaluated against the Envelope Index, and evaluate it when they can.
//
// Only the closed list of translatable fields is translated; a smart mailbox with any
// other criterion is not evaluated at all. Mail itself silently treats an unsupported
// qualifier as "contains"; this translation never does (spec: "SHALL NOT substitute
// contains").

/// The Envelope Index `mailboxes.ROWID`s that the standard exclusions remove.
public struct SmartMailboxExclusionMailboxes: Sendable {
    public var junk: Set<Int>
    public var trash: Set<Int>
    public var sent: Set<Int>
    /// Every mailbox of an account Mail no longer has (its rows outlive the account in the
    /// Envelope Index). Always excluded: Mail does not show those messages in any smart
    /// mailbox, whatever include_sent / include_trash say.
    public var unavailable: Set<Int>
    /// Every mailbox row the resolution classified: the rows of every account it looked at,
    /// taken in the same read as the account list. The sets above are part of it by
    /// construction. A matching message in any other mailbox (a row whose URL does not decode,
    /// a mailbox indexed after the resolution, no mailbox row at all) is one whose exclusion is
    /// not known, so the evaluation refuses rather than list or drop it.
    public var classified: Set<Int>
    /// The `url` each classified row had when it was classified; every row in the sets above
    /// has to be here. The evaluation reads the rows again in the transaction of its query and
    /// refuses when a row is gone, no longer decodes, holds another URL, or is not listed here:
    /// a ROWID alone does not say that the row is still the mailbox whose role was established.
    public var mailboxURLs: [Int: String]

    public init(junk: Set<Int>, trash: Set<Int>, sent: Set<Int>, unavailable: Set<Int> = [], classified: Set<Int>,
                mailboxURLs: [Int: String] = [:]) {
        self.junk = junk
        self.trash = trash
        self.sent = sent
        self.unavailable = unavailable
        self.classified = classified
        self.mailboxURLs = mailboxURLs
    }

    /// `classified` plus the exclusion sets, which are classified by definition.
    var allClassified: Set<Int> { classified.union(junk).union(trash).union(sent).union(unavailable) }
}

/// A mailbox row the exclusions were established for is gone, no longer decodes or holds
/// another URL when the query runs, so its role is no longer known. No messages are returned.
public struct SmartMailboxMailboxesChangedError: Error, Equatable, LocalizedError {
    public let count: Int
    public init(count: Int) { self.count = count }
    public var errorDescription: String? {
        "\(count) mailbox\(count == 1 ? "" : "es") whose junk, trash or sent role was established "
            + "changed or disappeared in the Envelope Index before the messages were read, so nothing was returned."
    }
}

/// The read-only connection one listing reads on; closed when the listing lets go of it.
public final class SmartMailboxListingConnection {
    let db: OpaquePointer
    init(db: OpaquePointer) { self.db = db }
    deinit { sqlite3_close(db) }
}

/// The Envelope Index could not be opened for the listing's own connection.
public struct SmartMailboxIndexUnavailableError: Error, Equatable, LocalizedError {
    public let reason: String
    public init(reason: String) { self.reason = reason }
    public var errorDescription: String? { "the Envelope Index could not be opened for the listing: \(reason)" }
}

/// One read of the `mailboxes` table: what the exclusion roles are established on.
public struct SmartMailboxIndexSnapshot: Sendable {
    public struct Mailbox: Sendable {
        public let rowId: Int
        public let account: String
        /// The URL scheme of the row; `local` for the On My Mac store.
        public let scheme: String
        public let path: String
        public let components: [String]
    }
    /// The URL schemes of each account's rows.
    public let schemes: [String: Set<String>]
    /// Every row whose URL decodes.
    public let rowIds: Set<Int>
    /// The stored URL of each of those rows.
    public let urls: [Int: String]
    public let mailboxes: [Mailbox]
}

/// A message matches the criteria but sits in a mailbox the exclusion resolution did not
/// classify, so whether an exclusion applies to it is not known. No messages are returned.
public struct SmartMailboxUnclassifiedMatchError: Error, Equatable, LocalizedError {
    public let count: Int
    public init(count: Int) { self.count = count }
    public var errorDescription: String? {
        "\(count) matching message\(count == 1 ? "" : "s") \(count == 1 ? "is" : "are") in a mailbox whose junk, "
            + "trash or sent role was not established (its URL does not decode, it was indexed after the check, "
            + "or it has no mailbox row)"
    }
}

public enum SmartMailboxEvaluationPlan: Equatable, Sendable {
    /// Every criterion is translatable, the mailbox has the standard shape and the
    /// exclusions are resolved.
    case sqlite
    /// The definition itself cannot be evaluated against the Envelope Index. `reasons`
    /// has one entry per untranslatable criterion, in plist order, each starting with
    /// `criteria[<0-based index>]: `; a mailbox whose criteria are all translatable but
    /// whose shape is not the one Mail writes has the single shape reason. Never empty.
    case notEvaluable(reasons: [String])
    /// The definition is evaluable, but no exclusion mailboxes were given.
    case exclusionsUnresolved
}

public enum SmartMailboxQuery {
    /// The translatable fields. Closed: `entire_message` is the only editable field not
    /// here, because the Envelope Index holds no message text.
    static let translatableFields: Set<SmartMailboxField> = [
        .from, .anyRecipient, .subject, .dateReceived, .dateLastViewed, .flagged, .readStatus, .hasAttachment,
    ]

    static let entireMessageReason = "entire_message (the Envelope Index has no message text)"
    static let nonStandardReason =
        "non-standard smart mailbox shape (the plist is not the shape Mail writes, so its outer structure is unknown)"

    /// Decides whether `mailbox` can be evaluated against the Envelope Index. Checks, in
    /// this order:
    ///
    /// 1. Every criterion, in plist order: each raw or untranslatable one adds
    ///    `criteria[<index>]: <reason>` (the index is the criterion's position in
    ///    `mailbox.criteria`, which is what `list_smart_mailboxes` shows).
    /// 2. The mailbox's shape, named next to the criteria of step 1: `standardShape` false,
    ///    or `editable` false with every criterion translatable.
    /// 3. The exclusion mailboxes: nil is `.exclusionsUnresolved`.
    public static func plan(for mailbox: SmartMailbox,
                            exclusions: SmartMailboxExclusionMailboxes?) -> SmartMailboxEvaluationPlan {
        var reasons: [String] = []
        for (index, listed) in mailbox.criteria.enumerated() {
            if let reason = untranslatableReason(listed) { reasons.append("criteria[\(index)]: \(reason)") }
        }
        if !mailbox.standardShape || (reasons.isEmpty && !mailbox.editable) { reasons.append(nonStandardReason) }
        guard reasons.isEmpty else { return .notEvaluable(reasons: reasons) }
        guard exclusions != nil else { return .exclusionsUnresolved }
        return .sqlite
    }

    /// Why one criterion cannot be translated, or nil when it can.
    static func untranslatableReason(_ listed: SmartMailboxListedCriterion) -> String? {
        switch listed {
        case .raw(let header, _, let expression):
            guard let header else { return "header (none)" }
            // A nested compound (for example "is today") is identified by its name.
            if header == "Compound", let expression {
                return "header Compound (\"\(expression)\")"
            }
            return "header \(header)"
        case .editable(let criterion):
            if criterion.field == .entireMessage { return entireMessageReason }
            guard translatableFields.contains(criterion.field) else { return criterion.field.rawValue }
            return nil
        }
    }

    /// The escape character for every LIKE pattern built here.
    static let likeEscape: Character = "\\"

    /// Escapes the escape character first, then `%` and `_`, so user text is literal.
    /// Escapes per Unicode scalar, not per grapheme: SQLite reads the pattern scalar by
    /// scalar, so a `%` or `_` combined with a following mark into one `Character` is
    /// still a wildcard and must be escaped too.
    static func escapeLike(_ text: String) -> String {
        var escaped = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if Character(scalar) == likeEscape || scalar == "%" || scalar == "_" { escaped.append("\\") }
            escaped.append(scalar)
        }
        return String(escaped)
    }

    /// The LIKE pattern for a positive text qualifier. `does_not_contain` uses the
    /// `contains` pattern under NOT. `is_equal_to` is LIKE without wildcards, so every
    /// column compares the same way (ASCII case-insensitive) whatever its collation.
    static func likePattern(_ qualifier: SmartMailboxTextQualifier, _ value: String) -> String {
        let literal = escapeLike(value)
        switch qualifier {
        case .contains, .doesNotContain: return "%\(literal)%"
        case .beginsWith: return "\(literal)%"
        case .endsWith: return "%\(literal)"
        case .isEqualTo: return literal
        }
    }

    /// Start of the first local day an `in_last` criterion includes: the start of today in
    /// `calendar`'s time zone, minus (days - 1) calendar days; a week is 7 days.
    static func inLastCutoff(amount: Int, unit: SmartMailboxDateUnit, now: Date, calendar: Calendar) throws -> Date {
        let days = unit == .weeks ? amount * 7 : amount
        let today = calendar.startOfDay(for: now)
        guard let cutoff = calendar.date(byAdding: .day, value: -(days - 1), to: today) else {
            throw MailSQLiteError.queryFailed("Cannot compute the in_last cutoff for \(amount) \(unit.rawValue)")
        }
        return cutoff
    }
}

/// A value bound to a `?` placeholder.
enum SmartMailboxBinding: Equatable {
    case text(String)
    case integer(Int64)
}

extension SmartMailboxQuery {
    /// One criterion as a SQL condition over `m` (messages), `s` (subjects) and
    /// `a` (sender, LEFT JOINed). Semantics, which are the contract:
    ///
    /// - Text matching is SQLite `LIKE … ESCAPE '\'`: ASCII case-insensitive, user text
    ///   escaped. Every operand is `COALESCE(x, '')`, so a missing sender or name is the
    ///   empty string and `does_not_contain` (a `NOT`) never turns into NULL.
    /// - `from`: the sender's address OR display name matches.
    /// - `any_recipient`: some recipient row (any type) matches by address or display
    ///   name (EXISTS); `does_not_contain` means no recipient row contains the value.
    /// - `subject`: `COALESCE(m.subject_prefix, '') || s.subject`, i.e. with the "Re: "
    ///   Mail stores apart from the subject, as Mail displays it.
    /// - `in_last`: the column is not NULL and is >= the cutoff (Unix seconds) from
    ///   `inLastCutoff`; a NULL `date_last_viewed` never matches.
    /// - `flagged` / `read_status`: `m.flagged` / `m.read` is non-zero or zero.
    /// - `has_attachment`: EXISTS a row in `attachments` for the message.
    static func condition(_ criterion: SmartMailboxCriterion, now: Date,
                          calendar: Calendar) throws -> (sql: String, bindings: [SmartMailboxBinding]) {
        switch criterion {
        case .text(let field, let qualifier, let value):
            let pattern = SmartMailboxBinding.text(likePattern(qualifier, value))
            let like = "LIKE ? ESCAPE '\\'"
            let positive: String
            let bindings: [SmartMailboxBinding]
            switch field {
            case .from:
                positive = "(COALESCE(a.address, '') \(like) OR COALESCE(a.comment, '') \(like))"
                bindings = [pattern, pattern]
            case .anyRecipient:
                positive = """
                    EXISTS (SELECT 1 FROM recipients r JOIN addresses ra ON r.address = ra.ROWID \
                    WHERE r.message = m.ROWID \
                    AND (COALESCE(ra.address, '') \(like) OR COALESCE(ra.comment, '') \(like)))
                    """
                bindings = [pattern, pattern]
            case .subject:
                positive = "(COALESCE(m.subject_prefix, '') || COALESCE(s.subject, '')) \(like)"
                bindings = [pattern]
            default:
                throw MailSQLiteError.queryFailed(
                    "smart mailbox criterion \(field.rawValue) is not translatable to SQLite")
            }
            return (qualifier == .doesNotContain ? "NOT \(positive)" : positive, bindings)

        case .inLast(let field, let amount, let unit):
            let column: String
            switch field {
            case .dateReceived: column = "m.date_received"
            case .dateLastViewed: column = "m.date_last_viewed"
            default:
                throw MailSQLiteError.queryFailed(
                    "smart mailbox criterion \(field.rawValue) is not translatable to SQLite")
            }
            let cutoff = try inLastCutoff(amount: amount, unit: unit, now: now, calendar: calendar)
            return ("(\(column) IS NOT NULL AND \(column) >= ?)",
                    [.integer(Int64(cutoff.timeIntervalSince1970.rounded(.down)))])

        case .flagged(let flagged):
            return (flagged ? "m.flagged != 0" : "m.flagged = 0", [])
        case .readStatus(let read):
            return (read ? "m.read != 0" : "m.read = 0", [])
        case .hasAttachment:
            return ("EXISTS (SELECT 1 FROM attachments att WHERE att.message = m.ROWID)", [])
        }
    }

    /// The whole WHERE clause. Contract:
    ///
    /// - Only `m.deleted = 0` rows.
    /// - `junk` and `unavailable` mailboxes are always excluded; `trash` when `includeTrash` is false;
    ///   `sent` when `includeSent` is false (by `m.mailbox`; label-style membership in the
    ///   `labels` table is not consulted).
    /// - The criteria are ANDed (`match: all`) or ORed (`match: any`) inside their own
    ///   parentheses, so the exclusions above always apply.
    /// - A criterion that is raw or untranslatable throws: skipping it would widen an AND.
    static func whereClause(_ mailbox: SmartMailbox, exclusions: SmartMailboxExclusionMailboxes, now: Date,
                            calendar: Calendar) throws -> (sql: String, bindings: [SmartMailboxBinding]) {
        var conditions = ["m.deleted = 0"]
        var excluded = exclusions.junk.union(exclusions.unavailable)
        if !mailbox.includeTrash { excluded.formUnion(exclusions.trash) }
        if !mailbox.includeSent { excluded.formUnion(exclusions.sent) }
        if !excluded.isEmpty {
            conditions.append("m.mailbox NOT IN (\(excluded.sorted().map(String.init).joined(separator: ",")))")
        }

        guard !mailbox.criteria.isEmpty else {
            throw MailSQLiteError.queryFailed("smart mailbox \(mailbox.id) has no criteria to translate")
        }
        var parts: [String] = []
        var bindings: [SmartMailboxBinding] = []
        for listed in mailbox.criteria {
            if let reason = untranslatableReason(listed) {
                throw MailSQLiteError.queryFailed("smart mailbox \(mailbox.id): untranslatable criterion: \(reason)")
            }
            guard case .editable(let criterion) = listed else { continue }  // unreachable: raw has a reason
            let part = try condition(criterion, now: now, calendar: calendar)
            parts.append("(\(part.sql))")
            bindings += part.bindings
        }
        let joiner = mailbox.match == .all ? " AND " : " OR "
        conditions.append("(\(parts.joined(separator: joiner)))")
        return (conditions.joined(separator: " AND "), bindings)
    }

    /// Callers validate 1...500; clamped again here (to 1...500) so a bad value cannot trap or overflow.
    static let maxLimit = 500
}

extension EnvelopeIndexReader {
    /// Precondition: `SmartMailboxQuery.plan(for:exclusions:) == .sqlite`; an untranslatable
    /// criterion throws rather than being skipped. Returns rows newest first (ties by
    /// ROWID, newest first) with the `list_emails` keys (`id` as a string, `subject` as
    /// `list_emails` shows it, i.e. without `subject_prefix`, `sender`, `is_draft`) plus
    /// `date_received` (ISO 8601), `mailbox` (path) and `account_name`. `truncated` is
    /// true when more rows matched than `limit` (fetches `limit + 1`).
    public func smartMailboxMessages(_ mailbox: SmartMailbox, exclusions: SmartMailboxExclusionMailboxes, limit: Int,
                                     now: Date, calendar: Calendar,
                                     listing: SmartMailboxListingConnection? = nil) throws -> (results: [[String: Any]], truncated: Bool) {
        guard db != nil else { throw MailSQLiteError.queryFailed("Database not open") }
        // Enforce the precondition: a non-standard shape has every criterion translatable
        // but an unknown outer structure, and evaluating it here would be silently wrong.
        if case .notEvaluable(let reasons) = SmartMailboxQuery.plan(for: mailbox, exclusions: exclusions) {
            throw MailSQLiteError.queryFailed(
                "smart mailbox \(mailbox.id) cannot be evaluated in SQLite: \(reasons.joined(separator: "; "))")
        }
        let limit = min(max(limit, 1), SmartMailboxQuery.maxLimit)
        let (matchSQL, bindings) = try SmartMailboxQuery.whereClause(mailbox, exclusions: exclusions,
                                                                      now: now, calendar: calendar)
        // The criteria alone, without the exclusions: `m.mailbox NOT IN (…)` is not true for a
        // NULL mailbox, so the exclusion clause would hide such a message from the count below.
        let (criteriaSQL, criteriaBindings) = try SmartMailboxQuery.whereClause(
            mailbox, exclusions: SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [], classified: []),
            now: now, calendar: calendar)
        let classifiedList = exclusions.allClassified.sorted().map(String.init).joined(separator: ",")
        let whereSQL = "\(matchSQL) AND m.mailbox IN (\(classifiedList))"

        // One read transaction for the three reads below, so they see the same index: the
        // mailbox rows are the ones that were classified, no matching message sits outside
        // them, and the page is read from that same state. The transaction runs on a
        // connection opened for this call: the reader's own connection is shared by the
        // server's concurrent requests, and a transaction on it would fail a second listing
        // and take other reads into this one's snapshot.
        // The caller hands in the connection it opened before it established the exclusions;
        // without one, it is opened here.
        let held = try listing ?? openListing()
        let db = held.db
        sqlite3_busy_timeout(db, Self.busyTimeoutMilliseconds)
        // The draft-status expression calls a function the reader registers per connection.
        try Self.registerDraftsFolderFunction(db)
        listingConnectionSetup?(db)
        guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Begin failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_exec(db, "COMMIT", nil, nil, nil) }
        let changed = try changedMailboxRows(exclusions, on: db)
        if changed > 0 { throw SmartMailboxMailboxesChangedError(count: changed) }
        let unclassified = try countMatches(
            criteriaSQL + " AND (m.mailbox IS NULL OR m.mailbox NOT IN (\(classifiedList)))", bindings: criteriaBindings, on: db)
        if unclassified > 0 { throw SmartMailboxUnclassifiedMatchError(count: unclassified) }

        // LEFT JOINs: a message with no sender row (or a missing subject or mailbox row)
        // is still a member when its criteria match.
        let sql = """
            SELECT m.ROWID, s.subject, a.address, a.comment, m.date_received, mb.url, \(draftStatusSQL)
            FROM messages m
            LEFT JOIN subjects s ON m.subject = s.ROWID
            LEFT JOIN addresses a ON m.sender = a.ROWID
            LEFT JOIN mailboxes mb ON m.mailbox = mb.ROWID
            WHERE \(whereSQL)
            ORDER BY m.date_received DESC, m.ROWID DESC
            LIMIT ?
            """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Prepare failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_finalize(stmt) }

        try bind(bindings + [.integer(Int64(limit + 1))], to: stmt)

        let formatter = ISO8601DateFormatter()
        var results: [[String: Any]] = []
        try forEachRow(stmt, "Smart mailbox messages") {
            let senderAddress = columnText(stmt, 2)
            let senderName = columnText(stmt, 3)
            let mailboxURL = columnText(stmt, 5)
            let parsed = MailboxURL.decode(mailboxURL)
            var row: [String: Any] = [
                "id": String(sqlite3_column_int64(stmt, 0)),
                "subject": columnText(stmt, 1),
                "sender": senderName.isEmpty ? senderAddress : "\(senderName) <\(senderAddress)>",
                "mailbox": parsed?.mailboxPath ?? mailboxURL,
                "account_name": parsed.map { accountName(for: $0.accountUUID) } ?? "",
                "is_draft": Self.draftFlag(stmt, column: 6).map { $0 as Any } ?? NSNull(),
            ]
            if sqlite3_column_type(stmt, 4) == SQLITE_NULL {
                row["date_received"] = NSNull()
            } else {
                row["date_received"] = formatter.string(
                    from: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(stmt, 4))))
            }
            results.append(row)
        }
        let truncated = results.count > limit
        return (Array(results.prefix(limit)), truncated)
    }
}

extension EnvelopeIndexReader {
    /// task 2.3: the decoded rows of `mailboxes`, every one scanned. A scan that stops
    /// part-way throws (`forEachRow`), so a caller never mistakes a partial list for a
    /// complete one. Rows whose URL does not decode, or has no mailbox path, are skipped.
    /// The number of messages matching `whereSQL` (same aliases as the page query).
    private func countMatches(_ whereSQL: String, bindings: [SmartMailboxBinding], on db: OpaquePointer) throws -> Int {
        let sql = """
            SELECT COUNT(*) FROM messages m
            LEFT JOIN subjects s ON m.subject = s.ROWID
            LEFT JOIN addresses a ON m.sender = a.ROWID
            LEFT JOIN mailboxes mb ON m.mailbox = mb.ROWID
            WHERE \(whereSQL)
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Prepare failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_finalize(stmt) }
        try bind(bindings, to: stmt)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            throw MailSQLiteError.queryFailed("Count failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    /// A read-only connection of the listing's own to the file the reader was opened on.
    private func openListingConnection() throws -> OpaquePointer {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(databasePath, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db = opened else {
            let why = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(opened)
            throw SmartMailboxIndexUnavailableError(reason: why)
        }
        return db
    }

    /// Opens the connection the listing reads on. The tool opens it before anything else is
    /// established and hands this same connection to `smartMailboxMessages`, so that an index
    /// that cannot be opened is reported as that and not as a later failure.
    public func openListing() throws -> SmartMailboxListingConnection {
        SmartMailboxListingConnection(db: try openListingConnection())
    }

    /// Binds every parameter and checks each result: a parameter SQLite refused would stay
    /// NULL, and the statement would then run as another query.
    private func bind(_ bindings: [SmartMailboxBinding], to stmt: OpaquePointer?) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, binding) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch binding {
            case .text(let text): status = sqlite3_bind_text(stmt, index, text, -1, transient)
            case .integer(let value): status = sqlite3_bind_int64(stmt, index, value)
            }
            guard status == SQLITE_OK else {
                throw MailSQLiteError.queryFailed("Bind failed for parameter \(index) (SQLite result code \(status))")
            }
        }
    }

    /// How many classified mailbox rows are not what was classified: gone, no longer decodable,
    /// holding another URL than `mailboxURLs` recorded, or never recorded there at all.
    private func changedMailboxRows(_ exclusions: SmartMailboxExclusionMailboxes, on db: OpaquePointer) throws -> Int {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ROWID, url FROM mailboxes", -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Prepare failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_finalize(stmt) }
        var current: [Int: String] = [:]
        // A URL with a NUL in it has no entry: it is not the text before the NUL.
        try forEachRow(stmt, "Mailbox rows") {
            if let url = Self.wholeText(stmt, 1) { current[Int(sqlite3_column_int64(stmt, 0))] = url }
        }
        return exclusions.allClassified.filter { rowId in
            guard let url = current[rowId], MailboxURL.decode(url) != nil else { return true }
            // A row without a recorded URL was not part of the read the roles were established
            // on, so nothing says it is the mailbox it was taken for. The URL is compared as it
            // is stored, code unit by code unit: `String ==` would take another spelling of the
            // same characters for the same URL.
            guard let recorded = exclusions.mailboxURLs[rowId] else { return true }
            return !recorded.utf8.elementsEqual(url.utf8)
        }.count
    }

    /// The account schemes, every decodable mailbox row, its URL and its path, from one read of
    /// `mailboxes`. The exclusion roles are established on this one read and nothing else, so
    /// the URL that is checked again at query time is the URL a role was proved with.
    public func mailboxAccountSnapshot() throws -> SmartMailboxIndexSnapshot {
        var schemes: [String: Set<String>] = [:]
        var rowIds: Set<Int> = []
        var urls: [Int: String] = [:]
        var mailboxes: [SmartMailboxIndexSnapshot.Mailbox] = []
        for row in try decodedMailboxRows() {
            schemes[row.url.accountUUID, default: []].insert(row.url.scheme)
            rowIds.insert(row.rowId)
            urls[row.rowId] = row.raw
            mailboxes.append(.init(rowId: row.rowId, account: row.url.accountUUID, scheme: row.url.scheme, path: row.url.mailboxPath,
                                   components: row.url.pathComponents))
        }
        return SmartMailboxIndexSnapshot(schemes: schemes, rowIds: rowIds, urls: urls, mailboxes: mailboxes)
    }

    /// The whole text of a column, or nil when its bytes hold a NUL or are not valid UTF-8.
    /// Decoding leniently would stop at the NUL and repair the invalid bytes, and two different
    /// stored values could then read as the same text.
    static func wholeText(_ stmt: OpaquePointer?, _ column: Int32) -> String? {
        guard let bytes = sqlite3_column_text(stmt, column) else { return "" }
        let count = Int(sqlite3_column_bytes(stmt, column))
        let buffer = UnsafeBufferPointer(start: bytes, count: count)
        guard !buffer.contains(0) else { return nil }
        return String(validating: buffer, as: UTF8.self)
    }

    private func decodedMailboxRows() throws -> [(rowId: Int, url: MailboxURL, raw: String)] {
        guard let db else { throw MailSQLiteError.queryFailed("Database not open") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ROWID, url FROM mailboxes", -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Prepare failed: \(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_finalize(stmt) }
        var rows: [(rowId: Int, url: MailboxURL, raw: String)] = []
        try forEachRow(stmt, "Mailbox rows") {
            guard let raw = Self.wholeText(stmt, 1) else { return }
            if let parsed = MailboxURL.decode(raw) {
                rows.append((Int(sqlite3_column_int64(stmt, 0)), parsed, raw))
            }
        }
        return rows
    }

    /// The accounts that have at least one mailbox in the Envelope Index, sorted. Includes
    /// the On My Mac store, whose rows are `local://<uuid>/…` (see `mailboxAccountSchemes`).
    public func mailboxAccountUUIDs() throws -> [String] {
        Set(try decodedMailboxRows().map(\.url.accountUUID)).sorted()
    }

    /// Each account uuid in `mailboxes` with the URL schemes of its rows. The On My Mac
    /// store is the uuid whose rows are all `local` (observed 2026-11-23 on macOS 27 /
    /// Mail V10: `local://<uuid>/Outbox`, `…/SendLater`, recovered and imported folders);
    /// that uuid is not an account in Mail's AppleScript account list.
    public func mailboxAccountSchemes() throws -> [String: Set<String>] {
        try mailboxAccountSnapshot().schemes
    }

    /// Every `mailboxes.ROWID` of `accountId` (compared exactly, never as a LIKE pattern).
    public func mailboxRowIds(accountId: String) throws -> Set<Int> {
        Set(try decodedMailboxRows().filter { $0.url.accountUUID == accountId }.map(\.rowId))
    }

    /// The `mailboxes.ROWID`s of `accountId`'s mailbox with exactly these path components
    /// (compared after decoding each component, so `R%26D%2FSent` is one component and
    /// `R%26D/Sent` two). The account id is compared exactly, never as a LIKE pattern.
    public func mailboxRowIds(accountId: String, pathComponents: [String]) throws -> Set<Int> {
        Set(try decodedMailboxRows()
            .filter { $0.url.accountUUID == accountId && $0.url.pathComponents == pathComponents }
            .map(\.rowId))
    }
}
