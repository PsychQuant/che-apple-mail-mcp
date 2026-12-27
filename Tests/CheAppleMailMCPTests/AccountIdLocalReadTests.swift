import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #739 at the tool's entry: `account_id` reaches the local read of
/// `list_emails` and `get_unread_count`. A synthetic index and a server that
/// may not use Mail (`never`), so an answer can only come from the local read.
final class AccountIdLocalReadTests: XCTestCase {
    private func server(extraSQL: String = "",
                        mapping: [String: String] = ["UUID-A": "Shared", "UUID-B": "Shared"]) async throws -> CheAppleMailMCPServer {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("AccountIdLocalRead-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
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
        guard sqlite3_exec(db, sql + extraSQL, nil, nil, nil) == SQLITE_OK else { throw NSError(domain: "AccountIdLocalReadTests", code: 2) }
        return try await CheAppleMailMCPServer(databasePath: path, classificationDirectory: dir,
                                               accountMapping: mapping, appAccess: .never)
    }

    /// `list_mailboxes` with `account_name` alone keeps the earlier scope, even though the
    /// server resolves the name to a UUID first; only an `account_id` the caller gave is exact.
    func testListMailboxesByNameKeepsTheEarlierScope() async throws {
        let server = try await server(extraSQL: "INSERT INTO mailboxes VALUES (3, 'imap://uuid-a/Other', 1, 0);",
                                      mapping: ["UUID-A": "solo@example.invalid"])
        func count(_ arguments: [String: Value]) async throws -> Int {
            let raw = try await server.executeToolCall(name: "list_mailboxes", arguments: arguments)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [Any]).count
        }
        let byName = try await count(["account_name": .string("solo@example.invalid")])
        XCTAssertEqual(byName, 2, "INBOX and the lower-case spelling, as before")
        let byId = try await count(["account_id": .string("UUID-A")])
        XCTAssertEqual(byId, 1, "an explicit id is exact")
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
