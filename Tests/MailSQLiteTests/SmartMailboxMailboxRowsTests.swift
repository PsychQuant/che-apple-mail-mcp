import XCTest
import SQLite3
@testable import MailSQLite

/// add-smart-mailboxes (#763) task 2.3: the two reads `list_smart_mailbox_messages` needs to
/// turn Mail-confirmed special mailbox paths into the `mailboxes.ROWID`s the SQLite exclusions
/// use. Matching is on the decoded account UUID and the exact path components, never on the
/// lossy decoded path string (#344): `R%26D%2FSent` is one mailbox named `R&D/Sent`, while
/// `R%26D/Sent` is `Sent` inside `R&D`.
final class SmartMailboxMailboxRowsTests: XCTestCase {

    private func makeIndex(mailboxesTable: Bool = true) throws -> EnvelopeIndexReader {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("SmartMailboxRows-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxMailboxRowsTests", code: 1)
        }
        defer { sqlite3_close(db) }
        var sql = "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, mailbox INTEGER);"
        if mailboxesTable {
            sql += """
                CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT NOT NULL);
                INSERT INTO mailboxes VALUES
                    (1, 'imap://UUID-A/INBOX'),
                    (2, 'imap://UUID-A/%5BGmail%5D/Trash'),
                    (3, 'imap://UUID-A/Junk'),
                    (4, 'imap://UUID-A/R%26D%2FSent'),
                    (5, 'imap://UUID-A/R%26D/Sent'),
                    (6, 'ews://UUID-B/Junk'),
                    (7, 'imap://UUID-C'),
                    (8, 'not a mailbox url'),
                    (9, 'local://UUID-L/Outbox'),
                    (10, 'local://UUID-L/Recovered%20Messages');
                """
        }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxMailboxRowsTests", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        return try EnvelopeIndexReader(databasePath: path, accountMapping: [:])
    }

    func testAccountIdsAreTheDistinctDecodedAccountsWithAMailboxPath() throws {
        let reader = try makeIndex()
        // UUID-C has a URL with no mailbox path and row 8 does not decode: neither is an account
        // that has mailboxes.
        XCTAssertEqual(try reader.mailboxAccountUUIDs(), ["UUID-A", "UUID-B", "UUID-L"])
    }

    /// task 2.3 live fix: On My Mac mailboxes are `local://<uuid>/…` rows. The uuid is not an
    /// account Mail's AppleScript lists, so callers need the scheme to tell the local store apart.
    func testAccountSchemesNameTheLocalStore() throws {
        let reader = try makeIndex()
        XCTAssertEqual(try reader.mailboxAccountSchemes(),
                       ["UUID-A": ["imap"], "UUID-B": ["ews"], "UUID-L": ["local"]])
    }

    func testAllRowIdsOfAnAccount() throws {
        let reader = try makeIndex()
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A"), [1, 2, 3, 4, 5])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-L"), [9, 10])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-%"), [])
    }

    func testRowIdsMatchTheAccountAndTheExactComponents() throws {
        let reader = try makeIndex()
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["[Gmail]", "Trash"]), [2])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["Junk"]), [3])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["R&D/Sent"]), [4])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["R&D", "Sent"]), [5])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-B", pathComponents: ["Junk"]), [6])
        // Another account's mailbox, a leaf-only match and a prefix never count.
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-B", pathComponents: ["INBOX"]), [])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["Sent"]), [])
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["[Gmail]"]), [])
        // A LIKE wildcard in the account id is not a wildcard.
        XCTAssertEqual(try reader.mailboxRowIds(accountId: "UUID-%", pathComponents: ["Junk"]), [])
    }

    func testAFailedScanThrowsInsteadOfAnsweringEmpty() throws {
        let reader = try makeIndex(mailboxesTable: false)
        XCTAssertThrowsError(try reader.mailboxAccountUUIDs())
        XCTAssertThrowsError(try reader.mailboxAccountSchemes())
        XCTAssertThrowsError(try reader.mailboxRowIds(accountId: "UUID-A"))
        XCTAssertThrowsError(try reader.mailboxRowIds(accountId: "UUID-A", pathComponents: ["Junk"]))
    }
}
