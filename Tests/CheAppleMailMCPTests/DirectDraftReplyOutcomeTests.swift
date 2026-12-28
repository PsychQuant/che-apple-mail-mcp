import XCTest
import SQLite3
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #478 — a reply through the real `attemptSteps`, the real writer and the real local reader, on a
/// synthetic store that also holds the original. Only Mail is a stand-in.
final class DirectDraftReplyOutcomeTests: XCTestCase {

    private static let other = "99999999-2222-4333-8444-555555555555"
    private var store: FixtureDraftStore!
    private var originalOverride: String?

    override func setUpWithError() throws {
        store = try FixtureDraftStore()
        originalOverride = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = store.mailRoot.path
        try store.exec("""
            CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator);
            INSERT INTO mailboxes (ROWID, url) VALUES (2, 'imap://\(FixtureDraftStore.account)/INBOX');
            INSERT INTO mailboxes (ROWID, url) VALUES (3, 'imap://\(Self.other)/INBOX');
            INSERT INTO mailboxes (ROWID, url) VALUES (5, 'imap://\(FixtureDraftStore.account)/Junk');
            INSERT INTO mailboxes (ROWID, url) VALUES (6, 'imap://\(FixtureDraftStore.account)/Trash');
            INSERT INTO mailboxes (ROWID, url) VALUES (7, 'imap://\(FixtureDraftStore.account)/Trash/Old');
            INSERT INTO mailboxes (ROWID, url) VALUES (8, 'imap://\(FixtureDraftStore.account)/Archive');
            INSERT INTO subjects (ROWID, subject) VALUES (500, 'Plan');
            INSERT INTO conversations (conversation_id, flags) VALUES (700, 0);
            """)
    }

    override func tearDown() {
        EnvelopeIndexReader.mailStoragePathOverride = originalOverride
        store?.remove()
        store = nil
        super.tearDown()
    }

    /// Puts a received message in the store: an index row and its file.
    private func addOriginal(_ row: Int, id: String = "p@x", fileId: String? = nil, mailbox: Int = 2, deleted: Int = 0,
                             headers: String = "", body: String = "Their question\n", contentType: String = "text/plain; charset=utf-8",
                             partial: Bool = false, file: Bool = true, idHeader: String? = nil, sender: String = "Ann Lee <ann@example.invalid>",
                             date: String = "Sat, 19 Dec 2026 14:27:00 +0800", crlf: Bool = false, subject: String = "Plan", indexDate: String = "1797661620") throws {
        try store.exec("""
            INSERT INTO messages (ROWID, message_id, sender, subject, mailbox, read, deleted, date_sent, conversation_id, root_status)
                VALUES (\(row), \(DirectDraft.messageIdHash(id)), 1, 500, \(mailbox), 1, \(deleted), \(indexDate), 700, 1);
            INSERT INTO conversation_id_message_id VALUES (700, \(DirectDraft.messageIdHash(id)), 1797661620);
            """)
        guard file else { return }
        try addFile(row, id: id, fileId: fileId, mailbox: mailbox, headers: headers, body: body, contentType: contentType, partial: partial,
                    idHeader: idHeader, sender: sender, date: date, crlf: crlf, subject: subject)
    }

    private func addFile(_ row: Int, id: String = "p@x", fileId: String? = nil, mailbox: Int = 2, headers: String = "",
                         body: String = "Their question\n", contentType: String = "text/plain; charset=utf-8", partial: Bool = false,
                         idHeader: String? = nil, sender: String = "Ann Lee <ann@example.invalid>",
                         date: String = "Sat, 19 Dec 2026 14:27:00 +0800", crlf: Bool = false, subject: String = "Plan") throws {
        let account = mailbox == 3 ? Self.other : FixtureDraftStore.account
        let place = [5: "Junk.mbox", 6: "Trash.mbox", 7: "Trash.mbox/Old.mbox", 8: "Archive.mbox"][mailbox] ?? "INBOX.mbox"
        let dir = store.mailRoot.appendingPathComponent("\(account)/\(place)/6FCC6F13-2CE3-48B1-907D-686244C0229A/Data/Messages")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lines = "From: \(sender)\nDate: \(date)\nTo: me@example.invalid\nSubject: \(subject)\nMessage-Id: \(idHeader ?? "<\(fileId ?? id)>")\n"
            + headers + "Content-Type: \(contentType)\n\n" + body
        let mime = crlf ? lines.replacingOccurrences(of: "\n", with: "\r\n") : lines
        try DirectDraft.emlx(mime: Data(mime.utf8), flags: 0, date: Date())
            .write(to: dir.appendingPathComponent("\(row)\(partial ? ".partial" : "").emlx"))
    }

