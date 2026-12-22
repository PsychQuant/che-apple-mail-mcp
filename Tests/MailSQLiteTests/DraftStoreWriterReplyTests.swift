import XCTest
import SQLite3
@testable import MailSQLite

/// #478 — the rows of a reply draft, as Mail was observed to write its own (2026-12-19): its own
/// conversation, `root_status` 0, one `message_references` row per reference with the first as the
/// originator, and the `Re: ` of the subject in `subject_prefix`. The store is synthetic.
final class DraftStoreWriterReplyTests: XCTestCase {

    private static let account = "11111111-2222-4333-8444-555555555555"
    private static let referencesTable = """
        CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL REFERENCES messages(ROWID) ON DELETE CASCADE,
            reference INTEGER NOT NULL, is_originator INTEGER NOT NULL DEFAULT 0);
        """
    private var root: URL!
    private var originalOverride: String?
    private var databasePath: String { root.appendingPathComponent("Envelope Index").path }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("draft-reply-\(UUID().uuidString)")
        let mailRoot = root.appendingPathComponent("Mail")
        try FileManager.default.createDirectory(
            at: mailRoot.appendingPathComponent("\(Self.account)/Drafts.mbox/5FCC6F13-2CE3-48B1-907D-686244C0229A/Data"),
            withIntermediateDirectories: true)
        let columns = DraftStoreWriter.verifiedMessageColumns.dropFirst().joined(separator: ", ")
        try exec("""
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, \(columns));
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, total_count INTEGER DEFAULT 0);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT COLLATE NOCASE, comment TEXT, UNIQUE(address, comment));
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT UNIQUE);
            CREATE TABLE message_global_data (ROWID INTEGER PRIMARY KEY, message_id, validation_state, model_high_impact, message_id_header);
            CREATE TABLE conversations (conversation_id INTEGER PRIMARY KEY, flags, sync_key);
            CREATE TABLE conversation_id_message_id (conversation_id, message_id, date_sent);
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message, address, type, position, UNIQUE(message, type, position));
            CREATE TABLE searchable_messages (message_id, message, transaction_id, message_body_indexed, reindex_type);
            CREATE TABLE local_message_actions (ROWID INTEGER PRIMARY KEY, mailbox, source_mailbox, destination_mailbox, action_type, user_initiated);
            CREATE TABLE action_messages (action, action_phase, message, remote_id, destination_message);
            CREATE TABLE properties (key TEXT, value);
            CREATE TABLE server_messages (message, mailbox);
            INSERT INTO properties VALUES ('WriteTransactionGeneration', 1);
            INSERT INTO mailboxes (ROWID, url) VALUES (1, 'imap://\(Self.account)/Drafts');
            INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'me@example.invalid', 'Fixture Sender');
            INSERT INTO messages (ROWID, message_id, sender, subject, mailbox, read) VALUES (19999, 1, 1, 0, 1, 1);
            """)
        originalOverride = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = mailRoot.path
    }

    override func tearDown() {
        EnvelopeIndexReader.mailStoragePathOverride = originalOverride
        if let root { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    private func exec(_ sql: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(databasePath, &db) == SQLITE_OK, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "DraftStoreWriterReplyTests", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func rows(_ sql: String) -> [[String]] {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [["query failed: \(String(cString: sqlite3_errmsg(db)))"]] }
        var out: [[String]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(st)).map { sqlite3_column_text(st, $0).map { String(cString: $0) } ?? "NULL" })
        }
        return out
    }

    private func draft(subject: String, references: [Int64]) -> DraftStoreWriter.Draft {
        DraftStoreWriter.Draft(
            mailboxRowId: 1, mailboxURL: "imap://\(Self.account)/Drafts", senderAddressRowId: 1,
            recipients: [.init(address: "ann@example.invalid", displayName: "", kind: .to)], references: references,
            subject: subject, messageIdHash: 478, messageIdHeader: "<478@example.invalid>", documentUUID: UUID(),
            size: 10, flags: 0, date: Date(timeIntervalSince1970: 1_797_661_620))
    }

    private func messageRow(_ id: Int64) -> [[String]] {
        rows("SELECT m.root_status, m.fuzzy_ancestor, m.subject_prefix, s.subject FROM messages m JOIN subjects s ON s.ROWID = m.subject WHERE m.ROWID = \(id)")
    }

    // spec-example: message-composition / rows of a reply inside a longer thread
    func testRowsOfAReplyInsideALongerThread() throws {
        try exec(Self.referencesTable)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertEqual(writer.schemaDrift(forReply: true), [])
        let inserted = try writer.insert(draft(subject: "Re: Plan", references: [11, -22, 33]), emlx: Data("x".utf8))
        XCTAssertEqual(rows("SELECT reference, is_originator FROM message_references WHERE message = \(inserted.messageRowId) ORDER BY ROWID"),
                       [["11", "1"], ["-22", "0"], ["33", "0"]])
        XCTAssertEqual(messageRow(inserted.messageRowId), [["0", "-2", "Re: ", "Plan"]])
        XCTAssertEqual(rows("SELECT count(*) FROM conversation_id_message_id WHERE conversation_id = \(inserted.conversationId)"), [["1"]])
    }

    // spec-example: message-composition / a subject without Re is stored whole
    func testASubjectWithoutReIsStoredWhole() throws {
        try exec(Self.referencesTable)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        for (subject, hash) in [("Plan B", Int64(1)), ("Re: ", 2), ("RE: Plan", 3), ("Regarding", 4)] {
            let inserted = try writer.insert(draft(subject: subject, references: [hash]), emlx: Data("x".utf8))
            XCTAssertEqual(messageRow(inserted.messageRowId), [["0", "-2", "NULL", subject]])
        }
    }

    // spec-example: message-composition / a draft that is not a reply is stored as before
    func testADraftThatIsNotAReplyIsStoredAsBefore() throws {
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertEqual(writer.schemaDrift(forReply: false), [])
        XCTAssertFalse(writer.schemaDrift(forReply: true).isEmpty, "a reply needs the table")
        let inserted = try writer.insert(draft(subject: "Re: Plan", references: []), emlx: Data("x".utf8))
        XCTAssertEqual(messageRow(inserted.messageRowId), [["1", "-2", "NULL", "Re: Plan"]])
        XCTAssertNoThrow(try writer.rollback(inserted), "the reversal does not touch a table the write did not use")
    }

    // spec-example: message-composition / a reference row that a trigger changes fails the write
    func testAReferenceRowThatATriggerChangesFailsTheWrite() throws {
        for (name, body) in [("demote", "UPDATE message_references SET is_originator = 0 WHERE ROWID = NEW.ROWID"),
                             ("drop_row", "DELETE FROM message_references WHERE ROWID = NEW.ROWID"),
                             ("null_flag", "UPDATE message_references SET is_originator = NULL WHERE ROWID = NEW.ROWID AND NEW.is_originator = 0")] {
            try exec("DROP TABLE IF EXISTS message_references; CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator);")
            try exec("CREATE TRIGGER \(name) AFTER INSERT ON message_references BEGIN \(body); END;")
            let writer = try DraftStoreWriter(databasePath: databasePath)
            XCTAssertThrowsError(try writer.insert(draft(subject: "Re: Plan", references: [11, 22]), emlx: Data("x".utf8)), name) {
                XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("reference rows differ from the expected rows"), name)
            }
            for table in ["message_references", "recipients", "conversations"] {
                XCTAssertEqual(rows("SELECT count(*) FROM \(table)"), [["0"]], "\(name): \(table)")
            }
            XCTAssertEqual(rows("SELECT count(*) FROM messages"), [["1"]], name)
        }
    }

    func testReversingDeletesTheReferenceRowsWithoutACascade() throws {
        try exec("CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator); INSERT INTO message_references VALUES (1, 19999, 7, 1);")
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft(subject: "Re: Plan", references: [11, 22]), emlx: Data("x".utf8))
        XCTAssertEqual(rows("SELECT count(*) FROM message_references"), [["3"]])
        try writer.rollback(inserted)
        XCTAssertEqual(rows("SELECT message, reference FROM message_references"), [["19999", "7"]], "only the draft's own rows go")
    }

    private func emlxFiles() -> [String] {
        (FileManager.default.enumerator(atPath: root.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".emlx") }
    }

    // spec-example: message-composition / a reference row that would replace another fails the write
    func testAReferenceRowThatWouldReplaceAnotherFailsTheWrite() throws {
        try exec("""
            CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator, UNIQUE(reference) ON CONFLICT REPLACE);
            INSERT INTO message_references VALUES (1, 19999, 11, 1);
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertThrowsError(try writer.insert(draft(subject: "Re: Plan", references: [11, 22]), emlx: Data("x".utf8)))
        XCTAssertEqual(rows("SELECT ROWID, message, reference, is_originator FROM message_references"), [["1", "19999", "11", "1"]])
        XCTAssertEqual(rows("SELECT count(*) FROM messages"), [["1"]])
        XCTAssertEqual(emlxFiles(), [])
    }

    // spec-example: message-composition / a reply row that a trigger changes fails the write
    func testAReplyRowThatATriggerChangesFailsTheWrite() throws {
        try exec(Self.referencesTable + "INSERT INTO subjects (ROWID, subject) VALUES (900, 'Other'); INSERT INTO conversations (conversation_id) VALUES (900);")
        for (name, body) in [
            ("root_status", "UPDATE messages SET root_status = 1 WHERE ROWID = NEW.message"),
            ("root_status_text", "UPDATE messages SET root_status = '0x' WHERE ROWID = NEW.message"),
            ("prefix", "UPDATE messages SET subject_prefix = NULL WHERE ROWID = NEW.message"),
            ("prefix_case", "UPDATE messages SET subject_prefix = 'RE: ' WHERE ROWID = NEW.message"),
            ("message_id", "UPDATE messages SET message_id = 5 WHERE ROWID = NEW.message"),
            ("subject", "UPDATE messages SET subject = 900 WHERE ROWID = NEW.message"),
            ("conversation", "UPDATE messages SET conversation_id = 900 WHERE ROWID = NEW.message"),
            ("conversation_row", "DELETE FROM conversations WHERE conversation_id <> 900"),
            ("link", "DELETE FROM conversation_id_message_id"),
            ("second_link", "INSERT INTO conversation_id_message_id SELECT conversation_id, 5, 0 FROM messages WHERE ROWID = NEW.message"),
        ] {
            try exec("CREATE TRIGGER changed AFTER INSERT ON message_references BEGIN \(body); END;")
            let writer = try DraftStoreWriter(databasePath: databasePath)
            XCTAssertThrowsError(try writer.insert(draft(subject: "Re: Plan", references: [11]), emlx: Data("x".utf8)), name) {
                XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("reply rows differ from the expected rows"), name)
            }
            XCTAssertEqual(rows("SELECT count(*) FROM messages"), [["1"]], name)
            XCTAssertEqual(rows("SELECT count(*) FROM message_references"), [["0"]], name)
            XCTAssertEqual(rows("SELECT conversation_id FROM conversations"), [["900"]], name)
            XCTAssertEqual(emlxFiles(), [], name)
            try exec("DROP TRIGGER changed")
        }
    }

    // spec-example: message-composition / a reversal that leaves a reference row fails
    func testAReversalThatLeavesAReferenceRowFails() throws {
        try exec("CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator);"
            + "CREATE TRIGGER kept BEFORE DELETE ON message_references BEGIN SELECT RAISE(IGNORE); END;")
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft(subject: "Re: Plan", references: [11]), emlx: Data("x".utf8))
        XCTAssertThrowsError(try writer.rollback(inserted))
        XCTAssertEqual(messageRow(inserted.messageRowId), [["0", "-2", "Re: ", "Plan"]])
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["1"]])
        XCTAssertEqual(emlxFiles().count, 1)
    }

    /// An existing row is reused as the column compares; the header, not the row, carries the caller's spelling.
    func testASubjectRowIsReusedUnderTheCollationOfItsColumn() throws {
        try exec(Self.referencesTable + "DROP TABLE subjects; CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT COLLATE NOCASE UNIQUE);"
            + "INSERT INTO subjects (ROWID, subject) VALUES (500, 'PLAN');")
        let inserted = try DraftStoreWriter(databasePath: databasePath).insert(draft(subject: "Re: Plan", references: [11]), emlx: Data("x".utf8))
        XCTAssertEqual(messageRow(inserted.messageRowId), [["0", "-2", "Re: ", "PLAN"]])
    }

    // spec-example: message-composition / a failed write that leaves its file behind is not called rolled back
    func testAFailedWriteThatLeavesItsFileBehindIsNotReversed() throws {
        try XCTSkipIf(geteuid() == 0, "root may remove the file whatever the directory's permissions")
        struct HookFailure: Error {}
        for permissions in [0o555, 0o000] {   // the file can be seen but not removed; it cannot even be looked at
            let writer = try DraftStoreWriter(databasePath: databasePath)
            var directory = ""
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory) }
            writer.placementHook = { step in
                guard case .filePlaced(let path) = step else { return }
                directory = (path as NSString).deletingLastPathComponent
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: directory)
                throw HookFailure()
            }
            XCTAssertThrowsError(try writer.insert(draft(subject: "Plan", references: []), emlx: Data("x".utf8))) {
                guard case .notReversed(let why)? = $0 as? DraftStoreWriter.WriteError else { return XCTFail("\($0)") }
                XCTAssertTrue(why.contains("HookFailure") && why.contains("message file"), why)
            }
            XCTAssertEqual(rows("SELECT count(*) FROM messages"), [["1"]], "the rows are rolled back")
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory)
            XCTAssertEqual(emlxFiles().count, 1)
            try FileManager.default.removeItem(atPath: directory)
        }
    }

    func testAFileThatIsAlreadyGoneCountsAsRemoved() throws {
        struct HookFailure: Error {}
        let writer = try DraftStoreWriter(databasePath: databasePath)
        writer.placementHook = { step in
            guard case .filePlaced(let path) = step else { return }
            try FileManager.default.removeItem(atPath: path)
            throw HookFailure()
        }
        XCTAssertThrowsError(try writer.insert(draft(subject: "Plan", references: []), emlx: Data("x".utf8))) {
            XCTAssertTrue($0 is HookFailure, "\($0)")
        }
    }

    func testTheReplyPrefixIsSplitByItsBytes() throws {
        try exec(Self.referencesTable)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        for (rest, hash) in [("\u{301}", Int64(1)), ("\u{301}Plan", 2), (" ", 3), ("回覆", 4)] {
            let inserted = try writer.insert(draft(subject: "Re: " + rest, references: [hash]), emlx: Data("x".utf8))
            let row = try XCTUnwrap(messageRow(inserted.messageRowId).first)
            XCTAssertEqual(row[2], "Re: ")
            XCTAssertEqual(Array(row[3].utf8), Array(rest.utf8))
        }
    }
}
