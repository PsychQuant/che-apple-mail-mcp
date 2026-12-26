import XCTest
import SQLite3
@testable import MailSQLite

/// add-smart-mailboxes (#763) task 2.2: the evaluation-path decision and the SQLite
/// evaluation of a smart mailbox against a hermetic Envelope Index fixture.
///
/// Every expected value is a literal list of message ROWIDs or a literal string,
/// worked out by hand from the fixture rows; none is computed by the code under test.
final class SmartMailboxQueryTests: XCTestCase {

    // MARK: - Fixture

    /// Mailbox ROWIDs in the fixture.
    private static let inbox = 1, junk = 2, trash = 3, sent = 4

    /// The URL of every mailbox row of the fixture, as a resolution would record them.
    private static let urls = [1: "imap://UUID-A/INBOX", 2: "imap://UUID-A/Junk", 3: "imap://UUID-A/Trash", 4: "imap://UUID-A/Sent"]
    private static let exclusions = SmartMailboxExclusionMailboxes(junk: [junk], trash: [trash], sent: [sent],
                                                                    classified: [inbox, junk, trash, sent], mailboxURLs: urls)

    /// One message row. `sender` is an `addresses` ROWID (see `addressRows`), nil for none.
    private struct Row {
        var id: Int
        var subject: String = "plain"
        var prefix: String? = nil
        var sender: Int? = 4
        var mailbox: Int? = SmartMailboxQueryTests.inbox
        var received: Int64? = 1_795_000_000
        var viewed: Int64? = nil
        var read = 0
        var flagged = 0
        var deleted = 0
        var recipients: [Int] = []
        var attachment = false
    }

    /// Fixed addresses: ROWID, address, display name (comment).
    private static let addressRows: [(Int, String, String)] = [
        (1, "alice@example.com", "Alice Smith"),
        (2, "bob@test.org", "Bob Brown"),
        (3, "carol@example.com", "Carol Jones"),
        (4, "dave@sample.net", ""),
    ]

    /// Builds a temp Envelope Index with the real column collations
    /// (address NOCASE, comment BINARY, subject RTRIM) and the given rows.
    private var lastIndexPath = ""

