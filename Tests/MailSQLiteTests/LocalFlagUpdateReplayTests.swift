import Foundation
import SQLite3
import XCTest

/// Replays Mail's own UPDATE triggers on synthetic rows in a disposable database, as
/// `Experiments/Path0Flags/verify.py` does by hand. The table and trigger definitions come
/// from `Tests/Fixtures/mail-v10-flag-schema.json`: the schema of Mail V10's Envelope Index
/// on macOS 27 (definitions only, read from `sqlite_schema`; no mailbox, address or message
/// data). The script stays the way to check another Mail version; this test keeps the
/// recorded observation from going unchecked (#798, #777 round 2).
final class LocalFlagUpdateReplayTests: XCTestCase {
    private struct Schema: Decodable { let tables: [String]; let triggers: [String] }

    private func exec(_ db: OpaquePointer?, _ sql: String, file: StaticString = #filePath, line: UInt = #line) {
        var message: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(db, sql, nil, nil, &message)
        XCTAssertEqual(code, SQLITE_OK, message.map { String(cString: $0) } ?? "", file: file, line: line)
        sqlite3_free(message)
    }

    private func snapshot(_ db: OpaquePointer?) throws -> [Int] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
            SELECT m.read, m.flagged, m.flags, b.unread_count, b.unseen_count,
              (SELECT count(*) FROM local_message_actions), (SELECT count(*) FROM action_messages),
              (SELECT count(*) FROM action_flags), s.read, s.flagged
            FROM messages m JOIN mailboxes b ON b.ROWID = m.mailbox
            JOIN server_messages s ON s.message = m.ROWID AND s.mailbox = b.ROWID WHERE m.ROWID = 42
            """
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        guard sqlite3_step(stmt) == SQLITE_ROW else {
            // A replayed trigger that removed the row is a finding, not a reason to skip.
            throw NSError(domain: "LocalFlagUpdateReplayTests", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "the synthetic row is missing"])
        }
        return (0..<10).map { Int(sqlite3_column_int64(stmt, Int32($0))) }
    }

    // spectra-scenario: verified-imap-mutations / A local update lacks an upload action
    // spectra-scenario: verified-imap-mutations / A local update lacks an upload action / Read bit and count
    func testALocalReadUpdateMovesTheCounterAndQueuesNothing() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/mail-v10-flag-schema.json")
        let schema = try JSONDecoder().decode(Schema.self, from: Data(contentsOf: fixture))
        XCTAssertEqual(schema.tables.count, 8)
        XCTAssertFalse(schema.triggers.isEmpty)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("flag-replay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("synthetic.sqlite").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }

        for table in schema.tables { exec(db, table) }
        // The triggers go in after the rows, so that only the UPDATE under test fires them.
        exec(db, """
            INSERT INTO mailboxes (ROWID, url, total_count, unread_count, unseen_count, unread_count_adjusted_for_duplicates)
              VALUES (1, 'imap://TEST/INBOX', 1, 1, 1, 1);
            INSERT INTO messages (ROWID, global_message_id, subject, mailbox, remote_mailbox, remote_id)
              VALUES (42, 1, 1, 1, 1, 501);
            INSERT INTO server_messages (message, mailbox, remote_id, read, flagged, deleted, replied, draft, forwarded,
                                         redirected, junk_level_set_by_user, junk_level, flag_color)
              VALUES (42, 1, 501, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
            """)
        for trigger in schema.triggers { exec(db, trigger) }
        let baseline = try snapshot(db)
        XCTAssertEqual(baseline, [0, 0, 0, 1, 1, 0, 0, 0, 0, 0], "one unread row, flags 0, nothing queued")

        // The example: the read column and bit 1 both become 1.
        exec(db, "BEGIN IMMEDIATE; UPDATE messages SET read = 1, flags = flags | 1 WHERE ROWID = 42")
        let changed = try snapshot(db)
        XCTAssertEqual(changed[0], 1, "read column")
        XCTAssertEqual(changed[2], 1, "flags")
        XCTAssertEqual(changed[3], 0, "the unread count becomes 0")
        XCTAssertEqual(changed[4], 0, "the unseen count follows it")
        XCTAssertEqual(Array(changed[5...7]), [0, 0, 0], "no action is queued for upload")
        XCTAssertEqual(changed[8], 0, "the server read column stays 0")
        exec(db, "ROLLBACK")
        XCTAssertEqual(try snapshot(db), baseline, "the rollback leaves nothing behind")

        // The other observations the script records.
        for (edit, expected) in [("read = 1", [1, 0, 0, 1]), ("flags = flags | 1", [0, 0, 1, 0]),
                                 ("flagged = 1, flags = flags | 16", [0, 1, 16, 1])] {
            exec(db, "BEGIN IMMEDIATE; UPDATE messages SET \(edit) WHERE ROWID = 42")
            let state = try snapshot(db)
            XCTAssertEqual(Array(state[0...3]), expected, edit)
            XCTAssertEqual(state[3], state[4], "unread and unseen agree: \(edit)")
            XCTAssertEqual(Array(state[5...9]), [0, 0, 0, 0, 0], "no queued work and no server change: \(edit)")
            exec(db, "ROLLBACK")
        }

        // "Including after a reopen": the change is committed, the store closed and opened
        // again, and the same local-only state is read, with nothing queued.
        exec(db, "BEGIN IMMEDIATE; UPDATE messages SET read = 1, flagged = 1, flags = flags | 17 WHERE ROWID = 42; COMMIT")
        sqlite3_close(db)
        db = nil
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        XCTAssertEqual(try snapshot(db), [1, 1, 17, 0, 0, 0, 0, 0, 0, 0], "local state kept; no action queued, server columns unchanged")
        var check: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "PRAGMA integrity_check", -1, &check, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(check), SQLITE_ROW)
        XCTAssertEqual(sqlite3_column_text(check, 0).map { String(cString: $0) }, "ok")
        sqlite3_finalize(check)
        exec(db, "UPDATE messages SET read = 0, flagged = 0, flags = flags & ~17 WHERE ROWID = 42")
        XCTAssertEqual(try snapshot(db), baseline, "reversing the update restores the counters")
    }
}
