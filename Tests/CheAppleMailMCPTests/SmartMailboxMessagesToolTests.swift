import Foundation
import MCP
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// add-smart-mailboxes (#763) task 2.3: `list_smart_mailbox_messages` end to end through
/// `executeToolCall`, over a synthetic `MailData` store and a synthetic Envelope Index. Mail
/// is replaced by the script seams: the special-mailbox name lookup (list runner), the native
/// path proof and the GUI evaluation script (script runner, told apart by their text). Every
/// test counts each kind, so "no Apple Event" and "no GUI script" are asserted, not assumed.
final class SmartMailboxMessagesToolTests: XCTestCase {

    // MARK: - Seams

    private final class Mail: @unchecked Sendable {
        private let lock = NSLock()
        private var _names = 0, _proofs = 0, _accounts = 0, _gui: [String] = [], _other: [String] = []
        private var _nameScripts: [String] = []
        /// The GUI script's reply; nil makes the GUI script throw.
        var guiReply: String?
        var proofFails = false
        var proofMatches = true
        var namesFail = false
        /// Mail's account list (the `list_accounts` wire format); nil makes the read throw.
        var accountsReply: String? = "Alice\u{1F}alice@example.com\u{1F}UUID-A\u{1F}alice@example.com\u{1F}true"
        /// The GUI script blocks this long before answering (for the timeout test).
        var guiDelay: TimeInterval = 0
        var namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "Junk", "INBOX"]

        var names: Int { lock.lock(); defer { lock.unlock() }; return _names }
        var nameScripts: [String] { lock.lock(); defer { lock.unlock() }; return _nameScripts }
        var accounts: Int { lock.lock(); defer { lock.unlock() }; return _accounts }
        var proofs: Int { lock.lock(); defer { lock.unlock() }; return _proofs }
        var gui: [String] { lock.lock(); defer { lock.unlock() }; return _gui }
        var other: [String] { lock.lock(); defer { lock.unlock() }; return _other }

        func list(_ script: String) throws -> [String] {
            lock.lock(); _names += 1; _nameScripts.append(script); lock.unlock()
            if namesFail { throw MailError.operationFailed("names stand-in failed") }
            return namesReply
        }

