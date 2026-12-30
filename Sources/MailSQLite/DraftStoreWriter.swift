import Foundation
import SQLite3

/// #472 — writes ONE draft into Mail's Envelope Index exactly the way Mail
/// writes a not-yet-uploaded draft, for the opt-in experimental direct-draft
/// path. This is the only write path into the store in this codebase;
/// `.claude/rules/r-must-direct-db.md` carries the matching exception.
///
/// The row shapes are the ones validated live twice in #463 (S6, Round 2): the
/// rows below in a single `BEGIN IMMEDIATE` transaction, the .emlx renamed into
/// place inside it (so the `messages` row is never visible without its file),
/// `WriteTransactionGeneration` + 1, and `alleged_change_identifier` (the IMAP
/// sync token) never touched. Mail's own triggers maintain mailbox counts,
/// subjects and global-data cleanup.
public final class DraftStoreWriter {

    /// #476 — one To or Cc recipient as Mail records it: `displayName` goes into
    /// `addresses.comment` as decoded text, '' when the recipient has none.
    public struct Recipient: Equatable {
        public enum Kind: Int64 { case to = 0, cc = 1 }   // `recipients.type`
        public let address: String
        public let displayName: String
        public let kind: Kind

        public init(address: String, displayName: String, kind: Kind) {
            self.address = address; self.displayName = displayName; self.kind = kind
        }
    }

    /// Every row that had the Message-ID of a reply's original, and the files of the copies that were compared.
    public struct Original {
        public let messageIdHash: Int64
        public let rows: [EnvelopeIndexReader.MessageLocation]
        public let files: [EmlxParser.FileState]

        public init(messageIdHash: Int64, rows: [EnvelopeIndexReader.MessageLocation], files: [EmlxParser.FileState]) {
            self.messageIdHash = messageIdHash; self.rows = rows; self.files = files
        }
    }

    public struct Draft {
        public let mailboxRowId: Int64
        public let mailboxURL: String
        public let senderAddressRowId: Int64
        /// To entries first, then Cc entries; `position` is the index in this list (#476). The
        /// initializer puts the To entries first whatever order it is given, keeping the order within
        /// each kind (#831).
        public let recipients: [Recipient]
        /// The Message-ID hashes of the draft's `References`, in order; empty for a draft that is no reply (#478).
        public let references: [Int64]
        /// For a reply: what its original was chosen from. The write fails when that is not so any more (#478).
        public var original: Original?
        public var toAddresses: [String] { recipients.filter { $0.kind == .to }.map(\.address) }
        public let subject: String
        public let messageIdHash: Int64
        public let messageIdHeader: String
        public let documentUUID: UUID
        public let size: Int
        public let flags: Int64
        public let date: Date

        public init(mailboxRowId: Int64, mailboxURL: String, senderAddressRowId: Int64, recipients: [Recipient],
                    references: [Int64] = [], subject: String, messageIdHash: Int64, messageIdHeader: String, documentUUID: UUID,
                    size: Int, flags: Int64, date: Date) {
            self.mailboxRowId = mailboxRowId; self.mailboxURL = mailboxURL
            self.senderAddressRowId = senderAddressRowId
            self.recipients = recipients.filter { $0.kind == .to } + recipients.filter { $0.kind == .cc }
            self.references = references
            self.subject = subject; self.messageIdHash = messageIdHash; self.messageIdHeader = messageIdHeader
            self.documentUUID = documentUUID; self.size = size; self.flags = flags; self.date = date
        }

        /// Bare To recipients only, as the direct write recorded them before #476.
        public init(mailboxRowId: Int64, mailboxURL: String, senderAddressRowId: Int64, toAddresses: [String],
                    subject: String, messageIdHash: Int64, messageIdHeader: String, documentUUID: UUID,
                    size: Int, flags: Int64, date: Date) {
            self.init(mailboxRowId: mailboxRowId, mailboxURL: mailboxURL, senderAddressRowId: senderAddressRowId,
                      recipients: toAddresses.map { Recipient(address: $0, displayName: "", kind: .to) },
                      subject: subject, messageIdHash: messageIdHash, messageIdHeader: messageIdHeader,
                      documentUUID: documentUUID, size: size, flags: flags, date: date)
        }
    }

