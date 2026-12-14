import Foundation
import MCP
import MailSQLite

/// #763, read-only subset. Only these two native metadata questions are
/// available, and only to an auto-mode request missing configured exclusions.
protocol SmartMailboxMailControl: Sendable {
    func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any]
    func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof
}

extension MailController: SmartMailboxMailControl {}

enum SmartMailboxTools {
    static let definitions = [
        Tool(
            name: "list_smart_mailboxes",
            description: "Read smart mailbox definitions and stored unread counts from Mail’s local plist, including mailboxes inside folders. Requires Full Disk Access. Each row includes id, name, match, include_sent, include_trash, in_folder, unread_count (null if unknown), criteria and evaluable. Unsupported criteria are listed with evaluable=false. SMART_MAILBOX_STORE_UNREADABLE means the local store was missing, ambiguous or unreadable. No Mail automation.",
            inputSchema: .object(["type": .string("object"), "properties": .object([:])])
        ),
        Tool(
            name: "list_smart_mailbox_messages",
            description: "Evaluate a smart mailbox by id in the local Envelope Index. Supported criteria: from, any_recipient, subject, date_received, date_last_viewed, flagged, read_status, has_attachment. Returns messages (newest first), truncated, evaluation=sqlite and exclusion_source. Excludes junk, plus trash and sent unless included. Uses configured mailbox-roles.json paths per account. In auto only, missing exclusions require native Mail confirmation via Automation. No GUI. Requires Full Disk Access. SMART_MAILBOX_NOT_FOUND, SMART_MAILBOX_NOT_EVALUABLE, ENVELOPE_INDEX_UNAVAILABLE (see check_fda) or SMART_MAILBOX_EXCLUSIONS_UNRESOLVED return no messages.",
            inputSchema: .object([
                "type": .string("object"),
                "properties": .object([
                    "id": .object(["type": .string("string"), "description": .string("MailboxID from list_smart_mailboxes")]),
                    "limit": .object(["type": .string("integer"), "minimum": .int(1),
                                      "maximum": .int(500), "default": .int(50)])
                ]),
                "required": .array([.string("id")])
            ])
        )
    ]

    static func list(directory: String?) throws -> [[String: Any]] {
        try SmartMailboxStore(directory: directory ?? SmartMailboxStore.defaultDirectory).list().map(SmartMailboxJSON.listed)
    }

