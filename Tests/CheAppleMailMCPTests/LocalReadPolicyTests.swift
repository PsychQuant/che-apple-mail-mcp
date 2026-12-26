import Darwin
import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// Exercise the actual read handlers. Both script runners are intercepted even
/// in the negative controls, so a policy regression cannot reach the user's Mail.
final class LocalReadPolicyTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("local-reads-\(UUID().uuidString)")
    private let account = "11111111-1111-4111-8111-111111111111"
    private var index: URL { root.appendingPathComponent("Envelope Index") }
    private var storage: URL { root.appendingPathComponent("Mail") }
    private var dataDirectory: URL {
        storage.appendingPathComponent("\(account)/INBOX.mbox/5FCC6F13-2CE3-48B1-907D-686244C0229A/Data")
    }

    private let scripts = ManagedAtomicCounter()

    override func setUp() async throws {
        try await super.setUp()
        let root = self.root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let oldStorage = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = storage.path
        addTeardownBlock { EnvelopeIndexReader.mailStoragePathOverride = oldStorage }

        let oldRoots = getenv("CHE_MAIL_EXPORT_ALLOWED_ROOTS").map { String(cString: $0) }
        setenv("CHE_MAIL_EXPORT_ALLOWED_ROOTS", root.path, 1)
        addTeardownBlock {
            if let oldRoots { setenv("CHE_MAIL_EXPORT_ALLOWED_ROOTS", oldRoots, 1) }
            else { unsetenv("CHE_MAIL_EXPORT_ALLOWED_ROOTS") }
        }
        let calls = scripts
        await MailController.shared.setTestSeams(scriptRunner: { script in
            calls.increment()
            if script.contains("unread count") { return "19" }
            throw MailError.operationFailed("unexpected script")
        }, refusal: nil, scriptListRunner: { _ in
            calls.increment()
            throw MailError.operationFailed("unexpected list script")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
    }

    private func server(_ mode: MailAccessPolicy = .never) async throws -> CheAppleMailMCPServer {
        return try await CheAppleMailMCPServer(
            databasePath: index.path, initialSync: false, classificationDirectory: root,
            accountMapping: [account: "owner@example.invalid"],
            vipMailboxesPath: root.appendingPathComponent("VIPMailboxes.plist").path, appAccess: mode)
    }

    /// 1 has an inline part, 2 only headers, 3 no attachments, 4 a part Mail has not fetched.
    private func makeStore() throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let sql = """
        CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT, total_count INTEGER, unread_count INTEGER);
        CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
        CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT, comment TEXT);
        CREATE TABLE recipients (message INTEGER, address INTEGER, type INTEGER, position INTEGER);
        CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, subject INTEGER DEFAULT 1, sender INTEGER DEFAULT 1,
          mailbox INTEGER DEFAULT 1, date_received INTEGER DEFAULT 42, read INTEGER DEFAULT 0,
          flagged INTEGER DEFAULT 0, deleted INTEGER DEFAULT 0, size INTEGER DEFAULT 100, conversation_id INTEGER DEFAULT 1);
        CREATE TABLE attachments (message INTEGER, name TEXT, attachment_id TEXT);
        INSERT INTO mailboxes VALUES (1, 'imap://\(account)/INBOX', 10, 7);
        INSERT INTO subjects VALUES (1, 'first');
        INSERT INTO addresses VALUES (1, 'sender@example.invalid', 'Sender');
        INSERT INTO messages (ROWID) VALUES (1), (2), (3), (4);
        INSERT INTO attachments VALUES (1, 'part.bin', '2'), (4, 'part.bin', '2');
        """
        guard sqlite3_open(index.path, &db) == SQLITE_OK,
              sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "LocalReadPolicyTests", code: 1)
        }

        let directory = dataDirectory.appendingPathComponent("Messages")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func message(_ name: String, _ content: String) throws {
            let bytes = Data("Subject: first\r\nFrom: sender@example.invalid\r\nMessage-ID: <\(name)@example.invalid>\r\n\(content)".utf8)
            try (Data("\(bytes.count)\n".utf8) + bytes).write(to: directory.appendingPathComponent(name))
        }
        try message("2.partial.emlx", "Content-Type: text/plain\r\n\r\n")
        try message("3.emlx", "Content-Type: text/plain\r\n\r\nthird body")
        let multipart = "MIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=BB\r\n\r\n"
            + "--BB\r\nContent-Type: text/plain\r\n\r\nfirst body\r\n"
            + "--BB\r\nContent-Type: application/octet-stream; name=\"part.bin\"\r\n"
            + "Content-Disposition: attachment; filename=\"part.bin\"\r\nContent-Transfer-Encoding: base64\r\n"
        try message("1.emlx", multipart + "\r\nYWJj\r\n--BB--\r\n")
        try message("4.partial.emlx", multipart + "X-Apple-Content-Length: 3\r\n\r\n\r\n--BB--\r\n")
    }

    /// The batch reads check each item's id before anything else, under `auto` as under `never`:
    /// a malformed id is a parameter error and never reaches a Mail script.
    func testABatchItemWithAMalformedIdIsAParameterErrorUnderEitherPolicy() async throws {
        for mode in [MailAccessPolicy.auto, .never] {
            let server = try await server(mode)
            let before = scripts.value
            for tool in ["get_emails_batch", "list_attachments_batch"] {
                let raw = try await server.executeToolCall(name: tool, arguments: ["emails": .array([.object(address("not-a-row"))])])
                XCTAssertTrue(raw.contains("numeric message id"), "\(tool) \(mode): \(raw)")
            }
            XCTAssertEqual(scripts.value, before, "\(mode): no script for a malformed id")
        }
    }

    private func address(_ id: String) -> [String: Value] {
        ["id": .string(id), "account_name": .string("owner@example.invalid"), "mailbox": .string("INBOX")]
    }

    private func save(_ id: String, to path: String) -> [String: Value] {
        var arguments = address(id)
        arguments["save_path"] = .string(path)
        arguments["attachment_name"] = .string("part.bin")
        arguments["download_if_missing"] = .bool(true)
        return arguments
    }

    private func expectFailure(_ server: CheAppleMailMCPServer, _ tool: String, _ args: [String: Value],
                               code: String = "LOCAL_DATA_UNAVAILABLE",
                               file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await server.executeToolCall(name: tool, arguments: args)
            XCTFail("\(tool) unexpectedly succeeded", file: file, line: line)
        } catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.contains(code), "\(tool): \(message)", file: file, line: line)
            if code == "LOCAL_DATA_UNAVAILABLE" {
                XCTAssertTrue(message.contains(tool), message, file: file, line: line)
                if tool == "get_unread_count", !FileManager.default.fileExists(atPath: index.path) {
                    XCTAssertTrue(message.contains("Full Disk Access"), message, file: file, line: line)
                }
            }
        }
    }

    // spectra-scenario: mail-access-policy / Full local hit or confirmed empty result
    // spectra-scenario: mail-access-policy / Full local hit or confirmed empty result / Empty search is conclusive
    // spectra-scenario: sqlite-query-engine / Successful database connection
    // spectra-scenario: sqlite-query-engine / Successful database connection / An independent local read
    func testLocalHitAndEmptySearchDoNotNeedMail() async throws {
        try makeStore()
        for mode: MailAccessPolicy in [.never, .auto] {
            let server = try await server(mode)
            let unread = try await server.executeToolCall(name: "get_unread_count", arguments: [:])
            XCTAssertEqual(unread, "Unread count: 7")
            let raw = try await server.executeToolCall(name: "search_emails", arguments: [
                "query": .string("absent"), "field": .string("subject"), "limit": .int(5)])
            let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            XCTAssertEqual((result["results"] as? [Any])?.count, 0)
            XCTAssertEqual(result["returned"] as? Int, 0)
            XCTAssertEqual(result["limit"] as? Int, 5)
            XCTAssertEqual(result["truncated"] as? Bool, false)
        }
        XCTAssertEqual(scripts.value, 0)
    }

    // spectra-scenario: sqlite-query-engine / Database file not accessible
    // spectra-scenario: sqlite-query-engine / Database file not accessible / Missing test index
    func testUnavailableIndexBlocksAllNativeReadFallbacks() async throws {
        var started: CheAppleMailMCPServer?
        let stderr = try await capturingStderr { started = try await self.server() }
        XCTAssertFalse(stderr.contains("will use the AppleScript fallback"), stderr)
        let server = try XCTUnwrap(started)
        let output = root.appendingPathComponent("never-written.bin")
        for tool in ["get_unread_count", "list_mailboxes", "list_vip_senders"] {
            await expectFailure(server, tool, [:])
        }
        for tool in ["get_account_info", "list_emails", "get_email", "get_email_headers",
                     "get_email_source", "get_email_metadata", "list_attachments"] {
            await expectFailure(server, tool, address("1"))
        }
        await expectFailure(server, "get_email", ["id": .string("1")])
        // A malformed id is a parameter error also while the index is unavailable. The batch
        // reads take each item's id straight to the local read, without the up-front check
        // the single-message tools make.
        let batch = try await server.executeToolCall(name: "get_emails_batch", arguments: [
            "emails": .array([.object(address("not-a-row"))])])
        XCTAssertTrue(batch.contains("numeric message id"), batch)
        XCTAssertFalse(batch.contains("LOCAL_DATA_UNAVAILABLE"), batch)
        for tool in ["get_email", "get_email_headers", "get_email_source", "get_email_metadata"] {
            do {
                _ = try await server.executeToolCall(name: tool, arguments: address("not-a-row"))
                XCTFail("\(tool) accepted a malformed id")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), "\(tool): \(error.localizedDescription)")
                XCTAssertTrue(error.localizedDescription.contains("numeric message id"), "\(tool): \(error.localizedDescription)")
            }
        }
        await expectFailure(server, "search_emails", ["query": .string("first")])
        await expectFailure(server, "save_attachment", save("1", to: output.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
        XCTAssertEqual(scripts.value, 0)
    }

    func testReadErrorsAfterOpeningAnIndexDoNotAnnounceOrRunFallbacks() async throws {
        // A zero-byte SQLite file opens, but lacks every mail table.
        try Data().write(to: index)
        _ = try EnvelopeIndexReader(databasePath: index.path, accountMapping: [:])
        let server = try await server()
        let stderr = try await capturingStderr {
            for tool in ["list_mailboxes", "list_emails", "get_unread_count", "list_attachments"] {
                await expectFailure(server, tool, address("1"))
            }
            await expectFailure(server, "search_emails", ["query": .string("first")])
        }
        XCTAssertFalse(stderr.contains("falling through to AppleScript"), stderr)
        XCTAssertEqual(scripts.value, 0)
    }

    func testAutoKeepsExistingFallbackAndSQLiteOnlyProjections() async throws {
        let server = try await server(.auto)
        for projection in ["ids", "summary", "count"] {
            await expectFailure(server, "search_emails", ["query": .string("first"),
                "projection": .string(projection)], code: "Full Disk Access")
        }
        XCTAssertEqual(scripts.value, 0)
        let unread = try await server.executeToolCall(name: "get_unread_count", arguments: [:])
        XCTAssertEqual(unread, "Unread count: 19")
        XCTAssertEqual(scripts.value, 1)
    }

    // spectra-scenario: mail-access-policy / Partial message
    func testPartialContentSurvivesWithoutNativeFetch() async throws {
        try makeStore()
        let server = try await server()
        let stderr = try await capturingStderr {
            for format in ["text", "html", "source"] {
                let raw = try await server.executeToolCall(name: "get_email", arguments: [
                    "id": .string("2"), "format": .string(format)])
                let item = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
                XCTAssertEqual(item["subject"] as? String, "first")
                XCTAssertEqual(item["body_downloaded"] as? Bool, false)
                XCTAssertEqual(item["nudge_delivered"] as? Bool, false)
            }
        }
        XCTAssertFalse(stderr.contains("falling through to AppleScript"), stderr)
        XCTAssertEqual(scripts.value, 0)
    }

    // spectra-scenario: mail-access-policy / Mixed batch
    func testUnindexedRowIsDistinctFromEmptyAttachmentsAndBatchKeepsItsNeighbors() async throws {
        try makeStore()
        let server = try await server()
        let ids = ["1", "999", "3"]
        let stderr = try await capturingStderr {
            for tool in ["get_email", "get_email_headers", "get_email_source", "get_email_metadata", "list_attachments"] {
                await expectFailure(server, tool, address("999"))
            }
            for tool in ["get_emails_batch", "list_attachments_batch"] {
                let raw = try await server.executeToolCall(name: tool, arguments: [
                    "emails": .array(ids.map { .object(address($0)) }), "format": .string("text")])
                let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
                XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ids)
                guard rows.count == ids.count else { return XCTFail(raw) }
                let failure = try XCTUnwrap(rows[1]["error"] as? String, raw)
                XCTAssertTrue(failure.contains(tool) && failure.contains("LOCAL_DATA_UNAVAILABLE"), failure)
                if tool == "get_emails_batch" {
                    XCTAssertTrue((rows[0]["text_body"] as? String)?.contains("first body") == true, raw)
                    XCTAssertEqual(rows[2]["text_body"] as? String, "third body")
                } else {
                    XCTAssertEqual((rows[0]["attachments"] as? [[String: Any]])?.first?["name"] as? String, "part.bin")
                    XCTAssertEqual((rows[2]["attachments"] as? [Any])?.count, 0)
                }
            }
        }
        XCTAssertFalse(stderr.contains("falling through to AppleScript"), stderr)
        XCTAssertEqual(scripts.value, 0)
    }

    /// #177: exercise the actual handler with nonempty, distinct Message-IDs.
    func testGetEmailsBatch_resultIncludesMessageId() async throws {
        try makeStore()
        for policy: MailAccessPolicy in [.auto, .never] {
            let server = try await server(policy)
            let raw = try await server.executeToolCall(name: "get_emails_batch", arguments: [
                "emails": .array([.object(address("1")), .object(address("3"))])
            ])
            let results = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
            XCTAssertEqual(results.compactMap { $0["message_id"] as? String },
                           ["<1.emlx@example.invalid>", "<3.emlx@example.invalid>"])
        }
        XCTAssertEqual(scripts.value, 0)
    }

    // spectra-scenario: mail-access-policy / Missing attachment or unavailable reader
    func testMissingPartNeverDownloadsOrOverwritesAndCachedPartIsStillUsable() async throws {
        try makeStore()
        let server = try await server()
        let target = root.appendingPathComponent("output.bin")
        let missing = save("4", to: target.path)
        let inline = save("1", to: target.path)
        _ = try await server.executeToolCall(name: "save_attachment", arguments: inline)
        XCTAssertEqual(try Data(contentsOf: target), Data("abc".utf8))
        let raw = try await server.executeToolCall(name: "list_attachments", arguments: address("4"))
        let attachments = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
        XCTAssertEqual(attachments.first?["savable_reason"] as? String, "not_downloaded", raw)
        let stderr = try await capturingStderr { await expectFailure(server, "save_attachment", missing) }
        XCTAssertFalse(stderr.contains("falling through to AppleScript"), stderr)
        XCTAssertEqual(try Data(contentsOf: target), Data("abc".utf8))
        let cache = dataDirectory.appendingPathComponent("Attachments/4/2")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("xyz".utf8).write(to: cache.appendingPathComponent("part.bin"))
        _ = try await server.executeToolCall(name: "save_attachment", arguments: missing)
        XCTAssertEqual(try Data(contentsOf: target), Data("xyz".utf8))
        await expectFailure(server, "save_attachment", save("1", to: "relative.bin"), code: "destination_rejected")
        await expectFailure(server, "save_attachment", save("1", to: cache.path), code: "destination_write_failed")
        XCTAssertEqual(scripts.value, 0)
    }
}
