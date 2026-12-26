import Foundation

/// Direct-from-filesystem attachment extraction for Apple Mail `.emlx`
/// files. This is the fast path used by `save_attachment`, bypassing
/// AppleScript IPC with Mail.app.
///
/// The flow, once the `.emlx` path is resolved via
/// `EmlxParser.resolveEmlxPath` (which transparently honors the
/// `mailStoragePathOverride` test hook from `EnvelopeIndexReader`):
///
/// 1. Load file bytes with `Data(contentsOf:)` (in-memory).
/// 2. Strip the Apple wrapper via `EmlxFormat.extractMessageData`.
/// 3. Split RFC 822 headers from body via `RFC822Parser.headerBodySplitOffset`.
/// 4. Walk the full MIME tree via `MIMEParser.parseAllParts` (non-lossy).
/// 5. Find the **first** part whose filename matches the requested
///    `attachmentName` (first-match semantics — see design.md).
/// 6. Return the decoded bytes; the caller publishes them.
///
/// The size limit for in-memory extraction is 100 MB per part. Anything
/// larger throws `MailSQLiteError.attachmentTooLarge`, which the
/// dispatcher catches and falls through to the AppleScript path. This
/// hybrid strategy avoids the complexity of a streaming rewrite while
/// keeping the fast path safe for typical email workloads.
extension EmlxParser {

    /// Hard limit (in bytes) for a single attachment part on the fast
    /// path. Parts larger than this throw `attachmentTooLarge` and are
    /// handled by the AppleScript fallback.
    public static let attachmentInMemoryLimit = 100 * 1024 * 1024  // 100 MB