        func run(_ script: String) throws -> String {
            if script.contains("repeat with acc in accounts") {
                lock.lock(); _accounts += 1; lock.unlock()
                guard let accountsReply else { throw MailError.operationFailed("accounts stand-in failed") }
                return accountsReply
            }
            if script.contains("proofRows") {
                lock.lock(); _proofs += 1; lock.unlock()
                if proofFails { throw MailError.operationFailed("proof stand-in failed") }
                let count = script.components(separatedBy: "forKey:\"index\"").count - 1
                let results = (0..<count).map { "{\"index\":\($0),\"available\":true,\"matches\":\(self.proofMatches)}" }
                return "{\"version\":1,\"count\":\(count),\"results\":[\(results.joined(separator: ","))]}"
            }
            if script.contains(SmartMailboxScriptBuilder.sidebarOutlineIdentifier) {
                lock.lock(); _gui.append(script); lock.unlock()
                if guiDelay > 0 { Thread.sleep(forTimeInterval: guiDelay) }
                guard let guiReply else { throw MailError.operationFailed("GUI stand-in failed") }
                return guiReply
            }
            lock.lock(); _other.append(script); lock.unlock()
            throw MailError.operationFailed("unexpected script")
        }
    }

    private func installMail(accessibility: Bool = true, scriptTimeout: TimeInterval? = nil) async -> Mail {
        let mail = Mail()
        await MailController.shared.setTestSeams(
            scriptRunner: { try mail.run($0) },
            refusal: { accessibility ? nil : .accessibilityNotGranted },
            scriptTimeout: scriptTimeout,
            scriptListRunner: { try mail.list($0) },
            automationGranted: true)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        return mail
    }

    // MARK: - Fixtures

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("smart763msg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// Mailboxes 1 INBOX, 2 Junk, 3 Trash, 4 Sent of UUID-A; 5 INBOX of UUID-R, an account
    /// Mail no longer lists; 6 Outbox of the On My Mac store (`local://UUID-L`). Messages:
    /// 10 alice/inbox, 11 alice/trash, 12 alice/junk, 13 alice/sent, 14 bob/inbox,
    /// 15 alice/inbox (older), 16 alice in UUID-R's inbox, 17 alice in the local Outbox (oldest).
    private func writeIndex(at path: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw NSError(domain: "fixture", code: 1) }
        let sql = """
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT COLLATE RTRIM NOT NULL);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT COLLATE NOCASE NOT NULL,
                                    comment TEXT COLLATE BINARY NOT NULL);
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT NOT NULL, total_count INTEGER DEFAULT 0,
                                    unread_count INTEGER DEFAULT 0);
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, sender INTEGER, subject_prefix TEXT,
                                   subject INTEGER NOT NULL, date_received INTEGER, mailbox INTEGER NOT NULL,
                                   read INTEGER NOT NULL DEFAULT 0, flagged INTEGER NOT NULL DEFAULT 0,
                                   deleted INTEGER NOT NULL DEFAULT 0, date_last_viewed INTEGER);
            CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL,
                                     type INTEGER, position INTEGER);
            CREATE TABLE attachments (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, attachment_id TEXT, name TEXT);
            INSERT INTO mailboxes (ROWID, url) VALUES (1, 'imap://UUID-A/INBOX'), (2, 'imap://UUID-A/Junk'),
                                                      (3, 'imap://UUID-A/Trash'), (4, 'imap://UUID-A/Sent'),
                                                      (5, 'imap://UUID-R/INBOX'), (6, 'local://UUID-L/Outbox');
            INSERT INTO addresses VALUES (1, 'alice@example.com', 'Alice Smith'), (2, 'bob@test.org', '');
            INSERT INTO subjects VALUES (10, 's10'), (11, 's11'), (12, 's12'), (13, 's13'), (14, 's14'), (15, 's15'),
                                        (16, 's16'), (17, 's17');
            INSERT INTO messages (ROWID, sender, subject, date_received, mailbox) VALUES
                (10, 1, 10, 1795000000, 1), (11, 1, 11, 1795000000, 3), (12, 1, 12, 1795000000, 2),
                (13, 1, 13, 1795000000, 4), (14, 2, 14, 1795000000, 1), (15, 1, 15, 1794000000, 1),
                (16, 1, 16, 1793500000, 5), (17, 1, 17, 1793000000, 6);
            """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "fixture", code: 2, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
        }
    }

    private func mailbox(_ id: String, _ name: String, criteria: [[String: Any]],
                         excludeTrash: Bool = true, excludeSent: Bool = true) -> [String: Any] {
        var outer: [Any] = [["Header": "NotInJunkMailbox"]]
        if excludeTrash { outer.append(["Header": "NotInTrashMailbox"]) }
        if excludeSent { outer.append(["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3]) }
        outer.append(["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                      "Criteria": criteria] as [String: Any])
        return ["MailboxID": id, "MailboxName": name, "MailboxAllCriteriaMustBeSatisfied": true, "MailboxCriteria": outer]
    }

    private let fromAlice: [String: Any] = ["Header": "from", "Expression": "alice"]
    private let bodyHello: [String: Any] = ["Header": "Body", "Expression": "hello"]

    private func makeServer(_ mailboxes: [[String: Any]], sectionTitles: Set<String> = ["Smart Mailboxes"]) async throws -> CheAppleMailMCPServer {
        let root = try makeRoot()
        let mailData = root.appendingPathComponent("MailData", isDirectory: true)
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: mailboxes, format: .binary, options: 0)
            .write(to: mailData.appendingPathComponent("SyncedSmartMailboxes.plist"))
        let index = root.appendingPathComponent("Envelope Index").path
        try writeIndex(at: index)
        return try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: ["UUID-A": "Alice"], smartMailboxDirectory: mailData.path,
            smartMailboxSectionTitles: { sectionTitles })
    }

    private func call(_ server: CheAppleMailMCPServer, _ arguments: [String: Value]) async throws -> [String: Any] {
        let text = try await server.executeToolCall(name: "list_smart_mailbox_messages", arguments: arguments)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
    }

    private func callError(_ server: CheAppleMailMCPServer, _ arguments: [String: Value],
                           file: StaticString = #filePath, line: UInt = #line) async -> String {
        do {
            let text = try await server.executeToolCall(name: "list_smart_mailbox_messages", arguments: arguments)
            XCTFail("expected an error, got \(text)", file: file, line: line)
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    private func canonical(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    /// A GUI reply in the script's output shape.
    private func guiReply(status: String = "ok", message: String = "", number: Int = 0,
                          title: String = "Body hello – 2 messages", visible: Int = 2,
                          rows: [[String: Any]]? = nil, selectionRestored: Bool = true,
                          uiRestored: Bool = true) throws -> String {
        let defaultRows: [[String: Any]] = [
            ["id": "101", "subject": "Hello", "sender": "Alice <alice@example.com>", "date_received": 1795000000.5,
             "mailbox": "INBOX", "account": "Alice"],
            ["id": "102", "subject": "", "sender": "", "date_received": NSNull(), "mailbox": "", "account": ""],
        ]
        let payload: [String: Any] = [
            "version": 1, "status": status, "message": message, "error_number": number, "title": title,
            "visible_count": visible, "messages": rows ?? (status == "ok" ? defaultRows : []),
            "selection_restored": selectionRestored, "ui_restored": uiRestored,
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }

    // MARK: - Lookup and arguments

    func testAnUnknownIdFailsBeforeAnyScript() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("NOPE")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_NOT_FOUND"), message)
        XCTAssertEqual(mail.names + mail.proofs + mail.gui.count + mail.other.count, 0)
    }

    func testADuplicateNameOnTheMailPathFailsBeforeAnyScript() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Same", criteria: [bodyHello]),
                                           mailbox("B", "Same", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_NAME_AMBIGUOUS"), message)
        XCTAssertEqual(mail.names + mail.proofs + mail.gui.count + mail.other.count, 0)
    }

    func testADuplicateNameDoesNotBlockTheSQLitePath() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Same", criteria: [fromAlice]),
                                           mailbox("B", "Same", criteria: [bodyHello])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual(mail.gui.count, 0)
    }

    func testLimitOutsideOneToFiveHundredOrNotAnIntegerIsRefused() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        for bad: Value in [.int(0), .int(501), .int(-1), .double(2.5), .string("5"), .bool(true), .null] {
            let message = await callError(server, ["id": .string("A"), "limit": bad])
            XCTAssertTrue(message.hasPrefix("Invalid parameter: limit"), "\(bad): \(message)")
        }
        let missing = await callError(server, [:])
        XCTAssertTrue(missing.hasPrefix("Invalid parameter: id"), missing)
        XCTAssertEqual(mail.names + mail.proofs + mail.gui.count + mail.other.count, 0)
    }

    // MARK: - SQLite path

    func testATranslatableMailboxWithResolvedExclusionsIsEvaluatedInSQLite() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        // Trash (11), junk (12) and sent (13) are excluded; bob (14) does not match; UUID-R's
        // inbox (16) is excluded because Mail no longer has that account; the local Outbox (17) stays.
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["10", "15", "17"])
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual(result["truncated"] as? Bool, false)
        XCTAssertNil(result["evaluation_reason"])
        XCTAssertEqual(mail.accounts, 1, "one read of Mail's account list")
        XCTAssertEqual(mail.names, 1, "one special-mailbox name lookup: UUID-A only, not UUID-R or the local store")
        XCTAssertTrue(mail.nameScripts.allSatisfy { $0.contains("UUID-A") && !$0.contains("UUID-R") && !$0.contains("UUID-L") })
        XCTAssertEqual(mail.proofs, 1, "one native path proof for the one account")
        XCTAssertEqual(mail.gui.count, 0)

        let limited = try await call(server, ["id": .string("A"), "limit": .int(1)])
        XCTAssertEqual((limited["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["10"])
        XCTAssertEqual(limited["truncated"] as? Bool, true)
    }

    func testOnlyTheNeededRolesAreProved() async throws {
        let mail = await installMail()
        // Trash and sent both included: only junk must be confirmed.
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice],
                                                   excludeTrash: false, excludeSent: false)])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["13", "11", "10", "15", "17"], "same date: newest ROWID first")
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual(mail.proofs, 1)
    }

    // MARK: - Mail path

    // spec-example: smart-mailboxes / Entire-message criterion falls back to Mail
    func testEntireMessageGoesToMailWithoutAnySpecialMailboxAppleEvent() async throws {
        let mail = await installMail()
        mail.guiReply = try guiReply(selectionRestored: false)
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])
        let result = try await call(server, ["id": .string("A"), "limit": .int(1)])

        let expected: [String: Any] = [
            "evaluation": "mail",
            "evaluation_reason": "untranslatable criterion: entire_message (the Envelope Index has no message text)",
            "truncated": true,
            "count_crosscheck": "passed",
            "selection_restored": false,
            "messages": [["id": "101", "subject": "Hello", "sender": "Alice <alice@example.com>",
                          "date_received": "2026-11-18T11:06:40Z", "mailbox": "INBOX", "account_name": "Alice"]],
        ]
        XCTAssertEqual(try canonical(result), try canonical(expected))
        XCTAssertEqual(mail.names, 0)
        XCTAssertEqual(mail.proofs, 0)
        XCTAssertEqual(mail.gui.count, 1)
        let script = try XCTUnwrap(mail.gui.first)
        XCTAssertTrue(script.contains("property targetName : \"Body hello\""), script)
        XCTAssertTrue(script.contains("property sectionTitles : {\"Smart Mailboxes\"}"), script)
        XCTAssertTrue(script.contains("property fetchLimit : 2"), script)
    }

    func testAFailedSpecialMailboxProofSendsTheCallToMailWithTheReason() async throws {
        let mail = await installMail()
        mail.proofFails = true
        mail.guiReply = try guiReply(title: "From alice – 2 messages")
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation"] as? String, "mail")
        let reason = try XCTUnwrap(result["evaluation_reason"] as? String)
        XCTAssertTrue(reason.hasPrefix("special mailboxes unresolved: account UUID-A: "), reason)
        XCTAssertTrue(reason.contains("proof stand-in failed"), reason)
        XCTAssertEqual(mail.gui.count, 1)
        XCTAssertNil(result["selection_restored"])
        XCTAssertNil(result["ui_restored"])
    }

    /// Relaxation (a): Mail names no junk mailbox for the account, so there is no such mailbox
    /// and nothing to exclude for that role; the junk-named index row 2 is an ordinary mailbox.
    func testAnAccountWithoutANeededRoleHasNothingToExcludeForIt() async throws {
        let mail = await installMail()
        mail.namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "", "INBOX"]  // no junk
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["12", "10", "15", "17"])
        XCTAssertEqual(mail.proofs, 1, "trash and sent are still proved")
        XCTAssertEqual(mail.gui.count, 0)
    }

    /// Relaxation (b): Mail names a junk mailbox the Envelope Index has no row for, so the index
    /// holds no messages there and there is nothing to exclude.
    func testANamedRoleWithNoIndexMailboxHasNothingToExclude() async throws {
        let mail = await installMail()
        mail.namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "Spam", "INBOX"]
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["12", "10", "15", "17"])
    }

    func testACandidateMailDoesNotConfirmIsUnresolved() async throws {
        let mail = await installMail()
        mail.proofMatches = false
        mail.guiReply = try guiReply(title: "From alice – 2 messages")
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation"] as? String, "mail")
        XCTAssertEqual(result["evaluation_reason"] as? String,
                       "special mailboxes unresolved: account UUID-A: Mail did not confirm exactly one sent mailbox path")
    }

    func testAFailedNameLookupIsUnresolved() async throws {
        let mail = await installMail()
        mail.namesFail = true
        mail.guiReply = try guiReply(title: "From alice – 2 messages")
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation_reason"] as? String,
                       "special mailboxes unresolved: account UUID-A: special mailbox names unavailable: names stand-in failed")
        XCTAssertEqual(mail.proofs, 0)
    }

    func testAFailedOrEmptyAccountListIsUnresolved() async throws {
        let mail = await installMail()
        mail.guiReply = try guiReply(title: "From alice – 2 messages")
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])

        mail.accountsReply = nil
        var result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation_reason"] as? String,
                       "special mailboxes unresolved: Mail's account list could not be read: accounts stand-in failed")

        // An empty list would turn every account into one Mail no longer has and exclude
        // everything, so it is not trusted.
        mail.accountsReply = ""
        result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["evaluation_reason"] as? String,
                       "special mailboxes unresolved: Mail's account list is empty")
        XCTAssertEqual(mail.names, 0)
    }

    func testMissingAccessibilityOnTheMailPathRunsNoGUIScript() async throws {
        let mail = await installMail(accessibility: false)
        mail.guiReply = try guiReply()
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("ACCESSIBILITY_REQUIRED"), message)
        XCTAssertEqual(mail.names + mail.proofs + mail.gui.count + mail.other.count, 0)
    }

    func testMalformedGUIOutputIsAnError() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])
        for reply in ["not json", "{\"version\":1}", try guiReply(visible: 5)] {
            mail.guiReply = reply
            let message = await callError(server, ["id": .string("A")])
            XCTAssertTrue(message.contains("malformed"), "\(reply): \(message)")
        }
    }

    func testAScriptFailureCarriesItsCodeAndTheRestoreFlags() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])

        mail.guiReply = try guiReply(status: "error", message: "UI_NOT_FOUND: the smart mailbox row in the sidebar (0 rows)",
                                     number: -2700, uiRestored: false)
        var message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("UI_NOT_FOUND: the smart mailbox row"), message)
        XCTAssertTrue(message.contains("ui_restored: false"), message)

        mail.guiReply = try guiReply(status: "error", message: "MAIL_NOT_FRONTMOST: Mail did not come to the front", number: -2700)
        message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("MAIL_NOT_FRONTMOST"), message)
        XCTAssertFalse(message.contains("restored"), message)

        mail.guiReply = try guiReply(status: "error", message: "System Events got an error: not allowed assistive access.",
                                     number: -25211)
        message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("ACCESSIBILITY_REQUIRED"), message)

        // -1719 is the generic invalid-index error (a missing element), not a TCC denial.
        mail.guiReply = try guiReply(status: "error", message: "System Events got an error: Can’t get row 9.",
                                     number: -1719, selectionRestored: false)
        message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("AppleScript error (-1719): smart mailbox evaluation in Mail failed"), message)
        XCTAssertTrue(message.contains("selection_restored: false"), message)

        // -1743 (Automation denied) keeps the Automation guidance scriptFailed renders.
        mail.guiReply = try guiReply(status: "error", message: "Not authorized to send Apple events to Mail.", number: -1743)
        message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("AppleScript error (-1743)"), message)
        XCTAssertTrue(message.contains(AutomationHelp.guidance), message)
    }

    func testATimeoutSaysTheWindowMayNotHaveBeenRestored() async throws {
        let mail = await installMail(scriptTimeout: 0.3)
        mail.guiReply = try guiReply()
        mail.guiDelay = 1.5
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("The smart mailbox evaluation in Mail did not return within"), message)
        XCTAssertTrue(message.contains("no messages were returned"), message)
        XCTAssertTrue(message.contains("may be left as they are"), message)
        XCTAssertFalse(message.contains("sending"), message)
    }

    func testTheTitleCountMustAgreeWithTheVisibleMessages() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [bodyHello])])

        mail.guiReply = try guiReply(title: "Body hello – 3 messages", selectionRestored: false)
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("UI_MISMATCH"), message)
        XCTAssertTrue(message.contains("selection_restored: false"), message)

        mail.guiReply = try guiReply(title: "Body hello")
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual(result["count_crosscheck"] as? String, "unavailable")
        XCTAssertEqual(result["truncated"] as? Bool, false)
    }

    // MARK: - Pure pieces

    func testTitleCountParsing() {
        let parse = SmartMailboxMailEvaluation.titleCount
        XCTAssertEqual(parse("Work – 12 封郵件", "Work"), 12)
        XCTAssertEqual(parse("Work – 1,234 messages", "Work"), 1234)
        XCTAssertEqual(parse("Work – 1\u{202F}234 messages", "Work"), 1234)
        XCTAssertEqual(parse("Q4-2026 – 7 messages", "Q4-2026"), 7, "digits in the name are not the count")
        XCTAssertNil(parse("Work", "Work"))
        XCTAssertNil(parse("Work – no messages", "Work"))
        XCTAssertNil(parse("Other – 3 messages", "Work"))
    }

    func testTheToolIsRegisteredReadOnlyInTheReadMailTier() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "list_smart_mailbox_messages" })
        XCTAssertEqual(ToolAccess.of("list_smart_mailbox_messages"), .readMail)
        XCTAssertEqual(tool.annotations.readOnlyHint, true)
        let description = tool.description ?? ""
        for needle in ["evaluation", "Accessibility", "front", "viewer window", "restores", "SQLite"] {
            XCTAssertTrue(description.contains(needle), "description lacks \(needle): \(description)")
        }
    }

    // MARK: - Without the Server

    private struct StandIn: SmartMailboxMailControl {
        let mail: Mail
        func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any] {
            _ = try mail.list("names"); return [:]
        }
        func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof {
            _ = try mail.run("proofRows"); throw MailError.operationFailed("unreachable")
        }
        func smartMailboxAccessibilityTrusted() async -> Bool { true }
        func listAccounts() async throws -> [[String: Any]] { _ = try mail.run("repeat with acc in accounts"); return [] }
        func runSmartMailboxGuiScript(_ script: String) async throws -> String { try mail.run(script) }
    }

    func testWithoutAnEnvelopeIndexATranslatableMailboxGoesToMail() async throws {
        let mail = Mail()
        mail.guiReply = try guiReply(title: "From alice – 2 messages")
        let root = try makeRoot()
        try PropertyListSerialization.data(fromPropertyList: [mailbox("A", "From alice", criteria: [fromAlice])],
                                           format: .binary, options: 0)
            .write(to: root.appendingPathComponent("SyncedSmartMailboxes.plist"))
        let tool = SmartMailboxMessages(store: SmartMailboxStore(directory: root.path), reader: nil,
                                        control: StandIn(mail: mail), sectionTitles: { ["Smart Mailboxes"] })
        let result = try await tool.run(id: "A", limit: 50)
        XCTAssertEqual(result["evaluation"] as? String, "mail")
        XCTAssertEqual(result["evaluation_reason"] as? String,
                       "special mailboxes unresolved: the Envelope Index is not available (Full Disk Access)")
        XCTAssertEqual(mail.names + mail.proofs, 0, "no special-mailbox Apple Event without an index")
        XCTAssertEqual(mail.gui.count, 1)
    }

    func testAProofMustConfirmExactlyOneCandidatePerRole() {
        let candidates = [
            SpecialMailboxPathCandidate(key: "junk", leaf: "Junk", path: "Junk", components: ["Junk"]),
            SpecialMailboxPathCandidate(key: "junk", leaf: "Junk", path: "Old/Junk", components: ["Old", "Junk"]),
            SpecialMailboxPathCandidate(key: "trash", leaf: "Trash", path: "Trash", components: ["Trash"]),
        ]
        func proof(_ matches: [Bool]) -> SpecialMailboxPathProof {
            SpecialMailboxPathProof(version: 1, count: matches.count, results: matches.enumerated().map {
                .init(index: $0.offset, available: true, matches: $0.element)
            })
        }
        let ok = SmartMailboxMessages.confirmedRowComponents(roles: ["trash", "junk"], candidates: candidates,
                                                             proof: proof([false, true, true]))
        XCTAssertEqual(try? ok.get(), ["junk": ["Old", "Junk"], "trash": ["Trash"]])
        for matches in [[true, true, true], [false, false, true], [false, true, false]] {
            let result = SmartMailboxMessages.confirmedRowComponents(roles: ["trash", "junk"], candidates: candidates,
                                                                     proof: proof(matches))
            XCTAssertNil(try? result.get(), "\(matches)")
        }
        XCTAssertEqual(SmartMailboxMessages.neededRoles(for: SmartMailbox.testMailbox(includeTrash: false, includeSent: false)),
                       ["sent", "trash", "junk"])
        XCTAssertEqual(SmartMailboxMessages.neededRoles(for: SmartMailbox.testMailbox(includeTrash: true, includeSent: true)),
                       ["junk"])
    }
}

private extension SmartMailbox {
    static func testMailbox(includeTrash: Bool, includeSent: Bool) -> SmartMailbox {
        SmartMailbox(id: "T", name: "T", match: .all, includeSent: includeSent, includeTrash: includeTrash,
                     criteria: [], editable: true)
    }
}
