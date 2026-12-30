import Foundation
import SQLite3
import XCTest
@testable import MailSQLite

final class LocalIMAPIdentityTests: XCTestCase {
    private let id = "11111111-1111-4111-8111-111111111111"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var mailbox: URL { root.appendingPathComponent(id + "/Work.mbox/Inbox.mbox") }
    private var index: String { root.appendingPathComponent("index").path }
    private var db: OpaquePointer?

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: mailbox, withIntermediateDirectories: true)
        try setValidity("700")
        guard sqlite3_open(index, &db) == SQLITE_OK else { throw TestError.fixture }
        try execute("""
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, message_id INTEGER, global_message_id INTEGER,
                mailbox INTEGER, remote_mailbox INTEGER, remote_id, deleted INTEGER, read INTEGER,
                flagged INTEGER, flags INTEGER);
            CREATE TABLE message_global_data (ROWID INTEGER PRIMARY KEY, message_id INTEGER, message_id_header TEXT);
            CREATE TABLE server_messages (message INTEGER, mailbox INTEGER, remote_id, deleted INTEGER, read INTEGER, flagged INTEGER);
            CREATE TABLE action_messages (message INTEGER, destination_message INTEGER);
            INSERT INTO mailboxes VALUES (5, 'imap://\(id)/Work/Inbox');
            INSERT INTO messages VALUES (42, 9, 4, 5, 5, 501, 0, 0, 0, 0);
            INSERT INTO message_global_data VALUES (4, 9, '<one@example.invalid>');
            INSERT INTO server_messages VALUES (42, 5, 501, 0, 0, 0);
            """)
    }

    override func tearDownWithError() throws {
        sqlite3_close(db)
        try FileManager.default.removeItem(at: root)
    }

    private enum TestError: Error { case fixture }

    private func execute(_ sql: String) throws {
        if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK { throw TestError.fixture }
    }

    private func setValidity(_ value: Any) throws {
        try PropertyListSerialization.data(fromPropertyList: ["UIDVALIDITY": value], format: .binary,
                                           options: 0).write(to: mailbox.appendingPathComponent("Info.plist"))
    }

    private func read(_ row: Int = 42) throws -> LocalIMAPIdentity {
        let reader = try EnvelopeIndexReader(databasePath: index, accountMapping: [:])
        return try reader.localIMAPIdentity(rowID: row, storage: root)
    }

    func testLocalRowAndRemoteUIDAreDifferentNamespaces() throws {
        for validity: Any in ["700", 700] {
            try setValidity(validity)
            let actual = try read()
            XCTAssertEqual(actual.accountID, id)
            XCTAssertEqual(actual.mailbox, "Work/Inbox")
            XCTAssertEqual(actual.uid, 501)
            XCTAssertEqual(actual.uidValidity, 700)
            XCTAssertEqual(actual.messageID, "<one@example.invalid>")
        }
        XCTAssertThrowsError(try read(501))
    }

    // spec-example: verified-imap-mutations / a mailbox respelled during verification is another mailbox
    /// The IMAP tools read the identity twice and compare the two. Two spellings of one name that
    /// Unicode calls equivalent are two mailboxes to a server (#783).
    func testTheSecondReadComparesTheMailboxByteForByte() throws {
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        XCTAssertEqual(composed, decomposed, "String equality does not tell them apart")
        for (name, encoded) in [(composed, "Caf%C3%A9"), (decomposed, "Cafe%CC%81")] {
            // On APFS both names lead to one directory.
            let folder = root.appendingPathComponent(id + "/\(name).mbox")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["UIDVALIDITY": "700"], format: .binary, options: 0)
                .write(to: folder.appendingPathComponent("Info.plist"))
            try execute("UPDATE mailboxes SET url='imap://\(id)/\(encoded)'")
            XCTAssertTrue(try read().mailbox.utf8.elementsEqual(name.utf8))
        }
        let second = try read()
        XCTAssertEqual(second, try read())
        try execute("UPDATE mailboxes SET url='imap://\(id)/Caf%C3%A9'")
        XCTAssertNotEqual(try read(), second)
    }

    func testIdentitiesAreEqualOnlyWhenEveryFieldIs() throws {
        func identity(account: String? = nil, mailbox: String = "Caf\u{E9}", uid: UInt32 = 501,
                      validity: UInt32 = 700, messageID: String = "<one@example.invalid>") throws -> LocalIMAPIdentity {
            try XCTUnwrap(LocalIMAPIdentity.draftReceipt(accountID: account ?? id, mailbox: mailbox, uid: uid,
                                                         uidValidity: validity, messageID: messageID))
        }
        let first = try identity()
        XCTAssertEqual(first, try identity())
        XCTAssertNotEqual(first, try identity(mailbox: "Cafe\u{301}"))
        XCTAssertNotEqual(first, try identity(account: "22222222-2222-4222-8222-222222222222"))
        XCTAssertNotEqual(first, try identity(uid: 502))
        XCTAssertNotEqual(first, try identity(validity: 701))
        XCTAssertNotEqual(first, try identity(messageID: "<two@example.invalid>"))
    }

    func testConflictingRowsOrPendingActionsCannotIdentifyAMessage() throws {
        for sql in [
            "UPDATE messages SET deleted=1", "UPDATE messages SET flags=2", "UPDATE messages SET flags=1",
            "UPDATE messages SET read=1,flags=1", "UPDATE messages SET flagged=1,flags=16",
            "UPDATE messages SET remote_mailbox=88", "UPDATE messages SET remote_id=500",
            "UPDATE messages SET remote_id=4294967295; UPDATE server_messages SET remote_id=4294967295",
            "UPDATE server_messages SET deleted=1", "UPDATE server_messages SET mailbox=99",
            "UPDATE server_messages SET remote_id='501'", "DELETE FROM server_messages",
            "INSERT INTO server_messages SELECT * FROM server_messages",
            "UPDATE message_global_data SET message_id=10", "UPDATE message_global_data SET message_id_header=NULL",
            "UPDATE message_global_data SET message_id_header='<two@example.invalid>'||char(0)||'hidden'",
            "UPDATE message_global_data SET message_id_header='not a message id'",
            "INSERT INTO action_messages VALUES (42, NULL)", "INSERT INTO action_messages VALUES (NULL, 42)",
            "UPDATE mailboxes SET url='ews://\(id)/Work/Inbox'",
            "UPDATE mailboxes SET url='imap://\(id)/Work%2FInbox'",
            "UPDATE mailboxes SET url='imap://\(id)/Work%2F%CC%81Inbox'",
            "UPDATE mailboxes SET url='imap://\(id)/Work/../Work/Inbox'"
        ] {
            let baseline = try read()
            try execute("BEGIN; \(sql); COMMIT")
            XCTAssertThrowsError(try read(), sql)
            try execute("""
                DELETE FROM messages; DELETE FROM server_messages; DELETE FROM action_messages;
                UPDATE mailboxes SET url='imap://\(id)/Work/Inbox';
                UPDATE message_global_data SET message_id=9,message_id_header='<one@example.invalid>';
                INSERT INTO messages VALUES (42, 9, 4, 5, 5, 501, 0, 0, 0, 0);
                INSERT INTO server_messages VALUES (42, 5, 501, 0, 0, 0);
                """)
            XCTAssertEqual(try read(), baseline)
        }
    }

    func testMissingOrUnsafeMailboxGenerationIsRefused() throws {
        for invalid: Any in ["", " 1", "+4", "1.0", "0", "-1", "4294967296", true, 3.5] {
            try setValidity(invalid)
            XCTAssertThrowsError(try read(), String(describing: invalid))
        }
        try setValidity("700")
        let file = mailbox.appendingPathComponent("Info.plist")
        let elsewhere = root.appendingPathComponent("elsewhere.plist")
        try FileManager.default.moveItem(at: file, to: elsewhere)
        XCTAssertThrowsError(try read())
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        XCTAssertThrowsError(try read())
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: elsewhere, to: file)
        let real = root.appendingPathComponent("real")
        try FileManager.default.moveItem(at: mailbox, to: real)
        try FileManager.default.createSymbolicLink(at: mailbox, withDestinationURL: real)
        XCTAssertThrowsError(try read())
    }
}
