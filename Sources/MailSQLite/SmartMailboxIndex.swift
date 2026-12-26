import Foundation
import SQLite3

/// One inventory of the indexed mailbox identities shared by smart mailbox
/// exclusions and configured roles. Never use a flattened path as an identifier.
public struct IndexedMailbox: Sendable {
    public let rowID: Int
    public let url: MailboxURL

    public func matches(_ components: [String]) -> Bool {
        // Mail's names are compared literally, including Unicode spelling.
        url.pathComponents.elementsEqual(components) { $0.utf8.elementsEqual($1.utf8) }
    }
}

extension EnvelopeIndexReader {
    /// No transaction is kept open across an async request to Mail. Check for
    /// external commits on this same read-only connection before using results.
    public func mailboxDataVersion() throws -> Int64 {
        guard let db else { throw MailSQLiteError.queryFailed("Database not open") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA data_version", -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Cannot check mailbox data version")
        }
        defer { sqlite3_finalize(stmt) }
        var version: Int64?
        try forEachRow(stmt, "Mailbox data version") { version = sqlite3_column_int64(stmt, 0) }
        guard let version else { throw MailSQLiteError.queryFailed("No mailbox data version") }
        return version
    }

    /// #763: scan complete mailbox rows, preserving encoded slashes inside a
    /// component. An unreadable URL cannot be silently omitted from exclusions.
    public func indexedMailboxes() throws -> [String: [IndexedMailbox]] {
        guard let db else { throw MailSQLiteError.queryFailed("Database not open") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT ROWID, url FROM mailboxes", -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Cannot read mailbox rows")
        }
        defer { sqlite3_finalize(stmt) }
        var accounts: [String: [IndexedMailbox]] = [:]
        try forEachRow(stmt, "Mailbox rows") {
            let raw = columnText(stmt, 1)
            guard raw.utf8.count == sqlite3_column_bytes(stmt, 1),
                  let url = MailboxURL.decode(raw), !url.scheme.isEmpty, !url.accountUUID.isEmpty,
                  raw.removingPercentEncoding != nil else {
                throw MailSQLiteError.queryFailed("An indexed mailbox URL is invalid")
            }
            accounts[url.accountUUID, default: []].append(
                IndexedMailbox(rowID: Int(sqlite3_column_int64(stmt, 0)), url: url))
        }
        return accounts
    }

    /// The caller has resolved the configured path to one row. Scope this
    /// query to that row only and pair the id and subject in the same SELECT.
    ///
    /// These are all undeleted messages of the mailbox, each with the draft status every other
    /// listing gives (nil: unknown). No row is dropped for its status (#786): a draft synced
    /// from a server or another device can carry no draft evidence, and reads `false` when the
    /// folder's name is not in `draftsFolderNames`, so a filter would lose drafts.
    public func configuredDrafts(in mailbox: IndexedMailbox) throws -> [(id: String, subject: String, isDraft: Bool?)] {
        guard let db else { throw MailSQLiteError.queryFailed("Database not open") }
        let sql = """
            SELECT m.ROWID, COALESCE(m.subject_prefix, '') || COALESCE(s.subject, ''), \(draftStatusSQL)
            FROM messages m LEFT JOIN subjects s ON s.ROWID = m.subject
            WHERE m.mailbox = ? AND m.deleted = 0 ORDER BY m.date_received DESC, m.ROWID DESC
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Cannot prepare configured draft listing")
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_int64(stmt, 1, Int64(mailbox.rowID)) == SQLITE_OK else {
            throw MailSQLiteError.queryFailed("Cannot bind configured drafts mailbox")
        }
        var rows: [(id: String, subject: String, isDraft: Bool?)] = []
        try forEachRow(stmt, "Configured drafts") {
            rows.append((String(sqlite3_column_int64(stmt, 0)), columnText(stmt, 1), Self.draftFlag(stmt, column: 2)))
        }
        return rows
    }
}
