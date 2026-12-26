import Foundation
import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// add-smart-mailboxes (#763) task 2.3: `list_smart_mailbox_messages` end to end through
/// `executeToolCall`, over a synthetic `MailData` store and a synthetic Envelope Index. Mail
/// is replaced by the script seams: the special-mailbox name lookup (list runner), the account
/// list and the native path proof (script runner, told apart by their text). Every script is
/// counted by kind, including a GUI script (`gui`) and anything unrecognised (`other`), so
/// "no Apple Event" and "nothing opened or selected in Mail" are asserted, not assumed.
final class SmartMailboxMessagesToolTests: XCTestCase {

    // MARK: - Seams

    private final class Mail: @unchecked Sendable {
        private let lock = NSLock()
        private var _names = 0, _proofs = 0, _accounts = 0, _other: [String] = []
        private var _nameScripts: [String] = []
        var proofFails = false
        /// Runs when Mail is asked to confirm the special mailbox paths.
        var onProof: (() -> Void)?
        var proofMatches = true
        var namesFail = false
        /// Mail's account list (the `list_accounts` wire format); nil makes the read throw.
        var accountsReply: String? = "Alice\u{1F}alice@example.com\u{1F}UUID-A\u{1F}alice@example.com\u{1F}true"
        /// A GUI script blocks this long before failing (for the timeout test).
        var namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "Junk", "INBOX"]

        var names: Int { lock.lock(); defer { lock.unlock() }; return _names }
        var nameScripts: [String] { lock.lock(); defer { lock.unlock() }; return _nameScripts }
        var accounts: Int { lock.lock(); defer { lock.unlock() }; return _accounts }
        var proofs: Int { lock.lock(); defer { lock.unlock() }; return _proofs }
        var other: [String] { lock.lock(); defer { lock.unlock() }; return _other }
        /// Every script of any kind.
        var total: Int { names + accounts + proofs + other.count }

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
                onProof?()
                if proofFails { throw MailError.operationFailed("proof stand-in failed") }
                let count = script.components(separatedBy: "forKey:\"index\"").count - 1
                let results = (0..<count).map { "{\"index\":\($0),\"available\":true,\"matches\":\(self.proofMatches)}" }
                return "{\"version\":1,\"count\":\(count),\"results\":[\(results.joined(separator: ","))]}"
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
    /// `recipients: false` leaves the `recipients` table out, so an any_recipient query fails.
    private func writeIndex(at path: String, recipients: Bool = true, extraSQL: String = "") throws {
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
            \(recipients ? "CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER NOT NULL, address INTEGER NOT NULL, type INTEGER, position INTEGER);" : "")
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
            \(extraSQL)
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

    private var lastIndex = ""

    private func makeServer(_ mailboxes: [[String: Any]], recipients: Bool = true,
                            extraSQL: String = "") async throws -> CheAppleMailMCPServer {
        let root = try makeRoot()
        let mailData = root.appendingPathComponent("MailData", isDirectory: true)
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: mailboxes, format: .binary, options: 0)
            .write(to: mailData.appendingPathComponent("SyncedSmartMailboxes.plist"))
        let index = root.appendingPathComponent("Envelope Index").path
        try writeIndex(at: index, recipients: recipients, extraSQL: extraSQL)
        lastIndex = index
        return try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: ["UUID-A": "Alice"], smartMailboxDirectory: mailData.path)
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

    // MARK: - Lookup and arguments

