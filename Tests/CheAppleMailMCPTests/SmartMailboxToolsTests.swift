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

    /// The listing as the server wires it (#763 evaluation, #777 roles and access policy): roles
    /// from mailbox-roles.json first, Mail only for what they leave open, and never under `never`.
    private func query(_ arguments: [String: Value] = ["id": .string("one")],
                       access: MailAccessPolicy = .never,
                       control: (any SmartMailboxMailControl)? = nil) async throws -> [String: Any] {
        guard case .string(let id)? = arguments["id"] else { throw MailError.invalidParameter("id is required") }
        let limit = try SmartMailboxMessages.limit(from: arguments["limit"])
        var listing = SmartMailboxMessages(store: SmartMailboxStore(directory: root.path), reader: reader,
                                           control: control ?? MailController.shared)
        listing.appAccess = access
        let roles = LocalMailboxRoles(directory: root, reader: reader, appAccess: access)
        listing.configuredRoles = { try roles.configuration() }
        return try await listing.run(id: id, limit: limit)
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
        XCTAssertEqual(tools.map(\.name).sorted(), ["create_smart_mailbox", "list_smart_mailbox_messages",
                                                    "list_smart_mailboxes", "update_smart_mailbox"])
        XCTAssertTrue(tools.filter { $0.name.hasPrefix("list_") }.allSatisfy { $0.annotations.readOnlyHint == true })
        // Both write tools drive Mail's own editor, so `never` refuses them.
        XCTAssertTrue(MailToolRoute.requiresMail.names.contains("create_smart_mailbox"))
        XCTAssertTrue(MailToolRoute.requiresMail.names.contains("update_smart_mailbox"))
        XCTAssertEqual(ToolAccess.of("list_smart_mailbox_messages"), .readMail)
        XCTAssertEqual(ToolAccess.of("list_smart_mailboxes"), .readLocal)
    }

    // spec-example: smart-mailboxes / configured roles and access policy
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

    // spec-example: smart-mailboxes / configured roles and access policy
    func testLocalOnlySmartMailboxExcludesDeletedAndEachConfiguredRole() async throws {
        await forbidScripts()
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        try configure([account: paths])
        let listed = try SmartMailboxStore(directory: root.path).list().map(SmartMailboxJSON.listed)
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

    /// Under `never` the two writing tools are refused before anything is read or opened.
    // spec-example: smart-mailboxes / configured roles and access policy
    func testWritingToolsAreRefusedUnderNever() async throws {
        await forbidScripts()
        try store([read])
        let server = try await CheAppleMailMCPServer(databasePath: index, initialSync: false,
                                                     classificationDirectory: root, appAccess: .never,
                                                     smartMailboxDirectory: root.path)
        let definition: [String: Value] = ["name": .string("n"), "match": .string("all"),
            "criteria": .array([.object(["field": .string("flagged"), "value": .bool(true)])])]
        for (tool, arguments) in [("create_smart_mailbox", definition),
                                  ("update_smart_mailbox", definition.merging(["id": .string("one")]) { $1 })] {
            do {
                _ = try await server.executeToolCall(name: tool, arguments: arguments)
                XCTFail("\(tool) ran under never")
            } catch { XCTAssertTrue(error.localizedDescription.contains("MAIL_APP_DISABLED"), "\(error)") }
        }
    }

    private struct Proof: SmartMailboxMailControl {
        let verified: Bool
        var beforeProof: @Sendable () throws -> Void = {}
        var accounts: [String] = []
        func listAccountIdsComplete() async throws -> [String] { accounts }
        func smartMailboxAccessibilityTrusted() async -> Bool { false }
        func fillSmartMailboxEditor(_ plan: SmartMailboxEditorPlan, timeout: TimeInterval,
                                    beforeConfirm: @escaping @Sendable () -> String?) async throws -> SmartMailboxEditorReport {
            throw MailError.operationFailed("the listing never opens the editor")
        }
        func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any] {
            ["account_id": accountId ?? "", "junk": "Spam", "sent": "Sent", "trash": "Deleted"]
        }
        func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof {
            try beforeProof()
            return SpecialMailboxPathProof(version: 1, count: candidates.count,
                results: candidates.indices.map { .init(index: $0, available: true, matches: verified) })
        }
    }

    // spec-example: smart-mailboxes / configured roles and access policy
    func testAutoConfirmsMissingRolesAndRejectsStaleOrNegativeProof() async throws {
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        let indexPath = index
        func run(_ control: Proof) async throws -> [String: Any] {
            var control = control; control.accounts = [account]
            return try await query(access: .auto, control: control)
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