    private func run(_ mail: FakeDirectDraftMail, body: String = "My answer", format: BodyFormat = .plain, bcc: [String]? = nil,
                     includeOriginal: Bool = true, subject: String = "Re: Plan") async throws -> (text: String, rows: [TimingRow]) {
        let csv = csvPath()
        let text = try await call(mail, csv: csv, body: body, format: format, bcc: bcc, includeOriginal: includeOriginal, subject: subject)
        return (text, try TimingRow.read(csv))
    }

    private func csvPath() -> String { store.root.appendingPathComponent("timing-\(UUID().uuidString).csv").path }

    private func call(_ mail: FakeDirectDraftMail, csv: String, body: String = "My answer", format: BodyFormat = .plain,
                      bcc: [String]? = nil, includeOriginal: Bool = true, subject: String = "Re: Plan",
                      configure: (inout DirectDraftPath) -> Void = { _ in }) async throws -> String {
        var path = DirectDraftPath(
            controller: mail,
            reader: try EnvelopeIndexReader(databasePath: store.databasePath,
                                            accountMapping: [FixtureDraftStore.account: FixtureDraftStore.sender]),
            enabled: true, databasePath: store.databasePath, mailInfoPlist: store.mailInfoPlist.path)
        path.macOSMajorVersion = 27
        path.accountUUIDs = { _ in [FixtureDraftStore.account] }
        path.accountSignatureIDs = { _ in [] }
        path.prefersTraditionalChinese = { false }
        configure(&path)
        let ready = path
        return try await DirectDraftPath.createDraft(
            csvPath: csv, directEnabled: true, format: format, isReply: true,
            direct: {
                await ready.attempt(to: ["ann@example.invalid"], subject: subject, body: body, cc: nil, bcc: bcc, attachments: nil,
                                    format: format, fromAddress: FixtureDraftStore.sender,
                                    reply: .init(parentID: "p@x", includeOriginal: includeOriginal))
            },
            gui: { XCTFail("a reply never takes the GUI path"); return "GUI" })
    }

    private func uploading() -> FakeDirectDraftMail { FakeDirectDraftMail { [store] rowId in try store!.markUploaded(rowId) } }

    /// The source of the one draft the call wrote.
    private func savedDraft(since before: [String]) throws -> String {
        let new = store.emlxFiles().filter { !before.contains($0) }
        XCTAssertEqual(new.count, 1)
        return String(decoding: try Data(contentsOf: store.mailRoot.appendingPathComponent(try XCTUnwrap(new.first))), as: UTF8.self)
    }

    private func counts() throws -> [String: Int] { try Self.counts(store) }

    private static func counts(_ store: FixtureDraftStore) throws -> [String: Int] {
        var counts = try store.rowCounts()
        counts["message_references"] = try store.count("message_references")
        return counts
    }