    static func messages(arguments: [String: Value], directory: String?, rolesDirectory: URL,
                         reader: EnvelopeIndexReader?, appAccess: MailAccessPolicy,
                         control: any SmartMailboxMailControl = MailController.shared) async throws -> [String: Any] {
        guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
            throw MailError.invalidParameter("id is required (a smart mailbox id from list_smart_mailboxes)")
        }
        let limit: Int
        switch arguments["limit"] {
        case nil: limit = 50
        case .int(let n)? where (1...500).contains(n): limit = n
        case .double(let n)? where (1...500).contains(n) && n.rounded() == n: limit = Int(n)
        default: throw MailError.invalidParameter("limit must be an integer from 1 to 500")
        }
        let store = SmartMailboxStore(directory: directory ?? SmartMailboxStore.defaultDirectory)
        guard let mailbox = try store.list().first(where: { $0.mailbox.id.utf8.elementsEqual(id.utf8) })?.mailbox else {
            throw MailError.operationFailed("SMART_MAILBOX_NOT_FOUND: select an id from list_smart_mailboxes.")
        }
        if case .notEvaluable(let reasons) = SmartMailboxQuery.plan(for: mailbox, exclusions: nil) {
            throw MailError.operationFailed("SMART_MAILBOX_NOT_EVALUABLE: " + reasons.joined(separator: "; "))
        }
        guard let reader else {
            throw MailError.operationFailed("ENVELOPE_INDEX_UNAVAILABLE: " + FullDiskAccessHelp.unavailableSuffix())
        }
        let roles = LocalMailboxRoles(directory: rolesDirectory, reader: reader, appAccess: appAccess)
        let version = try reader.mailboxDataVersion()
        let exclusions: (rows: SmartMailboxExclusionMailboxes, source: String)
        do {
            exclusions = try await resolve(mailbox, accounts: reader.indexedMailboxes(), roles: roles, control: control)
        } catch {
            throw MailError.operationFailed("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED: \(error.localizedDescription)")
        }
        let page = try reader.smartMailboxMessages(mailbox, exclusions: exclusions.rows, limit: limit,
                                                   now: Date(), calendar: .current)
        guard try version == reader.mailboxDataVersion() else {
            throw MailError.operationFailed("SMART_MAILBOX_EXCLUSIONS_UNRESOLVED: the index changed during the read. Retry the lookup.")
        }
        return ["evaluation": "sqlite", "exclusion_source": exclusions.source,
                "messages": page.results, "truncated": page.truncated]
    }

    private static func resolve(_ mailbox: SmartMailbox, accounts: [String: [IndexedMailbox]],
                                roles: LocalMailboxRoles, control: any SmartMailboxMailControl)
        async throws -> (SmartMailboxExclusionMailboxes, String) {
        var needed = ["junk"]
        if !mailbox.includeTrash { needed.append("trash") }
        if !mailbox.includeSent { needed.append("sent") }
        let configured = try roles.configuration()
        var excluded: [String: Set<Int>] = [:]
        var sources = Set<String>()
        for (id, rows) in accounts {
            // Mail's On My Mac store has no account-level special folders.
            if rows.allSatisfy({ $0.url.scheme == "local" }) { continue }
            guard isAccountUUID(id) else { throw MailError.operationFailed("An account UUID is unavailable.") }
            let local = try LocalMailboxRoles.verified(configured[id] ?? [:], in: rows)
            let missing = needed.filter { local[$0] == nil }
            for role in needed {
                if let row = local[role] {
                    excluded[role, default: []].insert(row.rowID)
                    sources.insert("configured")
                }
            }
            guard !missing.isEmpty else { continue }
            guard roles.appAccess == .auto else {
                throw MailError.operationFailed("Configure \(missing.joined(separator: ", ")) for each indexed account in mailbox-roles.json.")
            }
            let native = try await confirmedRows(missing, account: id, rows: rows, control: control)
            for (role, row) in native { excluded[role, default: []].insert(row.rowID) }
            sources.insert("mail")
        }
        return (.init(junk: excluded["junk"] ?? [], trash: excluded["trash"] ?? [], sent: excluded["sent"] ?? []),
                sources.count > 1 ? "mixed" : sources.first ?? "local")
    }

    private static func confirmedRows(_ required: [String], account: String, rows: [IndexedMailbox],
                                      control: any SmartMailboxMailControl) async throws -> [String: IndexedMailbox] {
        let unproven = MailError.operationFailed("Mail could not confirm every required exclusion for this account.")
        let names = try await control.getSpecialMailboxes(accountId: account, accountName: nil)
        guard names["account_id"] as? String == account else { throw unproven }
        let leaves = try required.map { role -> (key: String, leaf: String) in
            guard let name = names[role] as? String, !name.isEmpty else { throw unproven }
            return (role, name)
        }
        let candidates = specialMailboxPathCandidates(leaves: leaves,
            mailboxes: rows.map { ($0.url.mailboxPath, $0.url.pathComponents) })
        guard required.allSatisfy({ key in candidates.contains { $0.key == key } }) else { throw unproven }
        let proof = try await control.confirmSpecialMailboxPaths(accountId: account, candidates: candidates)
        let confirmed = confirmedSpecialMailboxPaths(candidates: candidates, proof: proof)
        guard confirmed.count == required.count, proof.results.allSatisfy(\.available) else { throw unproven }
        var paths: LocalMailboxRoles.Paths = [:]
        for result in proof.results where result.matches {
            let candidate = candidates[result.index]
            paths[candidate.key] = candidate.components
        }
        return try LocalMailboxRoles.verified(paths, in: rows)
    }
}
