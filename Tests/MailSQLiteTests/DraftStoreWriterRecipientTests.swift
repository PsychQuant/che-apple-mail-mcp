import XCTest
import SQLite3
@testable import MailSQLite

/// #476 — the direct write records To and Cc recipients, named or bare, the way Mail records
/// them: `addresses.comment` holds the decoded display name ('' for none), `recipients.type` is
/// 0 for To and 1 for Cc, and `position` runs on from the To entries into the Cc entries.
///
/// The store is synthetic (never a copy of the real one), so these run without Full Disk
/// Access. Its `addresses` and `recipients` tables carry the UNIQUE constraints of Mail's own
/// store, read from its schema on 2026-12-18; without them the reuse tests would prove nothing.
final class DraftStoreWriterRecipientTests: XCTestCase {

    private static let account = "11111111-2222-4333-8444-555555555555"
    private var root: URL!
    private var originalOverride: String?

    private var databasePath: String { root.appendingPathComponent("Envelope Index").path }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("draft-recipients-\(UUID().uuidString)")
        let mailRoot = root.appendingPathComponent("Mail")
        try FileManager.default.createDirectory(
            at: mailRoot.appendingPathComponent("\(Self.account)/Drafts.mbox/5FCC6F13-2CE3-48B1-907D-686244C0229A/Data"),
            withIntermediateDirectories: true)
        let columns = DraftStoreWriter.verifiedMessageColumns.dropFirst().joined(separator: ", ")
        try exec("""
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, \(columns));
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, total_count INTEGER DEFAULT 0);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                address TEXT COLLATE NOCASE NOT NULL, comment TEXT COLLATE BINARY NOT NULL,
                UNIQUE(address, comment) ON CONFLICT ABORT);
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT UNIQUE);
            CREATE TABLE message_global_data (ROWID INTEGER PRIMARY KEY, message_id, validation_state, model_high_impact, message_id_header);
            CREATE TABLE conversations (conversation_id INTEGER PRIMARY KEY, flags, sync_key);
            CREATE TABLE conversation_id_message_id (conversation_id, message_id, date_sent);
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL,
                type INTEGER, position INTEGER, UNIQUE(message, type, position) ON CONFLICT ABORT);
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
        guard sqlite3_open(databasePath, &db) == SQLITE_OK,
              sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "DraftStoreWriterRecipientTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func rows(_ sql: String) -> [[String]] {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return [] }
        var out: [[String]] = []
        while sqlite3_step(st) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(st)).map {
                sqlite3_column_text(st, $0).map { String(cString: $0) } ?? "NULL"
            })
        }
        return out
    }

    private func draft(_ recipients: [DraftStoreWriter.Recipient]) -> DraftStoreWriter.Draft {
        DraftStoreWriter.Draft(
            mailboxRowId: 1, mailboxURL: "imap://\(Self.account)/Drafts", senderAddressRowId: 1,
            recipients: recipients, subject: "[idd-476-test] \(UUID().uuidString)",
            messageIdHash: 476, messageIdHeader: "<476@example.invalid>", documentUUID: UUID(),
            size: 10, flags: 0, date: Date(timeIntervalSince1970: 1_791_083_098))
    }

    private func recipientRows(_ message: Int64) -> [[String]] {
        rows("""
            SELECT r.type, r.position, a.address, a.comment FROM recipients r
            JOIN addresses a ON a.ROWID = r.address WHERE r.message = \(message) ORDER BY r.position
            """)
    }

    // spec-example: message-composition / rows for two To recipients and one Cc recipient
    func testRowsForTwoToRecipientsAndOneCcRecipient() throws {
        try exec("INSERT INTO addresses (ROWID, address, comment) VALUES (5, 'ann@example.invalid', '')")
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "Ann Lee", kind: .to),
            .init(address: "bob@example.invalid", displayName: "", kind: .to),
            .init(address: "ming@example.invalid", displayName: "王小明", kind: .cc),
        ]), emlx: Data("x".utf8))

        XCTAssertEqual(recipientRows(inserted.messageRowId), [
            ["0", "0", "ann@example.invalid", "Ann Lee"],
            ["0", "1", "bob@example.invalid", ""],
            ["1", "2", "ming@example.invalid", "王小明"],
        ])
        XCTAssertEqual(rows("SELECT ROWID, address, comment FROM addresses WHERE ROWID = 5"),
                       [["5", "ann@example.invalid", ""]], "the bare row is not changed")
        XCTAssertEqual(rows("SELECT count(*) FROM addresses WHERE address = 'ann@example.invalid'"), [["2"]],
                       "one row per address and name, as Mail keeps them")
    }

    // spec-example: message-composition / an address already known under the same name is reused
    func testAnAddressAlreadyKnownUnderTheSameNameIsReused() throws {
        try exec("INSERT INTO addresses (ROWID, address, comment) VALUES (7, 'ann@example.invalid', 'Ann Lee')")
        let before = rows("SELECT count(*) FROM addresses")
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft([
            .init(address: "ANN@example.invalid", displayName: "Ann Lee", kind: .to),
        ]), emlx: Data("x".utf8))

        XCTAssertEqual(rows("SELECT address FROM recipients WHERE message = \(inserted.messageRowId)"), [["7"]])
        XCTAssertEqual(rows("SELECT count(*) FROM addresses"), before, "no addresses row is added")
    }

    func testTheSameAddressUnderAnotherNameGetsItsOwnRow() throws {
        try exec("INSERT INTO addresses (ROWID, address, comment) VALUES (7, 'ann@example.invalid', 'Ann Lee')")
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "Ann L.", kind: .cc),
        ]), emlx: Data("x".utf8))

        XCTAssertEqual(recipientRows(inserted.messageRowId), [["1", "0", "ann@example.invalid", "Ann L."]],
                       "a Cc with no To starts at position 0")
        XCTAssertEqual(rows("SELECT comment FROM addresses WHERE ROWID = 7"), [["Ann Lee"]])
    }

    func testTheToAddressesInitializerStillWritesBareToRows() throws {
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let d = DraftStoreWriter.Draft(
            mailboxRowId: 1, mailboxURL: "imap://\(Self.account)/Drafts", senderAddressRowId: 1,
            toAddresses: ["a@example.invalid", "b@example.invalid"], subject: "s", messageIdHash: 1,
            messageIdHeader: "<1@example.invalid>", documentUUID: UUID(), size: 1, flags: 0, date: Date())
        let inserted = try writer.insert(d, emlx: Data("x".utf8))
        XCTAssertEqual(recipientRows(inserted.messageRowId), [
            ["0", "0", "a@example.invalid", ""],
            ["0", "1", "b@example.invalid", ""],
        ])
    }

    // spec-example: message-composition / a NOCASE comment column refuses a differently cased name
    func testANocaseCommentColumnRefusesADifferentlyCasedName() throws {
        try exec("""
            DROP TABLE addresses;
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                address TEXT COLLATE NOCASE NOT NULL, comment TEXT COLLATE NOCASE NOT NULL,
                UNIQUE(address, comment) ON CONFLICT ABORT);
            INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'me@example.invalid', 'Fixture Sender');
            INSERT INTO addresses (ROWID, address, comment) VALUES (9, 'ann@example.invalid', 'ANN LEE');
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "Ann Lee", kind: .to),
        ]), emlx: Data("x".utf8))) { XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("recipient address row missing")) }
        XCTAssertEqual(rows("SELECT count(*) FROM messages WHERE ROWID > 19999"), [["0"]], "no draft row is left")
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]])
        XCTAssertEqual(rows("SELECT comment FROM addresses WHERE ROWID = 9"), [["ANN LEE"]])
    }

    // spec-example: message-composition / no duplicate address row without a unique key
    func testNoDuplicateAddressRowWithoutAUniqueKey() throws {
        try exec("""
            DROP TABLE addresses;
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, address TEXT NOT NULL, comment TEXT NOT NULL);
            INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'me@example.invalid', 'Fixture Sender');
            INSERT INTO addresses (ROWID, address, comment) VALUES (7, 'ann@example.invalid', 'Ann Lee');
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "Ann Lee", kind: .to),
        ]), emlx: Data("x".utf8))
        XCTAssertEqual(rows("SELECT address FROM recipients WHERE message = \(inserted.messageRowId)"), [["7"]])
        XCTAssertEqual(rows("SELECT count(*) FROM addresses WHERE address = 'ann@example.invalid' AND comment = 'Ann Lee'"), [["1"]])
    }

    // spec-example: message-composition / a REPLACE key on recipients fails the write
    func testAReplaceKeyOnRecipientsFailsTheWrite() throws {
        try exec("""
            DROP TABLE recipients;
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL,
                type INTEGER, position INTEGER, UNIQUE(message, address) ON CONFLICT REPLACE);
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "", kind: .to),
            .init(address: "ann@example.invalid", displayName: "", kind: .cc),
        ]), emlx: Data("x".utf8)))
        XCTAssertEqual(rows("SELECT count(*) FROM messages WHERE ROWID > 19999"), [["0"]])
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]], "the To row was not replaced and left behind")
    }

    // spec-example: message-composition / a failing Cc insert after the To insert leaves nothing
    func testAFailingCcInsertAfterTheToInsertLeavesNothing() throws {
        try exec("""
            CREATE TRIGGER refuse_cc BEFORE INSERT ON recipients
            WHEN NEW.type = 1 AND EXISTS (SELECT 1 FROM recipients WHERE message = NEW.message AND type = 0)
            BEGIN SELECT RAISE(ABORT, 'fixture refuses cc after to'); END;
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        var placed: String?
        writer.placementHook = { step in if case .filePlaced(let path) = step { placed = path } }
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "Ann Lee", kind: .to),
            .init(address: "bob@example.invalid", displayName: "", kind: .cc),
        ]), emlx: Data("x".utf8))) {
            // The trigger raises only after it sees the draft's To row: the To insert came first.
            XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("fixture refuses cc after to"))
        }
        XCTAssertEqual(rows("SELECT count(*) FROM messages WHERE ROWID > 19999"), [["0"]])
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]], "the To row inserted first is rolled back")
        let path = try XCTUnwrap(placed, "the failure came after the file was placed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    // spec-example: message-composition / a trigger that ignores Cc rows fails the write
    func testATriggerThatIgnoresCcRowsFailsTheWrite() throws {
        try exec("""
            CREATE TRIGGER ignore_cc BEFORE INSERT ON recipients WHEN NEW.type = 1
            BEGIN SELECT RAISE(IGNORE); END;
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "", kind: .to),
            .init(address: "bob@example.invalid", displayName: "", kind: .cc),
        ]), emlx: Data("x".utf8))) {
            XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("recipient rows differ from the expected rows"))
        }
        XCTAssertEqual(rows("SELECT count(*) FROM messages WHERE ROWID > 19999"), [["0"]])
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]])
    }

    struct HookFailure: Error, Equatable {}

    func testAFailedWriteLeavesNoNewAddressRow() throws {
        let writer = try DraftStoreWriter(databasePath: databasePath)
        var reachedPlacement = false
        writer.placementHook = { step in
            // `insert` writes the address rows before it places the file, in the same transaction,
            // so failing here undoes an address row that was really inserted.
            guard case .filePlaced = step else { return }
            reachedPlacement = true
            throw HookFailure()
        }
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "new@example.invalid", displayName: "New Person", kind: .to),
        ]), emlx: Data("x".utf8))) { XCTAssertEqual($0 as? HookFailure, HookFailure()) }
        XCTAssertTrue(reachedPlacement, "the failure came after the address insert")
        XCTAssertEqual(rows("SELECT count(*) FROM addresses WHERE address = 'new@example.invalid'"), [["0"]],
                       "the addresses row is inside the transaction that rolled back")
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]])
    }

    // MARK: - #831: the read-back checks value types, the final state and the joined rows

    /// `placed` is the path the placement hook saw; these failures all come after placement, so nil
    /// means that the test did not reach the point it is about (#836).
    private func assertNothingOfTheDraftRemains(_ placed: String?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rows("SELECT count(*) FROM messages WHERE ROWID > 19999"), [["0"]], file: file, line: line)
        XCTAssertEqual(rows("SELECT count(*) FROM recipients"), [["0"]], file: file, line: line)
        XCTAssertEqual(rows("SELECT value FROM properties WHERE key = 'WriteTransactionGeneration'"), [["1"]],
                       "the generation the write counted up is back", file: file, line: line)
        guard let placed else { return XCTFail("the file was never placed", file: file, line: line) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: placed), file: file, line: line)
    }

    /// Writes `recipients` to a store changed by `change`, and expects the read-back to refuse the
    /// result and to leave nothing of the draft, its address rows included.
    private func assertTheReadBackRefuses(_ recipients: [DraftStoreWriter.Recipient], afterStoreChange change: String,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        try exec(change)
        let addresses = "SELECT ROWID, address, comment FROM addresses ORDER BY ROWID"
        let addressesBefore = rows(addresses)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        var placed: String?
        writer.placementHook = { step in if case .filePlaced(let path) = step { placed = path } }
        XCTAssertThrowsError(try writer.insert(draft(recipients), emlx: Data("x".utf8)), file: file, line: line) {
            XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("recipient rows differ from the expected rows"),
                           file: file, line: line)
        }
        assertNothingOfTheDraftRemains(placed, file: file, line: line)
        XCTAssertFalse(addressesBefore.isEmpty, file: file, line: line)
        XCTAssertEqual(rows(addresses), addressesBefore, "the address rows are as before the write", file: file, line: line)
    }

    private let ann = DraftStoreWriter.Recipient(address: "ann@example.invalid", displayName: "Ann Lee", kind: .to)
    private let bobCc = DraftStoreWriter.Recipient(address: "bob@example.invalid", displayName: "", kind: .cc)

    // spec-example: message-composition / a NULL type on the first To row fails the write
    func testANullTypeOnTheFirstToRowFailsTheWrite() throws {
        try exec("""
            CREATE TRIGGER null_type AFTER INSERT ON recipients WHEN NEW.type = 0
            BEGIN UPDATE recipients SET type = NULL WHERE ROWID = NEW.ROWID; END;
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        var placed: String?
        writer.placementHook = { step in if case .filePlaced(let path) = step { placed = path } }
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "", kind: .to),
        ]), emlx: Data("x".utf8))) {
            XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("recipient rows differ from the expected rows"))
        }
        assertNothingOfTheDraftRemains(placed)
    }

    // spec-example: message-composition / a recipient removed by a later insert fails the write
    func testARecipientRemovedByALaterInsertFailsTheWrite() throws {
        try exec("""
            CREATE TRIGGER drop_cc AFTER INSERT ON searchable_messages
            BEGIN DELETE FROM recipients WHERE message = NEW.message AND type = 1; END;
            """)
        let writer = try DraftStoreWriter(databasePath: databasePath)
        var placed: String?
        writer.placementHook = { step in if case .filePlaced(let path) = step { placed = path } }
        XCTAssertThrowsError(try writer.insert(draft([
            .init(address: "ann@example.invalid", displayName: "", kind: .to),
            .init(address: "bob@example.invalid", displayName: "", kind: .cc),
        ]), emlx: Data("x".utf8))) {
            XCTAssertEqual($0 as? DraftStoreWriter.WriteError, .sql("recipient rows differ from the expected rows"))
        }
        assertNothingOfTheDraftRemains(placed)
        XCTAssertEqual(rows("SELECT count(*) FROM searchable_messages"), [["0"]])
    }

    // spec-example: message-composition / a rewritten address row fails the write
    func testARewrittenAddressRowFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: """
            CREATE TRIGGER rename_address AFTER INSERT ON recipients
            BEGIN UPDATE addresses SET comment = 'Someone Else' WHERE ROWID = NEW.address; END;
            """)
    }

    // MARK: - #836: one test for each comparison of the read-back

    /// Without a declared column type SQLite keeps a REAL as it is, and `0.0 = 0` holds: only the type
    /// checks tell such a value from the integer Mail stores.
    private static let recipientsWithoutColumnTypes = """
        DROP TABLE recipients;
        CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL,
            type, position, UNIQUE(message, type, position) ON CONFLICT ABORT);
        """

    private static func afterRecipientInsert(_ statement: String) -> String {
        "CREATE TRIGGER changed AFTER INSERT ON recipients BEGIN \(statement); END;"
    }

    func testATypeThatIsNoIntegerFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: Self.recipientsWithoutColumnTypes
            + Self.afterRecipientInsert("UPDATE recipients SET type = 0.0 WHERE ROWID = NEW.ROWID"))
    }

    func testAPositionThatIsNoIntegerFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: Self.recipientsWithoutColumnTypes
            + Self.afterRecipientInsert("UPDATE recipients SET position = 0.0 WHERE ROWID = NEW.ROWID"))
    }

    func testANullPositionFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange:
            Self.afterRecipientInsert("UPDATE recipients SET position = NULL WHERE ROWID = NEW.ROWID"))
    }

    func testAnotherTypeFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange:
            Self.afterRecipientInsert("UPDATE recipients SET type = 1 WHERE ROWID = NEW.ROWID"))
    }

    func testAnotherPositionFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange:
            Self.afterRecipientInsert("UPDATE recipients SET position = 5 WHERE ROWID = NEW.ROWID"))
    }

    func testAnExtraRecipientRowFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: """
            CREATE TRIGGER extra AFTER INSERT ON recipients WHEN NEW.type = 0
            BEGIN INSERT INTO recipients(message, address, type, position) VALUES (NEW.message, 1, 1, 9); END;
            """)
    }

    func testARewrittenAddressFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange:
            Self.afterRecipientInsert("UPDATE addresses SET address = 'someone@example.invalid' WHERE ROWID = NEW.address"))
    }

    /// The name is compared byte for byte even where the store's own column ignores case.
    func testANameRewrittenOnlyInCaseFailsTheWriteUnderANocaseColumn() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: """
            DROP TABLE addresses;
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT,
                address TEXT COLLATE NOCASE NOT NULL, comment TEXT COLLATE NOCASE NOT NULL,
                UNIQUE(address, comment) ON CONFLICT ABORT);
            INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'me@example.invalid', 'Fixture Sender');
            """ + Self.afterRecipientInsert("UPDATE addresses SET comment = 'ANN LEE' WHERE ROWID = NEW.address"))
    }

    /// Two rows with the same address and name need a store without Mail's unique key. The recipient
    /// must point at the row the write looked up, not only at one that reads the same.
    func testARecipientPointingAtAnotherRowOfTheSamePairFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann], afterStoreChange: """
            DROP TABLE addresses;
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY AUTOINCREMENT, address TEXT NOT NULL, comment TEXT NOT NULL);
            INSERT INTO addresses (ROWID, address, comment) VALUES (1, 'me@example.invalid', 'Fixture Sender'),
                (7, 'ann@example.invalid', 'Ann Lee'), (8, 'ann@example.invalid', 'Ann Lee');
            """ + Self.afterRecipientInsert("UPDATE recipients SET address = 15 - NEW.address WHERE ROWID = NEW.ROWID"))
    }

    /// The `properties` update is the last write of the transaction; a read-back that runs anywhere
    /// before it misses this.
    func testARecipientRemovedByTheLastWriteFailsTheWrite() throws {
        try assertTheReadBackRefuses([ann, bobCc], afterStoreChange: """
            CREATE TRIGGER drop_cc AFTER UPDATE ON properties WHEN NEW.key = 'WriteTransactionGeneration'
            BEGIN DELETE FROM recipients WHERE type = 1; END;
            """)
    }

    /// Only this draft's rows are read: an earlier draft to the same people does not count.
    func testAnEarlierDraftToTheSameRecipientsDoesNotDisturbTheReadBack() throws {
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let first = try writer.insert(draft([ann, bobCc]), emlx: Data("x".utf8))
        let second = try writer.insert(draft([ann, bobCc]), emlx: Data("x".utf8))
        XCTAssertEqual(recipientRows(second.messageRowId), recipientRows(first.messageRowId))
        XCTAssertEqual(recipientRows(second.messageRowId).count, 2)
    }

    // spec-example: message-composition / Cc passed first still gets the later position
    func testCcPassedFirstStillGetsTheLaterPosition() throws {
        let d = draft([
            .init(address: "bob@example.invalid", displayName: "", kind: .cc),
            .init(address: "ann@example.invalid", displayName: "", kind: .to),
        ])
        XCTAssertEqual(d.recipients.map(\.address), ["ann@example.invalid", "bob@example.invalid"])
        let writer = try DraftStoreWriter(databasePath: databasePath)
        let inserted = try writer.insert(d, emlx: Data("x".utf8))
        XCTAssertEqual(recipientRows(inserted.messageRowId), [
            ["0", "0", "ann@example.invalid", ""],
            ["1", "1", "bob@example.invalid", ""],
        ])
    }

    func testTheOrderWithinEachKindIsKept() {
        let d = draft([
            .init(address: "c1@example.invalid", displayName: "", kind: .cc),
            .init(address: "t1@example.invalid", displayName: "", kind: .to),
            .init(address: "c2@example.invalid", displayName: "", kind: .cc),
            .init(address: "t2@example.invalid", displayName: "", kind: .to),
        ])
        XCTAssertEqual(d.recipients.map(\.address),
                       ["t1@example.invalid", "t2@example.invalid", "c1@example.invalid", "c2@example.invalid"])
    }
}