    public struct Inserted: Equatable {
        public let messageRowId: Int64
        public let conversationId: Int64
        public let globalDataRowId: Int64
        public let actionRowId: Int64
        public let messageIdHash: Int64
        public let emlxPath: String
        /// The directory levels this insert created for `emlxPath`, shallowest first; `rollback`
        /// removes them again while they are empty (#503).
        public let createdDirectories: [String]
        /// Whether the write added `message_references` rows; only then does `rollback` touch that table (#478).
        public let isReply: Bool

        init(messageRowId: Int64, conversationId: Int64, globalDataRowId: Int64, actionRowId: Int64,
             messageIdHash: Int64, emlxPath: String, createdDirectories: [String] = [],
             isReply: Bool = false) {
            self.messageRowId = messageRowId; self.conversationId = conversationId
            self.globalDataRowId = globalDataRowId; self.actionRowId = actionRowId
            self.messageIdHash = messageIdHash; self.emlxPath = emlxPath
            self.createdDirectories = createdDirectories; self.isReply = isReply
        }
    }

    /// Test-only (#503): where placing the .emlx, or its cleanup, has got to. Production never
    /// sets `placementHook`; a test uses it to see that a step ran, to change the store's
    /// directories at that point, or to make placement fail. A throw is handled like any failure
    /// of the write, except at `cleanedUp`, where the write has failed already and it is ignored.
    enum PlacementStep: Equatable {
        /// This level was missing when `makeDirectories` looked; its mkdir comes next (#666).
        case creatingDirectory(String)
        case directoriesReady(String)
        case filePlaced(String)
        /// A failed insert has removed its file and directories; its ROLLBACK comes next (#666).
        case cleanedUp
    }

    var placementHook: ((PlacementStep) throws -> Void)?

    public enum WriteError: Error, Equatable {
        case open(String), sql(String), noEmlxPath, emlxExists(String), emlxWrite(String),
             alreadyUploaded, unexpectedMailbox,
             originalChanged,      // before anything was written (#478)
             notBegun(String),     // the store refused the write transaction; nothing was written (#478)
             notReversed(String)   // a failed write that its own cleanup did not undo (#478)
    }

    /// The `messages` columns the insert was verified against (macOS 27.2,
    /// Mail 16.0). Any difference means the schema moved and the path is off.
    static let verifiedMessageColumns = [
        "ROWID", "message_id", "global_message_id", "remote_id", "document_id", "sender", "subject_prefix",
        "subject", "summary", "date_sent", "date_received", "mailbox", "remote_mailbox", "flags", "read",
        "flagged", "deleted", "size", "conversation_id", "date_last_viewed", "list_id_hash", "unsubscribe_type",
        "searchable_message", "brand_indicator", "display_date", "color", "type", "fuzzy_ancestor",
        "automated_conversation", "root_status", "flag_color", "is_urgent",
    ]

    /// Columns written (or read) in the other tables; extra columns there are fine.
    static let requiredColumns: [String: [String]] = [
        "message_global_data": ["message_id", "validation_state", "model_high_impact", "message_id_header"],
        "subjects": ["subject"],
        "conversations": ["conversation_id", "flags", "sync_key"],
        "conversation_id_message_id": ["conversation_id", "message_id", "date_sent"],
        "recipients": ["message", "address", "type", "position"],
        "searchable_messages": ["message_id", "message", "transaction_id", "message_body_indexed", "reindex_type"],
        "local_message_actions": ["mailbox", "source_mailbox", "destination_mailbox", "action_type", "user_initiated"],
        "action_messages": ["action", "action_phase", "message", "remote_id", "destination_message"],
        "properties": ["key", "value"],
        "addresses": ["address", "comment"],
        "mailboxes": ["url", "total_count"],
        "server_messages": ["message", "mailbox"],
    ]

    /// The table only a reply writes (#478), so only a reply requires it.
    static let replyColumns = ["message_references": ["message", "reference", "is_originator"]]

    private var db: OpaquePointer?

