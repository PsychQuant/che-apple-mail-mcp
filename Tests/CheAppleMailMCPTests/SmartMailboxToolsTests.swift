import MCP
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

final class SmartMailboxToolsTests: LocalMailboxRoleFixture {
    private let read: [String: Any] = ["Header": "Flag", "Qualifier": "IsNotEqualTo", "Expression": "MessageIsRead"]

    private func store(_ criteria: [Any], duplicate: Bool = false) throws {
        let entries: [[String: Any]] = [
            ["Header": "NotInJunkMailbox"], ["Header": "NotInTrashMailbox"],
            ["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3],
            ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true, "Criteria": criteria]
        ]
        let definition: [String: Any] = ["MailboxID": "one", "MailboxName": "Unread",
            "MailboxAllCriteriaMustBeSatisfied": true, "MailboxCriteria": entries]
        try PropertyListSerialization.data(fromPropertyList: duplicate ? [definition, definition] : [definition],
                                            format: .binary, options: 0)
            .write(to: root.appendingPathComponent("SyncedSmartMailboxes.plist"))
    }

    private func query(_ arguments: [String: Value] = ["id": .string("one")],
                       access: MailAccessPolicy = .never) async throws -> [String: Any] {
        try await SmartMailboxTools.messages(arguments: arguments, directory: root.path,
            rolesDirectory: root, reader: reader, appAccess: access)
    }

    private func forbidScripts() async {
        await MailController.shared.setTestSeams(scriptRunner: { _ in
            XCTFail("unexpected script")
            throw MailError.operationFailed("test script")
        }, refusal: nil, scriptListRunner: { _ in
            XCTFail("unexpected list script")
            throw MailError.operationFailed("test script")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
    }

    func testSmartMailboxReadToolsAreRegistered() {
        let tools = CheAppleMailMCPServer.defineTools().filter { $0.name.contains("smart_mailbox") }
        XCTAssertEqual(tools.map(\.name).sorted(), ["list_smart_mailbox_messages", "list_smart_mailboxes"])
        XCTAssertTrue(tools.allSatisfy { $0.annotations.readOnlyHint == true })
        XCTAssertEqual(ToolAccess.of("list_smart_mailbox_messages"), .readMail)
        XCTAssertEqual(ToolAccess.of("list_smart_mailboxes"), .readLocal)
    }

    // spectra-scenario: local-mail-readers / Smart mailbox proof is incomplete
    // spectra-scenario: local-mail-readers / Smart mailbox proof is incomplete / Unsupported body criterion
    func testUnknownCriteriaAndIncompleteExclusionsNeverBroadenQueries() async throws {
        await forbidScripts()
        for unknown: Any in [["Header": "Body", "Expression": "unsupported"],
                             ["Header": "subject", "Expression": "first", "Qualifier": 7] as [String: Any],
                             "malformed criterion", ["Header": "UnknownField"]] as [Any] {
            try store([read, unknown])
            do {
                _ = try await query(access: .auto)
                XCTFail("unsupported criterion was skipped")
            } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_NOT_EVALUABLE"), "\(error)") }
        }
        try store([read])
        try configure([account: paths])
        do {
            _ = try await query()
            XCTFail("the second account has no configured exclusions")
        } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)") }

        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try configure([account: ["junk": ["Spam"]]])
        do {
            _ = try await query()
            XCTFail("trash and sent roles must be known")
        } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)") }
    }

    func testLocalOnlySmartMailboxExcludesDeletedAndEachConfiguredRole() async throws {
        await forbidScripts()
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        try configure([account: paths])
        let listed = try SmartMailboxTools.list(directory: root.path)
        XCTAssertEqual(listed.first?["name"] as? String, "Unread")
        for access in [MailAccessPolicy.auto, .never] {
            let page = try await query(["id": .string("one"), "limit": .int(2)], access: access)
            XCTAssertEqual(page["evaluation"] as? String, "sqlite")
            XCTAssertEqual(page["exclusion_source"] as? String, "configured")
            XCTAssertEqual(page["truncated"] as? Bool, true)
            let rows = try XCTUnwrap(page["messages"] as? [[String: Any]])
            XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["10", "20"])
        }
        let page = try await query()
        let rows = try XCTUnwrap(page["messages"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }, ["10", "20", "70"])
    }

    func testBadLimitAndAmbiguousIdentifierAreRefusedBeforeRoleResolution() async throws {
        await forbidScripts()
        try store([read])
        for value: Value in [.int(0), .int(501), .double(2.5), .string("2"), .bool(true), .null] {
            do {
                _ = try await query(["id": .string("one"), "limit": value], access: .auto)
                XCTFail("accepted limit \(value)")
            } catch { XCTAssertTrue(error.localizedDescription.contains("limit"), "\(error)") }
        }
        try store([read], duplicate: true)
        do {
            _ = try await query(access: .auto)
            XCTFail("duplicate IDs cannot select a mailbox")
        } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_STORE_UNREADABLE"), "\(error)") }
    }

    private struct Proof: SmartMailboxMailControl {
        let verified: Bool
        var beforeProof: @Sendable () throws -> Void = {}
        func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any] {
            ["account_id": accountId ?? "", "junk": "Spam", "sent": "Sent", "trash": "Deleted"]
        }
        func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof {
            try beforeProof()
            return SpecialMailboxPathProof(version: 1, count: candidates.count,
                results: candidates.indices.map { .init(index: $0, available: true, matches: verified) })
        }
    }

    func testAutoConfirmsMissingRolesAndRejectsStaleOrNegativeProof() async throws {
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        let indexPath = index
        func run(_ control: Proof) async throws -> [String: Any] {
            try await SmartMailboxTools.messages(arguments: ["id": .string("one")], directory: root.path,
                rolesDirectory: root, reader: reader, appAccess: .auto, control: control)
        }
        let native = try await run(Proof(verified: true))
        XCTAssertEqual(native["exclusion_source"] as? String, "mail")
        try configure([account: ["junk": ["Spam"]]])
        let mixed = try await run(Proof(verified: true))
        XCTAssertEqual(mixed["exclusion_source"] as? String, "mixed")
        let changed = Proof(verified: true, beforeProof: {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_open(indexPath, &db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db, "DELETE FROM mailboxes WHERE ROWID=5", nil, nil, nil), SQLITE_OK)
        })
        for control in [Proof(verified: false), changed] {
            do {
                _ = try await run(control)
                XCTFail("unverified paths cannot be used")
            } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)") }
        }
    }
}