    private func makeReader(_ rows: [Row], mailboxes: [(Int, String)] = [], extraSQL: String = "") throws -> EnvelopeIndexReader {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(
            "SmartMailboxQueryTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("Envelope Index").path

        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxQueryTests", code: 1)
        }
        defer { sqlite3_close(db) }

        try exec(db, """
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT COLLATE RTRIM NOT NULL);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT COLLATE NOCASE NOT NULL,
                                    comment TEXT COLLATE BINARY NOT NULL);
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT NOT NULL, unread_count INTEGER DEFAULT 0);
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, sender INTEGER, subject_prefix TEXT,
                                   subject INTEGER NOT NULL, date_received INTEGER, mailbox INTEGER,
                                   read INTEGER NOT NULL DEFAULT 0, flagged INTEGER NOT NULL DEFAULT 0,
                                   deleted INTEGER NOT NULL DEFAULT 0, date_last_viewed INTEGER);
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL,
                                     type INTEGER, position INTEGER);
            CREATE TABLE attachments (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL,
                                      attachment_id TEXT, name TEXT);
            INSERT INTO mailboxes VALUES (1, 'imap://UUID-A/INBOX', 0), (2, 'imap://UUID-A/Junk', 0),
                                         (3, 'imap://UUID-A/Trash', 0), (4, 'imap://UUID-A/Sent', 0);
            """)
        for (id, address, comment) in Self.addressRows {
            try insert(db, "INSERT INTO addresses VALUES (?, ?, ?)", [id, address, comment])
        }
        for (id, url) in mailboxes { try insert(db, "INSERT INTO mailboxes (ROWID, url) VALUES (?, ?)", [id, url]) }
        if !extraSQL.isEmpty { try exec(db, extraSQL) }
        lastIndexPath = path
        for row in rows {
            try insert(db, "INSERT INTO subjects VALUES (?, ?)", [row.id, row.subject])
            try insert(db, """
                INSERT INTO messages (ROWID, sender, subject_prefix, subject, date_received, mailbox,
                                      read, flagged, deleted, date_last_viewed)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, [row.id, row.sender, row.prefix, row.id, row.received, row.mailbox,
                      row.read, row.flagged, row.deleted, row.viewed])
            for (position, address) in row.recipients.enumerated() {
                try insert(db, "INSERT INTO recipients (message, address, type, position) VALUES (?, ?, 0, ?)",
                           [row.id, address, position])
            }
            if row.attachment {
                try insert(db, "INSERT INTO attachments (message, attachment_id, name) VALUES (?, '2', 'a.pdf')",
                           [row.id])
            }
        }
        return try EnvelopeIndexReader(databasePath: path, accountMapping: ["UUID-A": "Alice"])
    }

    private func exec(_ db: OpaquePointer?, _ sql: String) throws {
        var err: UnsafeMutablePointer<Int8>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let message = err.map { String(cString: $0) } ?? "unknown"
            throw NSError(domain: "SmartMailboxQueryTests", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }

    private func insert(_ db: OpaquePointer?, _ sql: String, _ values: [Any?]) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxQueryTests", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let int as Int: sqlite3_bind_int64(stmt, index, Int64(int))
            case let int as Int64: sqlite3_bind_int64(stmt, index, int)
            case let text as String: sqlite3_bind_text(stmt, index, text, -1, transient)
            default: sqlite3_bind_null(stmt, index)
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw NSError(domain: "SmartMailboxQueryTests", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    // MARK: - Helpers

    /// UTC+8, no daylight saving: the day boundary is 16:00 UTC.
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    /// 2026-11-23 10:00 +08:00.
    private static let now = Date(timeIntervalSince1970: 1_795_399_200)

    private func mailbox(_ criteria: [SmartMailboxCriterion], match: SmartMailboxMatch = .all,
                         includeSent: Bool = false, includeTrash: Bool = false) -> SmartMailbox {
        SmartMailbox(id: "SM-1", name: "test", match: match, includeSent: includeSent, includeTrash: includeTrash,
                     criteria: criteria.map { .editable($0) }, editable: true)
    }

    /// The ROWIDs returned for `criteria`, in result order.
    private func ids(_ reader: EnvelopeIndexReader, _ criteria: [SmartMailboxCriterion],
                     match: SmartMailboxMatch = .all, includeSent: Bool = false, includeTrash: Bool = false,
                     limit: Int = 500) throws -> [Int] {
        let page = try reader.smartMailboxMessages(
            mailbox(criteria, match: match, includeSent: includeSent, includeTrash: includeTrash),
            exclusions: Self.exclusions, limit: limit, now: Self.now, calendar: Self.calendar)
        return page.results.compactMap { ($0["id"] as? String).flatMap(Int.init) }
    }

    /// Rows with distinct senders, newest first by ROWID order of `received`.
    private func senderRows() -> [Row] {
        [
            Row(id: 1, sender: 1, received: 1_795_000_005),
            Row(id: 2, sender: 2, received: 1_795_000_004),
            Row(id: 3, sender: 3, received: 1_795_000_003),
            Row(id: 4, sender: 4, received: 1_795_000_002),
            Row(id: 5, sender: nil, received: 1_795_000_001),
        ]
    }

    // MARK: - The read-back and the evaluation agree on equal text (#805)

    /// A stored text the read-back verifies matches the messages the requested one would, and
    /// one that would match others is reported as a difference.
    // spec-example: smart-mailboxes / text in another Unicode spelling
    func testTheReadBackAndTheEvaluationAgreeOnWhichTextIsTheSame() throws {
        let reader = try makeReader([
            Row(id: 1, subject: "Caf\u{E9}", received: 1_795_000_002),
            Row(id: 2, subject: "Cafe\u{301}", received: 1_795_000_001),
        ])
        for qualifier in SmartMailboxTextQualifier.allCases {
            for (requested, requestedIds) in [("Caf\u{E9}", [1]), ("Cafe\u{301}", [2])] {
                for (stored, storedIds) in [("Caf\u{E9}", [1]), ("Cafe\u{301}", [2])] {
                    let want = SmartMailboxCriterion.text(.subject, qualifier, requested)
                    let have = SmartMailboxCriterion.text(.subject, qualifier, stored)
                    if qualifier != .doesNotContain {
                        XCTAssertEqual(try ids(reader, [want]), requestedIds, qualifier.rawValue)
                        XCTAssertEqual(try ids(reader, [have]), storedIds, qualifier.rawValue)
                    }
                    let definition = SmartMailboxDefinition(name: "test", match: .all, includeSent: false,
                                                            includeTrash: false, criteria: [want])
                    let verified = SmartMailboxReadback.diff(requested: definition, stored: mailbox([have])).isEmpty
                    XCTAssertEqual(verified, try ids(reader, [want]) == ids(reader, [have]), qualifier.rawValue)
                }
            }
        }
    }

    // MARK: - Mailboxes of accounts Mail no longer has (#763 task 2.3 live fix)

    /// `unavailable` is excluded whatever include_sent / include_trash say: Mail does not show
    /// the messages of an account it no longer has.
    func testUnavailableMailboxesAreAlwaysExcluded() throws {
        let reader = try makeReader([
            Row(id: 1, sender: 1, received: 1_795_000_003),
            Row(id: 2, sender: 1, mailbox: 9, received: 1_795_000_002),
            Row(id: 3, sender: 1, mailbox: Self.trash, received: 1_795_000_001),
        ], mailboxes: [(9, "imap://UUID-R/INBOX")])
        var urls = Self.urls; urls[9] = "imap://UUID-R/INBOX"
        let exclusions = SmartMailboxExclusionMailboxes(junk: [Self.junk], trash: [Self.trash], sent: [Self.sent],
                                                        unavailable: [9], classified: [Self.inbox], mailboxURLs: urls)
        for (includeSent, includeTrash, expected) in [(true, true, [1, 3]), (false, false, [1])] {
            let page = try reader.smartMailboxMessages(
                mailbox([.text(.from, .contains, "alice")], includeSent: includeSent, includeTrash: includeTrash),
                exclusions: exclusions, limit: 50, now: Self.now, calendar: Self.calendar)
            XCTAssertEqual(page.results.compactMap { ($0["id"] as? String).flatMap(Int.init) }, expected)
        }
    }

    // MARK: - Mailboxes the resolution did not classify (#763 fix round 1)

    /// A matching message whose mailbox the exclusion resolution never saw (a mailbox row whose
    /// URL does not decode, a mailbox indexed after the resolution, or no mailbox row at all)
    /// refuses the call: whether an exclusion applies to it is not known.
    // spec-example: smart-mailboxes / unclassified mailbox
    func testAMatchInAnUnclassifiedMailboxRefusesTheCall() throws {
        let reader = try makeReader([
            Row(id: 1, sender: 1, received: 1_795_000_003),
            Row(id: 2, sender: 1, mailbox: 7, received: 1_795_000_002),   // no mailbox row 7
            Row(id: 3, sender: 2, mailbox: 8, received: 1_795_000_001),   // unclassified, but does not match
        ])
        XCTAssertThrowsError(try ids(reader, [.text(.from, .contains, "alice")])) { error in
            XCTAssertEqual(error as? SmartMailboxUnclassifiedMatchError, SmartMailboxUnclassifiedMatchError(count: 1))
            XCTAssertTrue(error.localizedDescription.contains("1 matching message"), error.localizedDescription)
        }
        // Row 3 is unclassified too, but a criterion it does not match does not refuse.
        XCTAssertEqual(try ids(reader, [.text(.from, .contains, "dave")]), [])
    }

    /// `%` and `_` are escaped per Unicode scalar: a wildcard combined with a following mark
    /// into one grapheme is still a literal.
    /// A matching message with no mailbox at all is counted, exclusions or not.
    // spec-example: smart-mailboxes / unclassified mailbox
    func testAMatchWithNoMailboxRefusesTheCallEvenWithExclusions() throws {
        let reader = try makeReader([
            Row(id: 1, sender: 1, received: 1_795_000_002),
            Row(id: 2, sender: 1, mailbox: nil, received: 1_795_000_001),
        ])
        XCTAssertThrowsError(try ids(reader, [.text(.from, .contains, "alice")])) { error in
            XCTAssertEqual(error as? SmartMailboxUnclassifiedMatchError, SmartMailboxUnclassifiedMatchError(count: 1))
        }
        // A message in the junk mailbox is classified: excluded, and not a reason to refuse.
        let junk = try makeReader([Row(id: 1, sender: 1), Row(id: 2, sender: 1, mailbox: Self.junk)])
        XCTAssertEqual(try ids(junk, [.text(.from, .contains, "alice")]), [1])
    }

    /// A classified row that is gone, undecodable or renamed when the query runs refuses the call.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testAClassifiedMailboxThatChangedSinceItWasClassifiedRefusesTheCall() throws {
        let reader = try makeReader([Row(id: 1, sender: 1), Row(id: 2, sender: 1, mailbox: 9)])
        func outcome(_ exclusions: SmartMailboxExclusionMailboxes) -> String {
            do {
                let page = try reader.smartMailboxMessages(mailbox([.text(.from, .contains, "alice")]), exclusions: exclusions,
                                                           limit: 10, now: Self.now, calendar: Self.calendar)
                return "\(page.results.count) messages"
            } catch { return "\(error)" }
        }
        let urls = [1: "imap://UUID-A/INBOX", 2: "imap://UUID-A/Junk", 3: "imap://UUID-A/Trash", 4: "imap://UUID-A/Sent"]
        let same = SmartMailboxExclusionMailboxes(junk: [2], trash: [3], sent: [4], classified: [1, 2, 3, 4], mailboxURLs: urls)
        XCTAssertEqual(outcome(same), "SmartMailboxUnclassifiedMatchError(count: 1)", "message 2 is in row 9, never classified")

        // Row 9 was classified with its URL, and is not in the index any more: its message must not be listed.
        var gone = same; gone.classified.insert(9); gone.mailboxURLs[9] = "imap://UUID-A/Old"
        XCTAssertEqual(outcome(gone), "SmartMailboxMailboxesChangedError(count: 1)")

        // The inbox row holds another URL than the one that was classified.
        var renamed = urls; renamed[1] = "imap://UUID-A/Archive"
        let moved = SmartMailboxExclusionMailboxes(junk: [2], trash: [3], sent: [4], classified: [1, 2, 3, 4], mailboxURLs: renamed)
        XCTAssertEqual(outcome(moved), "SmartMailboxMailboxesChangedError(count: 1)")
    }

    /// A row used for an exclusion without the URL it was classified with is not trusted.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testAClassifiedRowWithoutARecordedURLRefusesTheCall() throws {
        let reader = try makeReader([Row(id: 1, sender: 1)])
        var urls = Self.urls; urls[Self.junk] = nil
        let unrecorded = SmartMailboxExclusionMailboxes(junk: [Self.junk], trash: [Self.trash], sent: [Self.sent],
                                                        classified: [Self.inbox], mailboxURLs: urls)
        XCTAssertThrowsError(try reader.smartMailboxMessages(mailbox([.text(.from, .contains, "alice")]), exclusions: unrecorded,
                                                             limit: 10, now: Self.now, calendar: Self.calendar)) { error in
            XCTAssertEqual(error as? SmartMailboxMailboxesChangedError, SmartMailboxMailboxesChangedError(count: 1))
        }
    }

    /// A URL with a NUL in it is not read as the text before the NUL.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testAMailboxURLWithANulIsNotClassified() throws {
        // Row 9 holds "imap://UUID-A/INBOX", a NUL, then "ABC".
        let reader = try makeReader([Row(id: 1, sender: 1, mailbox: 9)], extraSQL:
            "INSERT INTO mailboxes (ROWID, url) VALUES (9, CAST(x'696d61703a2f2f555549442d412f494e424f5800414243' AS TEXT));")
        let snapshot = try reader.mailboxAccountSnapshot()
        XCTAssertFalse(snapshot.rowIds.contains(9))
        XCTAssertNil(snapshot.urls[9])
        XCTAssertThrowsError(try ids(reader, [.text(.from, .contains, "alice")])) { error in
            XCTAssertEqual(error as? SmartMailboxUnclassifiedMatchError, SmartMailboxUnclassifiedMatchError(count: 1))
        }
    }

    /// A connection opened ahead of the listing is the one the messages are read on.
    // spec-example: smart-mailboxes / listing beside another read
    func testTheListingReadsOnTheConnectionItIsGiven() throws {
        let reader = try makeReader([Row(id: 1, sender: 1)])
        let exclusions = SmartMailboxExclusionMailboxes(junk: [Self.junk], trash: [Self.trash], sent: [Self.sent],
                                                        classified: [Self.inbox], mailboxURLs: Self.urls)
        let listing = try reader.openListing()
        var used: [OpaquePointer] = []
        reader.listingConnectionSetup = { used.append($0) }
        let page = try reader.smartMailboxMessages(mailbox([.text(.from, .contains, "alice")]), exclusions: exclusions,
                                                   limit: 10, now: Self.now, calendar: Self.calendar, listing: listing)
        XCTAssertEqual(page.results.count, 1)
        XCTAssertEqual(used, [listing.db])
    }

    /// A URL that is not valid UTF-8 is not read as its repaired text, NUL or not.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testAMailboxURLThatIsNotValidTextIsNotClassified() throws {
        // Row 9: "imap://UUID-A/INBOX", then the bytes FF 00 41. Row 10: invalid UTF-8 without a NUL.
        let reader = try makeReader([Row(id: 1, sender: 1, mailbox: 9)], extraSQL:
            "INSERT INTO mailboxes (ROWID, url) VALUES (9, CAST(x'696d61703a2f2f555549442d412f494e424f58ff0041' AS TEXT));"
            + "INSERT INTO mailboxes (ROWID, url) VALUES (10, CAST(x'696d61703a2f2f555549442d412f58ff' AS TEXT));")
        let snapshot = try reader.mailboxAccountSnapshot()
        XCTAssertFalse(snapshot.rowIds.contains(9))
        XCTAssertFalse(snapshot.rowIds.contains(10), "invalid UTF-8 without a NUL")
    }

    /// The URL is compared as stored: another spelling of the same characters is another URL.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testAClassifiedURLIsComparedScalarByScalar() throws {
        // Row 9 holds ".../Caf" + U+00E9; it was classified as ".../Cafe" + U+0301.
        let reader = try makeReader([Row(id: 1, sender: 1)], mailboxes: [(9, "imap://UUID-A/Caf\u{E9}")])
        var urls = Self.urls; urls[9] = "imap://UUID-A/Cafe\u{301}"
        let exclusions = SmartMailboxExclusionMailboxes(junk: [Self.junk], trash: [Self.trash], sent: [Self.sent],
                                                        classified: [Self.inbox, 9], mailboxURLs: urls)
        XCTAssertThrowsError(try reader.smartMailboxMessages(mailbox([.text(.from, .contains, "alice")]), exclusions: exclusions,
                                                             limit: 10, now: Self.now, calendar: Self.calendar)) { error in
            XCTAssertEqual(error as? SmartMailboxMailboxesChangedError, SmartMailboxMailboxesChangedError(count: 1))
        }
    }

    /// The index cannot be opened for the listing: that is the index being unavailable, not a query error.
    // spec-example: smart-mailboxes / listing beside another read
    func testAnIndexThatCannotBeOpenedForTheListingIsUnavailable() throws {
        let reader = try makeReader([Row(id: 1, sender: 1)])
        try FileManager.default.removeItem(atPath: lastIndexPath)
        XCTAssertThrowsError(try ids(reader, [.text(.from, .contains, "alice")])) { error in
            XCTAssertEqual("\(type(of: error))", "SmartMailboxIndexUnavailableError", "\(error)")
        }
    }

    /// The listing reads on a connection of its own: a transaction open on the reader's shared
    /// connection (another request in progress) neither blocks it nor is joined by it.
    // spec-example: smart-mailboxes / listing beside another read
    func testAListingDoesNotUseTheSharedConnectionForItsTransaction() throws {
        let reader = try makeReader([Row(id: 1, sender: 1)])
        XCTAssertEqual(sqlite3_exec(reader.db, "BEGIN", nil, nil, nil), SQLITE_OK)
        defer { sqlite3_exec(reader.db, "COMMIT", nil, nil, nil) }
        XCTAssertEqual(try ids(reader, [.text(.from, .contains, "alice")]), [1])
        XCTAssertEqual(sqlite3_get_autocommit(reader.db), 0, "the shared connection's own transaction is still open")
    }

    /// A value SQLite refuses to bind fails the call; it is not evaluated as NULL.
    // spec-example: smart-mailboxes / value SQLite cannot bind
    func testAValueSQLiteCannotBindFailsTheCall() throws {
        let reader = try makeReader([Row(id: 1, sender: 1)])
        // Room for the statement text, not for the value.
        reader.listingConnectionSetup = { sqlite3_limit($0, SQLITE_LIMIT_LENGTH, 20_000) }
        let long = String(repeating: "a", count: 30_000)
        XCTAssertThrowsError(try ids(reader, [.text(.from, .contains, long), .text(.from, .contains, "alice")], match: .any)) { error in
            XCTAssertTrue("\(error)".contains("Bind failed"), "\(error)")
        }
    }

    // spec-example: smart-mailboxes / literal wildcard with a combining mark
    func testAWildcardCombinedWithAMarkIsStillLiteral() throws {
        let reader = try makeReader([
            Row(id: 1, subject: "x\u{0301}y", received: 1_795_000_002),
            Row(id: 2, subject: "a%\u{0301}b", received: 1_795_000_001),
            Row(id: 3, subject: "a_\u{0301}b", received: 1_795_000_000),
        ])
        XCTAssertEqual(try ids(reader, [.text(.subject, .contains, "%\u{0301}")]), [2])
        XCTAssertEqual(try ids(reader, [.text(.subject, .contains, "_\u{0301}")]), [3])
        XCTAssertEqual(SmartMailboxQuery.escapeLike("%\u{0301}"), "\\%\u{0301}")
    }

    // MARK: - plan: the spec's "evaluation outcome" table

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanFromContainsAndFlaggedIsSQLite() {
        let box = mailbox([.text(.from, .contains, "a"), .flagged(true)])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions), .sqlite)
    }

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanSubjectBeginsWithAndReadStatusIsSQLite() {
        let box = mailbox([.text(.subject, .beginsWith, "a"), .readStatus(read: false)])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions), .sqlite)
    }

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanEntireMessageIsNotEvaluableNamingTheCriterion() {
        let box = mailbox([.text(.from, .contains, "a"), .text(.entireMessage, .contains, "b")])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions),
                       .notEvaluable(reasons: ["criteria[1]: entire_message (the Envelope Index has no message text)"]))
    }

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanWithoutExclusionsIsItsOwnOutcome() {
        let box = mailbox([.text(.from, .contains, "a")])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: nil), .exclusionsUnresolved)
    }

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanEntireMessageIsNotEvaluableEvenWithoutExclusions() {
        let box = mailbox([.text(.from, .contains, "a"), .text(.entireMessage, .contains, "b")])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: nil),
                       .notEvaluable(reasons: ["criteria[1]: entire_message (the Envelope Index has no message text)"]))
    }

    /// Both problems are named: a criterion that cannot be translated and a shape that is not standard.
    // spec-example: smart-mailboxes / criterion and shape both named
    func testPlanNamesTheShapeNextToTheCriterion() throws {
        let box = try XCTUnwrap(SmartMailbox.fromPlist([
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                                 "Criteria": [["Header": "from", "Expression": "x"], ["Header": "Body", "Expression": "y"]]]],
        ]))
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions), .notEvaluable(reasons: [
            "criteria[1]: entire_message (the Envelope Index has no message text)", SmartMailboxQuery.nonStandardReason,
        ]))
    }

    // spec-example: smart-mailboxes / evaluation outcome
    func testPlanRawHeaderIsNotEvaluableNamingTheHeader() {
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.editable(.flagged(true)),
                                          .raw(header: "Priority", qualifier: "IsEqualTo", expression: "1")],
                               editable: false)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions),
                       .notEvaluable(reasons: ["criteria[1]: header Priority"]))
    }

    func testPlanRawNestedCompoundNamesItsName() {
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.raw(header: "Compound", qualifier: nil, expression: "today")],
                               editable: false)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions),
                       .notEvaluable(reasons: ["criteria[0]: header Compound (\"today\")"]))
    }

    func testPlanRawWithoutHeader() {
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.raw(header: nil, qualifier: nil, expression: nil)], editable: false)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions),
                       .notEvaluable(reasons: ["criteria[0]: header (none)"]))
    }

    /// Every untranslatable criterion is named, in plist order, with its index in `criteria`;
    /// a mailbox with a raw criterion gets no separate shape reason; and an unevaluable
    /// definition wins over missing exclusions.
    func testPlanNamesEveryUntranslatableCriterionInPlistOrder() {
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.editable(.text(.entireMessage, .contains, "x")),
                                          .editable(.flagged(true)),
                                          .raw(header: "FlaggedStatus", qualifier: nil, expression: nil)],
                               editable: false)
        let expected = SmartMailboxEvaluationPlan.notEvaluable(reasons: [
            "criteria[0]: entire_message (the Envelope Index has no message text)",
            "criteria[2]: header FlaggedStatus",
        ])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: nil), expected)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions), expected)
    }

    func testPlanNonStandardShapeIsNotEvaluable() {
        // Every criterion is editable, but the plist did not have the shape Mail writes.
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.editable(.flagged(true))], editable: false)
        let expected = SmartMailboxEvaluationPlan.notEvaluable(reasons: [
            "non-standard smart mailbox shape (the plist is not the shape Mail writes, so its outer structure is unknown)",
        ])
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions), expected)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: nil), expected, "the shape wins over missing exclusions")
    }

    func testPlanNoCriteriaIsNonStandard() {
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [], editable: false)
        XCTAssertEqual(SmartMailboxQuery.plan(for: box, exclusions: Self.exclusions),
                       .notEvaluable(reasons: [SmartMailboxQuery.nonStandardReason]))
    }

    // MARK: - from

    func testFromContainsMatchesAddress() throws {
        let reader = try makeReader(senderRows())
        XCTAssertEqual(try ids(reader, [.text(.from, .contains, "EXAMPLE.com")]), [1, 3])
    }

    func testFromContainsMatchesDisplayNameCaseInsensitively() throws {
        let reader = try makeReader(senderRows())
        XCTAssertEqual(try ids(reader, [.text(.from, .contains, "smith")]), [1])
    }

    func testFromDoesNotContainIncludesSenderlessMessages() throws {
        let reader = try makeReader(senderRows())
        XCTAssertEqual(try ids(reader, [.text(.from, .doesNotContain, "example.com")]), [2, 4, 5])
    }

    func testFromBeginsWith() throws {
        let reader = try makeReader(senderRows())
        // "bob@…" by address, "Carol Jones" by name.
        XCTAssertEqual(try ids(reader, [.text(.from, .beginsWith, "bo")]), [2])
        XCTAssertEqual(try ids(reader, [.text(.from, .beginsWith, "carol j")]), [3])
    }

    func testFromEndsWith() throws {
        let reader = try makeReader(senderRows())
        XCTAssertEqual(try ids(reader, [.text(.from, .endsWith, "SAMPLE.NET")]), [4])
        XCTAssertEqual(try ids(reader, [.text(.from, .endsWith, "jones")]), [3])
    }

    func testFromIsEqualToIsWholeValueAndCaseInsensitive() throws {
        let reader = try makeReader(senderRows())
        XCTAssertEqual(try ids(reader, [.text(.from, .isEqualTo, "bob brown")]), [2])
        XCTAssertEqual(try ids(reader, [.text(.from, .isEqualTo, "ALICE@example.com")]), [1])
        XCTAssertEqual(try ids(reader, [.text(.from, .isEqualTo, "alice")]), [])
    }

    // MARK: - any_recipient

    private func recipientRows() -> [Row] {
        [
            Row(id: 1, received: 1_795_000_004, recipients: [3]),
            Row(id: 2, received: 1_795_000_003, recipients: [2, 3]),
            Row(id: 3, received: 1_795_000_002, recipients: [2]),
            Row(id: 4, received: 1_795_000_001, recipients: []),
        ]
    }

    func testAnyRecipientContainsMatchesAddressOrName() throws {
        let reader = try makeReader(recipientRows())
        XCTAssertEqual(try ids(reader, [.text(.anyRecipient, .contains, "carol")]), [1, 2])
        XCTAssertEqual(try ids(reader, [.text(.anyRecipient, .contains, "BROWN")]), [2, 3])
    }

    func testAnyRecipientDoesNotContainMeansNoRecipientMatches() throws {
        let reader = try makeReader(recipientRows())
        XCTAssertEqual(try ids(reader, [.text(.anyRecipient, .doesNotContain, "example.com")]), [3, 4])
    }

    func testAnyRecipientIsEqualTo() throws {
        let reader = try makeReader(recipientRows())
        XCTAssertEqual(try ids(reader, [.text(.anyRecipient, .isEqualTo, "Bob@Test.org")]), [2, 3])
    }

    // MARK: - subject (prefix composed with the stored subject)

    private func subjectRows() -> [Row] {
        [
            Row(id: 1, subject: "Project plan", prefix: "Re: ", received: 1_795_000_004),
            Row(id: 2, subject: "Project plan", received: 1_795_000_003),
            Row(id: 3, subject: "Lunch", received: 1_795_000_002),
            Row(id: 4, subject: "Re: Project plan", received: 1_795_000_001),
        ]
    }

    func testSubjectBeginsWithSeesThePrefix() throws {
        let reader = try makeReader(subjectRows())
        XCTAssertEqual(try ids(reader, [.text(.subject, .beginsWith, "re: project")]), [1, 4])
    }

    func testSubjectContainsAndEndsWithAndIsEqualTo() throws {
        let reader = try makeReader(subjectRows())
        XCTAssertEqual(try ids(reader, [.text(.subject, .contains, "PLAN")]), [1, 2, 4])
        XCTAssertEqual(try ids(reader, [.text(.subject, .endsWith, "unch")]), [3])
        XCTAssertEqual(try ids(reader, [.text(.subject, .isEqualTo, "project plan")]), [2])
        XCTAssertEqual(try ids(reader, [.text(.subject, .doesNotContain, "project")]), [3])
    }

    func testReturnedSubjectIsTheStoredSubjectAsListEmailsShowsIt() throws {
        let reader = try makeReader(subjectRows())
        let page = try reader.smartMailboxMessages(
            mailbox([.text(.subject, .beginsWith, "Re: ")]), exclusions: Self.exclusions, limit: 10,
            now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(page.results.map { $0["subject"] as? String }, ["Project plan", "Re: Project plan"])
    }

    // MARK: - LIKE escaping

    func testPercentUnderscoreAndBackslashAreLiteral() throws {
        let reader = try makeReader([
            Row(id: 1, subject: "50%_off sale", received: 1_795_000_005),
            Row(id: 2, subject: "500off deal", received: 1_795_000_004),   // matches only if % and _ are wildcards
            Row(id: 3, subject: "path a\\b here", received: 1_795_000_003),
            Row(id: 4, subject: "path ab here", received: 1_795_000_002),
        ])
        XCTAssertEqual(try ids(reader, [.text(.subject, .contains, "50%_off")]), [1])
        XCTAssertEqual(try ids(reader, [.text(.subject, .contains, "a\\b")]), [3])
        XCTAssertEqual(try ids(reader, [.text(.subject, .isEqualTo, "50%_off sale")]), [1])
    }

    // MARK: - in_last (calendar days in the given time zone)

    // spec-example: smart-mailboxes / relative date range
    func testDateReceivedInLastDaysUsesTheLocalDayBoundary() throws {
        // Cutoff for 3 days at 2026-11-23 10:00 +08:00 is 2026-11-21 00:00 +08:00 = 1795190400.
        let reader = try makeReader([
            Row(id: 1, received: 1_795_399_000),
            Row(id: 2, received: 1_795_190_400),
            Row(id: 3, received: 1_795_190_399),
            Row(id: 4, received: nil),
        ])
        XCTAssertEqual(try ids(reader, [.inLast(.dateReceived, amount: 3, unit: .days)]), [1, 2])
    }

    /// The range has a lower bound only: a date after now is inside it.
    // spec-example: smart-mailboxes / relative date range
    func testAFutureDateIsInsideTheRange() throws {
        // `now` is 2026-11-23 10:00 +08:00 = 1795399200; one day later is 1795485600.
        let reader = try makeReader([Row(id: 1, received: 1_795_485_600), Row(id: 2, received: 1_795_363_199)])
        XCTAssertEqual(try ids(reader, [.inLast(.dateReceived, amount: 1, unit: .days)]), [1])
    }

    // spec-example: smart-mailboxes / relative date range
    func testDateReceivedInLastOneDayIsToday() throws {
        // Start of 2026-11-23 +08:00 = 1795363200.
        let reader = try makeReader([
            Row(id: 1, received: 1_795_363_200),
            Row(id: 2, received: 1_795_363_199),
        ])
        XCTAssertEqual(try ids(reader, [.inLast(.dateReceived, amount: 1, unit: .days)]), [1])
    }

    func testDateReceivedInLastWeeksIsSevenDaysPerWeek() throws {
        // Cutoff for 1 week is 2026-11-17 00:00 +08:00 = 1794844800.
        let reader = try makeReader([
            Row(id: 1, received: 1_794_844_800),
            Row(id: 2, received: 1_794_844_799),
        ])
        XCTAssertEqual(try ids(reader, [.inLast(.dateReceived, amount: 1, unit: .weeks)]), [1])
    }

    func testDateLastViewedInLastDaysNeverMatchesNull() throws {
        let reader = try makeReader([
            Row(id: 1, received: 1_795_000_003, viewed: 1_795_190_400),
            Row(id: 2, received: 1_795_000_002, viewed: 1_795_190_399),
            Row(id: 3, received: 1_795_000_001, viewed: nil),
        ])
        XCTAssertEqual(try ids(reader, [.inLast(.dateLastViewed, amount: 3, unit: .days)]), [1])
    }

    // MARK: - flags and attachments

    private func flagRows() -> [Row] {
        [
            Row(id: 1, received: 1_795_000_004, read: 1, flagged: 1),
            Row(id: 2, received: 1_795_000_003, read: 0, flagged: 1, attachment: true),
            Row(id: 3, received: 1_795_000_002, read: 1, flagged: 0, attachment: true),
            Row(id: 4, received: 1_795_000_001, read: 0, flagged: 0),
        ]
    }

    func testFlagged() throws {
        let reader = try makeReader(flagRows())
        XCTAssertEqual(try ids(reader, [.flagged(true)]), [1, 2])
        XCTAssertEqual(try ids(reader, [.flagged(false)]), [3, 4])
    }

    func testReadStatus() throws {
        let reader = try makeReader(flagRows())
        XCTAssertEqual(try ids(reader, [.readStatus(read: true)]), [1, 3])
        XCTAssertEqual(try ids(reader, [.readStatus(read: false)]), [2, 4])
    }

    func testHasAttachment() throws {
        let reader = try makeReader(flagRows())
        XCTAssertEqual(try ids(reader, [.hasAttachment]), [2, 3])
    }

    // MARK: - match all / any

    func testMatchAllIsAnd() throws {
        let reader = try makeReader(flagRows())
        XCTAssertEqual(try ids(reader, [.flagged(true), .readStatus(read: false)]), [2])
    }

    func testMatchAnyIsOr() throws {
        let reader = try makeReader(flagRows())
        XCTAssertEqual(try ids(reader, [.flagged(true), .hasAttachment], match: .any), [1, 2, 3])
    }

    // MARK: - exclusions and deleted rows

    private func mailboxRows() -> [Row] {
        [
            Row(id: 1, mailbox: Self.inbox, received: 1_795_000_005, flagged: 1),
            Row(id: 2, mailbox: Self.junk, received: 1_795_000_004, flagged: 1),
            Row(id: 3, mailbox: Self.trash, received: 1_795_000_003, flagged: 1),
            Row(id: 4, mailbox: Self.sent, received: 1_795_000_002, flagged: 1),
            Row(id: 5, mailbox: Self.inbox, received: 1_795_000_001, flagged: 1, deleted: 1),
        ]
    }

    func testJunkTrashAndSentExcludedByDefault() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertEqual(try ids(reader, [.flagged(true)]), [1])
    }

    func testIncludeTrash() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertEqual(try ids(reader, [.flagged(true)], includeTrash: true), [1, 3])
    }

    func testIncludeSent() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertEqual(try ids(reader, [.flagged(true)], includeSent: true), [1, 4])
    }

    func testJunkIsExcludedEvenWithBothIncludes() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertEqual(try ids(reader, [.flagged(true)], includeSent: true, includeTrash: true), [1, 3, 4])
    }

    func testExclusionsAreNotOredAwayByMatchAny() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertEqual(try ids(reader, [.flagged(true), .readStatus(read: false)], match: .any), [1])
    }

    func testDeletedRowsAreExcluded() throws {
        let reader = try makeReader(mailboxRows())
        XCTAssertFalse(try ids(reader, [.flagged(true)], includeSent: true, includeTrash: true).contains(5))
    }

    // MARK: - limit, truncation, order, row shape

    func testNewestFirstAndTruncation() throws {
        let reader = try makeReader([
            Row(id: 1, received: 1_795_000_001),
            Row(id: 2, received: 1_795_000_003),
            Row(id: 3, received: 1_795_000_002),
            Row(id: 4, received: 1_795_000_002),
        ])
        let page = try reader.smartMailboxMessages(
            mailbox([.flagged(false)]), exclusions: Self.exclusions, limit: 3, now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(page.results.compactMap { $0["id"] as? String }, ["2", "4", "3"])
        XCTAssertTrue(page.truncated)

        let exact = try reader.smartMailboxMessages(
            mailbox([.flagged(false)]), exclusions: Self.exclusions, limit: 4, now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(exact.results.count, 4)
        XCTAssertFalse(exact.truncated)
    }

    func testLimitIsClampedToFiveHundred() throws {
        let reader = try makeReader((1...502).map { Row(id: $0, received: Int64(1_795_000_000 + $0)) })
        let page = try reader.smartMailboxMessages(
            mailbox([.flagged(false)]), exclusions: Self.exclusions, limit: 10_000, now: Self.now,
            calendar: Self.calendar)
        XCTAssertEqual(page.results.count, 500)
        XCTAssertTrue(page.truncated)
    }

    func testRowShape() throws {
        let reader = try makeReader([Row(id: 7, subject: "Hello", sender: 1, received: 1_795_190_400)])
        let page = try reader.smartMailboxMessages(
            mailbox([.flagged(false)]), exclusions: Self.exclusions, limit: 10, now: Self.now, calendar: Self.calendar)
        let row = try XCTUnwrap(page.results.first)
        XCTAssertEqual(row["id"] as? String, "7")
        XCTAssertEqual(row["subject"] as? String, "Hello")
        XCTAssertEqual(row["sender"] as? String, "Alice Smith <alice@example.com>")
        XCTAssertEqual(row["date_received"] as? String, "2026-11-20T16:00:00Z")
        XCTAssertEqual(row["mailbox"] as? String, "INBOX")
        XCTAssertEqual(row["account_name"] as? String, "Alice")
        XCTAssertNotNil(row["is_draft"])
    }

    func testSenderlessRowIsListedWithEmptySender() throws {
        let reader = try makeReader([Row(id: 1, sender: nil)])
        let page = try reader.smartMailboxMessages(
            mailbox([.flagged(false)]), exclusions: Self.exclusions, limit: 10, now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(page.results.first?["sender"] as? String, "")
    }

    // MARK: - precondition

    func testUntranslatableCriterionThrowsInsteadOfBeingSkipped() throws {
        let reader = try makeReader(flagRows())
        XCTAssertThrowsError(try ids(reader, [.flagged(true), .text(.entireMessage, .contains, "x")]))
        let raw = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.editable(.flagged(true)), .raw(header: "Priority", qualifier: nil,
                                                                          expression: nil)],
                               editable: false)
        XCTAssertThrowsError(try reader.smartMailboxMessages(
            raw, exclusions: Self.exclusions, limit: 10, now: Self.now, calendar: Self.calendar))
    }

    func testNonStandardShapeThrowsInsteadOfBeingEvaluatedAsStandard() throws {
        let reader = try makeReader(flagRows())
        let box = SmartMailbox(id: "SM-1", name: "t", match: .all, includeSent: false, includeTrash: false,
                               criteria: [.editable(.flagged(true))], editable: false)
        XCTAssertThrowsError(try reader.smartMailboxMessages(
            box, exclusions: Self.exclusions, limit: 10, now: Self.now, calendar: Self.calendar))
    }

    func testLimitBelowOneIsClampedToOne() throws {
        let reader = try makeReader(flagRows())
        let page = try reader.smartMailboxMessages(
            mailbox([.flagged(true)]), exclusions: Self.exclusions, limit: 0, now: Self.now, calendar: Self.calendar)
        XCTAssertEqual(page.results.compactMap { $0["id"] as? String }, ["1"])
        XCTAssertTrue(page.truncated)
    }

    // MARK: - Real Envelope Index smoke test (skips without one)

    /// Prepares and runs the query, including the real draft-status SQL, against the
    /// user's Envelope Index for each criterion kind. Asserts only that it runs; prints nothing.
    func testRealEnvelopeIndexAcceptsEveryCriterionKind() throws {
        let reader = try EnvelopeIndexReader(databasePath: try realEnvelopeIndexPathOrSkip(), accountMapping: [:])
        let kinds: [SmartMailboxCriterion] = [
            .text(.from, .contains, "a"), .text(.from, .doesNotContain, "zz%_"),
            .text(.anyRecipient, .beginsWith, "a"), .text(.subject, .endsWith, "e"),
            .text(.subject, .isEqualTo, "x"), .inLast(.dateReceived, amount: 7, unit: .days),
            .inLast(.dateLastViewed, amount: 1, unit: .weeks), .flagged(true), .readStatus(read: false),
            .hasAttachment,
        ]
        // Every decodable row is classified; a match in an undecodable one refuses, which is also "it runs".
        let snapshot = try reader.mailboxAccountSnapshot()
        let none = SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [], classified: snapshot.rowIds,
                                                  mailboxURLs: snapshot.urls)
        for kind in kinds {
            do {
                let page = try reader.smartMailboxMessages(mailbox([kind]), exclusions: none, limit: 1,
                                                           now: Date(), calendar: Calendar.current)
                XCTAssertLessThanOrEqual(page.results.count, 1)
            } catch is SmartMailboxUnclassifiedMatchError {
                continue
            }
        }
    }
}
