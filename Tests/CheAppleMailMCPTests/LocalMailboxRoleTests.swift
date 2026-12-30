import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// Every data source is local to the test. Two accounts have the same draft path,
/// and A has both a literal slash and a hierarchy separator in otherwise identical names.
class LocalMailboxRoleFixture: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("roles-\(UUID().uuidString)")
    let account = "11111111-1111-4111-8111-111111111111"
    let other = "22222222-2222-4222-8222-222222222222"
    var index: String { root.appendingPathComponent("Envelope Index").path }
    var file: URL { root.appendingPathComponent("mailbox-roles.json") }
    let paths = ["drafts": ["Parent", "Drafts"], "junk": ["Spam"], "sent": ["Sent"], "trash": ["Deleted"]]
    var reader: EnvelopeIndexReader!

    override func setUpWithError() throws {
        try super.setUpWithError()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let root = self.root
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try sql("""
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, total_count INTEGER, unread_count INTEGER);
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, mailbox INTEGER, subject INTEGER,
               sender INTEGER, subject_prefix TEXT, date_received INTEGER, deleted INTEGER DEFAULT 0,
               read INTEGER DEFAULT 0, flagged INTEGER DEFAULT 0);
            INSERT INTO mailboxes(ROWID, url) VALUES
                (1,'imap://\(account)/Parent/Drafts'), (2,'imap://\(account)/Parent%2FDrafts'),
                (3,'imap://\(other)/Parent/Drafts'), (4,'imap://\(account)/Spam'),
                (5,'imap://\(account)/Sent'), (6,'imap://\(account)/Deleted'), (7,'local://local/Inbox');
            INSERT INTO subjects VALUES (1,'first'),(2,'other'),(3,'hidden');
            INSERT INTO messages VALUES
                (10,1,1,NULL,'Re: ',100,0,0,0), (11,1,3,NULL,'',110,1,0,0),
                (20,2,2,NULL,'',90,0,0,0), (30,3,2,NULL,'',80,0,0,0),
                (40,4,3,NULL,'',130,0,0,0), (50,5,3,NULL,'',140,0,0,0),
                (60,6,3,NULL,'',150,0,0,0), (70,7,2,NULL,'',70,0,0,0);
            """)
        reader = try EnvelopeIndexReader(databasePath: index, accountMapping: [account: "a@example.invalid"])
    }

    func sql(_ script: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(index, &db) == SQLITE_OK, sqlite3_exec(db, script, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "LocalMailboxRoleFixture", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    func configure(_ accounts: [String: [String: [String]]]) throws {
        try JSONSerialization.data(withJSONObject: ["version": 1, "accounts": accounts]).write(to: file)
    }
}

final class LocalMailboxRoleTests: LocalMailboxRoleFixture {
    private func roles(_ access: MailAccessPolicy = .never) -> LocalMailboxRoles {
        LocalMailboxRoles(directory: root, reader: reader, appAccess: access)
    }

    // spectra-scenario: local-mail-readers / Local drafts with explicit roles
    // spectra-scenario: local-mail-readers / Local drafts with explicit roles / Nested Drafts folder
    func testConfiguredDraftsHaveOneExactAccountAndComponentPath() async throws {
        try configure([account: paths])
        await MailController.shared.setTestSeams(scriptRunner: { _ in
            XCTFail("unexpected script")
            throw MailError.operationFailed("test script")
        }, refusal: nil, scriptListRunner: { _ in
            XCTFail("unexpected list script")
            throw MailError.operationFailed("test script")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        let server = try await CheAppleMailMCPServer(databasePath: index, initialSync: false,
            classificationDirectory: root, accountMapping: [account: "a@example.invalid"], appAccess: .never)
        let args: [String: Value] = ["account_id": .string(account), "account_name": .string("a@example.invalid")]
        let raw = try await server.executeToolCall(name: "list_drafts", arguments: args)
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["10"])
        XCTAssertEqual(rows.first?["subject"] as? String, "Re: first")
        XCTAssertEqual(rows.first?["source"] as? String, "configured")
        XCTAssertTrue(rows.first?["is_draft"] is NSNull, "this index has no draft evidence: unknown, and said so")
        let result = try await server.executeToolCall(name: "get_special_mailboxes", arguments: args)
        let box = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(box["drafts_path"] as? String, "Parent/Drafts")
        XCTAssertEqual(box["drafts"] as? String, "Drafts")
        XCTAssertEqual(box["source"] as? String, "configured")
    }

    /// #786: a mailbox configured as drafts can hold other mail. Each row says whether it is a
    /// draft; none is left out, because a synced draft can carry no evidence of being one.
    // spec-example: local-mail-readers / Configured drafts mailbox with other mail
    func testEachConfiguredRowSaysWhetherItIsADraft() throws {
        try sql("""
            ALTER TABLE messages ADD COLUMN type INTEGER;
            ALTER TABLE messages ADD COLUMN flags INTEGER;
            ALTER TABLE messages ADD COLUMN global_message_id INTEGER;
            INSERT INTO mailboxes(ROWID,url) VALUES (15,'imap://\(account)/All%20Mail');
            INSERT INTO messages(ROWID,mailbox,subject,date_received,type,flags,global_message_id) VALUES
                (80,15,1,103,5,0,80), (81,15,2,102,0,0,81), (82,15,1,101,NULL,0,82);
            """)
        reader = try EnvelopeIndexReader(databasePath: index, accountMapping: [account: "a@example.invalid"])
        try configure([account: ["drafts": ["All Mail"]]])
        let rows = try XCTUnwrap(try roles().listDrafts(accountId: account))
        XCTAssertEqual(rows.map { $0["id"] as? String }, ["80", "81", "82"])
        XCTAssertEqual(rows.map { $0["source"] as? String }, ["configured", "configured", "configured"])
        XCTAssertEqual(rows[0]["is_draft"] as? Bool, true)
        XCTAssertEqual(rows[1]["is_draft"] as? Bool, false)
        XCTAssertTrue(rows[2]["is_draft"] is NSNull, "unknown is listed and marked, not hidden")
    }

    func testPathsAreComparedComponentByComponentAndNeverByLeafOrFuzzyName() throws {
        try configure([account: ["drafts": ["Parent/Drafts"]]])
        let fields = try XCTUnwrap(roles().getSpecialMailboxes(accountId: account))
        XCTAssertEqual(fields["drafts_path_components"] as? [String], ["Parent/Drafts"])
        XCTAssertNil(fields["drafts_path"], "a literal slash has no unambiguous joined path")
        XCTAssertEqual(try roles().listDrafts(accountId: account)?.first?["id"] as? String, "20")
        for path in [["Drafts"], ["parent", "Drafts"], ["Parent", "Drafts "]] {
            try configure([account: ["drafts": path]])
            XCTAssertThrowsError(try roles().listDrafts(accountId: account))
            XCTAssertThrowsError(try roles(.auto).getSpecialMailboxes(accountId: account))
        }
        try configure([account: paths])
        try sql("INSERT INTO mailboxes(ROWID,url) VALUES (11, 'imap://\(account)/Parent/%44rafts')")
        XCTAssertThrowsError(try roles().getSpecialMailboxes(accountId: account))
        XCTAssertThrowsError(try roles().listDrafts(accountId: account))
    }

    /// A `local` mailbox carrying the account's id is not the account's role mailbox, and two
    /// roles may name paths that differ only in Unicode spelling.
    func testALocalRowIsNotARoleAndSpellingsAreDistinctPaths() throws {
        try sql("DELETE FROM mailboxes WHERE ROWID=4; INSERT INTO mailboxes(ROWID,url) VALUES (12,'local://\(account)/Spam')")
        try configure([account: paths])
        XCTAssertThrowsError(try roles().getSpecialMailboxes(accountId: account)) {
            XCTAssertTrue($0.localizedDescription.contains("MAILBOX_ROLE_UNRESOLVED"), "\($0)")
        }
        try sql("INSERT INTO mailboxes(ROWID,url) VALUES (13,'imap://\(account)/Caf%C3%A9'), (14,'imap://\(account)/Cafe%CC%81')")
        try configure([account: ["junk": ["Caf\u{E9}"], "trash": ["Cafe\u{301}"]]])
        let fields = try XCTUnwrap(roles().getSpecialMailboxes(accountId: account))
        XCTAssertNotNil(fields["junk"]); XCTAssertNotNil(fields["trash"])
    }

    /// The flat path is left out when a component holds a slash by bytes (also before a
    /// combining mark) or a control character; the components are always given.
    func testTheFlatPathIsLeftOutForASlashByBytesOrAControlCharacter() throws {
        for (url, component) in [("Parent%2F%CC%81Drafts", "Parent/\u{301}Drafts"), ("Work%0ADrafts", "Work\nDrafts")] {
            try sql("DELETE FROM mailboxes WHERE ROWID = 20; INSERT INTO mailboxes(ROWID,url) VALUES (20,'imap://\(account)/\(url)')")
            try configure([account: ["drafts": [component]]])
            let fields = try XCTUnwrap(roles().getSpecialMailboxes(accountId: account))
            XCTAssertEqual(fields["drafts_path_components"] as? [String], [component], url)
            XCTAssertNil(fields["drafts_path"], url)
        }
    }

    func testNoImplicitRoleAndFallbackOnlyWhenNothingWasConfigured() throws {
        XCTAssertNil(try roles(.auto).getSpecialMailboxes(accountId: nil))
        XCTAssertNil(try roles(.auto).listDrafts(accountId: account))
        XCTAssertThrowsError(try roles().listDrafts(accountId: account)) { error in
            XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"))
        }
        try configure([account: ["junk": ["Spam"]]])
        XCTAssertNil(try roles(.auto).listDrafts(accountId: account))
        XCTAssertThrowsError(try roles().listDrafts(accountId: account))
        XCTAssertThrowsError(try roles().getSpecialMailboxes(accountId: other))
        XCTAssertThrowsError(try roles().getSpecialMailboxes(accountId: nil))
        let noIndex = LocalMailboxRoles(directory: root, reader: nil, appAccess: .never)
        XCTAssertThrowsError(try noIndex.getSpecialMailboxes(accountId: account))
    }

    func testRejectsAmbiguousMapWithoutReadingFromAnotherPath() throws {
        for json in [
            #"{"version":true,"accounts":{}}"#,
            #"{"version":2,"accounts":{}}"#,
            #"{"version":1,"accounts":{"bad":{"junk":["Spam"]}}}"#,
            #"{"version":1,"accounts":{"\#(account)":{"drafts":[]}}}"#,
            #"{"version":1,"accounts":{"\#(account)":{"drafts":[""]}}}"#,
            #"{"version":1,"accounts":{"\#(account)":{"drafts":["Drafts"],"\u0064rafts":["Other"]}}}"#,
            #"{"version":1,"accounts":{"\#(account)":{"other":["Spam"]}}}"#,
            #"{"version":1,"accounts":{"\#(account)":{"junk":["Spam"],"trash":["Spam"]}}}"#
        ] {
            try Data(json.utf8).write(to: file)
            XCTAssertThrowsError(try roles(.auto).getSpecialMailboxes(accountId: account), json)
        }
        try configure([account: paths])
        let otherFile = root.appendingPathComponent("some-other-file")
        try FileManager.default.moveItem(at: file, to: otherFile)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: otherFile)
        XCTAssertThrowsError(try roles(.auto).listDrafts(accountId: account))
    }

    func testRoleMapDoesNotFollowALinkInTheStateDirectory() throws {
        let folder = root.appendingPathComponent("state/.mail")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try configure([account: paths])
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("mailbox-roles.json"))
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder.deletingLastPathComponent())
        let roles = LocalMailboxRoles(directory: alias.appendingPathComponent(".mail"), reader: reader, appAccess: .never)
        XCTAssertThrowsError(try roles.listDrafts(accountId: account))
    }
}