    /// Every row of every table the reversal restores; what it leaves is named in #628.
    private func contents() throws -> [String: [[String]]] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(store.databasePath, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        var tables: [String: [[String]]] = [:]
        for table in try counts().keys {
            var st: OpaquePointer?
            defer { sqlite3_finalize(st) }
            XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT * FROM \(table) ORDER BY rowid", -1, &st, nil), SQLITE_OK, table)
            var rows: [[String]] = []
            while sqlite3_step(st) == SQLITE_ROW {
                rows.append((0..<sqlite3_column_count(st)).map { column in   // type and every byte, so NULL, 'NULL' and a blob differ
                    let type = sqlite3_column_type(st, column)
                    let bytes = sqlite3_column_blob(st, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(st, column))) } ?? Data()
                    return "\(type):\(bytes.base64EncodedString())"
                })
            }
            tables[table] = rows
        }
        return tables
    }

    // spec-example: message-composition / rows of a reply in a one-message thread
    // spec-example: message-composition / the supplied body of a reply stands outside the quote
    func testRowsOfAReplyInAOneMessageThread() async throws {
        try addOriginal(10)
        let before = store.emlxFiles()
        let (text, rows) = try await run(uploading())
        XCTAssertTrue(text.hasPrefix("Draft created successfully"), text)
        XCTAssertTrue(text.contains("message 10"), text)
        XCTAssertTrue(text.contains("quoted"), text)
        XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["created"])
        let draft = "ROWID = (SELECT max(ROWID) FROM messages)"
        XCTAssertEqual(try store.count("messages", where: "\(draft) AND root_status = 0 AND type = 5 AND message_id = (SELECT message_id FROM message_global_data WHERE ROWID = global_message_id) AND subject = 500 AND subject_prefix = 'Re: ' AND conversation_id <> 700 AND conversation_id > 0"), 1)
        XCTAssertEqual(try store.count("conversations", where: "flags = 0 AND sync_key IS NULL AND conversation_id = (SELECT conversation_id FROM messages WHERE \(draft))"), 1)
        XCTAssertEqual(try store.count("message_references"), 1)
        XCTAssertEqual(try store.count("message_references", where:
            "message = (SELECT max(ROWID) FROM messages) AND reference = \(DirectDraft.messageIdHash("p@x")) AND is_originator = 1"), 1)
        XCTAssertEqual(try store.count("conversation_id_message_id", where: "conversation_id = 700"), 1, "the original's conversation is as it was")

        let source = try savedDraft(since: before)
        XCTAssertTrue(source.contains("\nIn-Reply-To: <p@x>\nReferences: <p@x>\n"), source)
        XCTAssertTrue(source.contains("On ") && source.contains("Ann Lee wrote:"), source)
        XCTAssertEqual(source.components(separatedBy: "<blockquote type=\"cite\">").count - 1, 1)
        let answer = try XCTUnwrap(source.range(of: "My answer")), cite = try XCTUnwrap(source.range(of: "<blockquote type=\"cite\">"))
        let question = try XCTUnwrap(source.range(of: "Their question"))
        XCTAssertLessThan(answer.upperBound, cite.lowerBound)
        XCTAssertLessThan(cite.upperBound, question.lowerBound)
        let end = try XCTUnwrap(source.range(of: "</blockquote>"))
        XCTAssertLessThan(question.upperBound, end.lowerBound)
    }

    func testTheChainOfTheOriginalReachesTheHeadersAndTheRows() async throws {
        try addOriginal(10, headers: "References: <a@x>\n <b@x>\nIn-Reply-To: <b@x>\n")
        let before = store.emlxFiles()
        _ = try await run(uploading())
        XCTAssertTrue(try savedDraft(since: before).contains("\nReferences: <a@x> <b@x> <p@x>\n"))
        for (id, originator) in [("a@x", 1), ("b@x", 0), ("p@x", 0)] {
            XCTAssertEqual(try store.count("message_references", where: "reference = \(DirectDraft.messageIdHash(id)) AND is_originator = \(originator)"), 1, id)
        }
    }

    // spec-example: message-composition / reversing a reply removes its reference rows
    func testReversingAReplyRemovesItsReferenceRows() async throws {
        try addOriginal(10)
        try store.exec("INSERT INTO message_references VALUES (1, 10, 77, 1)")
        let before = try contents(), files = store.emlxFiles()
        let mail = FakeDirectDraftMail { [store] _ in
            XCTAssertEqual(try store!.count("message_references"), 2, "written before the upload request")
            throw MailError.scriptFailed(message: "fixture: Mail did not answer", code: -1)
        }
        do { _ = try await run(mail); XCTFail("expected the refusal") }
        catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("reply_to_message_id") && message.contains("check the Drafts mailbox"), message)
        }
        XCTAssertEqual(mail.triggers, 1)
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(store.emlxFiles(), files)
        XCTAssertEqual(try store.count("conversation_id_message_id", where: "conversation_id = 700"), 1)
    }

    // spec-example: message-composition / include_original false quotes nothing
    func testIncludeOriginalFalseQuotesNothing() async throws {
        try addOriginal(10, headers: "References: <a@x>\n", partial: true)
        let before = store.emlxFiles()
        let (text, _) = try await run(uploading(), includeOriginal: false)
        XCTAssertTrue(text.contains("not quoted"), text)
        let source = try savedDraft(since: before)
        XCTAssertTrue(source.contains("\nIn-Reply-To: <p@x>\nReferences: <a@x> <p@x>\n"), source)
        XCTAssertFalse(source.contains("blockquote") || source.contains("AppleOriginalContents") || source.contains("Their question"), source)
    }

    /// Refused with no row, no file, no upload request and no GUI call.
    private func refusal(_ name: String, includeOriginal: Bool = true, line: UInt = #line,
                         mail configure: (FakeDirectDraftMail) -> Void = { _ in },
                         whenRead: (@Sendable () -> Void)? = nil, whenChosen: (@Sendable () -> Void)? = nil) async throws -> (String, [TimingRow]) {
        let csv = csvPath()
        let mail = FakeDirectDraftMail { _ in XCTFail("\(name): no upload may be requested") }
        configure(mail)
        var message: String?
        // The rows with the id were read when the language is asked for, and nothing is written yet.
        let state = State()
        do {
            _ = try await call(mail, csv: csv, includeOriginal: includeOriginal) { path in
                let record: @Sendable () -> Void = { [store] in state.counts = (try? Self.counts(store!)) ?? [:]; state.files = store!.emlxFiles() }
                if let whenChosen { path.originalChosen = { whenChosen(); record() } }
                else if let whenRead { path.prefersTraditionalChinese = { whenRead(); record(); return false } }
                else if let arrives = mail.onConfirm { mail.onConfirm = { try arrives($0); record() } }
                else { record() }
            }
        }
        catch MailError.invalidParameter(let text) { message = text }
        let before = state.counts, files = state.files
        XCTAssertEqual(mail.triggers, 0, name, line: line)
        XCTAssertEqual(try counts(), before, name, line: line)
        XCTAssertEqual(store.emlxFiles(), files, name, line: line)
        return (try XCTUnwrap(message, name, line: line), try TimingRow.read(csv))
    }

    private final class State: @unchecked Sendable { var counts: [String: Int] = [:], files: [String] = [] }

    // spec-example: message-composition / unusable originals
    func testUnusableOriginals() async throws {
        let notFound = "no local message has this Message-ID"
        let cases: [(name: String, says: [String], add: () throws -> Void)] = [
            ("missing", [notFound], {}),
            ("deleted", [notFound], { try self.addOriginal(10, deleted: 1) }),
            ("partial", ["only partly downloaded", "include_original: false"], { try self.addOriginal(10, partial: true) }),
            ("no file", ["missing or unreadable"], { try self.addOriginal(10, file: false) }),
            ("another id in the file", ["no message file holds exactly the requested Message-ID"], { try self.addOriginal(10, fileId: "q@x") }),
            ("a second id in the file", ["no message file holds exactly"], { try self.addOriginal(10, idHeader: "<p@x> <q@x>") }),
            ("a second id too long for our header", ["no message file holds exactly"], {
                try self.addOriginal(10, idHeader: "<p@x>\n <\(String(repeating: "a", count: 994))@x>") }),
            ("the id only in a comment", ["no message file holds exactly"], { try self.addOriginal(10, idHeader: "<q@x> (was <p@x>)") }),
            ("the id only in a comment of a broken token", ["no message file holds exactly"], { try self.addOriginal(10, idHeader: "<broken (see <p@x>)") }),
            ("no text", ["no text to quote", "include_original: false"], {
                try self.addOriginal(10, body: "<img src=\"x\">", contentType: "text/html") }),
            ("too long", ["5000000", "include_original: false"], {
                try self.addOriginal(10, body: String(repeating: "a", count: AppendDraftTool.maxBodyOctets + 1)) }),
        ]
        for c in cases {
            try c.add()
            let (message, rows) = try await refusal(c.name)
            for part in c.says + ["reply_to_message_id"] { XCTAssertTrue(message.contains(part), "\(c.name): \(message)") }
            XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"], c.name)
            try store.exec("DELETE FROM messages WHERE ROWID = 10; DELETE FROM conversation_id_message_id;")
            try? FileManager.default.removeItem(at: store.mailRoot.appendingPathComponent("\(FixtureDraftStore.account)/INBOX.mbox"))
        }
    }

    // spec-example: compose-timing / a reply whose original is not found records the reply_original code
    func testAReplyWhoseOriginalIsNotFoundRecordsTheReplyOriginalCode() async throws {
        let (_, rows) = try await refusal("missing")
        XCTAssertEqual(rows.direct.map { $0.label }, ["enter", "eligibility", "version_gate", "drafts_resolved", "writer_opened", "returned"])
        XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"])
    }

    /// Forgets every original and its files, for the next case.
    private func clearOriginals() throws {
        // A draft of an earlier case may stand here too; its other rows stay, as no test counts them.
        try store.exec("DELETE FROM messages WHERE ROWID BETWEEN 10 AND 1999; DELETE FROM conversation_id_message_id;")
        for account in [FixtureDraftStore.account, Self.other] {
            for place in ["INBOX.mbox", "Junk.mbox", "Trash.mbox", "Archive.mbox"] {
                try? FileManager.default.removeItem(at: store.mailRoot.appendingPathComponent("\(account)/\(place)"))
            }
        }
    }

    // spec-example: message-composition / copies of one message
    func testCopiesOfOneMessage() async throws {
        try addOriginal(10, mailbox: 3, body: "other account\n")
        try addOriginal(11, mailbox: 5, body: "in junk\n")
        try addOriginal(12, mailbox: 7, body: "under trash\n")
        try addOriginal(13, fileId: "q@x", body: "another message\n")
        try addOriginal(20, body: "line 1\nline 2\n")
        try addOriginal(30, mailbox: 8, body: "line 1\nline 2\n", crlf: true)
        let before = store.emlxFiles()
        let (text, _) = try await run(uploading())
        for part in ["message 20", "from ann@example.invalid (display name, received text: \"Ann Lee\"), sent 2026-12-1", "quoted as plain text"] { XCTAssertTrue(text.contains(part), "\(part): \(text)") }
        let source = try savedDraft(since: before)
        XCTAssertTrue(source.contains("line 1<br>line 2"), source)
        for other in ["other account", "in junk", "under trash", "another message"] { XCTAssertFalse(source.contains(other), other) }
    }

    // spec-example: message-composition / two messages with one Message-ID
    func testTwoMessagesWithOneMessageID() async throws {
        let html = "text/html; charset=utf-8"
        let cases: [(name: String, includeOriginal: Bool, first: (Int) throws -> Void, second: (Int) throws -> Void)] = [
            ("sender", true, { try self.addOriginal($0) }, { try self.addOriginal($0, sender: "Eve <eve@example.invalid>") }),
            ("date", true, { try self.addOriginal($0) }, { try self.addOriginal($0, date: "Sun, 20 Dec 2026 14:27:00 +0800") }),
            ("subject", true, { try self.addOriginal($0) }, { try self.addOriginal($0, subject: "Plan B") }),
            ("text", true, { try self.addOriginal($0) }, { try self.addOriginal($0, mailbox: 8, body: "Their other question\n") }),
            ("HTML", true, { try self.addOriginal($0, body: "<p>a</p>", contentType: html) }, { try self.addOriginal($0, body: "<p>b</p>", contentType: html) }),
            ("References", true, { try self.addOriginal($0) }, { try self.addOriginal($0, headers: "References: <a@x>\n") }),
            ("In-Reply-To", true, { try self.addOriginal($0) }, { try self.addOriginal($0, headers: "In-Reply-To: <a@x>\n") }),
            ("sender", false, { try self.addOriginal($0, partial: true) }, { try self.addOriginal($0, sender: "Eve <eve@example.invalid>") }),
        ]
        for c in cases {
            for (first, second) in [(10, 20), (20, 10)] {
                try c.first(first); try c.second(second)
                let (message, rows) = try await refusal(c.name, includeOriginal: c.includeOriginal)
                XCTAssertTrue(message.contains("different messages") && message.contains(c.name), "\(c.name): \(message)")
                XCTAssertFalse(message.contains("example.invalid"), "the reason holds nothing of either message: \(message)")
                XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"], c.name)
                try clearOriginals()
            }
        }
        try addOriginal(10, partial: true)
        try addOriginal(20)
        try addOriginal(30, mailbox: 8, body: "Their other question\n")
        let (message, rows) = try await refusal("complete copies after a partial one", includeOriginal: false)
        XCTAssertTrue(message.contains("differ in text"), message)
        XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"])
    }

    // spec-example: message-composition / an original that may not be used
    func testAnOriginalThatMayNotBeUsed() async throws {
        let url = "imap://\(Self.other)/INBOX/x://\(FixtureDraftStore.account)/y"
        try store.exec("INSERT INTO mailboxes (ROWID, url) VALUES (4, '\(url)')")
        let cases: [(name: String, says: String, add: () throws -> Void, mail: (FakeDirectDraftMail) -> Void)] = [
            ("another account", "from_address", { try self.addOriginal(10, mailbox: 3) }, { _ in }),
            ("another account, our id in the path", "from_address", { try self.addOriginal(10, mailbox: 4, file: false) }, { _ in }),
            ("junk", "only in Junk or Trash", { try self.addOriginal(10, mailbox: 5) }, { _ in }),
            ("trash", "only in Junk or Trash", { try self.addOriginal(10, mailbox: 7) }, { _ in }),
            ("no junk name", "could not be confirmed", { try self.addOriginal(10) }, { $0.names["junk"] = "" }),
            ("trash not confirmed", "could not be confirmed", { try self.addOriginal(10) }, { $0.unconfirmed = ["trash"] }),
            ("51 copies", "more than 50", { for row in 10...60 { try self.addOriginal(row) } }, { _ in }),
            ("1000 in others", "more than 1000", { [store] in
                try self.addOriginal(10)
                try store!.exec("""
                    WITH RECURSIVE n(i) AS (SELECT 1000 UNION ALL SELECT i + 1 FROM n WHERE i < 1999)
                    INSERT INTO messages (ROWID, message_id, sender, subject, mailbox, read, deleted)
                        SELECT i, \(DirectDraft.messageIdHash("p@x")), 1, 500, 3, 1, 0 FROM n;
                    """)
            }, { _ in }),
            ("partial next to complete", "only partly downloaded", { try self.addOriginal(10); try self.addOriginal(20, mailbox: 8, partial: true) }, { _ in }),
            ("no file next to complete", "missing or unreadable", { try self.addOriginal(10); try self.addOriginal(20, mailbox: 8, file: false) }, { _ in }),
        ]
        for c in cases {
            try c.add()
            let (message, rows) = try await refusal(c.name, mail: c.mail)
            XCTAssertTrue(message.contains(c.says) && message.contains("reply_to_message_id"), "\(c.name): \(message)")
            XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"], c.name)
            try clearOriginals()
        }
        XCTAssertTrue(DirectDraftReply.isIn(account: FixtureDraftStore.account.lowercased(), mailboxURL: "imap://\(FixtureDraftStore.account)/INBOX"))
    }

    // spec-example: message-composition / the copies change while the reply is prepared
    func testTheCopiesChangeWhileTheReplyIsPrepared() async throws {
        try addOriginal(10)
        let (arrived, _) = try await refusal("while Mail is asked", mail: { mail in
            mail.onConfirm = { roles in if roles.contains("junk") { try self.addOriginal(20, body: "Another question\n") } }
        })
        XCTAssertTrue(arrived.contains("different messages"), arrived)
        try clearOriginals()
        nonisolated(unsafe) let test = self   // Each change runs inside a call that this test waits for.
        let changes: [(String, @Sendable () -> Void)] = [
            ("added", { try? test.addOriginal(20, body: "Another question\n") }),
            ("moved", { [store] in try? store!.exec("UPDATE messages SET mailbox = 8 WHERE ROWID = 10") }),
            ("deleted", { [store] in try? store!.exec("UPDATE messages SET deleted = 1 WHERE ROWID = 10") }),
            ("another date", { [store] in try? store!.exec("UPDATE messages SET date_sent = 1 WHERE ROWID = 10") }),
            ("file rewritten", { try? test.addFile(10, body: "Other question\n") }),
            ("file replaced", { [store] in
                try? FileManager.default.removeItem(at: store!.mailRoot.appendingPathComponent("\(FixtureDraftStore.account)/INBOX.mbox"))
                try? test.addFile(10)
            }),
            ("file removed", { [store] in try? FileManager.default.removeItem(at: store!.mailRoot.appendingPathComponent("\(FixtureDraftStore.account)/INBOX.mbox")) }),
            ("download completes", { try? test.addFile(10) }),
        ]
        for (name, change) in changes {
            let partial = name == "download completes"
            try addOriginal(10, partial: partial)
            let (message, rows) = try await refusal(name, includeOriginal: !partial, whenChosen: change)
            XCTAssertTrue(message.contains("changed while the reply was prepared") && message.contains("call again"), "\(name): \(message)")
            XCTAssertFalse(message.contains("rolled back"), message)
            XCTAssertEqual(Set(rows.direct.map { $0.outcome }), ["not_attempted:reply_original"], name)
            try clearOriginals()
        }
    }

    // spec-example: message-composition / the date of the original in the result
    func testTheDateOfTheOriginalInTheResult() async throws {
        try addOriginal(10, date: "Wed, 02 Dec 2026 12:00:00 +0000", indexDate: "NULL")
        let known = try await run(uploading()).text
        XCTAssertTrue(known.contains("sent 2026-12-0"), known)
        try clearOriginals()
        try addOriginal(10, date: "some day", indexDate: "NULL")
        let unknown = try await run(uploading()).text
        XCTAssertTrue(unknown.contains("date unknown"), unknown)
        try clearOriginals()
        try addOriginal(10, date: "Wed, 02 Dec 2026 12:00:00 +0000", indexDate: "1797661620.5")
        let fraction = try await run(uploading()).text
        XCTAssertTrue(fraction.contains("sent 2026-12-1"), fraction)
    }

    // spec-example: message-composition / the sender in the result
    func testTheSenderInTheResult() async throws {
        let n200 = String(repeating: "n", count: 200), cut = "display name, received text, cut to its first 200 characters: "
        let unreadable = "a sender whose address cannot be read"
        let cases: [(from: String, says: String)] = [
            ("Ann Lee <Ann@x.example>", "ann@x.example (display name, received text: \"Ann Lee\")"),
            ("<ann@x.example>", "ann@x.example"),
            (n200 + n200 + " <ann@x.example>", "ann@x.example (\(cut)\"\(n200)\")"),
            ("\"x <real@bank.example>\" <evil@x.example>", "evil@x.example (display name, received text: \"x <real@bank.example>\")"),
            ("=?utf-8?Q?x_=3Creal=40bank.example=3E=2C?= <evil@x.example>",
             "evil@x.example (From header, received text: \"x <real@bank.example>, <evil@x.example>\")"),
            ("=?utf-8?Q?5=22?= <ann@x.example>", "ann@x.example (From header, received text: \"5\\\" <ann@x.example>\")"),
            ("A <a@x.example>, B <b@x.example>",
             "a@x.example, the first of 2 senders (From header, received text: \"A <a@x.example>, B <b@x.example>\")"),
            ("evil@x.example (\"), (\") <real@bank.example>",
             "evil@x.example, the first of 2 senders (From header, received text: \"evil@x.example (\\\"), (\\\") <real@bank.example>\")"),
            ("evil@[\"], \"\\\"\" <real@bank.example>",
             "\"evil@[\\\"]\", the first of 2 senders (From header, received text: \"evil@[\\\"], \\\"\\\\\\\"\\\" <real@bank.example>\")"),
            ("A <a@x.example>, B <b@x.example>, broken",
             "a@x.example, the first of 3 senders (From header, received text: \"A <a@x.example>, B <b@x.example>, broken\")"),
            ("\"Ann \\\"] ok\\\" \\\\\" <ann@x.example>", "ann@x.example (display name, received text: \"Ann \\\"] ok\\\" \\\\\")"),
            ("Ann <\"a ] b\"@x.example>", "\"\\\"a ] b\\\"@x.example\" (display name, received text: \"Ann\")"),
            ("Ann <\(n200)\(n200)@x.example>", "\(unreadable) (From header, received text, cut to its first 200 characters: \"Ann <\(n200.dropLast(5))\")"),
            ("Ann", "\(unreadable) (From header, received text: \"Ann\")"),
            ("\"\u{301}x <real@bank.example>\"\u{301} <evil@x.example>",
             "evil@x.example (From header, received text: \"\\\"\u{301}x <real@bank.example>\\\"\u{301} <evil@x.example>\")"),
            ("evil@[\u{308}\"], \"\\\"\" <real@bank.example>",
             "\"evil@[\u{308}\\\"]\", the first of 2 senders (From header, received text: \"evil@[\u{308}\\\"], \\\"\\\\\\\"\\\" <real@bank.example>\")"),
            ("Ann <ann@x.example>,\n \u{301}B <b@x.example>",
             "ann@x.example, the first of 2 senders (From header, received text: \"Ann <ann@x.example>, \u{301}B <b@x.example>\")"),
            ("", unreadable),
        ]
        for c in cases {
            try addOriginal(10, sender: c.from)
            let text = try await run(uploading(), includeOriginal: false).text
            XCTAssertTrue(text.contains("[reply to message 10 from \(c.says), sent 2026-12-1"), "\(c.from): \(text)")
            try clearOriginals()
        }
        // One line, and a cut between the scalars of one character.
        let name = "a\u{2028}b\r\nc\u{202E}" + String(repeating: "e\u{301}", count: 200)
        let origin = DirectDraftReply.origin(sender: "\(name) <ann@x.example>", rawSender: "<ann@x.example>", sent: nil, timeZone: .gmt)
        let kept = "a b c " + String(repeating: "e\u{301}", count: 97)
        XCTAssertEqual(Array(origin.unicodeScalars), Array("ann@x.example (\(cut)\"\(kept)\"), date unknown".unicodeScalars))
        let odd = DirectDraftReply.origin(sender: "x\(name) <ann@x.example>", rawSender: "<ann@x.example>", sent: nil, timeZone: .gmt)
        XCTAssertEqual(Array(odd.unicodeScalars), Array("ann@x.example (\(cut)\"x\(String(String.UnicodeScalarView(kept.unicodeScalars.dropLast())))\"), date unknown".unicodeScalars))
    }

    func testAReplyNeedsTheReferencesTable() async throws {
        try addOriginal(10)
        try store.exec("ALTER TABLE message_references RENAME COLUMN is_originator TO other")
        let csv = csvPath()
        do { _ = try await call(FakeDirectDraftMail { _ in XCTFail("no upload") }, csv: csv); XCTFail("expected the refusal") }
        catch MailError.invalidParameter(let message) { XCTAssertTrue(message.contains("message_references"), message) }
        XCTAssertEqual(Set(try TimingRow.read(csv).direct.map { $0.outcome }), ["not_attempted:schema_drift"])
    }

    // spec-example: message-composition / a subject without Re is stored whole
    func testASubjectWithoutReStandsWholeInTheHeader() async throws {
        try addOriginal(10)
        let before = store.emlxFiles()
        _ = try await run(uploading(), subject: "Plan B")
        XCTAssertTrue(try savedDraft(since: before).contains("\nSubject: Plan B\n"))
        XCTAssertEqual(try store.count("messages", where: "ROWID = (SELECT max(ROWID) FROM messages) AND subject_prefix IS NULL"
            + " AND subject = (SELECT ROWID FROM subjects WHERE subject = 'Plan B')"), 1)
    }

    // spec-example: message-composition / a plain reply with Bcc
    func testAPlainReplyWithBcc() async throws {
        try addOriginal(10)
        let before = try contents(), csv = csvPath()
        do { _ = try await call(FakeDirectDraftMail { _ in XCTFail("no upload") }, csv: csv, bcc: ["b@example.invalid"]); XCTFail("expected the refusal") }
        catch MailError.invalidParameter(let message) {
            for part in ["reply_to_message_id", "bcc is not written directly", "transport: \"imap\"", "reply_email"] {
                XCTAssertTrue(message.contains(part), "missing \(part): \(message)")
            }
        }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(Set(try TimingRow.read(csv).direct.map { $0.outcome }), ["not_attempted:bcc"])
    }

    func testAnHTMLReplyWhoseQuoteWouldNotShowWritesNothing() async throws {
        try addOriginal(10)
        let before = try contents(), files = store.emlxFiles(), csv = csvPath()
        do { _ = try await call(FakeDirectDraftMail { _ in XCTFail("no upload") }, csv: csv, body: "<p>Yes</p><!-- open", format: .html); XCTFail("expected the refusal") }
        catch MailError.invalidParameter(let message) { XCTAssertTrue(message.contains("include_original: false"), message) }
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(store.emlxFiles(), files)
        XCTAssertEqual(Set(try TimingRow.read(csv).direct.map { $0.outcome }), ["not_attempted:reply_original"])
    }

    // spec-example: message-composition / a store that refuses the write lock is not called rolled back
    func testAStoreThatRefusesTheWriteLockIsNotCalledRolledBack() async throws {
        try addOriginal(10)
        let before = try contents(), csv = csvPath()
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(store.databasePath, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        do { _ = try await call(FakeDirectDraftMail { _ in XCTFail("no upload") }, csv: csv); XCTFail("expected the refusal") }
        catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("could not be opened for writing") && message.contains("Nothing was written"), message)
            XCTAssertFalse(message.contains("rolled back"), message)
        }
        XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(try contents(), before)
        XCTAssertEqual(Set(try TimingRow.read(csv).direct.map { $0.outcome }), ["not_attempted:writer_open"])
    }

    // spec-example: compose-timing / a failed write that was not undone has its own outcome
    func testAFailedWriteThatWasNotUndoneHasItsOwnOutcome() async throws {
        try XCTSkipIf(geteuid() == 0, "root may remove the file whatever the directory's permissions")
        try addOriginal(10)
        struct HookFailure: Error {}
        let csv = csvPath()
        nonisolated(unsafe) var directory = ""   // Set by the hook during the call below, and read after it.
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory) }
        do {
            _ = try await call(FakeDirectDraftMail { _ in XCTFail("no upload") }, csv: csv) { path in
                path.prepareWriter = { writer in
                    writer.placementHook = { step in
                        guard case .filePlaced(let file) = step else { return }
                        directory = (file as NSString).deletingLastPathComponent
                        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory)
                        throw HookFailure()
                    }
                }
            }
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) { XCTAssertTrue(message.contains("could not be fully reversed"), message) }
        let rows = try TimingRow.read(csv).direct
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(Set(rows.map { $0.outcome }), ["write_not_reversed"])
    }
}
