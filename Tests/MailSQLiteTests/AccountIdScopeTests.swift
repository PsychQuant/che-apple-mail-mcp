import XCTest
import SQLite3
@testable import MailSQLite

/// #739 — `list_emails` and `get_unread_count` resolved a display name to the
/// first matching account and had no way to take `account_id`. With two
/// accounts sharing a display name the caller could not say which one.
/// A synthetic index: no Mail data is read.
final class AccountIdScopeTests: XCTestCase {
    private func makeReader() throws -> EnvelopeIndexReader {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("AccountIdScopeTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "AccountIdScopeTests", code: 1)
        }
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
        CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
        CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, total_count INTEGER DEFAULT 0, unread_count INTEGER DEFAULT 0);
        CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, subject INTEGER, sender INTEGER, mailbox INTEGER, date_received INTEGER, read INTEGER DEFAULT 0, flagged INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0);
        CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER, type INTEGER, position INTEGER);
        INSERT INTO addresses VALUES (1, 'sender@example.com', 'Sender');
        INSERT INTO mailboxes VALUES (1, 'imap://UUID-A/INBOX', 1, 3);
        INSERT INTO mailboxes VALUES (2, 'imap://UUID-B/INBOX', 1, 5);
        INSERT INTO subjects VALUES (1, 'from A'), (2, 'from B');
        INSERT INTO messages (ROWID, subject, sender, mailbox, date_received) VALUES (1, 1, 1, 1, 1001), (2, 2, 1, 2, 1002);
        """
        var err: UnsafeMutablePointer<Int8>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            throw NSError(domain: "AccountIdScopeTests", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: err.map { String(cString: $0) } ?? "?"])
        }
        return try EnvelopeIndexReader(databasePath: path, accountMapping: ["UUID-A": "Shared", "UUID-B": "Shared"])
    }

    private func subjects(_ reader: EnvelopeIndexReader, name: String, id: String?) throws -> [String] {
        try reader.listEmailsPage(mailbox: "INBOX", accountName: name, accountId: id, limit: 50)
            .results.compactMap { $0["subject"] as? String }
    }

    // spec-example: sqlite-query-engine / Same display name, two accounts
    // spectra-scenario: sqlite-query-engine / Two accounts share a display name / Same display name, two accounts
    func testAccountIdChoosesBetweenAccountsThatShareADisplayName() throws {
        let reader = try makeReader()
        XCTAssertEqual(try subjects(reader, name: "Shared", id: "UUID-A"), ["from A"])
        XCTAssertEqual(try subjects(reader, name: "Shared", id: "UUID-B"), ["from B"])
        XCTAssertEqual(try subjects(reader, name: "Other name", id: "UUID-B"), ["from B"], "account_id wins over the name")
        XCTAssertEqual(try reader.listEmails(mailbox: "INBOX", accountName: "Shared", accountId: "UUID-B", limit: 50)
            .compactMap { $0["subject"] as? String }, ["from B"])
        XCTAssertEqual(try reader.getUnreadCount(mailbox: "INBOX", accountName: "Shared", accountId: "UUID-A"), 3)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: "INBOX", accountName: "Shared", accountId: "UUID-B"), 5)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-B"), 5)
        // `_` and `%` are characters of the identifier, not wildcards.
        let wild = (try? subjects(reader, name: "Shared", id: "UUID-_")) ?? []
        XCTAssertEqual(wild, [], "UUID-_ is not UUID-A or UUID-B")
        let count = (try? reader.getUnreadCount(mailbox: "INBOX", accountName: "Shared", accountId: "UUID-%")) ?? 0
        XCTAssertEqual(count, 0, "UUID-% names no account")
        XCTAssertEqual((try? reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-%")) ?? 0, 0)
    }

    /// Without an identifier the name decides, as before: one of the two, never both.
    /// The identifier is the account part of the URL, compared as written: a path under the
    /// account is not an account, another letter case is another identifier, and a wildcard
    /// followed by a combining mark is still that character.
    func testAccountIdIsTheExactAccountPartOfTheURL() throws {
        let reader = try makeReader()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(reader.databasePath, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO mailboxes VALUES (3, 'imap://UUID-A/Parent/Child', 1, 7)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-A"), 10)
        for id in ["UUID-A/Parent", "uuid-a", "UUID-%\u{301}", "UUID-_\u{301}"] {
            XCTAssertEqual((try? reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: id)) ?? 0, 0, id)
            XCTAssertEqual(((try? reader.listMailboxes(accountName: nil, accountId: id)) ?? []).count, 0, id)
        }
    }

    /// An On My Mac mailbox that carries the account's id, and a row whose URL has no `://`,
    /// are not mailboxes of the account.
    func testAccountIdLeavesOutLocalRowsAndURLsWithoutAnAccountPart() throws {
        let reader = try makeReader()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(reader.databasePath, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO mailboxes VALUES (3, 'local://UUID-A/Archive', 1, 7), (4, 'xxUUID-A/INBOX', 1, 11)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-A"), 3)
        XCTAssertEqual(try reader.listMailboxes(accountName: nil, accountId: "UUID-A").count, 1)
    }

    /// A slash followed by a combining mark is still a slash: the identifier names no account.
    /// A `local` scheme in capitals is still the On My Mac store.
    func testASlashBeforeACombiningMarkAndAnUppercaseLocalSchemeAreRecognised() throws {
        let reader = try makeReader()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(reader.databasePath, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "INSERT INTO mailboxes VALUES (3, 'imap://UUID-A/\u{301}Parent/Child', 1, 7), (4, 'LOCAL://UUID-A/Archive', 1, 11)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-A/\u{301}Parent"), 0)
        XCTAssertEqual(try reader.listMailboxes(accountName: nil, accountId: "UUID-A/\u{301}Parent").count, 0)
        XCTAssertEqual(try reader.getUnreadCount(mailbox: nil, accountName: "Shared", accountId: "UUID-A"), 10, "3 + 7, not the LOCAL row")
    }

    /// With no `account_id` the scope stays as it was before #739: the account named resolves
    /// to a UUID and the URL is matched as before, ASCII case folded.
    func testANameOnlyScopeIsUnchanged() throws {
        let reader = try makeReader()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(reader.databasePath, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "DELETE FROM mailboxes WHERE ROWID = 2; INSERT INTO mailboxes VALUES (5, 'imap://uuid-a/Other', 1, 4)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let solo = try EnvelopeIndexReader(databasePath: reader.databasePath, accountMapping: ["UUID-A": "Solo"])
        XCTAssertEqual(try solo.getUnreadCount(mailbox: nil, accountName: "Solo", accountId: nil), 7, "3 + the lower-case spelling's 4")
        XCTAssertEqual(try solo.getUnreadCount(mailbox: nil, accountName: "Solo", accountId: "UUID-A"), 3, "an explicit id is exact")
    }

    func testAnEmptyAccountIdLeavesTheScopeToTheName() throws {
        let reader = try makeReader()
        for id in [nil, ""] as [String?] {
            let listed = try subjects(reader, name: "Shared", id: id)
            XCTAssertEqual(listed.count, 1, "\(listed)")
            XCTAssertTrue([3, 5].contains(try reader.getUnreadCount(mailbox: "INBOX", accountName: "Shared", accountId: id)))
        }
    }
}
