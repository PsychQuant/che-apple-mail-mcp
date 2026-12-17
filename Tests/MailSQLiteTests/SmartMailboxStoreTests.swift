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
        XCTAssertEqual(listed[1].mailbox.criteria, [.editable(.text(.subject, .contains, "x"))])
    }

    func testUnknownHeaderAndMalformedEntries() throws {
        let unknown = mailbox("A", "a", [["Header": "SenderIsVIP"]])
        try write([unknown], "SyncedSmartMailboxes.plist")
        // No local properties file: unread counts are absent, not an error.
        let listed = try SmartMailboxStore(directory: dir.path).list()
        XCTAssertEqual(listed.count, 1)
        XCTAssertNil(listed[0].unreadCount)
        XCTAssertEqual(listed[0].mailbox.criteria, [.raw(header: "SenderIsVIP", qualifier: nil, expression: nil)])
        XCTAssertFalse(listed[0].mailbox.editable)
    }

    // spec-example: smart-mailboxes / Store unreadable
    func testMissingStoreIsUnreadable() {
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).list()) { error in
            XCTAssertEqual((error as? SmartMailboxError)?.code, "SMART_MAILBOX_STORE_UNREADABLE")
        }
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

    // MARK: - listOrEmptyIfAbsent (the snapshot before a create)

    func testAnAbsentPlistIsAnEmptyStoreBeforeACreate() throws {
        XCTAssertEqual(try SmartMailboxStore(directory: dir.path).listOrEmptyIfAbsent().count, 0, "no file yet")
        let missingDirectory = dir.appendingPathComponent("never-created").path
        XCTAssertEqual(try SmartMailboxStore(directory: missingDirectory).listOrEmptyIfAbsent().count, 0)

        try write([mailbox("A", "a", [["Header": "subject", "Expression": "x"]])], "SyncedSmartMailboxes.plist")
        XCTAssertEqual(try SmartMailboxStore(directory: dir.path).listOrEmptyIfAbsent().map(\.mailbox.id), ["A"])
    }

    func testOnlyAnAbsentFileIsEmptyOtherFailuresStillThrow() throws {
        try Data("not a plist".utf8).write(to: dir.appendingPathComponent("SyncedSmartMailboxes.plist"))
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).listOrEmptyIfAbsent()) { error in
            XCTAssertEqual((error as? SmartMailboxError)?.code, "SMART_MAILBOX_STORE_UNREADABLE")
        }
        try XCTSkipIf(getuid() == 0, "root reads through permission bits")
        // A directory that cannot be searched: the file's existence is unknown, not "absent".
        try write([Any](), "SyncedSmartMailboxes.plist")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        XCTAssertThrowsError(try SmartMailboxStore(directory: dir.path).listOrEmptyIfAbsent()) { error in
            XCTAssertEqual((error as? SmartMailboxError)?.code, "SMART_MAILBOX_STORE_UNREADABLE")
            XCTAssertTrue(error.localizedDescription.contains("Full Disk Access"), error.localizedDescription)
        }
    }

    func testDefaultDirectoryFollowsMailStoragePath() {
        XCTAssertEqual(SmartMailboxStore.defaultDirectory, EnvelopeIndexReader.mailStoragePath + "/MailData")
    }

    /// An unread count that is not a plist integer is no count.
    // spec-example: smart-mailboxes / plist scalar types
    func testAnUnreadCountThatIsNotAnIntegerIsAbsent() throws {
        try write([mailbox("A", "a", [["Header": "subject", "Expression": "x"]]),
                   mailbox("B", "b", [["Header": "subject", "Expression": "y"]]),
                   mailbox("C", "c", [["Header": "subject", "Expression": "z"]])], "SyncedSmartMailboxes.plist")
        try write(["A": ["MailboxUnreadCount": true], "B": ["MailboxUnreadCount": 2.5], "C": ["MailboxUnreadCount": 3]],
                  "SmartMailboxesLocalProperties.plist")
        let listed = try SmartMailboxStore(directory: dir.path).list()
        XCTAssertEqual(listed.map(\.unreadCount), [nil, nil, 3])
    }

    // MARK: - Entries that cannot be told apart or read (#763 fix round 2)

    private func listError() -> String {
        do { _ = try SmartMailboxStore(directory: dir.path).list(); return "listed" }
        catch { return "\(error)" }
    }

    // spec-example: smart-mailboxes / store entries that cannot be identified
    func testTwoEntriesWithOneIdMakeTheStoreUnreadable() throws {
        let one = mailbox("A", "first", [["Header": "subject", "Expression": "x"]])
        let nested = mailbox("A", "second", [["Header": "subject", "Expression": "y"]])
        let folder: [String: Any] = ["MailboxID": "F", "MailboxName": "folder", "MailboxChildren": [nested]]
        try write([one, folder], "SyncedSmartMailboxes.plist")
        let message = listError()
        XCTAssertTrue(message.contains("storeUnreadable"), message)
        XCTAssertTrue(message.contains("2 smart mailboxes share the id A"), message)
    }

    // spec-example: smart-mailboxes / store entries that cannot be identified
    func testAnEntryThatCannotBeIdentifiedMakesTheStoreUnreadable() throws {
        let good = mailbox("A", "first", [["Header": "subject", "Expression": "x"]])
        var nameless = mailbox("B", "x", [["Header": "subject", "Expression": "y"]]); nameless["MailboxName"] = 7
        var idless = mailbox("C", "third", [["Header": "subject", "Expression": "z"]]); idless["MailboxID"] = nil
        for (label, entries) in [("a name that is not a string", [good, nameless] as [Any]), ("no id", [good, idless]),
                                 ("an entry that is not a dictionary", [good, "oops"])] {
            try write(entries, "SyncedSmartMailboxes.plist")
            let message = listError()
            XCTAssertTrue(message.contains("storeUnreadable"), "\(label): \(message)")
        }
        // An entry with neither criteria nor children is not shown to be a folder.
        try write([good, ["MailboxName": "no id"]], "SyncedSmartMailboxes.plist")
        XCTAssertTrue(listError().contains("storeUnreadable"))
        // Children that are not a list are not skipped either.
        var odd = good; odd["MailboxChildren"] = "none"
        try write([odd], "SyncedSmartMailboxes.plist")
        XCTAssertTrue(listError().contains("storeUnreadable"))
    }
}
