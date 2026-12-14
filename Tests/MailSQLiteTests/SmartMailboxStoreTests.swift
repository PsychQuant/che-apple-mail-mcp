import XCTest
@testable import MailSQLite

/// add-smart-mailboxes task 1.3 (#763): reading `SyncedSmartMailboxes.plist` and merging
/// `SmartMailboxesLocalProperties.plist` (spec: List smart mailboxes from Mail's plist store).
final class SmartMailboxStoreTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("smb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ object: Any, _ name: String) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
        try data.write(to: dir.appendingPathComponent(name))
    }

    private func mailbox(_ id: String, _ name: String, _ criteria: [[String: Any]], children: [[String: Any]] = []) -> [String: Any] {
        [
            "MailboxID": id, "MailboxName": name, "MailboxType": 7,
            "MailboxAllCriteriaMustBeSatisfied": true, "MailboxChildren": children,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true, "Criteria": criteria],
            ],
        ]
    }

    func testListsNestedChildrenAndMergesUnreadCount() throws {
        let child = mailbox("C", "child", [["Header": "subject", "Expression": "x"]])
        // A smart mailbox folder carries children and no criteria of its own.
        let folder: [String: Any] = ["MailboxID": "F", "MailboxName": "folder", "MailboxChildren": [child]]
        let top = mailbox("A", "top", [["Header": "ContainsAttachments"]])
        try write([top, folder], "SyncedSmartMailboxes.plist")
        try write(["A": ["MailboxUnreadCount": 42], "C": ["MailboxUnreadCount": 0]], "SmartMailboxesLocalProperties.plist")

        let listed = try SmartMailboxStore(directory: dir.path).list()
        XCTAssertEqual(listed.map(\.mailbox.id), ["A", "C"], "folders are walked, not listed")
        XCTAssertEqual(listed.map(\.unreadCount), [42, 0])
        XCTAssertEqual(listed[1].mailbox.criteria, [.mapped(.text(.subject, .contains, "x"))])
    }

    func testUnknownHeaderAndMalformedEntries() throws {
        let unknown = mailbox("A", "a", [["Header": "SenderIsVIP"]])
        try write([unknown, ["MailboxName": "no id"], "not a dict"], "SyncedSmartMailboxes.plist")
        // No local properties file: unread counts are absent, not an error.
        let listed = try SmartMailboxStore(directory: dir.path).list()
        XCTAssertEqual(listed.count, 1)
        XCTAssertNil(listed[0].unreadCount)
        XCTAssertEqual(listed[0].mailbox.criteria, [.raw(header: "SenderIsVIP", qualifier: nil, expression: nil)])
        XCTAssertFalse(listed[0].mailbox.mapped)
    }

    func testMissingStoreIsUnreadable() {
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list()) { error in
            XCTAssertEqual((error as? SmartMailboxError)?.code, "SMART_MAILBOX_STORE_UNREADABLE")
        }
    }

    func testPlistLinkCannotRedirectTheDefinitionLookup() throws {
        try write([mailbox("A", "test", [["Header": "ContainsAttachments"]])], "other.plist")
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("SyncedSmartMailboxes.plist"),
                                                  withDestinationURL: dir.appendingPathComponent("other.plist"))
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list())
    }

    func testSmartMailboxDirectoryDoesNotFollowAnAncestorLink() throws {
        let folder = dir.appendingPathComponent("state/MailData")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try write([mailbox("A", "test", [["Header": "ContainsAttachments"]])], "state/MailData/SyncedSmartMailboxes.plist")
        let alias = dir.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder.deletingLastPathComponent())
        XCTAssertThrowsError(try SmartMailboxStore(directory: alias.appendingPathComponent("MailData").path).list())
    }

    func testBoundedLocalReadsDistinguishAbsenceFromAnUntrustedFile() throws {
        let file = dir.appendingPathComponent("test.json")
        XCTAssertNil(try LocalMailFile.read(file))
        try Data().write(to: file)
        XCTAssertThrowsError(try LocalMailFile.read(file))
        try Data("abc".utf8).write(to: file)
        XCTAssertEqual(try LocalMailFile.read(file, limit: 3), Data("abc".utf8))
        for limit in [Int.min, 0, 2, Int.max] {
            XCTAssertThrowsError(try LocalMailFile.read(file, limit: limit))
        }
        try FileManager.default.linkItem(at: file, to: dir.appendingPathComponent("copy"))
        XCTAssertThrowsError(try LocalMailFile.read(file))
        XCTAssertThrowsError(try LocalMailFile.read(dir))
    }

    func testMalformedStoreIsUnreadable() throws {
        try Data("not a plist".utf8).write(to: dir.appendingPathComponent("SyncedSmartMailboxes.plist"))
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list()) { error in
            XCTAssertEqual((error as? SmartMailboxError)?.code, "SMART_MAILBOX_STORE_UNREADABLE")
        }
        // A plist whose root is not an array is also unreadable, not an empty list.
        try write(["A": 1], "SyncedSmartMailboxes.plist")
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list())
    }

    func testUnreadableStoreNamesFullDiskAccess() throws {
        try write([Any](), "SyncedSmartMailboxes.plist")
        let file = dir.appendingPathComponent("SyncedSmartMailboxes.plist").path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file) }
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list()) { error in
            let message = (error as? SmartMailboxError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("Full Disk Access"), message)
        }
    }

    func testEmptyStoreListsNothing() throws {
        try write([Any](), "SyncedSmartMailboxes.plist")
        XCTAssertEqual(try SmartMailboxStore(directory: dir.path).list().count, 0)
    }

    func testDefaultDirectoryFollowsMailStoragePath() {
        XCTAssertEqual(SmartMailboxStore.defaultDirectory, EnvelopeIndexReader.mailStoragePath + "/MailData")
    }
}
