import CoreFoundation
import Foundation
import SQLite3

/// Coordinates to verify before one server operation. Never turn a local row
/// ID into a UID. A draft receipt is a selector, never authority for a write.
public struct LocalIMAPIdentity: Equatable, Sendable {
    public let accountID: String
    public let mailbox: String
    public let uid: UInt32
    public let uidValidity: UInt32
    public let messageID: String

    /// Byte for byte, as the first check compares the caller's values (#783). `String` equality also
    /// accepts canonically equivalent spellings, and a server may hold a mailbox under each of two.
    /// A new property has to be added here too.
    public static func == (a: Self, b: Self) -> Bool {
        func same(_ x: String, _ y: String) -> Bool { x.utf8.elementsEqual(y.utf8) }
        return a.uid == b.uid && a.uidValidity == b.uidValidity && same(a.accountID, b.accountID)
            && same(a.mailbox, b.mailbox) && same(a.messageID, b.messageID)
    }

    public static func draftReceipt(accountID: String, mailbox: String, uid: UInt32,
                                    uidValidity: UInt32, messageID: String) -> Self? {
        guard UUID(uuidString: accountID) != nil, !mailbox.isEmpty,
              uid > 0, uid != .max, uidValidity > 0, validMessageID(messageID) else { return nil }
        return Self(accountID: accountID, mailbox: mailbox, uid: uid, uidValidity: uidValidity, messageID: messageID)
    }

    public enum Failure: String, Error, LocalizedError {
        case index, identity, mailbox, generation
        public var errorDescription: String? {
            switch self {
            case .index: return "The local index cannot supply IMAP identity evidence."
            case .identity: return "The local row has no unambiguous, synchronized server identity."
            case .mailbox: return "The local IMAP mailbox cannot be addressed exactly."
            case .generation: return "The mailbox has no verifiable local UIDVALIDITY."
            }
        }
    }

    /// Reject a malformed or repeated identifier before it is ever put in a
    /// command. The server's envelope and search results must confirm it too.
    static func validMessageID(_ id: String) -> Bool {
        guard (5...998).contains(id.utf8.count), id.hasPrefix("<"), id.hasSuffix(">") else { return false }
        let inner = id.dropFirst().dropLast()
        return inner.utf8.allSatisfy { (33...126).contains($0) && $0 != 60 && $0 != 62 }
            && inner.split(separator: "@", omittingEmptySubsequences: false).count == 2
            && !inner.hasPrefix("@") && !inner.hasSuffix("@")
    }

    /// Read only Info.plist in the selected mailbox. A slash encoded in a
    /// component is not a reliable path separator. No symbolic link or special
    /// file is followed, and the property list must fit the bound.
    static func generation(at storage: URL, account: String, components: [String]) throws -> UInt32 {
        let folder = components.reduce(storage.appendingPathComponent(account, isDirectory: true)) {
            $0.appendingPathComponent($1 + ".mbox", isDirectory: true)
        }
        guard let bytes = try? LocalMailFile.read(folder.appendingPathComponent("Info.plist"), limit: 1024 * 1024),
              let plist = try? PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        else { throw Failure.generation }
        let text: String
        switch plist["UIDVALIDITY"] {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            text = number.stringValue
        case let value as String: text = value
        default: throw Failure.generation
        }
        guard text.utf8.allSatisfy({ (48...57).contains($0) }), let generation = UInt32(text),
              generation != 0 else { throw Failure.generation }
        return generation
    }
}

extension EnvelopeIndexReader {
    /// A single statement checks that the primary mailbox, server row, UID,
    /// flags and global message agree, with no pending action for this row.
    /// Even a second, inconsistent server link prevents this write.
    public func localIMAPIdentity(rowID: Int, storage: URL) throws -> LocalIMAPIdentity {
        typealias Failure = LocalIMAPIdentity.Failure
        guard let db, rowID > 0 else { throw Failure.index }
        let sql = """
            SELECT b.url, s.remote_id, g.message_id_header
            FROM messages m
            JOIN mailboxes b ON b.ROWID=m.mailbox
            JOIN message_global_data g ON g.ROWID=m.global_message_id AND g.message_id=m.message_id
            JOIN server_messages s ON s.message=m.ROWID
            WHERE m.ROWID=? AND m.message_id<>0
              AND m.mailbox=m.remote_mailbox AND s.mailbox=m.mailbox
              AND typeof(m.remote_id)='integer' AND typeof(s.remote_id)='integer'
              AND m.remote_id=s.remote_id
              AND m.deleted=0 AND s.deleted=0 AND (m.flags & 2)=0
              AND m.read=s.read AND m.read=(m.flags & 1)
              AND m.flagged=s.flagged AND m.flagged=((m.flags & 16)<>0)
              AND (SELECT COUNT(*) FROM server_messages WHERE message=m.ROWID)=1
              AND NOT EXISTS (SELECT 1 FROM action_messages
                              WHERE message=m.ROWID OR destination_message=m.ROWID)
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.index }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int64(statement, 1, Int64(rowID)) == SQLITE_OK else { throw Failure.index }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw Failure.identity }
        func string(_ column: Int32, limit: Int32) throws -> String {
            guard sqlite3_column_type(statement, column) == SQLITE_TEXT,
                  sqlite3_column_bytes(statement, column) <= limit,
                  let bytes = sqlite3_column_text(statement, column),
                  let text = String(bytes: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, column))),
                                    encoding: .utf8), !text.utf8.contains(0) else { throw Failure.identity }
            return text
        }
        let url = try string(0, limit: 8192)
        let messageID = try string(2, limit: 998)
        guard let uid = UInt32(exactly: sqlite3_column_int64(statement, 1)), uid > 0, uid != .max,
              LocalIMAPIdentity.validMessageID(messageID), sqlite3_step(statement) == SQLITE_DONE
        else { throw Failure.identity }
        guard let location = MailboxURL.decode(url), location.scheme == "imap",
              UUID(uuidString: location.accountUUID) != nil,
              url.removingPercentEncoding != nil, !location.pathComponents.isEmpty,
              location.pathComponents.allSatisfy({ component in
                  !component.isEmpty && component != "." && component != ".." && !component.utf8.contains(0x2F)
                      && !component.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
              }) else { throw Failure.mailbox }
        let generation = try LocalIMAPIdentity.generation(at: storage, account: location.accountUUID,
                                                         components: location.pathComponents)
        return LocalIMAPIdentity(accountID: location.accountUUID, mailbox: location.mailboxPath,
                                 uid: uid, uidValidity: generation, messageID: messageID)
    }
}