    public init(databasePath: String) throws {
        guard sqlite3_open_v2(databasePath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db); db = nil
            throw WriteError.open(msg)
        }
        sqlite3_busy_timeout(db, 5000)
        _ = try? exec("PRAGMA foreign_keys = ON")
    }

    deinit { sqlite3_close(db) }

    // MARK: - Checks and lookups

    /// Empty when the store matches what the insert was verified against.
    public func schemaDrift(forReply: Bool = false) -> [String] {
        var drift: [String] = []
        let messages = columns("messages")
        if messages != Self.verifiedMessageColumns {
            drift.append("messages columns differ from the verified set")
        }
        let required = Self.requiredColumns.merging(forReply ? Self.replyColumns : [:]) { $1 }
        for (table, needed) in required.sorted(by: { $0.key < $1.key }) {
            let have = Set(columns(table))
            if have.isEmpty { drift.append("\(table) missing"); continue }
            let missing = needed.filter { !have.contains($0) }
            if !missing.isEmpty { drift.append("\(table) lacks \(missing.joined(separator: ","))") }
        }
        // Both refuse; a read that failed is not reported as a missing row (#659).
        do {
            if try scalarInt("SELECT seq FROM sqlite_sequence WHERE name = 'messages'") == nil {
                drift.append("sqlite_sequence has no messages row")
            }
        } catch {
            logReadFailure("sqlite_sequence", error)
            drift.append("sqlite_sequence could not be read")
        }
        return drift
    }

    /// The `mailboxes` row of an account whose decoded path equals `pathComponents`.
    public func mailboxRow(accountUUID: String, pathComponents: [String]) -> (rowId: Int64, url: String)? {
        var hits: [(Int64, String)] = []
        do {
            try query("SELECT ROWID, url FROM mailboxes WHERE url LIKE ?", [.text("%://\(accountUUID)/%")]) { st in
                let url = String(cString: sqlite3_column_text(st, 1))
                if let parsed = MailboxURL.decode(url), parsed.accountUUID == accountUUID,
                   parsed.pathComponents == pathComponents {
                    hits.append((sqlite3_column_int64(st, 0), url))
                }
            }
        } catch {
            // A scan that stopped early cannot say there is exactly one row (#618).
            logReadFailure("mailboxes", error)
            return nil
        }
        return hits.count == 1 ? hits[0] : nil
    }

    /// The `addresses` row this account's messages already use as sender for
    /// `address` (case-insensitive), most used first — Mail reuses one row
    /// (address + display name) per account identity.
    public func senderRow(address: String, accountUUID: String) -> (rowId: Int64, displayName: String)? {
        var result: (Int64, String)?
        do {
            try query("""
                SELECT a.ROWID, a.comment, count(*) AS c FROM messages m
                JOIN addresses a ON a.ROWID = m.sender JOIN mailboxes mb ON mb.ROWID = m.mailbox
                WHERE a.address = ? COLLATE NOCASE AND mb.url LIKE ?
                GROUP BY a.ROWID ORDER BY c DESC LIMIT 1
                """, [.text(address), .text("%://\(accountUUID)/%")]) { st in
                let comment = sqlite3_column_text(st, 1).map { String(cString: $0) } ?? ""
                result = (sqlite3_column_int64(st, 0), comment)
            }
        } catch {
            logReadFailure("sender", error)
            return nil
        }
        return result
    }

    /// `messages.read` of the inserted draft; nil when it cannot be told. A read that
    /// fails says why on stderr; a read that works and finds no row does not (#653).
    public func readFlag(_ ins: Inserted) -> Bool? {
        do {
            return try scalarInt("SELECT read FROM messages WHERE ROWID = \(ins.messageRowId)").map { $0 != 0 }
        } catch {
            logReadFailure("messages.read", error)
            return nil
        }
    }

    /// What the upload wait loop acts on. A failed read is not an answer: `remoteId`
    /// stays nil and `actionQueued` stays true, so the loop keeps looking and ends as
    /// pending instead of reporting an upload nobody observed (#630). Only a read that
    /// worked and found no row means "not queued".
    public func uploadState(_ ins: Inserted) -> (remoteId: Int64?, actionQueued: Bool) {
        var remote: Int64?
        do {
            remote = try scalarInt("SELECT remote_id FROM messages WHERE ROWID = \(ins.messageRowId)")
        } catch {
            logReadFailure("messages.remote_id", error)
        }
        let queued: Bool
        do {
            queued = (try scalarInt("SELECT count(*) FROM local_message_actions WHERE ROWID = \(ins.actionRowId)") ?? 0) > 0
        } catch {
            logReadFailure("local_message_actions", error)
            queued = true
        }
        return (remote, queued)
    }

    // MARK: - Write

    /// Reads the draft's recipient rows back after the last write, as the last step before `COMMIT`:
    /// one count, then one query per recipient (#476, #831, #836). It is needed because a
    /// trigger can skip an insert without an error (RAISE(IGNORE)), set a value to NULL, remove a row
    /// in a later write of the transaction, or rewrite the address row a recipient points at, and the
    /// MIME would then name a recipient the store does not. Each expected row must be matched by
    /// exactly one stored row with integer `type` and `position`, the expected address row, and that
    /// row's address (under the column's collation) and name (byte for byte); the counts must agree.
    ///
    /// Known limit: under Mail's `NOCASE` address column, an address row rewritten only in letter case
    /// passes. Seeing that would need the spelling the row had when it was looked up (#836).
    private func verifyRecipients(message mid: Int64,
                                  expected: [(id: Int64, type: Int64, address: String, name: String)]) throws {
        let differ = WriteError.sql("recipient rows differ from the expected rows")
        guard try scalarInt("SELECT count(*) FROM recipients WHERE message = ?", [.int(mid)]) == Int64(expected.count) else {
            throw differ
        }
        for (position, r) in expected.enumerated() {
            let matches = try scalarInt("""
                SELECT count(*) FROM recipients rc JOIN addresses a ON a.ROWID = rc.address
                WHERE rc.message = ? AND typeof(rc.type) = 'integer' AND typeof(rc.position) = 'integer'
                  AND rc.type = ? AND rc.position = ? AND rc.address = ?
                  AND a.address = ? AND a.comment = ? COLLATE BINARY
                """, [.int(mid), .int(r.type), .int(Int64(position)), .int(r.id), .text(r.address), .text(r.name)])
            guard matches == 1 else { throw differ }
        }
    }

    /// Reads the reply's reference rows back before `COMMIT`, for the reason `verifyRecipients` does (#478).
    private func verifyReferences(message mid: Int64, expected: [Int64]) throws {
        var stored: [Int64?] = []
        var flags: [Int64?] = []
        func integer(_ st: OpaquePointer?, _ column: Int32) -> Int64? {
            sqlite3_column_type(st, column) == SQLITE_INTEGER ? sqlite3_column_int64(st, column) : nil
        }
        try query("SELECT reference, is_originator FROM message_references WHERE message = ? ORDER BY ROWID", [.int(mid)]) { st in
            stored.append(integer(st, 0))
            flags.append(integer(st, 1))
        }
        guard stored == expected, flags == expected.indices.map({ $0 == 0 ? 1 : 0 }) else {
            throw WriteError.sql("reference rows differ from the expected rows")
        }
    }

    /// The other rows a reply stores differently from a plain draft, and the conversation it must have
    /// of its own. `subject` is compared as the column itself compares, because an existing row is reused;
    /// the header carries the caller's spelling.
    private func verifyReplyRow(message mid: Int64, conversation: Int64, messageIdHash: Int64, prefix: String?, subject: String) throws {
        let matches = try scalarInt("""
            SELECT count(*) FROM messages m
            JOIN subjects s ON s.ROWID = m.subject
            JOIN conversations c ON c.conversation_id = m.conversation_id
            JOIN conversation_id_message_id l ON l.conversation_id = m.conversation_id
            WHERE m.ROWID = ? AND typeof(m.root_status) = 'integer' AND m.root_status = 0 AND m.message_id = l.message_id
              AND m.subject_prefix IS ? COLLATE BINARY AND s.subject = ? AND m.conversation_id = ? AND l.message_id = ?
              AND (SELECT count(*) FROM conversation_id_message_id WHERE conversation_id = m.conversation_id) = 1
            """, [.int(mid), prefix.map(Value.text) ?? .null, .text(subject), .int(conversation), .int(messageIdHash)])
        guard matches == 1 else { throw WriteError.sql("reply rows differ from the expected rows") }
    }

    /// Mail keeps the `Re: ` of a reply apart from the bare subject it shares with the original (#478).
    static func splitReplyPrefix(_ subject: String) -> (prefix: String?, subject: String) {
        // By bytes: a combining mark after the space would join it into one Character.
        let prefix = "Re: "
        guard subject.utf8.starts(with: prefix.utf8), subject.utf8.count > prefix.utf8.count else { return (nil, subject) }
        return (prefix, String(decoding: subject.utf8.dropFirst(prefix.utf8.count), as: UTF8.self))
    }

    /// The write lock is held, so the rows read here stay as they are until the write is done. The files do not:
    /// Mail can change one after this look. Looking before the lock would miss what Mail changes while this call
    /// waits for it; so the look is here and kept short: one query, and no file is opened (#478).
    private func requireUnchanged(_ original: Original) throws {
        guard let db else { throw WriteError.sql("the store is not open") }
        guard try EnvelopeIndexReader.messages(withMessageIdHash: original.messageIdHash, limit: original.rows.count + 1, in: db) == original.rows,
              original.files.allSatisfy(\.isCurrent) else {
            throw WriteError.originalChanged
        }
    }

    public func insert(_ d: Draft, emlx: Data) throws -> Inserted {
        let now = Int64(d.date.timeIntervalSince1970)
        do { try exec("BEGIN IMMEDIATE") } catch { throw WriteError.notBegun("\(error)") }
        var placed: String?
        var created: [String] = []
        do {
            guard let url = try scalarText("SELECT url FROM mailboxes WHERE ROWID = \(d.mailboxRowId)"),
                  url == d.mailboxURL, url.hasPrefix("imap://") else { throw WriteError.unexpectedMailbox }
            if let original = d.original { try requireUnchanged(original) }
            // #476: Mail keys `addresses` on (address NOCASE, comment BINARY) and keeps the
            // decoded display name in `comment`; an existing row is reused, never changed.
            var recipientIds: [(id: Int64, type: Int64, address: String, name: String)] = []
            for r in d.recipients {
                // An existing exact row is reused; a row is inserted only when none holds exactly this
                // address and name, so a store without the unique key gets no duplicate (#476).
                // `comment` is compared exactly even if a store's column compares otherwise: when the
                // store refuses the name and no exact row exists, the write fails here and the call
                // takes the GUI path.
                let lookup = "SELECT ROWID FROM addresses WHERE address = ? AND comment = ? COLLATE BINARY"
                let key: [Value] = [.text(r.address), .text(r.displayName)]
                var found = try scalarInt(lookup, key)
                if found == nil {
                    try run("INSERT OR IGNORE INTO addresses(address, comment) VALUES (?, ?)", key)
                    found = try scalarInt(lookup, key)
                }
                guard let id = found else { throw WriteError.sql("recipient address row missing") }
                recipientIds.append((id, r.kind.rawValue, r.address, r.displayName))
            }
            try run("INSERT INTO conversations(flags, sync_key) VALUES (0, NULL)")
            let cid = sqlite3_last_insert_rowid(db)
            let isReply = !d.references.isEmpty
            let (prefix, subject) = isReply ? Self.splitReplyPrefix(d.subject) : (nil, d.subject)
            try run("INSERT OR IGNORE INTO subjects(subject) VALUES (?)", [.text(subject)])
            guard let sid = try scalarInt("SELECT ROWID FROM subjects WHERE subject = ?", [.text(subject)]) else {
                throw WriteError.sql("subject row missing")
            }
            try run("INSERT INTO message_global_data(message_id, validation_state, model_high_impact, message_id_header) VALUES (?, 17940, 0, ?)",
                    [.int(d.messageIdHash), .text(d.messageIdHeader)])
            let gid = sqlite3_last_insert_rowid(db)
            guard let seq = try scalarInt("SELECT seq FROM sqlite_sequence WHERE name = 'messages'") else {
                throw WriteError.sql("no messages sequence")
            }
            let mid = seq + 1   // what AUTOINCREMENT assigns; the write lock is held
            try run("""
                INSERT INTO messages (ROWID, message_id, global_message_id, remote_id, document_id, sender, subject_prefix,
                    subject, summary, date_sent, date_received, mailbox, remote_mailbox, flags, read, flagged, deleted, size,
                    conversation_id, date_last_viewed, list_id_hash, unsubscribe_type, searchable_message, brand_indicator,
                    display_date, color, type, fuzzy_ancestor, automated_conversation, root_status, flag_color, is_urgent)
                VALUES (?, ?, ?, NULL, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, 1, 0, 0, ?, ?, ?, 0, NULL, ?, NULL, ?, NULL, 5, -2, 0, ?, 0, 0)
                """, [.int(mid), .int(d.messageIdHash), .int(gid), .blob(uuidBytes(d.documentUUID)), .int(d.senderAddressRowId),
                      prefix.map(Value.text) ?? .null, .int(sid), .int(now), .int(now), .int(d.mailboxRowId), .int(d.mailboxRowId), .int(d.flags),
                      .int(Int64(d.size)), .int(cid), .int(now), .int(mid), .int(now),
                      .int(isReply ? 0 : 1)])   // root_status: 0 for a reply, as Mail writes it (#478)
            placed = try placeEmlx(emlx, rowId: mid, mailboxURL: d.mailboxURL, created: &created)
            try placementHook?(.filePlaced(placed!))
            try run("INSERT INTO conversation_id_message_id(conversation_id, message_id, date_sent) VALUES (?, ?, ?)",
                    [.int(cid), .int(d.messageIdHash), .int(now)])
            // Positions run on from the To entries into the Cc entries, as in Mail's own rows (#476).
            for (position, r) in recipientIds.enumerated() {
                // OR ABORT: a store whose key would replace an earlier row of this draft fails the
                // write instead of silently losing a recipient (#476).
                try run("INSERT OR ABORT INTO recipients(message, address, type, position) VALUES (?, ?, ?, ?)",
                        [.int(mid), .int(r.id), .int(r.type), .int(Int64(position))])
            }
            // One row per reference, the first as the originator, as Mail writes a reply (#478).
            for (index, reference) in d.references.enumerated() {
                // OR ABORT: no reference row may replace one of another message (#478).
                try run("INSERT OR ABORT INTO message_references(message, reference, is_originator) VALUES (?, ?, ?)",
                        [.int(mid), .int(reference), .int(index == 0 ? 1 : 0)])
            }
            try run("INSERT INTO searchable_messages(message_id, message, transaction_id, message_body_indexed, reindex_type) VALUES (?, ?, 1, 1, 0)",
                    [.int(mid), .int(mid)])
            try run("INSERT INTO local_message_actions(mailbox, source_mailbox, destination_mailbox, action_type, user_initiated) VALUES (?, NULL, ?, 2, 1)",
                    [.int(d.mailboxRowId), .int(d.mailboxRowId)])
            let aid = sqlite3_last_insert_rowid(db)
            try run("INSERT INTO action_messages(action, action_phase, message, remote_id, destination_message) VALUES (?, 3, NULL, NULL, ?)",
                    [.int(aid), .int(mid)])
            guard let wtg = try scalarInt("SELECT value FROM properties WHERE key = 'WriteTransactionGeneration'") else {
                throw WriteError.sql("no WriteTransactionGeneration")
            }
            try run("UPDATE properties SET value = ? WHERE key = 'WriteTransactionGeneration'", [.int(wtg + 1)])
            if isReply {
                try verifyReferences(message: mid, expected: d.references)
                try verifyReplyRow(message: mid, conversation: cid, messageIdHash: d.messageIdHash, prefix: prefix, subject: subject)
            }
            try verifyRecipients(message: mid, expected: recipientIds)   // after every write, right before COMMIT (#476, #831)
            try exec("COMMIT")
            return Inserted(messageRowId: mid, conversationId: cid, globalDataRowId: gid, actionRowId: aid,
                            messageIdHash: d.messageIdHash, emlxPath: placed!, createdDirectories: created,
                            isReply: isReply)
        } catch {
            // The file and directories go before ROLLBACK, while the write lock is held: ROLLBACK gives
            // the row id back, and another write could then place its own file at the same path (#666).
            // Gone only when it was removed, or the system says there is none: a check that cannot look is no proof.
            let fileGone = placed.map { unlink($0) == 0 || errno == ENOENT } ?? true
            removeCreatedDirectories(created)
            try? placementHook?(.cleanedUp)
            // SQLite may have rolled back by itself; then ROLLBACK fails and no transaction is open. The
            // lock was gone before the cleanup in that case, so another write that had already placed its
            // own file at the same path would lose it (known limit; the paths are not compared by identity).
            let rolledBack = (try? exec("ROLLBACK")) != nil || sqlite3_get_autocommit(db) != 0
            guard rolledBack, fileGone else {
                let left = [rolledBack ? nil : "the transaction could not be rolled back",
                            fileGone ? nil : "the draft's message file could not be removed"].compactMap { $0 }
                throw WriteError.notReversed("\(error); " + left.joined(separator: "; "))
            }
            throw error
        }
    }

    /// Exact reverse of `insert`. Refuses once a `server_messages` row exists:
    /// Mail has uploaded it, and cleanup must then go through Mail, not SQL.
    /// A check that cannot be read refuses too, with the SQLite error (#618).
    public func rollback(_ ins: Inserted) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            if ((try scalarInt("SELECT count(*) FROM server_messages WHERE message = \(ins.messageRowId)")) ?? 0) > 0 {
                throw WriteError.alreadyUploaded
            }
            try run("DELETE FROM action_messages WHERE destination_message = ?", [.int(ins.messageRowId)])
            try run("DELETE FROM local_message_actions WHERE ROWID = ?", [.int(ins.actionRowId)])
            try run("DELETE FROM recipients WHERE message = ?", [.int(ins.messageRowId)])
            try run("DELETE FROM searchable_messages WHERE message_id = ?", [.int(ins.messageRowId)])
            try run("DELETE FROM conversation_id_message_id WHERE conversation_id = ? AND message_id = ?",
                    [.int(ins.conversationId), .int(ins.messageIdHash)])
            if ins.isReply {
                try run("DELETE FROM message_references WHERE message = ?", [.int(ins.messageRowId)])
            }
            try run("DELETE FROM messages WHERE ROWID = ?", [.int(ins.messageRowId)])
            try run("DELETE FROM conversations WHERE conversation_id = ?", [.int(ins.conversationId)])
            if ins.isReply, try scalarInt("SELECT count(*) FROM message_references WHERE message = ?", [.int(ins.messageRowId)]) != 0 {
                throw WriteError.sql("a reference row of the draft was not deleted")
            }
            try exec("COMMIT")
        } catch {
            _ = try? exec("ROLLBACK")
            throw error
        }
        // After COMMIT: until then a reader sees the row, and must find its file. The row id is not
        // given back here (deleting the row leaves `sqlite_sequence` as it is), so no later write gets this path.
        try? FileManager.default.removeItem(atPath: ins.emlxPath)
        removeCreatedDirectories(ins.createdDirectories)
    }

    // MARK: - File

    /// `created` gets the directory levels this call made, shallowest first, even when it throws,
    /// so the caller can remove them (#503).
    private func placeEmlx(_ data: Data, rowId: Int64, mailboxURL: String, created: inout [String]) throws -> String {
        guard let path = EmlxParser.newEmlxPath(rowId: Int(rowId), mailboxURL: mailboxURL) else {
            throw WriteError.noEmlxPath
        }
        let fm = FileManager.default
        let dir = (path as NSString).deletingLastPathComponent
        try makeDirectories(dir, created: &created)
        try placementHook?(.directoriesReady(dir))
        guard !fm.fileExists(atPath: path) else { throw WriteError.emlxExists(path) }
        let tmp = "\(dir)/.direct-draft-\(rowId)-\(UUID().uuidString).tmp"
        do {
            try data.write(to: URL(fileURLWithPath: tmp))
            try fm.moveItem(atPath: tmp, toPath: path)
        } catch {
            try? fm.removeItem(atPath: tmp)
            throw WriteError.emlxWrite(error.localizedDescription)
        }
        return path
    }

    /// Creates `dir` and its missing ancestors one level at a time with mkdir(2), appending to
    /// `created` only the levels this call's own mkdir made. A level that exists, or that another
    /// process creates first (EEXIST), is not this call's and is never removed (#503).
    private func makeDirectories(_ dir: String, created: inout [String]) throws {
        var missing: [String] = []
        var level = dir
        while !isDirectory(level) {
            missing.append(level)
            let parent = (level as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != level else { break }
            level = parent
        }
        for level in missing.reversed() {
            try placementHook?(.creatingDirectory(level))
            if mkdir(level, 0o777) == 0 {
                created.append(level)
                continue
            }
            let code = errno
            if code == EEXIST, isDirectory(level) { continue }
            throw WriteError.emlxWrite("could not create \(level): \(String(cString: strerror(code)))")
        }
    }

    private func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Removes the levels `makeDirectories` created, deepest first, with rmdir(2). A level that is
    /// gone is skipped. A directory that is not empty (Mail wrote into it meanwhile) stays, and so
    /// does everything above it. Any other failure stops the removal the same way and is written to
    /// stderr, also when something that is no directory now has that path (ENOTDIR). Never throws;
    /// the write's own outcome is what the caller reports (#503).
    ///
    /// Known limit: the levels are paths, not identities. A directory that another process removed
    /// and created again is removed too, while it is empty. Comparing (st_dev, st_ino) first would
    /// narrow that and not close it, like the gap before Mail writes into a directory it found (#666).
    private func removeCreatedDirectories(_ dirs: [String]) {
        for dir in dirs.reversed() {
            if rmdir(dir) == 0 { continue }
            let code = errno
            if code == ENOENT { continue }
            if code != ENOTEMPTY && code != EEXIST {
                logCleanupFailure(dir, code)
            }
            return
        }
    }

    private func logCleanupFailure(_ dir: String, _ code: Int32) {
        // The throwing overload: a closed stderr must not abort the server (#346).
        try? FileHandle.standardError.write(contentsOf: Data(
            "DraftStoreWriter: could not remove created directory \(dir) (\(String(cString: strerror(code))))\n".utf8))
    }

    private func uuidBytes(_ u: UUID) -> Data {
        withUnsafeBytes(of: u.uuid) { Data($0) }
    }

    // MARK: - SQLite helpers

    private enum Value { case int(Int64), text(String), blob(Data), null }

    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw WriteError.sql(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
            throw WriteError.sql(String(cString: sqlite3_errmsg(db)))
        }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(st, idx, v)
            case .text(let v): sqlite3_bind_text(st, idx, v, -1, transient)
            case .blob(let v): _ = v.withUnsafeBytes { sqlite3_bind_blob(st, idx, $0.baseAddress, Int32(v.count), transient) }
            case .null: sqlite3_bind_null(st, idx)
            }
        }
        return st
    }

    private func run(_ sql: String, _ args: [Value] = []) throws {
        let st = try prepare(sql, args)
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_DONE else { throw WriteError.sql(String(cString: sqlite3_errmsg(db))) }
    }

    private func scalarInt(_ sql: String, _ args: [Value] = []) throws -> Int64? {
        let st = try prepare(sql, args)
        defer { sqlite3_finalize(st) }
        guard try stepHasRow(st), sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(st, 0)
    }

    private func scalarText(_ sql: String, _ args: [Value] = []) throws -> String? {
        let st = try prepare(sql, args)
        defer { sqlite3_finalize(st) }
        guard try stepHasRow(st), let c = sqlite3_column_text(st, 0) else { return nil }
        return String(cString: c)
    }

    private func query(_ sql: String, _ args: [Value], _ row: (OpaquePointer?) -> Void) throws {
        let st = try prepare(sql, args)
        defer { sqlite3_finalize(st) }
        while try stepHasRow(st) { row(st) }
    }

    /// The gates answer nil or empty, which names no cause, so it goes to stderr.
    private func logReadFailure(_ what: String, _ error: Error) {
        // The throwing overload: a closed stderr must not abort the server (#346).
        try? FileHandle.standardError.write(contentsOf: Data(
            "DraftStoreWriter: \(what) read failed (\(error))\n".utf8))
    }

    /// A row, the end of the results, or a throw (#618). A failed read must not
    /// look like an empty answer: to `rollback`, "no rows" means "not uploaded".
    private func stepHasRow(_ st: OpaquePointer?) throws -> Bool {
        let code = sqlite3_step(st)
        switch code {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw WriteError.sql("\(String(cString: sqlite3_errmsg(db))) (SQLite result code \(code))")
        }
    }

    private func columns(_ table: String) -> [String] {
        var names: [String] = []
        do {
            try query("SELECT name FROM pragma_table_info(?)", [.text(table)]) { st in
                names.append(String(cString: sqlite3_column_text(st, 0)))
            }
        } catch {
            logReadFailure("\(table) columns", error)
            return []   // reads as drift, never as a partial column list
        }
        return names
    }
}
