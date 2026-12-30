import SQLite3
import XCTest
@testable import MailSQLite

final class FilesystemQueryTests: XCTestCase {

    // MARK: - Helpers

    private func makeReader() throws -> EnvelopeIndexReader {
        let path = try realEnvelopeIndexPathOrSkip()
        return try EnvelopeIndexReader(databasePath: path)
    }

    // MARK: - listAccounts

    func testListAccounts() throws {
        let reader = try makeReader()
        let accounts = reader.listAccounts()
        XCTAssertFalse(accounts.isEmpty, "listAccounts should return at least one account")
        for account in accounts {
            XCTAssertNotNil(account["name"], "Account should have 'name' key")
            XCTAssertNotNil(account["uuid"], "Account should have 'uuid' key")
        }
    }

    // MARK: - listMailboxes

    func testListMailboxes() throws {
        let reader = try makeReader()
        let mailboxes = try reader.listMailboxes()
        XCTAssertFalse(mailboxes.isEmpty, "listMailboxes should return at least one mailbox")
        for mailbox in mailboxes {
            XCTAssertNotNil(mailbox["name"], "Mailbox should have 'name' key")
            XCTAssertNotNil(mailbox["account_name"], "Mailbox should have 'account_name' key")
            XCTAssertNotNil(mailbox["total_count"], "Mailbox should have 'total_count' key")
            XCTAssertNotNil(mailbox["unread_count"], "Mailbox should have 'unread_count' key")
        }
    }

    // MARK: - listEmails

    func testListEmails() throws {
        let reader = try makeReader()
        let accounts = reader.listAccounts()
        guard let firstAccount = accounts.first,
              let accountName = firstAccount["name"] as? String else {
            throw XCTSkip("No accounts available to test listEmails")
        }

        let emails = try reader.listEmails(mailbox: "INBOX", accountName: accountName, limit: 5)
        // INBOX may be empty for some accounts; just verify structure if non-empty
        for email in emails {
            XCTAssertNotNil(email["id"], "Email should have 'id' key")
            XCTAssertNotNil(email["subject"], "Email should have 'subject' key")
            XCTAssertNotNil(email["sender"], "Email should have 'sender' key")
        }
    }

    // MARK: - getUnreadCount

    func testGetUnreadCount() throws {
        let reader = try makeReader()
        let count = try reader.getUnreadCount()
        XCTAssertGreaterThanOrEqual(count, 0, "Unread count should be non-negative")
    }

    // MARK: - listAttachments

    func testListAttachments() throws {
        let reader = try makeReader()
        let searchParams = SearchParameters(query: "a", limit: 1)
        let results = try reader.search(searchParams)
        guard let firstResult = results.first else {
            throw XCTSkip("No messages found to test listAttachments")
        }

        let attachments = try reader.listAttachments(messageId: firstResult.id)
        // Attachments may be empty; just verify it returns an array without throwing
        _ = attachments // successfully returned without error
    }

    // MARK: - getEmailMetadata

    func testGetEmailMetadata() throws {
        let reader = try makeReader()
        let searchParams = SearchParameters(query: "a", limit: 1)
        let results = try reader.search(searchParams)
        guard let firstResult = results.first else {
            throw XCTSkip("No messages found to test getEmailMetadata")
        }

        let metadata = try reader.getEmailMetadata(messageId: firstResult.id)
        XCTAssertNotNil(metadata["read"], "Metadata should have 'read' key")
        XCTAssertNotNil(metadata["flagged"], "Metadata should have 'flagged' key")
        XCTAssertNotNil(metadata["subject"], "Metadata should have 'subject' key")
    }

    // MARK: - listVIPSenders

    func testListVIPSenders() throws {
        let reader = try makeReader()
        // The developer's own list: it may be empty or absent, and nothing of it is printed.
        do { _ = try reader.listVIPSenders() } catch let failure as EnvelopeIndexReader.VIPListFailure {
            throw XCTSkip("no VIP list to read here: \(failure.localizedDescription)")
        }
    }

    /// #656: a reader over a throwaway index (it only needs a file SQLite can read), with the
    /// account mapping injected so it reads no AccountsMap.plist either.
    private func readerWithVIPList(at vipPath: String?) throws -> EnvelopeIndexReader {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vip656-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let index = root.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(index, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY)", nil, nil, nil), SQLITE_OK)
        return try EnvelopeIndexReader(databasePath: index, accountMapping: [:], vipMailboxesPath: vipPath)
    }

