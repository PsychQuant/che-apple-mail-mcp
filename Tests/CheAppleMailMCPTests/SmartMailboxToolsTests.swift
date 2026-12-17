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
            // The example asks for `never`; `auto` refuses the same way, before any script.
            for access in [MailAccessPolicy.never, .auto] {
                do {
                    _ = try await query(access: access)
                    XCTFail("unsupported criterion was skipped under \(access)")
                } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_NOT_EVALUABLE"), "\(error)") }
            }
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

    /// Through the server's own dispatch: the policy and the configured roles reach the listing.
    // spec-example: smart-mailboxes / configured roles and access policy
    func testTheServerPassesThePolicyAndTheConfiguredRolesToTheListing() async throws {
        await forbidScripts()
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        func server(_ access: MailAccessPolicy) async throws -> CheAppleMailMCPServer {
            try await CheAppleMailMCPServer(databasePath: index, initialSync: false, classificationDirectory: root,
                                            accountMapping: [account: "a@example.invalid"], appAccess: access,
                                            smartMailboxDirectory: root.path)
        }
        // Nothing configured: `never` may not ask Mail, so the roles are unresolved.
        do {
            _ = try await server(.never).executeToolCall(name: "list_smart_mailbox_messages", arguments: ["id": .string("one")])
            XCTFail("listed without any established exclusion")
        } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)") }
        // Configured: the same call lists, from the configuration alone.
        try configure([account: paths])
        let raw = try await server(.never).executeToolCall(name: "list_smart_mailbox_messages", arguments: ["id": .string("one")])
        let page = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
        XCTAssertEqual(page["exclusion_source"] as? String, "configured")
        XCTAssertEqual(ids(page), ["10", "20", "70"])
    }

    private func ids(_ page: [String: Any]) -> [String] {
        ((page["messages"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }.sorted()
    }

    /// An account whose roles are all configured is still checked against Mail's account list
    /// once that list has been read for another account: one Mail no longer has is left out.
    // spec-example: smart-mailboxes / configured roles and Mail's account list
    func testAConfiguredAccountMailNoLongerListsIsLeftOut() async throws {
        try sql("INSERT INTO mailboxes(ROWID, url) VALUES (12,'imap://\(other)/Spam'), (13,'imap://\(other)/Sent'), (14,'imap://\(other)/Deleted')")
        try store([read])
        try configure([account: ["junk": ["Spam"], "sent": ["Sent"], "trash": ["Deleted"]]])
        var mail = Proof(verified: true); mail.accounts = [other]
        let page = try await query(access: .auto, control: mail)
        XCTAssertEqual(ids(page), ["30", "70"], "the configured account's mail is not listed: Mail no longer has it")
        XCTAssertEqual(page["exclusion_source"] as? String, "mixed")
    }

    /// Mailboxes left out on the strength of Mail's account list alone are not reported as `local`.
    // spec-example: smart-mailboxes / configured roles and Mail's account list
    func testAnExclusionByMailsAccountListIsNotReportedAsLocal() async throws {
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        var mail = Proof(verified: true); mail.accounts = ["99999999-9999-4999-8999-999999999999"]
        let page = try await query(access: .auto, control: mail)
        XCTAssertEqual(ids(page), ["70"])
        XCTAssertEqual(page["exclusion_source"] as? String, "mail")
    }

    /// A configured path is compared as written: another Unicode spelling of the name is not it.
    // spec-example: smart-mailboxes / configured roles and access policy
    func testAConfiguredPathIsComparedAsWritten() async throws {
        await forbidScripts()
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3; "
            + "INSERT INTO mailboxes(ROWID, url) VALUES (15,'imap://\(account)/Cafe%CC%81')")
        try store([read])
        try configure([account: ["junk": ["Caf\u{E9}"], "sent": ["Sent"], "trash": ["Deleted"]]])
        do {
            _ = try await query()
            XCTFail("the decomposed spelling was taken for the configured mailbox")
        } catch { XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)") }
    }

    /// One mailbox cannot be two roles, whichever source established each.
    // spec-example: smart-mailboxes / configured roles and access policy
    func testOneMailboxEstablishedAsTwoRolesIsRefused() async throws {
        try sql("DELETE FROM messages WHERE mailbox=3; DELETE FROM mailboxes WHERE ROWID=3")
        try store([read])
        try configure([account: ["junk": ["Deleted"]]])
        var mail = Proof(verified: true); mail.accounts = [account]
        do {
            _ = try await query(access: .auto, control: mail)
            XCTFail("Deleted was accepted as junk (configured) and as trash (Mail)")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"), "\(error)")
            XCTAssertTrue(error.localizedDescription.contains("two roles"), "\(error)")
        }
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
