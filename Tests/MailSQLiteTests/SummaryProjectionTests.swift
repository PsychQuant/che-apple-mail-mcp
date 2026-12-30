import XCTest
import SQLite3
@testable import MailSQLite

/// #177: the `summary` projection returns id/subject/sender/date/mailbox with no
/// recipient subquery, ordered identically to `ids`, and dedups identically when
/// asked. The index is built by the test (#721): on the real one, mail that arrives
/// between the two queries made the lists differ.
final class SummaryProjectionTests: XCTestCase {

    private struct Row {
        let id: Int, email: Int, mailbox: Int, date: Int
        /// The emails with an even number match by their subject, the others by a recipient.
        var subject: String { email % 2 == 0 ? "match topic \(email)" : "topic \(email)" }
    }

    /// 25 emails that match "match". Two neighbours share a second, and every third email is in three mailboxes.
    /// The row ids run against the dates, so an order by row id alone is not the order asked for.
    private static let rows: [Row] = (1...25).flatMap { email in
        (1...(email % 3 == 0 ? 3 : 1)).map { mailbox in
            Row(id: mailbox * 100 - email, email: email, mailbox: mailbox, date: 5000 + email / 2)
        }
    }

    /// The rows newest first, ties by the higher row id.
    private static func newestFirst(_ rows: [Row]) -> [Row] {
        rows.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    /// An index with `rows` and two newer messages that no result may hold: one deleted, one that does not match.
    private func makeReader() throws -> EnvelopeIndexReader {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SummaryProjectionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        var sql = """
        CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
        CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
        CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, unread_count INTEGER DEFAULT 0);
        CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, subject INTEGER, sender INTEGER, mailbox INTEGER, date_received INTEGER, read INTEGER DEFAULT 0, flagged INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0);
        CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER, type INTEGER, position INTEGER);
        INSERT INTO addresses VALUES (1, 'sender@example.org', 'Sender'), (2, 'match@example.org', ''), (3, 'other@example.org', '');
        INSERT INTO mailboxes (ROWID, url) VALUES (1, 'imap://UUID-A/MBX1'), (2, 'imap://UUID-A/MBX2'), (3, 'imap://UUID-A/MBX3');
        INSERT INTO subjects VALUES (901, 'match deleted'), (902, 'something else');
        INSERT INTO messages (ROWID, subject, sender, mailbox, date_received, deleted) VALUES (901, 901, 1, 1, 9001, 1), (902, 902, 1, 1, 9002, 0);
        INSERT INTO recipients (message, address, type, position) VALUES (901, 2, 0, 0), (902, 3, 0, 0);

        """
        for row in Self.rows {
            sql += "INSERT OR IGNORE INTO subjects VALUES (\(row.email), '\(row.subject)');\n"
            sql += "INSERT INTO messages (ROWID, subject, sender, mailbox, date_received) VALUES (\(row.id), \(row.email), 1, \(row.mailbox), \(row.date));\n"
            sql += "INSERT INTO recipients (message, address, type, position) VALUES (\(row.id), \(row.email % 2 == 0 ? 3 : 2), 0, 0);\n"
        }

        let path = dir.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(path, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SummaryProjectionTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
        return try EnvelopeIndexReader(databasePath: path, accountMapping: ["UUID-A": "Alice"])
    }

    private let params = SearchParameters(query: "match", field: .any, sort: .desc, limit: 20)

    /// Each result carries the values of the row whose id it has.
    private func assertValues(_ results: [SearchResult], _ rows: [Row], line: UInt = #line) {
        XCTAssertEqual(results.map(\.subject), rows.map(\.subject), line: line)
        XCTAssertEqual(results.map(\.senderAddress), rows.map { _ in "sender@example.org" }, line: line)
        XCTAssertEqual(results.map(\.mailboxPath), rows.map { "MBX\($0.mailbox)" }, line: line)
        XCTAssertEqual(results.map(\.dateReceived.timeIntervalSince1970), rows.map { TimeInterval($0.date) }, line: line)
    }

    /// `summary` selects the same rows in the same order as `ids` (both ordered by
    /// `date_received, ROWID`) and performs no recipient fetch.
    func testSummaryParityWithIds_andNoRecipients() throws {
        let reader = try makeReader()
        let summary = try reader.searchSummaryPage(params)
        let ids = try reader.searchIds(params)

        XCTAssertEqual(summary.results.map { $0.id }, ids.ids,
                       "summary must select the same rowIds, in the same order, as the ids projection")
        XCTAssertEqual(summary.truncated, ids.truncated,
                       "summary truncation must match the ids projection's")
        let expected = Array(Self.newestFirst(Self.rows).prefix(20))
        XCTAssertEqual(ids.ids, expected.map(\.id))
        XCTAssertTrue(ids.truncated, "\(Self.rows.count) rows match")
        assertValues(summary.results, expected)
        for r in summary.results {
            XCTAssertTrue(r.toRecipients.isEmpty,
                          "summary must NOT perform the per-row recipient subquery")
        }
        // The same rows do have recipients: the full projection reads them.
        XCTAssertTrue(try reader.searchPage(params).results.allSatisfy { !$0.toRecipients.isEmpty })
    }

    /// `summary` + dedup collapses the same logical-email groups as `ids` + dedup.
    func testSummaryDedupParityWithIdsDedup() throws {
        let reader = try makeReader()
        let summary = try reader.searchSummaryPage(params, dedup: true)
        let ids = try reader.searchIds(params, dedup: true)

        XCTAssertEqual(summary.results.map { $0.id }, ids.ids,
                       "summary dedup must collapse the same groups (MIN(ROWID)) as ids dedup")
        XCTAssertEqual(summary.truncated, ids.truncated)
        // One row an email, the copy with the lowest row id, and the values of that copy.
        let copies = Dictionary(grouping: Self.rows, by: \.email).values.compactMap { $0.min { $0.id < $1.id } }
        let expected = Array(Self.newestFirst(copies).prefix(20))
        XCTAssertEqual(ids.ids, expected.map(\.id))
        XCTAssertTrue(ids.truncated, "25 emails match")
        assertValues(summary.results, expected)
    }
}