    // spec-example: sqlite-query-engine / an injected VIP list is the one listed
    func testAnInjectedVIPListIsTheOneListed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vip656-list-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let plist = dir.appendingPathComponent("VIPMailboxes.plist")
        try PropertyListSerialization.data(fromPropertyList: [["address": "vip@example.invalid"]], format: .xml, options: 0)
            .write(to: plist)

        // Were the path ignored, the default would lead to this empty directory, not to the user's list.
        let original = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = dir.path
        defer { EnvelopeIndexReader.mailStoragePathOverride = original }

        let listed = try readerWithVIPList(at: plist.path).listVIPSenders()
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed.first?["address"] as? String, "vip@example.invalid")
    }

    // spec-example: sqlite-query-engine / a VIP list that was not read is not an empty list
    /// #661: only a file that was read and lists nobody gives an empty result.
    func testAVIPListThatWasNotReadIsNotAnEmptyList() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vip661-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ data: Data) throws -> String {
            let file = dir.appendingPathComponent(name)
            try data.write(to: file)
            return file.path
        }
        func plist(_ value: Any) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0)
        }
        XCTAssertTrue(try readerWithVIPList(at: write("empty.plist", plist([Any]()))).listVIPSenders().isEmpty)

        func failure(at path: String, line: UInt = #line) throws -> EnvelopeIndexReader.VIPListFailure? {
            let reader = try readerWithVIPList(at: path)
            var caught: EnvelopeIndexReader.VIPListFailure?
            XCTAssertThrowsError(try reader.listVIPSenders(), line: line) { caught = $0 as? EnvelopeIndexReader.VIPListFailure }
            let text = caught?.localizedDescription ?? ""
            XCTAssertFalse(text.isEmpty, line: line)
            XCTAssertFalse(text.contains(dir.lastPathComponent) || text.contains("example.invalid"), text, line: line)
            return caught
        }
        XCTAssertEqual(try failure(at: dir.appendingPathComponent("absent.plist").path), .missing)
        XCTAssertEqual(try failure(at: write("broken.plist", Data("<plist>vip@example.invalid".utf8))), .notAPropertyList)
        XCTAssertEqual(try failure(at: write("zero.plist", Data())), .notAPropertyList)
        XCTAssertEqual(try failure(at: write("other.plist", plist(["address": "vip@example.invalid"]))), .unexpectedShape)
        XCTAssertEqual(try failure(at: write("strings.plist", plist(["vip@example.invalid"]))), .unexpectedShape)

        let closed = try write("closed.plist", plist([["address": "vip@example.invalid"]]))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
        guard getuid() != 0 else { return }   // root reads it anyway
        guard case .unreadable(let reason)? = try failure(at: closed) else { return XCTFail("not reported as unreadable") }
        // EACCES, or Foundation's own code for it where it gives no underlying error.
        XCTAssertTrue(["NSPOSIXErrorDomain 13", "NSCocoaErrorDomain 257"].contains(reason), reason)
    }

    // spec-example: sqlite-query-engine / without an injected path the user's VIP list is read
    func testWithoutAnInjectedPathTheUsersVIPListIsRead() {
        let original = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = nil
        defer { EnvelopeIndexReader.mailStoragePathOverride = original }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(EnvelopeIndexReader.defaultVIPMailboxesPath, "\(home)/Library/Mail/V10/MailData/VIPMailboxes.plist")
    }

    // spec-example: sqlite-query-engine / the default follows the test override of the mail storage path
    /// #656 verify: the branch production uses (no VIP list path) reads under the mail storage
    /// path. The override keeps the test off the user's own VIP list.
    func testTheDefaultFollowsTheMailStorageOverride() throws {
        let storage = FileManager.default.temporaryDirectory.appendingPathComponent("vip656-storage-\(UUID().uuidString)")
        let mailData = storage.appendingPathComponent("MailData")
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: storage) }
        try PropertyListSerialization.data(fromPropertyList: [["address": "override@example.invalid"]], format: .xml, options: 0)
            .write(to: mailData.appendingPathComponent("VIPMailboxes.plist"))
        let original = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = storage.path
        defer { EnvelopeIndexReader.mailStoragePathOverride = original }

        let listed = try readerWithVIPList(at: nil).listVIPSenders()
        XCTAssertEqual(listed.count, 1)
        XCTAssertEqual(listed.first?["address"] as? String, "override@example.invalid")
    }
}
