import Foundation
import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763) task 2.1: `list_smart_mailboxes` end to end through
/// `executeToolCall`, over a synthetic `MailData` directory. Smart mailboxes exist only in
/// Mail's plist store, so the tool has no AppleScript path; throwing script seams count any
/// script that would reach Mail, and every test asserts there were none.
final class SmartMailboxToolTests: XCTestCase {
    private final class Scripts: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func add(_ script: String) { lock.lock(); seen.append(script); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return seen }
    }

    private func installSeams() async -> Scripts {
        let scripts = Scripts()
        await MailController.shared.setTestSeams(scriptRunner: { script in
            scripts.add(script)
            throw MailError.operationFailed("SmartMailboxToolTests: no Mail in this test")
        }, refusal: nil, scriptListRunner: { script in
            scripts.add(script)
            throw MailError.operationFailed("SmartMailboxToolTests: no Mail in this test")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        return scripts
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("smart763-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func writeIndex(at path: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(path, &db) == SQLITE_OK,
              sqlite3_exec(db, "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY)", nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxToolTests", code: 1)
        }
    }

    private func writePlist(_ value: Any, to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).write(to: url)
    }

    private func makeServer(root: URL, smartMailboxDirectory: URL) async throws -> CheAppleMailMCPServer {
        let index = root.appendingPathComponent("Envelope Index").path
        try writeIndex(at: index)
        return try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: [:], smartMailboxDirectory: smartMailboxDirectory.path)
    }

    /// Canonical JSON text, so a bool emitted as a number, an omitted key and a null all differ.
    private func canonical(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    // spec-example: smart-mailboxes / Mixed supported and unsupported criteria
    // spec-example: smart-mailboxes / Smart mailbox inside a folder
    // spec-example: smart-mailboxes / listed entry
    func testListsEditableAndRawCriteriaInTheDocumentedShape() async throws {
        let scripts = await installSeams()
        let root = try makeRoot()
        let mailData = root.appendingPathComponent("MailData", isDirectory: true)
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)

        // The shape Mail writes: outer AND, the junk exclusion, one "user criteria" compound.
        // Trash is excluded (include_trash false); sent is not (include_sent true).
        let editable: [String: Any] = [
            "MailboxID": "AAAA-1111",
            "MailboxName": "Work recent",
            "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "NotInTrashMailbox"],
                [
                    "Header": "Compound",
                    "Name": "user criteria",
                    "AllCriteriaMustBeSatisfied": false,
                    "Criteria": [
                        ["Header": "from", "Expression": "boss@example.invalid"],
                        ["Header": "subject", "Qualifier": "BeginsWith", "Expression": "Re:"],
                        ["Header": "DateReceived", "Qualifier": "IsLessThan", "DateIsRelative": true,
                         "DateUnitType": 2, "Expression": "3"],
                        ["Header": "Flag", "Qualifier": "IsNotEqualTo", "Expression": "MessageIsFlagged"],
                        ["Header": "Flag", "Qualifier": "IsEqualTo", "Expression": "MessageIsRead"],
                        ["Header": "ContainsAttachments"],
                    ] as [Any],
                ] as [String: Any],
            ] as [Any],
        ]
        // Inside a folder; sent excluded, trash included; one criterion outside the mapping.
        let mixed: [String: Any] = [
            "MailboxID": "BBBB-2222",
            "MailboxName": "Mixed",
            "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3],
                [
                    "Header": "Compound",
                    "Name": "user criteria",
                    "AllCriteriaMustBeSatisfied": true,
                    "Criteria": [
                        ["Header": "from", "Expression": "a@example.invalid"],
                        ["Header": "Priority", "Qualifier": "IsGreaterThan", "Expression": "3"],
                    ] as [Any],
                ] as [String: Any],
            ] as [Any],
        ]
        let folder: [String: Any] = [
            "MailboxID": "FFFF-0000",
            "MailboxName": "A folder",
            "MailboxChildren": [mixed],
        ]
        try writePlist([editable, folder], to: mailData.appendingPathComponent("SyncedSmartMailboxes.plist"))
        try writePlist(["AAAA-1111": ["MailboxUnreadCount": 4]],
                       to: mailData.appendingPathComponent("SmartMailboxesLocalProperties.plist"))

        let server = try await makeServer(root: root, smartMailboxDirectory: mailData)
        let text = try await server.executeToolCall(name: "list_smart_mailboxes", arguments: [:])
        let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8))

        let expected: [[String: Any]] = [
            [
                "id": "AAAA-1111", "name": "Work recent", "match": "any",
                "include_sent": true, "include_trash": false, "editable": true, "unread_count": 4, "in_folder": false,
                "criteria": [
                    ["field": "from", "qualifier": "contains", "value": "boss@example.invalid", "editable": true],
                    ["field": "subject", "qualifier": "begins_with", "value": "Re:", "editable": true],
                    ["field": "date_received", "qualifier": "in_last",
                     "value": ["amount": 3, "unit": "weeks"], "editable": true],
                    ["field": "flagged", "value": false, "editable": true],
                    ["field": "read_status", "value": "read", "editable": true],
                    ["field": "has_attachment", "editable": true],
                ] as [Any],
            ],
            [
                "id": "BBBB-2222", "name": "Mixed", "match": "all",
                "include_sent": false, "include_trash": true, "editable": false, "unread_count": NSNull(), "in_folder": true,
                "criteria": [
                    ["field": "from", "qualifier": "contains", "value": "a@example.invalid", "editable": true],
                    ["field": NSNull(), "header": "Priority", "qualifier_raw": "IsGreaterThan",
                     "expression_raw": "3", "editable": false],
                ] as [Any],
            ],
        ]
        XCTAssertEqual(try canonical(decoded), try canonical(expected), text)
        XCTAssertTrue(scripts.all.isEmpty, "no AppleScript may run: \(scripts.all)")
    }

    func testRawCriterionWithoutQualifierOrExpressionListsNulls() async throws {
        let scripts = await installSeams()
        let root = try makeRoot()
        let mailData = root.appendingPathComponent("MailData", isDirectory: true)
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)
        let mailbox: [String: Any] = [
            "MailboxID": "CCCC-3333", "MailboxName": "Odd",
            "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                 "Criteria": [["Header": "IsVIP"]] as [Any]] as [String: Any],
            ] as [Any],
        ]
        try writePlist([mailbox], to: mailData.appendingPathComponent("SyncedSmartMailboxes.plist"))

        let server = try await makeServer(root: root, smartMailboxDirectory: mailData)
        let text = try await server.executeToolCall(name: "list_smart_mailboxes", arguments: [:])
        let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8))
        let expected: [[String: Any]] = [[
            "id": "CCCC-3333", "name": "Odd", "match": "all",
            "include_sent": true, "include_trash": true, "editable": false, "unread_count": NSNull(), "in_folder": false,
            "criteria": [["field": NSNull(), "header": "IsVIP", "qualifier_raw": NSNull(),
                          "expression_raw": NSNull(), "editable": false]] as [Any],
        ]]
        XCTAssertEqual(try canonical(decoded), try canonical(expected), text)
        XCTAssertTrue(scripts.all.isEmpty, "no AppleScript may run: \(scripts.all)")
    }

    // spec-example: smart-mailboxes / Store unreadable
    func testMissingStoreFailsWithTheStoreCodeAndNeverReachesMail() async throws {
        let scripts = await installSeams()
        let root = try makeRoot()
        let mailData = root.appendingPathComponent("MailData", isDirectory: true)  // never created

        let server = try await makeServer(root: root, smartMailboxDirectory: mailData)
        do {
            let text = try await server.executeToolCall(name: "list_smart_mailboxes", arguments: [:])
            XCTFail("expected SMART_MAILBOX_STORE_UNREADABLE, got: \(text)")
        } catch {
            XCTAssertTrue(error.localizedDescription.hasPrefix("SMART_MAILBOX_STORE_UNREADABLE"),
                          error.localizedDescription)
        }
        XCTAssertEqual(scripts.all.count, 0, "no AppleScript fallback: \(scripts.all)")
    }

    func testTheToolIsRegisteredReadOnlyWithNoArguments() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "list_smart_mailboxes" })
        XCTAssertEqual(tool.annotations.readOnlyHint, true)
        XCTAssertEqual(tool.annotations.destructiveHint, false)
        let description = tool.description ?? ""
        XCTAssertTrue(description.contains("SyncedSmartMailboxes.plist"), description)
        XCTAssertTrue(description.contains("Full Disk Access"), description)
        XCTAssertTrue(description.contains("editable"), description)
    }
}
