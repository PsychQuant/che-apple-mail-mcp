import SQLite3
import XCTest
@testable import MailSQLite

/// #771: a `full` row carries the Cc addresses beside the To addresses, so a match by recipient
/// can be read from the row. The other shapes read no recipients.
final class SearchRecipientsTests: XCTestCase {
    private func makeReader() throws -> EnvelopeIndexReader {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("search-recipients-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // The recipient rows are stored out of order: `position` decides, numbered across To and Cc.
        let sql = """
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, subject INTEGER, sender INTEGER, mailbox INTEGER,
                date_received INTEGER, read INTEGER DEFAULT 0, flagged INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0);
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER, type INTEGER, position INTEGER);
            INSERT INTO subjects VALUES (1, 'topic');
            INSERT INTO addresses VALUES (1, 'sender@example.invalid', 'Sender'), (2, 'a@example.invalid', 'A'),
                (3, 'b@example.invalid', 'B'), (4, 'c@example.invalid', 'C'), (5, 'd@example.invalid', 'D');
            INSERT INTO mailboxes VALUES (1, 'imap://UUID-A/INBOX');
            INSERT INTO messages (ROWID, subject, sender, mailbox, date_received) VALUES (1, 1, 1, 1, 100), (2, 1, 1, 1, 200);
            INSERT INTO recipients (message, address, type, position) VALUES
                (1, 4, 1, 3), (1, 5, 1, 2), (1, 2, 0, 1), (1, 3, 0, 0), (2, 2, 0, 0);
            """
        guard sqlite3_open(path, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SearchRecipientsTests", code: 1)
        }
        return try EnvelopeIndexReader(databasePath: path, accountMapping: ["UUID-A": "Owner"])
    }

    // spec-example: sqlite-query-engine / To and Cc keep their own order
    func testAFullRowCarriesToAndCcInTheirOwnOrder() throws {
        let rows = try makeReader().searchPage(SearchParameters(query: "topic", field: .subject, sort: .asc)).results
        XCTAssertEqual(rows.map(\.id), [1, 2])
        XCTAssertEqual(rows.map(\.toRecipients), [["b@example.invalid", "a@example.invalid"], ["a@example.invalid"]])
        XCTAssertEqual(rows.map(\.ccRecipients), [["d@example.invalid", "c@example.invalid"], []])
    }

    func testAMatchByACcAddressShowsThatAddressInCc() throws {
        let reader = try makeReader()
        let byCc = SearchParameters(query: "c@example.invalid", field: .recipient)
        let rows = try reader.searchPage(byCc).results
        XCTAssertEqual(rows.map(\.id), [1])
        XCTAssertEqual(rows.first?.ccRecipients.contains("c@example.invalid"), true)
        XCTAssertEqual(rows.first?.toRecipients.contains("c@example.invalid"), false)
        // The summary shape finds the same row and reads no recipients.
        let summary = try reader.searchSummaryPage(byCc).results
        XCTAssertEqual(summary.map(\.id), [1])
        XCTAssertEqual(summary.first?.ccRecipients, [])
    }
}
