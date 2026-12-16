import MCP
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #739 at the tool's entry: `account_id` reaches the local read of
/// `list_emails` and `get_unread_count`. A synthetic index and a server that
/// may not use Mail (`never`), so an answer can only come from the local read.
final class AccountIdLocalReadTests: XCTestCase {
    private func server() async throws -> CheAppleMailMCPServer {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("AccountIdLocalRead-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? fm.removeItem(at: dir) }
        let path = dir.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "AccountIdLocalReadTests", code: 1)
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
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw NSError(domain: "AccountIdLocalReadTests", code: 2) }
        return try await CheAppleMailMCPServer(databasePath: path, classificationDirectory: dir,
                                               accountMapping: ["UUID-A": "Shared", "UUID-B": "Shared"], appAccess: .never)
    }

    func testAccountIdReachesTheLocalReadOfBothTools() async throws {
        let server = try await server()
        for (id, subject, other, unread) in [("UUID-A", "from A", "from B", 3), ("UUID-B", "from B", "from A", 5)] {
            let args: [String: Value] = ["mailbox": .string("INBOX"), "account_name": .string("Shared"), "account_id": .string(id)]
            let listed = try await server.executeToolCall(name: "list_emails", arguments: args)
            XCTAssertTrue(listed.contains(subject), listed)
            XCTAssertFalse(listed.contains(other), listed)
            let count = try await server.executeToolCall(name: "get_unread_count", arguments: args)
            XCTAssertEqual(count, "Unread count: \(unread)")
        }
    }

    /// A mailbox that the named account does not have is reported from the
    /// local read. Before #739 an `account_id` sent this call to Mail instead.
    func testAMailboxMissingFromTheNamedAccountIsReportedLocally() async throws {
        let server = try await server()
        do {
            let answer = try await server.executeToolCall(name: "list_emails", arguments: [
                "mailbox": .string("inbox "), "account_name": .string("Shared"), "account_id": .string("UUID-B")])
            XCTFail("a near miss must not read as an empty mailbox: \(answer)")
        } catch {
            XCTAssertTrue("\(error)".contains("INBOX"), "the near miss names the mailbox that exists: \(error)")
        }
    }
}