    func testAnUnknownIdFailsBeforeAnyScript() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("NOPE")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_NOT_FOUND: "), message)
        XCTAssertEqual(mail.total, 0)
    }

    // spec-example: smart-mailboxes / limit values
    func testLimitOutsideOneToFiveHundredOrNotAnIntegerIsRefused() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        for bad: Value in [.int(0), .int(501), .int(-1), .double(2.5), .string("5"), .bool(true), .null] {
            let message = await callError(server, ["id": .string("A"), "limit": bad])
            XCTAssertTrue(message.hasPrefix("Invalid parameter: limit"), "\(bad): \(message)")
        }
        let missing = await callError(server, [:])
        XCTAssertTrue(missing.hasPrefix("Invalid parameter: id"), missing)
        XCTAssertEqual(mail.total, 0)
    }

    // MARK: - SQLite path

    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testATranslatableMailboxWithResolvedExclusionsIsEvaluatedInSQLite() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let result = try await call(server, ["id": .string("A")])
        // Trash (11), junk (12) and sent (13) are excluded; bob (14) does not match; UUID-R's
        // inbox (16) is excluded because Mail no longer has that account; the local Outbox (17) stays.
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["10", "15", "17"])
        XCTAssertEqual(result["evaluation"] as? String, "sqlite")
        XCTAssertEqual(result["truncated"] as? Bool, false)
        XCTAssertEqual(Set(result.keys), ["messages", "truncated", "evaluation", "exclusion_source"])
        XCTAssertEqual(result["exclusion_source"] as? String, "mail")
        XCTAssertEqual(mail.accounts, 1, "one read of Mail's account list")
        XCTAssertEqual(mail.names, 1, "one special-mailbox name lookup: UUID-A only, not UUID-R or the local store")
        XCTAssertTrue(mail.nameScripts.allSatisfy { $0.contains("UUID-A") && !$0.contains("UUID-R") && !$0.contains("UUID-L") })
        XCTAssertEqual(mail.proofs, 1, "one native path proof for the one account")
        XCTAssertEqual(mail.other.count, 0)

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

    // MARK: - A smart mailbox that cannot be evaluated

    private let rawFlaggedStatus: [String: Any] = ["Header": "FlaggedStatus", "Expression": "1"]

    // spec-example: smart-mailboxes / Entire-message criterion is refused
    func testAnEntireMessageCriterionIsNotEvaluableAndNothingIsAskedOfMail() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Body hello", criteria: [fromAlice, bodyHello])])
        let message = await callError(server, ["id": .string("A"), "limit": .int(1)])
        XCTAssertEqual(message,
                       "SMART_MAILBOX_NOT_EVALUABLE: smart mailbox A cannot be evaluated against the Envelope Index: "
                       + "criteria[1]: entire_message (the Envelope Index has no message text). "
                       + "The messages of this smart mailbox cannot be listed by this version; Mail shows them in its window.")
        XCTAssertEqual(mail.total, 0)
    }

    // spec-example: smart-mailboxes / Every untranslatable criterion is named
    func testEveryUntranslatableCriterionIsNamedWithItsIndex() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "Mixed", criteria: [bodyHello, fromAlice, rawFlaggedStatus])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_NOT_EVALUABLE: "), message)
        XCTAssertTrue(message.contains("criteria[0]: entire_message (the Envelope Index has no message text); "
                                       + "criteria[2]: header FlaggedStatus. The messages"), message)
        XCTAssertFalse(message.contains("criteria[1]"), message)
        XCTAssertFalse(message.contains("non-standard"), "a raw criterion is not also a shape problem: \(message)")
        XCTAssertEqual(mail.total, 0)
    }

    func testANonStandardShapeIsNotEvaluable() async throws {
        let mail = await installMail()
        // No junk exclusion and no "user criteria" compound: not the shape Mail writes.
        let odd: [String: Any] = ["MailboxID": "A", "MailboxName": "Odd", "MailboxAllCriteriaMustBeSatisfied": true,
                                  "MailboxCriteria": [fromAlice]]
        let server = try await makeServer([odd])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_NOT_EVALUABLE: "), message)
        XCTAssertTrue(message.contains("non-standard smart mailbox shape"), message)
        XCTAssertTrue(message.hasSuffix("cannot be listed by this version; Mail shows them in its window."), message)
        XCTAssertEqual(mail.total, 0)
    }

    // MARK: - Exclusions

    /// The whole message of a call whose exclusions were not established.
    private func unresolved(_ why: String) -> String {
        "SMART_MAILBOX_EXCLUSIONS_UNRESOLVED: \(why). Listing without the exclusion could include junk, trash or sent "
            + "messages Mail does not show in this smart mailbox, so nothing was returned."
    }

    // spec-example: smart-mailboxes / Exclusion mailboxes cannot be established
    func testAFailedSpecialMailboxProofIsUnresolvedAndReturnsNothing() async throws {
        let mail = await installMail()
        mail.proofFails = true
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: Mail could not confirm the special mailbox paths: proof stand-in failed"))
        XCTAssertEqual(mail.other.count, 0)
    }

    /// An empty name is what the names script returns both for a missing mailbox and for a
    /// read that failed inside its `try`, so it does not establish that nothing is excluded.
    // spec-example: smart-mailboxes / Mail names no junk mailbox
    func testAnAccountWithoutANeededRoleNameIsUnresolved() async throws {
        let mail = await installMail()
        mail.namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "", "INBOX"]  // no junk
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: Mail named no junk mailbox for the account"))
        XCTAssertEqual(mail.proofs + mail.other.count, 0)
    }

    /// The candidate filter skips index mailboxes it cannot write into the proof, so a named
    /// role with no candidate may still hold messages in one of them.
    // spec-example: smart-mailboxes / Named junk mailbox with no candidate
    func testANamedRoleWithNoIndexCandidateIsUnresolved() async throws {
        let mail = await installMail()
        mail.namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "Spam", "INBOX"]
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: no Envelope Index mailbox of the account is a candidate for the junk mailbox \"Spam\""))
        XCTAssertEqual(mail.proofs + mail.other.count, 0)
    }

    func testACandidateMailDoesNotConfirmIsUnresolved() async throws {
        let mail = await installMail()
        mail.proofMatches = false
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: Mail did not confirm exactly one sent mailbox path"))
        XCTAssertEqual(mail.other.count, 0)
    }

    func testAFailedNameLookupIsUnresolved() async throws {
        let mail = await installMail()
        mail.namesFail = true
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: special mailbox names unavailable: names stand-in failed"))
        XCTAssertEqual(mail.proofs + mail.other.count, 0)
    }

    /// A matching message in a mailbox whose URL does not decode is not classified, so the
    /// call is refused rather than listing it or dropping it.
    // spec-example: smart-mailboxes / unclassified mailbox
    func testAMatchInAnUndecodableMailboxIsUnresolved() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])], extraSQL: """
            INSERT INTO mailboxes (ROWID, url) VALUES (7, 'not a mailbox url');
            INSERT INTO subjects VALUES (18, 's18');
            INSERT INTO messages (ROWID, sender, subject, date_received, mailbox) VALUES (18, 1, 18, 1795000000, 7);
            """)
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED: 1 matching message is in a mailbox"), message)
        XCTAssertTrue(message.hasSuffix("so nothing was returned."), message)
        XCTAssertEqual(mail.other.count, 0)
    }

    /// The roles are worked out on the one read whose URLs are checked again: a change to the
    /// index while Mail is asked does not move a role to another row.
    // spec-example: smart-mailboxes / classified mailbox changed
    func testRolesAreResolvedOnTheSnapshotNotOnALaterRead() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        let index = lastIndex
        mail.onProof = {
            // While Mail answers, the junk row (2) is renamed and a new row takes the junk URL.
            var db: OpaquePointer?
            sqlite3_open(index, &db)
            sqlite3_exec(db, "UPDATE mailboxes SET url = 'imap://UUID-A/OldJunk' WHERE ROWID = 2;"
                + "INSERT INTO mailboxes (ROWID, url) VALUES (7, 'imap://UUID-A/Junk');", nil, nil, nil)
            sqlite3_close(db)
        }
        let message = await callError(server, ["id": .string("A")])
        // The role stays on row 2, the row it was proved for; that row no longer holds its URL.
        XCTAssertTrue(message.hasPrefix("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED: 1 mailbox whose"), message)
        XCTAssertTrue(message.contains("changed or disappeared"), message)
    }

    /// The index that cannot be opened for the listing comes before an exclusion that cannot be
    /// established, in the order the failures are listed.
    // spec-example: smart-mailboxes / listing beside another read
    func testAnIndexThatCannotBeOpenedIsReportedBeforeUnresolvedExclusions() async throws {
        let mail = await installMail()
        mail.accountsReply = nil
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])
        try FileManager.default.removeItem(atPath: lastIndex)
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("ENVELOPE_INDEX_UNAVAILABLE: "), message)
        XCTAssertEqual(mail.total, 0, "Mail is not asked before the index is known to open")
    }

    /// An On My Mac mailbox is kept even when its id is shared with rows of an account Mail no longer lists.
    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testALocalMailboxUnderAnUnlistedAccountIdIsKept() async throws {
        _ = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])], extraSQL:
            "INSERT INTO mailboxes (ROWID, url) VALUES (8, 'local://UUID-R/Recovered');"
            + "INSERT INTO subjects VALUES (19, 's19');"
            + "INSERT INTO messages (ROWID, sender, subject, date_received, mailbox) VALUES (19, 1, 19, 1794000000, 8);")
        let result = try await call(server, ["id": .string("A")])
        // 16 (UUID-R's remote inbox) stays out; 19 (the local row under the same id) is listed.
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["10", "19", "15", "17"])
    }

    /// A `local` mailbox with the account's id is not a candidate for the account's role: with
    /// no remote mailbox of the name Mail gives, the role is not established.
    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testALocalMailboxIsNotACandidateForAnAccountsRole() async throws {
        let mail = await installMail()
        mail.namesReply = ["UUID-A", "Alice", "1", "Drafts", "Sent", "Trash", "Spam", "INBOX"]
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])],
                                          extraSQL: "INSERT INTO mailboxes (ROWID, url) VALUES (8, 'local://UUID-A/Spam');")
        let message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("account UUID-A: no Envelope Index mailbox of the account is a candidate for the junk mailbox \"Spam\""))
        XCTAssertEqual(mail.proofs, 0)
    }

    /// An id written to the log carries no control characters and is cut short.
    // spec-example: smart-mailboxes / id in the diagnostics log
    func testAnIdIsWrittenToTheLogWithoutControlCharacters() {
        XCTAssertEqual(SmartMailboxMessages.forLog("A\nB\u{1B}[0m\u{0}C"), "AB[0mC")
        XCTAssertEqual(SmartMailboxMessages.forLog(String(repeating: "x", count: 200)).count, 64)
        XCTAssertEqual(SmartMailboxMessages.forLog("60BF0A8E-4805"), "60BF0A8E-4805")
    }

    /// With only On My Mac mailboxes in the index there is no account whose roles could apply:
    /// Mail is not asked anything, so an account list that cannot be read does not matter.
    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testAnIndexWithOnlyOnMyMacMailboxesAsksMailNothing() async throws {
        let mail = await installMail()
        mail.accountsReply = nil
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])], extraSQL: """
            DELETE FROM messages WHERE mailbox != 6;
            DELETE FROM mailboxes WHERE ROWID != 6;
            """)
        let result = try await call(server, ["id": .string("A")])
        XCTAssertEqual((result["messages"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["17"])
        XCTAssertEqual(mail.total, 0)
    }

    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testAFailedOrEmptyAccountListIsUnresolved() async throws {
        let mail = await installMail()
        let server = try await makeServer([mailbox("A", "From alice", criteria: [fromAlice])])

        mail.accountsReply = nil
        var message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("Mail's account list could not be read: accounts stand-in failed"))

        // An empty list would turn every account into one Mail no longer has and exclude
        // everything, so it is not trusted.
        mail.accountsReply = ""
        message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("Mail's account list is empty"))

        // A record the parser cannot read (here an empty account name) is not taken for an
        // account Mail no longer has: the whole list is not trusted.
        mail.accountsReply = "Alice\u{1F}alice@example.com\u{1F}UUID-A\u{1F}alice@example.com\u{1F}true"
            + "\u{1E}\u{1F}bob@example.com\u{1F}UUID-B\u{1F}bob@example.com\u{1F}true"
        message = await callError(server, ["id": .string("A")])
        XCTAssertEqual(message, unresolved("Mail's account list could not be read: Mail's account list has a record that could not be read"))
        XCTAssertEqual(mail.names + mail.proofs + mail.other.count, 0)
    }

    // MARK: - A failed query

    func testAFailedSQLiteQueryIsAnErrorWithNoMessages() async throws {
        let mail = await installMail()
        let anyRecipient: [String: Any] = ["Header": "AnyRecipient", "Expression": "alice"]
        let server = try await makeServer([mailbox("A", "To alice", criteria: [anyRecipient])], recipients: false)
        let message = await callError(server, ["id": .string("A")])
        XCTAssertTrue(message.hasPrefix("SQLite evaluation of smart mailbox A failed: "), message)
        XCTAssertTrue(message.contains("recipients"), message)
        XCTAssertTrue(message.hasSuffix("; no messages were returned."), message)
        XCTAssertEqual(mail.proofs, 1, "the exclusions were resolved before the query ran")
        XCTAssertEqual(mail.other.count, 0)
    }

    // MARK: - Pure pieces

    func testTheToolIsRegisteredReadOnlyInTheReadMailTier() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "list_smart_mailbox_messages" })
        XCTAssertEqual(ToolAccess.of("list_smart_mailbox_messages"), .readMail)
        XCTAssertEqual(tool.annotations.readOnlyHint, true)
        let description = tool.description ?? ""
        for needle in ["SMART_MAILBOX_NOT_FOUND", "SMART_MAILBOX_NOT_EVALUABLE", "ENVELOPE_INDEX_UNAVAILABLE",
                       "SMART_MAILBOX_EXCLUSIONS_UNRESOLVED", "never opens, selects or changes anything in Mail",
                       "Full Disk Access", "check_fda", "Automation", "can hold messages Mail does not show",
                       "from, any_recipient, subject, date_received, date_last_viewed, flagged, read_status, has_attachment"] {
            XCTAssertTrue(description.contains(needle), "description lacks \(needle): \(description)")
        }
        for stale in ["evaluation_reason", "count_crosscheck", "selection_restored", "ui_restored", "Accessibility",
                      "viewer window", "evaluation \"mail\"", "UI_NOT_FOUND", "MAIL_NOT_FRONTMOST"] {
            XCTAssertFalse(description.contains(stale), "description still mentions \(stale): \(description)")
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
        func listAccountIdsComplete() async throws -> [String] { _ = try mail.run("repeat with acc in accounts"); return [] }
        func fillSmartMailboxEditor(_ plan: SmartMailboxEditorPlan, timeout: TimeInterval,
                                    beforeConfirm: @escaping @Sendable () -> String?) async throws -> SmartMailboxEditorReport {
            _ = try mail.run("no listing may fill the editor"); throw MailError.operationFailed("unreachable")
        }
    }

    private func directTool(_ mailboxes: [[String: Any]], mail: Mail) throws -> SmartMailboxMessages {
        let root = try makeRoot()
        try PropertyListSerialization.data(fromPropertyList: mailboxes, format: .binary, options: 0)
            .write(to: root.appendingPathComponent("SyncedSmartMailboxes.plist"))
        return SmartMailboxMessages(store: SmartMailboxStore(directory: root.path), reader: nil, control: StandIn(mail: mail))
    }

    private func toolError(_ tool: SmartMailboxMessages, id: String,
                           file: StaticString = #filePath, line: UInt = #line) async -> SmartMailboxToolError? {
        do {
            let result = try await tool.run(id: id, limit: 50)
            XCTFail("expected an error, got \(result)", file: file, line: line)
            return nil
        } catch {
            XCTAssertTrue(error is SmartMailboxToolError, "\(error)", file: file, line: line)
            return error as? SmartMailboxToolError
        }
    }

    func testWithoutAnEnvelopeIndexTheCallFailsAndNothingIsAskedOfMail() async throws {
        let mail = Mail()
        let tool = try directTool([mailbox("A", "From alice", criteria: [fromAlice])], mail: mail)
        let error = await toolError(tool, id: "A")
        XCTAssertEqual(error?.code, "ENVELOPE_INDEX_UNAVAILABLE")
        let message = error?.localizedDescription ?? ""
        XCTAssertTrue(message.hasPrefix("ENVELOPE_INDEX_UNAVAILABLE: "), message)
        XCTAssertTrue(message.contains("Full Disk Access"), message)
        XCTAssertTrue(message.contains("check_fda"), message)
        XCTAssertTrue(message.contains("no messages were returned"), message)
        XCTAssertEqual(mail.total, 0, "no Apple Event without an index")
    }

    /// The order of the checks: an unevaluable definition is reported before the missing index.
    func testNotEvaluableIsReportedBeforeTheMissingIndex() async throws {
        let mail = Mail()
        let tool = try directTool([mailbox("A", "Body hello", criteria: [bodyHello])], mail: mail)
        let notEvaluable = await toolError(tool, id: "A")
        XCTAssertEqual(notEvaluable?.code, "SMART_MAILBOX_NOT_EVALUABLE")
        let notFound = await toolError(tool, id: "NOPE")
        XCTAssertEqual(notFound?.code, "SMART_MAILBOX_NOT_FOUND")
        XCTAssertEqual(mail.total, 0)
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