    /// Extract an attachment's decoded bytes from the local Mail store. This
    /// module does not write them: every caller owns the filesystem write through
    /// a containment-checked, no-follow descent (#200, #402, #575). Matching is
    /// case-sensitive and compares against both `Content-Disposition: filename`
    /// (with RFC 2231/5987 decoding) and the legacy `Content-Type: name` parameter.
    ///
    /// - Throws: `MailSQLiteError.emlxNotFound`, `.emlxParseFailed`,
    ///   `.attachmentNotFound`, `.attachmentTooLarge`.
    public static func attachmentData(
        rowId: Int,
        mailboxURL: String,
        attachmentName: String,
        partId: String? = nil
    ) throws -> Data {
        // Step 1: resolve .emlx path. Reuses mailStoragePathOverride
        // transparently (task 4.6).
        guard let path = resolveEmlxPath(rowId: rowId, mailboxURL: mailboxURL) else {
            throw MailSQLiteError.emlxNotFound(
                messageId: rowId,
                path: "Could not resolve .emlx path for message \(rowId)"
            )
        }

        // Step 2: load file and strip Apple wrapper.
        let fileData = try Data(contentsOf: URL(fileURLWithPath: path))
        let messageData = try EmlxFormat.extractMessageData(from: fileData)

        // Step 3: split headers / body.
        let headers = RFC822Parser.parseHeaders(from: messageData)
        guard let bodyOffset = RFC822Parser.headerBodySplitOffset(in: messageData) else {
            throw MailSQLiteError.emlxParseFailed(
                "No header/body split found in message \(rowId)"
            )
        }
        let bodyData = Data(messageData[bodyOffset...])

        // Step 4: walk all parts non-lossy.
        let parts = MIMEParser.parseAllParts(bodyData, headers: headers)

        // Step 5: first-match by filename, checking both
        // Content-Disposition.filename and Content-Type.name. Matching is
        // exact and case-sensitive — users pass what list_attachments
        // returned, which is itself the SQLite-stored name.
        guard let part = parts.first(where: { matchesAttachmentName($0, attachmentName) }) else {
            throw MailSQLiteError.attachmentNotFound(name: attachmentName)
        }

        // Step 5b (#66): if the matched MIME part has no inline body, the
        // attachment binary lives in Apple Mail's sibling
        // `Attachments/<rowId>/<part_id>/<filename>` cache. This happens
        // for `.partial.emlx` messages (Mail.app extracts attachments to
        // the external folder after IMAP fetch and strips the base64 body
        // from the on-disk envelope to save space). Without this lookup
        // we would silently `data.write(...)` an empty `Data()` and lie
        // about success.
        if part.decodedData.isEmpty {
            // Name-based external lookup first (fast path), then the #183
            // name-free part-dir probe (Mail's on-disk filename can be a
            // degraded rendition of the MIME name — live-proven), then the #773
            // lookup for a name that has no usable Envelope Index row either.
            var degraded = DegradedNameLookup(
                emlxPath: path, rowId: rowId, body: bodyData, headers: headers)
            let externalURL = externalAttachmentURL(
                emlxPath: path, rowId: rowId, attachmentName: attachmentName)
                ?? partId.flatMap {
                    externalAttachmentPartFileURL(emlxPath: path, rowId: rowId, partId: $0)
                }
                ?? degraded.url(attachmentName: attachmentName, indexPartId: partId)
            if let externalURL {
                let externalBytes = try Data(contentsOf: externalURL)
                if externalBytes.count > attachmentInMemoryLimit {
                    throw MailSQLiteError.attachmentTooLarge(
                        name: attachmentName,
                        size: externalBytes.count,
                        limit: attachmentInMemoryLimit
                    )
                }
                return externalBytes
            }
            // Inline body empty AND no external file. #238: a part carrying
            // Apple's placeholder header was never fetched from the server —
            // surface the actionable "not downloaded" error instead of the
            // misleading "not found". Otherwise treat as missing so the
            // AppleScript fallback can have a turn. NEVER write a 0-byte
            // file: that's the silent-failure mode bug #66 was filed for.
            if part.headers["x-apple-content-length"] != nil {
                throw MailSQLiteError.attachmentNotDownloaded(name: attachmentName)
            }
            // #347 — a part by this name DOES exist and is empty. Distinct from
            // "no such part": the dispatcher may honor `allow_empty` here and
            // must never honor it for a name that matched nothing.
            //
            // But ONLY from a complete `.emlx`. A `.partial.emlx` is Mail
            // telling us it has not fetched the body — an empty part there
            // means "not downloaded yet", and answering `allow_empty` with a
            // 0-byte file would resurrect exactly the silent data loss #66/#314
            // exist to prevent. Pinned by
            // `testSaveAttachment_partialEmlxNoExternal_throwsAttachmentNotFound`,
            // which caught this the first time the condition was written too
            // broadly (#347 verify round 1).
            if path.hasSuffix(".partial.emlx") {
                throw MailSQLiteError.attachmentNotFound(name: attachmentName)
            }
            throw MailSQLiteError.attachmentEmpty(name: attachmentName)
        }

        // Size guard — large parts fall through to AppleScript streaming.
        let size = part.decodedData.count
        if size > attachmentInMemoryLimit {
            throw MailSQLiteError.attachmentTooLarge(
                name: attachmentName,
                size: size,
                limit: attachmentInMemoryLimit
            )
        }

        // Step 6: return decoded bytes (caller writes).
        return part.decodedData
    }

    /// Look up the externalised attachment binary that Apple Mail stores
    /// alongside a `.partial.emlx` message. Layout:
    ///
    /// ```
    /// <hashDir>/Messages/<rowId>.partial.emlx          ← envelope (no body)
    /// <hashDir>/Attachments/<rowId>/<part_id>/<filename>  ← real bytes
    /// ```
    ///
    /// The `<part_id>` subfolder is opaque to us (Apple Mail picks it
    /// based on the MIME tree at extraction time), so we walk every
    /// subdirectory and return the first match by filename.
    ///
    /// Returns `nil` if the `Attachments/<rowId>/` directory doesn't exist
    /// or contains no file matching `attachmentName`.
    private static func externalAttachmentURL(
        emlxPath: String,
        rowId: Int,
        attachmentName: String
    ) -> URL? {
        // #105 security: `attachmentName` is the email-sender-controlled MIME
        // filename. A name bearing a path separator or `.`/`..` is never a
        // valid single-segment attachment filename — and joining it via
        // `appendingPathComponent` would let a crafted email probe (and, via
        // `saveAttachment`, read) files outside `Attachments/<rowId>/`. Since
        // `list_attachments` now calls this for *every* attachment name, an
        // unguarded join would turn a passive listing into a filesystem
        // existence-oracle. Reject path-bearing names outright.
        guard !attachmentName.contains("/"),
              attachmentName != ".", attachmentName != ".." else {
            return nil
        }
        // emlxPath is `<hashDir>/Messages/<rowId>.{partial.,}emlx`. Walk up
        // two levels to get the hash dir, then descend into Attachments.
        let messagesDir = URL(fileURLWithPath: emlxPath).deletingLastPathComponent()
        let hashDir = messagesDir.deletingLastPathComponent()
        let attachmentsRoot = hashDir
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent("\(rowId)", isDirectory: true)

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: attachmentsRoot.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }

        // Each subdirectory is one MIME part; the file name inside should
        // match `attachmentName` byte-for-byte.
        guard let partIds = try? fm.contentsOfDirectory(atPath: attachmentsRoot.path) else {
            return nil
        }
        for partId in partIds {
            let candidate = attachmentsRoot
                .appendingPathComponent(partId, isDirectory: true)
                .appendingPathComponent(attachmentName)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// #183 — name-free probe: the single file inside
    /// `Attachments/<rowId>/<partId>/`, or nil. Mail writes the external cache
    /// under its OWN rendition of the filename, which can be degraded
    /// (`?`-substituted CJK + whitespace drift — live-proven on message
    /// 274368), so the byte-for-byte name match above can false-negative even
    /// though the bytes are right there. The part directory name, however,
    /// equals the Envelope Index `attachment_id`, and a part dir holds exactly
    /// one file — a deterministic, name-independent lookup. `partId` comes
    /// from our own SQLite read (an integer-like token, never caller-shaped);
    /// a defensive single-segment guard keeps it path-safe anyway.
    private static func externalAttachmentPartFileURL(
        emlxPath: String,
        rowId: Int,
        partId: String
    ) -> URL? {
        guard !partId.isEmpty, !partId.contains("/"),
              partId != ".", partId != ".." else { return nil }
        let messagesDir = URL(fileURLWithPath: emlxPath).deletingLastPathComponent()
        let partDir = messagesDir.deletingLastPathComponent()
            .appendingPathComponent("Attachments", isDirectory: true)
            .appendingPathComponent("\(rowId)", isDirectory: true)
            .appendingPathComponent(partId, isDirectory: true)
        let fm = FileManager.default
        // #183 verify REQUIRED: Finder drops `.DS_Store` (and `._*` sidecars)
        // into any browsed directory — filter hidden entries BEFORE the
        // exactly-one check, and never accept a hidden lone entry as the
        // attachment. The survivor must be a REGULAR file: symlinks are
        // rejected via resourceValues (never followed — the name-free probe
        // has no filename constraint, so following a planted link would read
        // an arbitrary target).
        guard let entries = try? fm.contentsOfDirectory(atPath: partDir.path) else { return nil }
        let visible = entries.filter { !$0.hasPrefix(".") }
        guard visible.count == 1, let only = visible.first else { return nil }
        let candidate = partDir.appendingPathComponent(only)
        guard let values = try? candidate.resourceValues(
                  forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isSymbolicLink != true,
              values.isRegularFile == true else {
            return nil
        }
        return candidate
    }

    /// #773 — finds a cached file when neither its name nor an Envelope Index row
    /// leads to it. Mail can write a name it failed to decode with `?` or U+FFFD in
    /// place of characters and with extra spaces, into the file name on disk, the
    /// `attachments` row and the part headers of the `.partial.emlx`, and not the
    /// same way in each. The exact name match then misses, and so does the #183
    /// probe, whose part id is looked up in the index by that name.
    ///
    /// Two independent signs must agree before a file is used, because the bytes of
    /// another attachment are worse than no answer:
    ///
    /// 1. The directory is named after the part's MIME number. The live store has
    ///    shown this for plain numbers (`2`, `3`, message of #183); for a part in a
    ///    nested multipart (`1.2`) it is only assumed, and a wrong assumption finds
    ///    no directory or fails sign 2.
    /// 2. The file name is a damaged rendition of this part's name (`isRendition`),
    ///    of no other part's name, and no other directory holds one.
    ///
    /// Everything else keeps the answer without this lookup: uncertain part numbers,
    /// two parts with the requested name, an index row that names another directory,
    /// a symlink, an empty file, and more than one file in the directory.
    private struct DegradedNameLookup {
        let emlxPath: String
        let rowId: Int
        let body: Data
        let headers: [String: String]

        private lazy var root = URL(fileURLWithPath: emlxPath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Attachments").appendingPathComponent("\(rowId)").path
        private lazy var directories: [String] = Self.isRealDirectory(root) ? Self.visible(root) : []
        private lazy var parts = MIMEParser.numberedAttachments(body, headers: headers) ?? []

        init(emlxPath: String, rowId: Int, body: Data, headers: [String: String]) {
            self.emlxPath = emlxPath
            self.rowId = rowId
            self.body = body
            self.headers = headers
        }

        /// - Parameter indexPartId: the `attachment_id` of the Envelope Index row
        ///   with this name, if there is one.
        mutating func url(attachmentName: String, indexPartId: String?) -> URL? {
            // The directory listing comes first: without a cache there is nothing to
            // find, and the message is not walked again.
            guard !directories.isEmpty else { return nil }
            let owners = parts.filter {
                matches(filename: $0.filename, contentTypeName: $0.rawContentTypeName, attachmentName)
            }
            guard owners.count == 1, let part = owners.first,
                  directories.contains(part.number),
                  indexPartId.map({ $0.isEmpty || $0 == part.number }) ?? true,
                  Self.isRealDirectory(root + "/" + part.number),
                  let file = externalAttachmentPartFileURL(
                      emlxPath: emlxPath, rowId: rowId, partId: part.number),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0 else { return nil }

            func isRenditionOfPart(_ diskName: String) -> Bool {
                part.names.contains { isRendition(diskName, $0) }
            }
            let diskName = file.lastPathComponent
            guard isRenditionOfPart(diskName),
                  !parts.contains(where: { other in
                      other.number != part.number
                          && other.names.contains { $0 == diskName || isRendition(diskName, $0) }
                  }),
                  !directories.contains(where: { directory in
                      directory != part.number
                          && Self.visible(root + "/" + directory).contains {
                              part.names.contains($0) || isRenditionOfPart($0)
                          }
                  }) else { return nil }
            return file
        }

        private static func visible(_ directory: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? [])
                .filter { !$0.hasPrefix(".") }
        }

        /// `attributesOfItem` does not follow a symlink.
        private static func isRealDirectory(_ path: String) -> Bool {
            let type = try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
            return type == .typeDirectory
        }
    }

    /// Whether two names can be renditions of one name, at least one of them damaged
    /// (#773). White space is ignored. A damage mark (`?` or U+FFFD) stands for
    /// non-ASCII characters only; every other character must be the same on both
    /// sides, in the same order. The recorded UTF-8 names (#183, #518, #773) have one
    /// mark for one character. Other charsets have no recorded count, so a run of
    /// marks may stand for a run of another length.
    static func isRendition(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.filter { !$0.isWhitespace }.map { $0 }
        let b = rhs.filter { !$0.isWhitespace }.map { $0 }
        func isMark(_ c: Character) -> Bool { c == "?" || c == "\u{FFFD}" }
        guard !a.isEmpty, !b.isEmpty, a.count <= 1024, b.count <= 1024,
              a.contains(where: isMark) || b.contains(where: isMark) else { return false }
        func marked(_ x: Character, _ y: Character) -> Bool {
            (isMark(x) && (isMark(y) || !y.isASCII)) || (isMark(y) && !x.isASCII)
        }
        // reachable[j]: a[...i] can be laid against b[...j] with a[i] on b[j].
        var previous = [Bool](repeating: false, count: b.count)
        for i in a.indices {
            var current = [Bool](repeating: false, count: b.count)
            for j in b.indices {
                let byMark = marked(a[i], b[j])
                guard byMark || a[i] == b[j] else { continue }
                let diagonal = i == 0 ? j == 0 : (j > 0 && previous[j - 1])
                // A run only grows between two pairs that both rest on a mark.
                let longerA = byMark && i > 0 && previous[j] && marked(a[i - 1], b[j])
                let longerB = byMark && j > 0 && current[j - 1] && marked(a[i], b[j - 1])
                current[j] = diagonal || longerA || longerB
            }
            previous = current
        }
        return previous[b.count - 1]
    }

    /// First-match predicate: part's resolved filename equals request, or
    /// the Content-Type name parameter equals request. Both comparisons
    /// are case-sensitive to match how `list_attachments` surfaces names.
    private static func matchesAttachmentName(
        _ part: MIMEPart,
        _ request: String
    ) -> Bool {
        matches(filename: part.filename, contentTypeName: part.contentTypeParams["name"], request)
    }

    private static func matches(
        filename: String?, contentTypeName: String?, _ request: String
    ) -> Bool {
        filename == request || contentTypeName == request
    }

    /// Return the union of attachment names actually present in the
    /// `.emlx` envelope — both `Content-Disposition: filename` (RFC
    /// 2231/5987 decoded) and the legacy `Content-Type: name` parameter.
    ///
    /// Useful for cross-validating SQLite's cached `attachments` table
    /// against the on-disk message body. SQLite metadata can drift from
    /// reality (Sent message after IMAP binary strip, lazy-loaded
    /// IMAP message that never received its body) and surface
    /// "attachments" that `saveAttachment` cannot actually extract — see
    /// issue #24.
    ///
    /// Internally walks the MIME tree via
    /// `MIMEParser.enumerateAttachmentNames` — a names-only traversal that
    /// **does not** decode transfer-encoded body bytes. This makes the
    /// memory + CPU cost O(message structure size), independent of total
    /// attachment payload size, which is critical when a `list_attachments`
    /// caller doesn't actually need the binary (see verify finding for #24:
    /// `parseAllParts` would eager-decode every base64 attachment just to
    /// read its filename).
    ///
    /// - Throws:
    ///   - `MailSQLiteError.emlxNotFound` if the `.emlx` path cannot be
    ///     resolved
    ///   - `MailSQLiteError.emlxParseFailed` if the envelope cannot be
    ///     parsed
    ///   - Foundation file-IO errors on read failure
    public static func attachmentNames(
        rowId: Int,
        mailboxURL: String
    ) throws -> Set<String> {
        guard let path = resolveEmlxPath(rowId: rowId, mailboxURL: mailboxURL) else {
            throw MailSQLiteError.emlxNotFound(
                messageId: rowId,
                path: "Could not resolve .emlx path for message \(rowId)"
            )
        }
        let fileData = try Data(contentsOf: URL(fileURLWithPath: path))
        let messageData = try EmlxFormat.extractMessageData(from: fileData)
        let headers = RFC822Parser.parseHeaders(from: messageData)
        guard let bodyOffset = RFC822Parser.headerBodySplitOffset(in: messageData) else {
            throw MailSQLiteError.emlxParseFailed(
                "No header/body split found in message \(rowId)"
            )
        }
        let bodyData = Data(messageData[bodyOffset...])
        // #26: enumerateAttachmentNames now throws emlxParseFailed when the
        // top-level multipart cannot be split at all — propagates here so
        // the caller's do/catch in Server.swift falls back to unvalidated
        // SQLite metadata instead of showing 0 attachments.
        return try MIMEParser.enumerateAttachmentNames(bodyData, headers: headers)
    }

    /// For every attachment name in the `.emlx` envelope, report whether
    /// `saveAttachment` could actually fulfill it — i.e. whether the binary is
    /// retrievable from the local Mail store without an IMAP round-trip.
    ///
    /// `true` when the part carries a non-empty inline body **or** Apple
    /// Mail's external `Attachments/<rowId>/<part_id>/<filename>` cache holds
    /// a matching file (by name, or by `DegradedNameLookup`, #773). `false` is the #103 precursor state: the name is in
    /// the envelope (so it survives `list_attachments`' cross-validation) but
    /// the binary is in neither place — a subsequent `save_attachment` would
    /// fall through to AppleScript and fail with `-10000` (#105).
    ///
    /// The returned map's keys are exactly the attachment names that
    /// `attachmentNames` would return — callers needing both can derive the
    /// name set from `Set(result.keys)` and avoid a second `.emlx` parse.
    ///
    /// > **Known limitation**: inline presence is a *no-decode* check (the
    /// > raw transfer-encoded body has a non-whitespace byte), whereas the
    /// > actual `saveAttachment` decides on `decodedData.isEmpty` *after*
    /// > transfer-decoding. They diverge only for a pathological `7bit`/
    /// > `8bit`/`binary` attachment whose content is genuinely whitespace —
    /// > reported `savable: false` though a save would succeed. The error is
    /// > in the *safe* direction (a caller skips a save that would have
    /// > worked; it never promises a save that would fail with `-10000`).
    ///
    /// - Throws: `MailSQLiteError.emlxNotFound` / `.emlxParseFailed` — same
    ///   conditions as `attachmentNames`.
    public static func attachmentSavability(
        rowId: Int,
        mailboxURL: String
    ) throws -> [String: Bool] {
        guard let path = resolveEmlxPath(rowId: rowId, mailboxURL: mailboxURL) else {
            throw MailSQLiteError.emlxNotFound(
                messageId: rowId,
                path: "Could not resolve .emlx path for message \(rowId)"
            )
        }
        let fileData = try Data(contentsOf: URL(fileURLWithPath: path))
        let messageData = try EmlxFormat.extractMessageData(from: fileData)
        let headers = RFC822Parser.parseHeaders(from: messageData)
        guard let bodyOffset = RFC822Parser.headerBodySplitOffset(in: messageData) else {
            throw MailSQLiteError.emlxParseFailed(
                "No header/body split found in message \(rowId)"
            )
        }
        let bodyData = Data(messageData[bodyOffset...])
        let inlinePresence = try MIMEParser.enumerateAttachmentInlinePresence(
            bodyData, headers: headers
        )

        var savability = [String: Bool]()
        var degraded = DegradedNameLookup(
            emlxPath: path, rowId: rowId, body: bodyData, headers: headers)
        for (name, inlinePresent) in inlinePresence {
            // Inline body present → savable outright. Otherwise the binary may
            // still live in the external `.partial.emlx` attachment cache.
            savability[name] = inlinePresent
                || externalAttachmentURL(emlxPath: path, rowId: rowId, attachmentName: name) != nil
                || degraded.url(attachmentName: name, indexPartId: nil) != nil
        }
        return savability
    }

    /// #238 — why an attachment is not savable, so callers can distinguish
    /// "open the message in Mail to fetch it" from "cannot be extracted".
    public enum UnsavableReason: String {
        case notDownloaded = "not_downloaded"
        case notExtractable = "not_extractable"
    }

    /// One attachment's savability verdict plus the reason when negative.
    public struct SavabilityDetail {
        public let savable: Bool
        public let reason: UnsavableReason?
    }

    /// #183/#238 — `attachmentSavability` with two upgrades:
    /// - `partIds` (name → Envelope Index `attachment_id`) enables the
    ///   name-free part-directory probe, rescuing the degraded-disk-name
    ///   false negative (#183);
    /// - a negative verdict carries a reason: `.notDownloaded` when the part
    ///   is an `X-Apple-Content-Length` placeholder (server-side only),
    ///   `.notExtractable` otherwise (#238).
    public static func attachmentSavabilityDetail(
        rowId: Int,
        mailboxURL: String,
        partIds: [String: String] = [:]
    ) throws -> [String: SavabilityDetail] {
        guard let path = resolveEmlxPath(rowId: rowId, mailboxURL: mailboxURL) else {
            throw MailSQLiteError.emlxNotFound(
                messageId: rowId,
                path: "Could not resolve .emlx path for message \(rowId)"
            )
        }
        let fileData = try Data(contentsOf: URL(fileURLWithPath: path))
        let messageData = try EmlxFormat.extractMessageData(from: fileData)
        let headers = RFC822Parser.parseHeaders(from: messageData)
        guard let bodyOffset = RFC822Parser.headerBodySplitOffset(in: messageData) else {
            throw MailSQLiteError.emlxParseFailed(
                "No header/body split found in message \(rowId)"
            )
        }
        let bodyData = Data(messageData[bodyOffset...])
        let states = try MIMEParser.enumerateAttachmentInlineState(bodyData, headers: headers)

        var detail = [String: SavabilityDetail]()
        var degraded = DegradedNameLookup(
            emlxPath: path, rowId: rowId, body: bodyData, headers: headers)
        for (name, state) in states {
            let savable = state.inlinePresent
                || externalAttachmentURL(emlxPath: path, rowId: rowId, attachmentName: name) != nil
                || partIds[name].flatMap {
                    externalAttachmentPartFileURL(emlxPath: path, rowId: rowId, partId: $0)
                } != nil
                || degraded.url(attachmentName: name, indexPartId: partIds[name]) != nil
            detail[name] = SavabilityDetail(
                savable: savable,
                reason: savable ? nil
                    : (state.applePlaceholder ? .notDownloaded : .notExtractable))
        }
        return detail
    }
}
