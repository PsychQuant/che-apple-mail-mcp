import Foundation
import MailSQLite

/// A user-selected read scope. No writer, native mailbox proof or mutation
/// resolver consumes these paths.
struct LocalMailboxRoles {
    let directory: URL
    let reader: EnvelopeIndexReader?
    let appAccess: MailAccessPolicy

    typealias Paths = [String: [String]]
    private static let filename = "mailbox-roles.json"
    private static let invalid = MailError.operationFailed(
        "MAILBOX_ROLES_INVALID: mailbox-roles.json must be a readable version 1 role map with exact account UUIDs and nonempty path components.")

    /// Only absence means no configuration. Reject duplicate JSON keys,
    /// linked files and special files. The host supplies the directory.
    func configuration() throws -> [String: Paths] {
        let data: Data
        do {
            guard let contents = try LocalMailFile.read(directory.appendingPathComponent(Self.filename),
                                                        limit: 1024 * 1024) else { return [:] }
            data = contents
        } catch { throw Self.invalid }
        guard let root = decodeUniqueMemberJSON(data) as? [String: Any], root.count == 2,
              let version = root["version"] as? NSNumber, String(cString: version.objCType) != "c",
              version.stringValue == "1", let accounts = root["accounts"] as? [String: Paths],
              !accounts.isEmpty else { throw Self.invalid }
        let known = Set(perAccountSpecialMailboxes.map(\.key))
        var seen = Set<UUID>()
        for (id, paths) in accounts {
            guard let uuid = UUID(uuidString: id), seen.insert(uuid).inserted,
                  !paths.isEmpty, Set(paths.keys).isSubset(of: known),
                  // Two roles may not name the same path; paths are compared as written, so two
                  // Unicode spellings of a name are two paths.
                  Set(paths.values.map { $0.map { Array($0.utf8) } }).count == paths.count else { throw Self.invalid }
            for path in paths.values {
                guard !path.isEmpty, path.allSatisfy({ !$0.isEmpty && !$0.contains("\0") }) else {
                    throw Self.invalid
                }
            }
        }
        return accounts
    }

    /// Every configured role for this account must have exactly one indexed match.
    static func verified(_ paths: Paths, in rows: [IndexedMailbox]) throws -> [String: IndexedMailbox] {
        try paths.mapValues { components in
            let matches = rows.filter { $0.matches(components) }
            guard matches.count == 1, let only = matches.first else {
                throw MailError.operationFailed("MAILBOX_ROLE_UNRESOLVED: a configured mailbox path has no unique match in this account.")
            }
            return only
        }
    }

    /// A nil answer explicitly permits the caller's legacy native read in auto.
    /// Once a role was configured, a failed lookup must never widen the scope.
    private func read<T>(_ tool: String, accountId: String?, needsDrafts: Bool = false,
                         body: (EnvelopeIndexReader, String, [String: IndexedMailbox]) throws -> T) throws -> T? {
        guard let id = accountId, !id.isEmpty, let paths = try configuration()[id],
              !needsDrafts || paths["drafts"] != nil else {
            if appAccess == .auto { return nil }
            throw MailAccessPolicy.unavailable(tool, "Supply an account_id with the required role in mailbox-roles.json.")
        }
        guard let reader else {
            let detail = "The Envelope Index is required to verify configured roles. " + FullDiskAccessHelp.unavailableSuffix()
            if appAccess == .never { throw MailAccessPolicy.unavailable(tool, detail) }
            throw MailError.operationFailed("MAILBOX_ROLE_UNRESOLVED: " + detail)
        }
        let version = try reader.mailboxDataVersion()
        // The account's own mailboxes: a `local` row that carries its id is an On My Mac mailbox.
        let rows = (try reader.indexedMailboxes()[id] ?? []).filter { $0.url.scheme != "local" }
        let result = try body(reader, id, Self.verified(paths, in: rows))
        guard try version == reader.mailboxDataVersion() else {
            throw MailError.operationFailed("MAILBOX_ROLE_UNRESOLVED: the index changed during the read. Retry the lookup.")
        }
        return result
    }

    func getSpecialMailboxes(accountId: String?) throws -> [String: Any]? {
        try read("get_special_mailboxes", accountId: accountId) { reader, id, roles in
            var result: [String: Any] = ["account_id": id, "account_name": reader.accountName(for: id),
                                         "source": "configured"]
            for (key, row) in roles {
                let components = row.url.pathComponents
                result[key] = row.url.mailboxName
                result[key + "_path_components"] = components
                // Left out when a component holds a slash by bytes (a combining mark can follow it)
                // or a control character: the joined path would not say where components end.
                if !components.contains(where: { component in
                    component.utf8.contains(0x2F)
                        || component.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
                }) {
                    result[key + "_path"] = components.joined(separator: "/")
                }
            }
            return result
        }
    }

    func listDrafts(accountId: String?) throws -> [[String: Any]]? {
        try read("list_drafts", accountId: accountId, needsDrafts: true) { reader, _, roles in
            guard let drafts = roles["drafts"] else { throw Self.invalid }
            return try reader.configuredDrafts(in: drafts).map {
                // The configured path says where to look, not what each message is (#786).
                ["id": $0.id, "subject": $0.subject, "is_draft": $0.isDraft.map { $0 as Any } ?? NSNull(),
                 "source": "configured"]
            }
        }
    }
}
