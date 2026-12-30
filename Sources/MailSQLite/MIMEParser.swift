import Foundation

/// Parsed email content from MIME body.
public struct ParsedEmailContent: Sendable {
    public let textBody: String?
    public let htmlBody: String?
}

/// Parser for MIME message bodies.
/// Handles text/plain, text/html, multipart/*, and content-transfer-encoding.
public enum MIMEParser {

    /// Maximum depth of nested multipart recursion. Guards against
    /// maliciously-crafted messages that nest multipart/* indefinitely.
    /// 8 levels is well above anything seen in real mail corpora.
    static let maxMultipartDepth = 8

    /// Parse the body portion of an RFC 822 message given its headers.
    ///
    /// This is the **lossy** text-extraction API used by `get_email` /
    /// `list_emails` etc. It walks the multipart tree and keeps only the
    /// first `text/plain` and the first `text/html` it encounters; all
    /// other parts (attachments, inline images) are discarded.
    ///
    /// If you need to enumerate attachments or binary parts, use
    /// `parseAllParts` — which returns every part, non-lossy.
    ///
    /// - Parameters:
    ///   - bodyData: The raw body bytes (after header/body split).
    ///   - headers: Parsed headers from RFC822Parser.
    /// - Returns: Extracted text and/or HTML content.
    public static func parseBody(
        _ bodyData: Data,
        headers: [String: String]
    ) -> ParsedEmailContent {
        let contentType = headers["content-type"] ?? "text/plain"
        let cte = headers["content-transfer-encoding"] ?? "7bit"

        return parsePart(bodyData, contentType: contentType, encoding: cte, depth: 0)
    }

    /// Parse the body portion of an RFC 822 message into **every** MIME
    /// part it contains, including non-text attachments.
    ///
    /// This is the **non-lossy** enumeration API used by
    /// `AttachmentExtractor`. The existing `parseBody` is unchanged and
    /// remains the hot path for text/html extraction.
    ///
    /// The parts are returned in depth-first order matching the on-wire
    /// layout of the message. Callers that look up by filename should
    /// take the **first match** (first-match semantics — see
    /// `save-attachment-fast-path` design).
    ///
    /// Each part's `decodedData` is computed eagerly (base64 /
    /// quoted-printable / 7bit-8bit-binary passthrough). Any exotic
    /// transfer encoding is passed through unchanged (the raw bytes).
    ///
    /// - Parameters:
    ///   - bodyData: The raw body bytes (after header/body split).
    ///   - headers: Parsed headers from `RFC822Parser` (top-level message).
    /// - Returns: All MIME parts in depth-first order. Returns an empty
    ///   array for malformed multipart (missing boundary, depth limit
    ///   exceeded, etc.) so callers can fall back gracefully.
    public static func parseAllParts(
        _ bodyData: Data,
        headers: [String: String]
    ) -> [MIMEPart] {
        let contentType = headers["content-type"] ?? "text/plain"
        let cte = headers["content-transfer-encoding"] ?? "7bit"

        var parts: [MIMEPart] = []
        collectParts(
            body: bodyData,
            partHeaders: headers,
            contentType: contentType,
            encoding: cte,
            depth: 0,
            out: &parts
        )
        return parts
    }

    /// Enumerate attachment filenames in a body without decoding any
    /// transfer-encoded data. Returns the union of `Content-Disposition:
    /// filename` (RFC 2231/5987 decoded) and the legacy `Content-Type: name`
    /// parameter for every leaf part.
    ///
    /// Faster + lower-memory alternative to `parseAllParts` when the caller
    /// only needs the set of names (e.g. for cross-validating SQLite cached
    /// attachment metadata against the `.emlx` body — see issue #24).
    /// Critically, this walker **does not** call `decodeTransferEncoding`,
    /// so a 50-MB base64-encoded attachment is not allocated into memory
    /// just to read its `filename` parameter.
    ///
    /// Honors the same `maxMultipartDepth=8` guard as `parseAllParts`.
    ///
    /// **Malformed multipart handling** (#26 fix, was #24 verify-finding):
    /// When the top-level Content-Type declares a `multipart/*` body but
    /// the parser cannot extract any meaningful structure (missing
    /// boundary, header/body split fails on every child, depth limit
    /// exceeded), this function **throws `MailSQLiteError.emlxParseFailed`**
    /// instead of silently returning an empty set. Rationale:
    ///
    /// - Pre-#26 behavior returned `Set()` for malformed input, which the
    ///   `list_attachments` cross-validation filter then used to drop ALL
    ///   SQLite rows. Net effect: users saw 0 attachments on legitimately-
    ///   broken `.emlx` files with cached SQLite metadata.
    /// - Throwing surfaces the parse failure to the handler, which already
    ///   has a `do/catch` wrapper that falls back to unvalidated SQLite
    ///   metadata (`Server.swift:list_attachments` and
    ///   `list_attachments_batch` per-message paths). User now sees the
    ///   SQLite-cached names instead of the empty post-filter result.
    /// - For NON-multipart inputs (single-part `text/plain`, etc.), or
    ///   multipart inputs that yield ≥1 leaf, behavior is unchanged
    ///   (returns the collected names; may legitimately be empty if no
    ///   leaf has a filename — that's an attachment-less message, not a
    ///   parse failure).
    ///
    /// - Parameters:
    ///   - bodyData: The raw body bytes (after header/body split).
    ///   - headers: Parsed headers from `RFC822Parser` (top-level message).
    /// - Returns: Set of attachment names (deduplicated).
    /// - Throws: `MailSQLiteError.emlxParseFailed` if the top-level
    ///           declared multipart cannot be split at all.
    public static func enumerateAttachmentNames(
        _ bodyData: Data,
        headers: [String: String]
    ) throws -> Set<String> {
        // Derived from the name → inline-presence map: the key set is exactly
        // the legacy return value. Keeps a single no-decode tree walk (#105).
        return Set(try enumerateAttachmentInlinePresence(bodyData, headers: headers).keys)
    }

    /// Like `enumerateAttachmentNames`, but reports for each attachment name
    /// whether the part carries a non-empty **inline** body in the `.emlx`
    /// envelope (`true`) or has had it stripped (`false`).
    ///
    /// A `false` here means the binary lives only in Apple Mail's external
    /// `Attachments/<rowId>/` cache (`.partial.emlx` messages) — or nowhere at
    /// all. It does **not** by itself mean the attachment is unsavable; the
    /// caller still has to check the external cache (see
    /// `AttachmentExtractor.attachmentSavability`). Used by `list_attachments`'
    /// `savable` field (#105).
    ///
    /// Same no-decode tree walk as `enumerateAttachmentNames` — inline
    /// presence is "the raw leaf body has any non-whitespace byte" (a
    /// `.partial.emlx` strips an attachment body down to the lone CRLF before
    /// the next boundary, and base64/QP of whitespace-only input decodes to
    /// empty), so a 50-MB base64 attachment is still never decoded just to
    /// answer this question (the #24 perf property is preserved).
    ///
    /// - Throws: `MailSQLiteError.emlxParseFailed` on the same malformed
    ///   top-level-multipart condition as `enumerateAttachmentNames` (#26).
    /// #238 — per-attachment inline state: presence (as below) plus whether
    /// the part carries Apple's `X-Apple-Content-Length` placeholder header —
    /// Mail's marker for "the body exists server-side but was never fetched".
    /// Placeholder + empty body = *not downloaded* (recoverable by opening
    /// the message in Mail), distinct from *not extractable*.
    public struct AttachmentInlineState {
        public let inlinePresent: Bool
        public let applePlaceholder: Bool
    }

    public static func enumerateAttachmentInlineState(
        _ bodyData: Data,
        headers: [String: String]
    ) throws -> [String: AttachmentInlineState] {
        let presence = try enumerateAttachmentInlinePresence(bodyData, headers: headers)
        var placeholders = Set<String>()
        var scratch = [String: Bool]()
        var malformed = false
        collectAttachmentNames(
            body: bodyData,
            partHeaders: headers,
            contentType: headers["content-type"] ?? "text/plain",
            depth: 0,
            out: &scratch,
            topLevelMultipartSplitFailed: &malformed,
            placeholders: &placeholders
        )
        return presence.reduce(into: [:]) { acc, kv in
            acc[kv.key] = AttachmentInlineState(
                inlinePresent: kv.value,
                applePlaceholder: placeholders.contains(kv.key))
        }
    }

    public static func enumerateAttachmentInlinePresence(
        _ bodyData: Data,
        headers: [String: String]
    ) throws -> [String: Bool] {
        let contentType = headers["content-type"] ?? "text/plain"

        var presence = [String: Bool]()
        var topLevelMultipartSplitFailed = false
        collectAttachmentNames(
            body: bodyData,
            partHeaders: headers,
            contentType: contentType,
            depth: 0,
            out: &presence,
            topLevelMultipartSplitFailed: &topLevelMultipartSplitFailed
        )
        // Distinguish "legitimately empty multipart" (some splits succeeded,
        // no leaves with filenames) from "all splits failed" (the parser
        // never made it past the top-level boundary). The latter is what
        // #26 calls "malformed multipart" — surface as throw so the handler
        // can fall through to SQLite-cached metadata.
        if topLevelMultipartSplitFailed {
            throw MailSQLiteError.emlxParseFailed(
                "MIMEParser: top-level multipart declared in Content-Type but "
                + "no parseable structure recovered (missing/wrong boundary, "
                + "all children unparseable, or depth limit exceeded). "
                + "Caller should fall back to unvalidated SQLite metadata."
            )
        }
        return presence
    }

    /// Recursive walker mirroring `collectParts`, but skipping the
    /// `decodeTransferEncoding` call on leaf parts. See
    /// `enumerateAttachmentNames` docstring for rationale.
    ///
    /// `topLevelMultipartSplitFailed` is an out-param the top-level call
    /// inspects after recursion. It's set to `true` only when the TOP-level
    /// body (`depth == 0`) is declared `multipart/*` but no child split
    /// succeeded — distinguishes #26's malformed case from legitimately
    /// empty multiparts where some children parsed but had no filenames.
    /// `out` maps each attachment name to whether its part carries an inline
    /// body — defined as "the raw leaf body has any non-whitespace byte". When
    /// the same name appears on multiple parts, the **first occurrence in
    /// document order wins** — this mirrors `AttachmentExtractor.saveAttachment`,
    /// which saves `parts.first(where: matchesAttachmentName)`. OR-combining
    /// instead would overstate savability: a `savable: true` driven by a later
    /// duplicate while `save_attachment` resolves the first (stripped) part and
    /// fails (#105, Codex verify finding).
    private static func collectAttachmentNames(
        body: Data,
        partHeaders: [String: String],
        contentType: String,
        depth: Int,
        out: inout [String: Bool],
        topLevelMultipartSplitFailed: inout Bool
    ) {
        var placeholders = Set<String>()
        collectAttachmentNames(
            body: body, partHeaders: partHeaders, contentType: contentType,
            depth: depth, out: &out,
            topLevelMultipartSplitFailed: &topLevelMultipartSplitFailed,
            placeholders: &placeholders)
    }

    private static func collectAttachmentNames(
        body: Data,
        partHeaders: [String: String],
        contentType: String,
        depth: Int,
        out: inout [String: Bool],
        topLevelMultipartSplitFailed: inout Bool,
        placeholders: inout Set<String>
    ) {
        guard depth < maxMultipartDepth else {
            // Depth exceeded at non-top level — just stop recursion.
            // Top-level depth-exceeded is impossible (depth starts at 0).
            return
        }

        let (mimeType, params) = parseContentType(contentType)

        if mimeType.hasPrefix("multipart/") {
            guard let boundary = params["boundary"], !boundary.isEmpty else {
                // Declared multipart but no boundary — at top level this is
                // the #26 malformed signal.
                if depth == 0 { topLevelMultipartSplitFailed = true }
                return
            }
            let children = splitMultipart(body, boundary: boundary)
            var anyChildParsed = false
            children.forEach { childData in
                guard let split = RFC822Parser.headerBodySplitOffset(in: childData) else {
                    return
                }
                anyChildParsed = true
                let childHeaders = RFC822Parser.parseHeaders(from: childData)
                let childBody = Data(childData[split...])
                let childCT = childHeaders["content-type"] ?? "text/plain"
                collectAttachmentNames(
                    body: childBody,
                    partHeaders: childHeaders,
                    contentType: childCT,
                    depth: depth + 1,
                    out: &out,
                    topLevelMultipartSplitFailed: &topLevelMultipartSplitFailed,
                    placeholders: &placeholders
                )
            }
            // Top-level multipart declared but NO child parsed (split
            // returned 0 chunks OR every chunk missing header/body split)
            // — this is the #26 malformed signal.
            if depth == 0 && !anyChildParsed {
                topLevelMultipartSplitFailed = true
            }
            return
        }

        // Leaf part — extract names without decoding body. Inline presence is
        // "the raw (still transfer-encoded) leaf body has any non-whitespace
        // byte": a `.partial.emlx` strips the attachment body down to just the
        // CRLF before the next boundary, and base64/QP of whitespace-only input
        // decodes to empty — so a whitespace-only body means "no inline binary"
        // without paying for a transfer-decode (#105). `.contains` early-exits
        // on the first content byte, so a real attachment costs O(1) here.
        let inlinePresent = body.contains { byte in
            byte != 0x20 && byte != 0x09 && byte != 0x0D && byte != 0x0A
        }
        let (_, dispositionParams) = parseContentDisposition(
            partHeaders["content-disposition"]
        )
        // First occurrence in document order wins — see the docstring: this
        // mirrors saveAttachment's `parts.first(where:)` selection (#105).
        let hasApplePlaceholder = partHeaders["x-apple-content-length"] != nil
        if let filename = resolveFilename(
            dispositionParams: dispositionParams,
            contentTypeParams: params
        ), out[filename] == nil {
            out[filename] = inlinePresent
            if hasApplePlaceholder { placeholders.insert(filename) }
        }
        // Legacy `Content-Type: name=` add point. Apply the same per-parameter
        // RFC 2047 decode as `resolveFilename` path 4 — symmetric — so the
        // emitted name set never contains a spurious raw `=?…?=` entry once
        // raw-header-level decoding is gone for Content-* (#115 verify, Codex).
        if let name = params["name"] {
            let decoded = decodeRFC2047IfApplicable(name)
            if out[decoded] == nil {
                out[decoded] = inlinePresent
                if hasApplePlaceholder { placeholders.insert(decoded) }
            }
        }
    }

    // MARK: - parseAllParts internals

    /// Recursive walker. Either adds a leaf `MIMEPart` to `out`, or
    /// descends into a multipart boundary to collect child parts.
    private static func collectParts(
        body: Data,
        partHeaders: [String: String],
        contentType: String,
        encoding: String,
        depth: Int,
        out: inout [MIMEPart]
    ) {
        // Depth guard — prevents malicious multipart bomb.
        guard depth < maxMultipartDepth else { return }

        let (mimeType, params) = parseContentType(contentType)

        if mimeType.hasPrefix("multipart/") {
            guard let boundary = params["boundary"], !boundary.isEmpty else {
                // Malformed multipart header → no children, nothing to do.
                return
            }
            splitMultipart(body, boundary: boundary).forEach { childData in
                guard let split = RFC822Parser.headerBodySplitOffset(in: childData) else {
                    return
                }
                let childHeaders = RFC822Parser.parseHeaders(from: childData)
                let childBody = Data(childData[split...])
                let childCT = childHeaders["content-type"] ?? "text/plain"
                let childCTE = childHeaders["content-transfer-encoding"] ?? "7bit"
                collectParts(
                    body: childBody,
                    partHeaders: childHeaders,
                    contentType: childCT,
                    encoding: childCTE,
                    depth: depth + 1,
                    out: &out
                )
            }
            return
        }

        // Leaf part — decode and emit.
        let decoded = decodeTransferEncoding(body, encoding: encoding)

        let (disposition, dispositionParams) = parseContentDisposition(
            partHeaders["content-disposition"]
        )

        let filename = resolveFilename(
            dispositionParams: dispositionParams,
            contentTypeParams: params
        )

        out.append(MIMEPart(
            headers: partHeaders,
            contentType: mimeType,
            contentTypeParams: params,
            contentDisposition: disposition,
            filename: filename,
            rawBytes: body,
            decodedData: decoded
        ))
    }

    /// Split a multipart body into child part bytes (each child includes
    /// its own headers + body + trailing CRLF).
    ///
    /// Apple Mail sometimes stores `.emlx` files as UTF-8, sometimes as
    /// Latin-1 (any 8-bit binary). We can't decode the whole body as a
    /// String (attachment bytes aren't valid UTF-8), so we do byte-level
    /// boundary scanning instead. This matches RFC 2046 §5.1.1.
    static func splitMultipart(_ data: Data, boundary: String) -> [Data] {
        // The boundary marker is "--" + boundary, with optional CRLF prefix.
        // The closing boundary is "--" + boundary + "--".
        let delimiter = Data("--\(boundary)".utf8)
        guard !delimiter.isEmpty else { return [] }

        var children: [Data] = []
        var cursor = data.startIndex
        var inFirstPart = true  // Anything before the first delimiter is preamble.

        while cursor < data.endIndex {
            guard let delimRange = data.range(of: delimiter, in: cursor..<data.endIndex) else {
                break
            }
            // The part that ended is from `cursor` to `delimRange.lowerBound`
            // (minus the CRLF that precedes the delimiter, if present).
            if !inFirstPart {
                var end = delimRange.lowerBound
                // Strip trailing CRLF before the boundary marker.
                if end > cursor, data[data.index(before: end)] == 0x0A {
                    end = data.index(before: end)
                    if end > cursor, data[data.index(before: end)] == 0x0D {
                        end = data.index(before: end)
                    }
                }
                if end > cursor {
                    children.append(Data(data[cursor..<end]))
                }
            }
            inFirstPart = false

            // Check for closing boundary "--boundary--".
            var afterDelim = delimRange.upperBound
            if data.distance(from: afterDelim, to: data.endIndex) >= 2 {
                let twoAhead = data[afterDelim..<data.index(afterDelim, offsetBy: 2)]
                if twoAhead == Data("--".utf8) {
                    // Closing boundary — stop.
                    break
                }
            }
            // Skip CRLF after the delimiter to position cursor at the next
            // part's start.
            if afterDelim < data.endIndex, data[afterDelim] == 0x0D {
                afterDelim = data.index(after: afterDelim)
            }
            if afterDelim < data.endIndex, data[afterDelim] == 0x0A {
                afterDelim = data.index(after: afterDelim)
            }
            cursor = afterDelim
        }

        return children
    }

    // MARK: - Part numbers (#773)

    /// A named leaf part with its MIME part number, and without its body.
    struct NumberedAttachment: Equatable {
        /// IMAP-style (RFC 3501 §6.4.5): the children of the top-level multipart
        /// are `1`, `2`, …, those of a nested multipart `<parent>.1`, …; the only
        /// part of a message that is not multipart is `1`.
        let number: String
        let filename: String?
        /// The `Content-Type` `name` parameter as it stands in the header.
        let rawContentTypeName: String?

        /// Every spelling of the name that this part declares.
        var names: Set<String> {
            var names = Set<String>()
            if let filename { names.insert(filename) }
            if let rawContentTypeName {
                names.insert(MIMEParser.decodeRFC2047IfApplicable(rawContentTypeName))
            }
            return names
        }
    }

    /// The named leaf parts of a message with their part numbers, or nil when the
    /// numbers are not certain (#773). A number is only useful when it is right, so
    /// this walk is stricter than `parseAllParts`, which skips what it cannot read:
    /// a child that is empty or has no header block, a boundary that also starts
    /// another line, a missing closing boundary and a tree that is too deep all
    /// give nil for the whole message. No body is decoded.
    static func numberedAttachments(
        _ bodyData: Data,
        headers: [String: String]
    ) -> [NumberedAttachment]? {
        var out: [NumberedAttachment] = []
        guard collectNumberedAttachments(
            body: bodyData, partHeaders: headers, path: [], depth: 0, out: &out) else { return nil }
        return out
    }

    private static func collectNumberedAttachments(
        body: Data,
        partHeaders: [String: String],
        path: [Int],
        depth: Int,
        out: inout [NumberedAttachment]
    ) -> Bool {
        guard depth < maxMultipartDepth else { return false }
        let (mimeType, params) = parseContentType(partHeaders["content-type"] ?? "text/plain")

        if mimeType.hasPrefix("multipart/") {
            guard let boundary = params["boundary"], !boundary.isEmpty,
                  let children = strictMultipartChildren(body, boundary: boundary) else { return false }
            for (index, child) in children.enumerated() {
                guard let split = RFC822Parser.headerBodySplitOffset(in: child),
                      collectNumberedAttachments(
                          body: Data(child[split...]),
                          partHeaders: RFC822Parser.parseHeaders(from: child),
                          path: path + [index + 1],
                          depth: depth + 1,
                          out: &out) else { return false }
            }
            return true
        }

        let (_, dispositionParams) = parseContentDisposition(partHeaders["content-disposition"])
        let filename = resolveFilename(
            dispositionParams: dispositionParams, contentTypeParams: params)
        if filename != nil || params["name"] != nil {
            out.append(NumberedAttachment(
                number: (path.isEmpty ? [1] : path).map(String.init).joined(separator: "."),
                filename: filename,
                rawContentTypeName: params["name"]))
        }
        return true
    }

    /// Every child of a multipart body, or nil unless each occurrence of the
    /// boundary up to the closing one is a whole delimiter line and no child is empty.
    private static func strictMultipartChildren(_ data: Data, boundary: String) -> [Data]? {
        let delimiter = Data("--\(boundary)".utf8)
        var children: [Data] = []
        var partStart: Data.Index?
        var cursor = data.startIndex

        while let found = data.range(of: delimiter, in: cursor..<data.endIndex) {
            guard found.lowerBound == data.startIndex || data[found.lowerBound - 1] == 0x0A else {
                return nil
            }
            if let start = partStart {
                // The line break before a delimiter belongs to the delimiter.
                var end = found.lowerBound - 1
                if end > start, data[end - 1] == 0x0D { end -= 1 }
                guard end > start else { return nil }
                children.append(Data(data[start..<end]))
            }
            var after = found.upperBound
            let closing = data[after...].starts(with: Data("--".utf8))
            if closing { after += 2 }
            while after < data.endIndex, data[after] == 0x20 || data[after] == 0x09 { after += 1 }
            if closing {
                guard after == data.endIndex || data[after] == 0x0D || data[after] == 0x0A else { return nil }
                return children.isEmpty ? nil : children
            }
            if after < data.endIndex, data[after] == 0x0D { after += 1 }
            guard after < data.endIndex, data[after] == 0x0A else { return nil }
            partStart = after + 1
            cursor = after + 1
        }
        return nil
    }

    // MARK: - Content-Disposition / filename resolution

    /// Parse a Content-Disposition header value into disposition and
    /// parameters.
    ///
    /// Example: `"attachment; filename=\"report.pdf\"; size=12345"` →
    /// (`"attachment"`, `["filename": "report.pdf", "size": "12345"]`).
    ///
    /// Returns `(nil, [:])` when the header is missing.
    static func parseContentDisposition(
        _ value: String?
    ) -> (String?, [String: String]) {
        guard let value = value else { return (nil, [:]) }
        let (disposition, params) = parseContentType(value)  // reuse same grammar
        return (disposition.isEmpty ? nil : disposition, params)
    }

    /// Resolve the attachment filename, preferring Content-Disposition
    /// `filename*=` (RFC 5987), then Content-Disposition `filename=`, then
    /// Content-Type `name=`.
    ///
    /// RFC 2231 continuation (`filename*0`, `filename*1`) is also
    /// supported: multi-segment filenames are concatenated in numeric
    /// order and percent-decoded if any segment has the trailing `*`.
    ///
    /// **#99 — nested RFC 2047 decode**: Outlook 16 Windows clients sometimes
    /// double-encode Chinese filenames by embedding an RFC 2047 encoded-word
    /// inside the RFC 2231 percent-encoded payload (or inside a plain
    /// `filename=` value). After resolving the outer layer, this function
    /// runs an idempotent RFC 2047 second pass via `decodeRFC2047IfApplicable`
    /// — a partial in-place decode gated on the presence of at least one
    /// well-formed encoded-word (`decodeRFC2047` itself only rewrites
    /// well-formed encoded-words, so a literal `=?...` substring that lacks
    /// the closing `?encoding?text?=` structure, e.g. `report=?bogus.pdf`,
    /// survives untouched).
    static func resolveFilename(
        dispositionParams: [String: String],
        contentTypeParams: [String: String]
    ) -> String? {
        // 1. RFC 5987 encoded filename (highest priority).
        if let extValue = dispositionParams["filename*"] {
            let decoded = decodeRFC5987(extValue) ?? extValue
            return decodeRFC2047IfApplicable(decoded)
        }

        // 2. RFC 2231 continuation: filename*0, filename*1, filename*2...
        if let assembled = assembleRFC2231Continuation(
            params: dispositionParams, paramName: "filename"
        ) {
            return assembled
        }

        // 3. Content-Disposition filename= (plain).
        if let filename = dispositionParams["filename"] {
            return decodeRFC2047IfApplicable(filename)
        }

        // 4a. Content-Type name*= (RFC 5987 — defensive). Some non-conformant
        //     senders emit the extended-value form on the `name` family
        //     instead of on Content-Disposition's `filename*`.
        if let extValue = contentTypeParams["name*"] {
            let decoded = decodeRFC5987(extValue) ?? extValue
            return decodeRFC2047IfApplicable(decoded)
        }

        // 4b. Content-Type name*N (RFC 2231 continuation, #122 — sister of
        //     #99). Symmetric to step 2 for the `name` family.
        if let assembled = assembleRFC2231Continuation(
            params: contentTypeParams, paramName: "name"
        ) {
            return assembled
        }

        // 4c. Content-Type name= (legacy, pre-Content-Disposition).
        if let name = contentTypeParams["name"] {
            return decodeRFC2047IfApplicable(name)
        }

        return nil
    }

    /// Assemble an RFC 2231 continuation sequence (`<paramName>*0`,
    /// `<paramName>*1`, … optionally with trailing `*` for percent-encoded
    /// extended-value segments) from a flat `params` dict, percent-decode
    /// using the first segment's declared charset, and apply the per-parameter
    /// RFC 2047 second pass.
    ///
    /// Returns `nil` when no `<paramName>*N` keys are present (caller falls
    /// through to the next resolution path). #122 extracted this from the
    /// previously-duplicated inline block in step 2 so step 4b can reuse it
    /// for `name*N` symmetric to `filename*N`.
    private static func assembleRFC2231Continuation(
        params: [String: String],
        paramName: String
    ) -> String? {
        let prefix = "\(paramName)*"
        let continuationKeys = params.keys
            .filter { $0.hasPrefix(prefix) && $0 != prefix }
            .sorted { lhs, rhs in
                let li = continuationIndex(lhs, paramName: paramName) ?? 0
                let ri = continuationIndex(rhs, paramName: paramName) ?? 0
                return li < ri
            }
        guard !continuationKeys.isEmpty else { return nil }

        var assembled = ""
        var firstCharset: String?
        for key in continuationKeys {
            guard let segment = params[key] else { continue }
            if key.hasSuffix("*") {
                // Percent-encoded segment.
                if key == continuationKeys.first, let parsed = splitRFC5987(segment) {
                    firstCharset = parsed.charset
                    assembled += parsed.encoded
                } else {
                    assembled += segment
                }
            } else {
                assembled += segment
            }
        }
        let decoded = decodePercentEncoded(assembled, charset: firstCharset ?? "utf-8")
            ?? assembled
        return decodeRFC2047IfApplicable(decoded)
    }

    /// RFC 2047 encoded-word grammar — a single well-formed encoded-word:
    ///
    /// ```
    /// =?charset?B|Q?text?=
    /// ```
    ///
    /// Used as a gate before the second-pass decode in `resolveFilename`: the
    /// value is decoded only when it **contains** at least one well-formed
    /// encoded-word. `RFC822Parser.decodeRFC2047` is a partial, in-place
    /// scanner — it decodes well-formed encoded-words wherever they appear and
    /// leaves everything else untouched (a malformed `=?…` that is not a
    /// complete encoded-word, e.g. `report=?bogus.pdf`, fails `parseEncodedWord`
    /// and survives verbatim; a base64-decode failure also re-emits the raw
    /// encoded-word) — so the gate is a **substring search**, not anchored to
    /// the whole string. Anchoring it (`^…$`) was too strict: it refused a
    /// legitimate `=?…?=.pdf` value (encoded basename + literal extension),
    /// which the pre-#115 raw-header-level scan used to decode — once #115
    /// moved decoding from the header layer to this per-parameter layer, a
    /// whole-string gate silently dropped that attachment class.
    private static let rfc2047EncodedWordPattern: NSRegularExpression = {
        // RFC 2047 §2: `encoded-text = 1*<Any printable ASCII char except "?"
        // and SPACE>` — the payload requires AT LEAST one character. The
        // earlier `[^?]*` (zero-or-more) accepted a degenerate `=?utf-8?B??=`
        // with empty payload, which has no useful decoded value (#126).
        // Tightened to `[^?]+` to match the grammar.
        let pattern = #"=\?[^?\s]+\?[BQbq]\?[^?]+\?="#
        // The pattern is a hardcoded compile-time constant — a successful
        // build implies a syntactically valid regex. If a future refactor
        // breaks the literal, we want to fail loudly at first use rather
        // than silently disable the second-pass decode and pretend the
        // gate is rejecting every value (#126: lift `try?` to fail-fast).
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            fatalError(
                "decodeRFC2047IfApplicable: hardcoded RFC 2047 encoded-word "
                + "pattern failed to compile — this is a programming error in "
                + "the pattern literal: \(error)"
            )
        }
    }()

    /// Apply `RFC822Parser.decodeRFC2047` (a partial, in-place encoded-word
    /// scanner) when `value` contains at least one well-formed RFC 2047
    /// encoded-word. See `rfc2047EncodedWordPattern` for the rationale.
    static func decodeRFC2047IfApplicable(_ value: String) -> String {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard rfc2047EncodedWordPattern.firstMatch(in: value, range: range) != nil else {
            return value
        }
        return RFC822Parser.decodeRFC2047(value)
    }

    /// Parse RFC 5987 ext-value: `charset'language'percent-encoded`.
    /// Returns (charset, percent-encoded-value) or nil when malformed.
    static func splitRFC5987(_ value: String) -> (charset: String, encoded: String)? {
        let parts = value.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        return (String(parts[0]), String(parts[2]))
    }

    /// Decode a full RFC 5987 ext-value like `UTF-8''%E4%B8%AD%E6%96%87.pdf`.
    static func decodeRFC5987(_ extValue: String) -> String? {
        guard let (charset, encoded) = splitRFC5987(extValue) else { return nil }
        return decodePercentEncoded(encoded, charset: charset)
    }

    /// Decode a percent-encoded string under the given charset.
    static func decodePercentEncoded(_ encoded: String, charset: String) -> String? {
        // Build the byte sequence from %XX pairs + plain chars.
        var bytes: [UInt8] = []
        var idx = encoded.startIndex
        while idx < encoded.endIndex {
            let ch = encoded[idx]
            if ch == "%" {
                let hexStart = encoded.index(after: idx)
                guard encoded.distance(from: hexStart, to: encoded.endIndex) >= 2 else {
                    return nil
                }
                let lowStart = encoded.index(after: hexStart)
                // #641: two ASCII hex digits, not `UInt8(_, radix: 16)`, which accepts a sign.
                guard let byte = HexEscape.byte(encoded[hexStart], encoded[lowStart]) else { return nil }
                bytes.append(byte)
                idx = encoded.index(after: lowStart)
            } else if let scalar = ch.asciiValue {
                bytes.append(scalar)
                idx = encoded.index(after: idx)
            } else {
                // Non-ASCII literal — re-encode as UTF-8 bytes.
                bytes.append(contentsOf: String(ch).utf8)
                idx = encoded.index(after: idx)
            }
        }

        let textEncoding = RFC822Parser.stringEncoding(for: charset)
        return ByteDecoding.string(from: Data(bytes), encoding: textEncoding)
            ?? ByteDecoding.strictUTF8(Data(bytes))
    }

    /// Extract the numeric index from a continuation key like `<paramName>*3*`
    /// or `<paramName>*0`. Returns nil for the bare `<paramName>*` key.
    /// #122 generalized from the previous filename-only signature so step 4b
    /// can sort `name*N` continuation keys symmetric to step 2's `filename*N`.
    private static func continuationIndex(_ key: String, paramName: String) -> Int? {
        // key format: <paramName>*<N>[*]
        let afterStar = key.dropFirst("\(paramName)*".count)
        let digits = afterStar.prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    // MARK: - Part Parsing

    private static func parsePart(
        _ data: Data,
        contentType: String,
        encoding: String,
        depth: Int
    ) -> ParsedEmailContent {
        // Same depth guard as `collectParts`, so `parseBody` and
        // `parseAllParts` stop at the same part (#546). Without it a message
        // nested thousands deep was walked in full, at quadratic cost.
        guard depth < maxMultipartDepth else {
            return ParsedEmailContent(textBody: nil, htmlBody: nil)
        }

        let (mimeType, params) = parseContentType(contentType)

        if mimeType.hasPrefix("multipart/") {
            guard let boundary = params["boundary"] else {
                return ParsedEmailContent(textBody: nil, htmlBody: nil)
            }
            return parseMultipart(data, boundary: boundary, depth: depth)
        }

        // Decode transfer encoding
        var decoded = decodeTransferEncoding(data, encoding: encoding)
        if mimeType.hasPrefix("text/") {
            decoded = salvageMislabelledQuotedPrintable(decoded, declaredEncoding: encoding)
        }
        let text = decodeBodyText(decoded, declaredCharset: params["charset"] ?? "utf-8")

        if mimeType == "text/html" {
            return ParsedEmailContent(textBody: nil, htmlBody: text)
        } else if mimeType.hasPrefix("text/") {
            return ParsedEmailContent(textBody: text, htmlBody: nil)
        }
        // Non-text parts (attachments, images) — skip
        return ParsedEmailContent(textBody: nil, htmlBody: nil)
    }

    // MARK: - Body text decoding (#538)

    /// Charset labels that say nothing reliable about the bytes: the ASCII
    /// labels cannot name a non-ASCII byte at all, and the Latin-1 family
    /// (`iso-8859-1`, `windows-1252`) is what senders and mail software write
    /// when they did not think about the charset. UTF-8 bytes under any of
    /// these labels are common in real mail.
    private static let weakCharsetLabels: Set<String> = [
        "us-ascii", "ascii", "iso-8859-1", "latin1", "windows-1252", "cp1252"
    ]

    /// Decode a text body's bytes to a `String`. Total: a body is never dropped.
    ///
    /// 1. Under a weak label (`weakCharsetLabels`), non-ASCII bytes that are
    ///    **strictly valid UTF-8** are UTF-8. Latin-1 text almost never forms a
    ///    valid UTF-8 sequence (an accented letter followed by exactly the
    ///    right continuation byte), so validity is a safe discriminator; a body
    ///    that really is Latin-1 and also happens to be valid UTF-8 is the one
    ///    case this reads wrongly.
    ///    This step must come BEFORE the declared charset: a Latin-1-family
    ///    decode never fails, so tried first it turns UTF-8 bytes into one
    ///    scalar per byte (the mojibake of #538). The ASCII labels used to be
    ///    rescued only because a strict ASCII decode happens to fail on
    ///    non-ASCII bytes, which the shipped binary's does not (#561).
    /// 2. Otherwise the declared charset, so a real `big5` / `shift_jis` /
    ///    `euc-jp` / … body is never second-guessed.
    /// 3. If that fails, UTF-8 (strict).
    /// 4. Last resort: Latin-1, which maps every byte to a scalar. A body that
    ///    is neither valid UTF-8 nor decodable as its label (a lone `0xE9` under
    ///    `US-ASCII`) used to come back `nil`, and the renderer then silently
    ///    wrote the raw HTML in its place.
    ///
    /// `RFC822Parser.stringEncoding(for:)` stays a plain label map, shared with
    /// header and filename decoding. `ByteDecoding.string(from:encoding:)`
    /// applies steps 1 and 4 to the ASCII labels on all three paths (#561).
    static func decodeBodyText(_ data: Data, declaredCharset: String) -> String {
        let label = declaredCharset.trimmingCharacters(in: .whitespaces).lowercased()
        if weakCharsetLabels.contains(label),
           !ByteDecoding.isASCII(data),
           let utf8 = ByteDecoding.strictUTF8(data) {
            return utf8
        }
        return ByteDecoding.string(from: data, encoding: RFC822Parser.stringEncoding(for: label))
            ?? ByteDecoding.utf8OrLatin1(data)
    }

    // MARK: - Multipart

    /// Walk one multipart level for the first text/plain and text/html.
    ///
    /// The body is split at the byte level and each part is decoded on its
    /// own (#546). It used to be turned into one `String` first, so a single
    /// byte that is neither UTF-8 nor ASCII (raw 8bit Big5, a lone `0xE9`)
    /// returned no text and no html for the whole message, siblings included.
    ///
    /// The chunking matches the old string split exactly: a part is the bytes
    /// between two delimiters, including the line break before the next
    /// delimiter, so the bodies of well-formed UTF-8 mail do not change. That
    /// is why this does not reuse `splitMultipart`, which strips that line
    /// break. Like `splitMultipart`, it skips the preamble (#560).
    private static func parseMultipart(
        _ data: Data,
        boundary: String,
        depth: Int
    ) -> ParsedEmailContent {
        var textBody: String?
        var htmlBody: String?

        // The chunk before the first delimiter is the preamble, which is not a
        // part (RFC 2046 §5.1.1), as `splitMultipart` already treats it. Walked
        // as a part, a preamble ending in a blank line parsed as an empty
        // text/plain, and "first text wins" then rejected the real one (#560).
        for partData in multipartChunks(data, boundary: boundary).dropFirst() {
            if isBlankOrClosingChunk(partData) { continue }

            // Each part has its own headers + body
            guard let splitOffset = RFC822Parser.headerBodySplitOffset(in: partData) else {
                continue
            }

            let partHeaders = RFC822Parser.parseHeaders(from: partData)
            let partBody = partData[splitOffset...]

            let partCT = partHeaders["content-type"] ?? "text/plain"
            let partCTE = partHeaders["content-transfer-encoding"] ?? "7bit"

            let result = parsePart(Data(partBody), contentType: partCT, encoding: partCTE, depth: depth + 1)

            if let t = result.textBody, textBody == nil {
                textBody = t
            }
            if let h = result.htmlBody, htmlBody == nil {
                htmlBody = h
            }
        }

        return ParsedEmailContent(textBody: textBody, htmlBody: htmlBody)
    }

    /// The bytes between successive `--boundary` delimiters, in order,
    /// including the chunk before the first delimiter and the one after the
    /// last: the byte-level equivalent of `String.components(separatedBy:)`.
    static func multipartChunks(_ data: Data, boundary: String) -> [Data] {
        let delimiter = Data("--\(boundary)".utf8)
        var chunks: [Data] = []
        var cursor = data.startIndex
        while let range = data.range(of: delimiter, in: cursor..<data.endIndex) {
            chunks.append(Data(data[cursor..<range.lowerBound]))
            cursor = range.upperBound
        }
        chunks.append(Data(data[cursor..<data.endIndex]))
        return chunks
    }

    /// True for a chunk that is only ASCII whitespace, or whose first
    /// non-whitespace bytes are `--` (the tail of a closing delimiter and the
    /// epilogue after it).
    private static func isBlankOrClosingChunk(_ chunk: Data) -> Bool {
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
        guard let first = chunk.firstIndex(where: { !whitespace.contains($0) }) else {
            return true
        }
        let next = chunk.index(after: first)
        return chunk[first] == 0x2D && next < chunk.endIndex && chunk[next] == 0x2D
    }

    // MARK: - Content-Type Parsing

    /// Parse a Content-Type header value into MIME type and parameters.
    static func parseContentType(_ value: String) -> (String, [String: String]) {
        let parts = value.components(separatedBy: ";")
        let mimeType = parts[0].trimmingCharacters(in: .whitespaces).lowercased()

        var params: [String: String] = [:]
        for i in 1..<parts.count {
            let param = parts[i].trimmingCharacters(in: .whitespaces)
            if let eqIdx = param.firstIndex(of: "=") {
                let key = String(param[param.startIndex..<eqIdx])
                    .trimmingCharacters(in: .whitespaces).lowercased()
                var val = String(param[param.index(after: eqIdx)...])
                    .trimmingCharacters(in: .whitespaces)
                // Remove surrounding quotes
                if val.hasPrefix("\"") && val.hasSuffix("\"") {
                    val = String(val.dropFirst().dropLast())
                }
                params[key] = val
            }
        }
        return (mimeType, params)
    }

    // MARK: - Transfer Encoding

    /// #339 — recover a text part that declares `7bit`/`8bit`/`binary` but is
    /// actually quoted-printable.
    ///
    /// The reported message (a Klaviyo newsletter) carries
    /// `Content-Transfer-Encoding: 7bit` with `charset=US-ASCII` on a body that
    /// is plainly QP-encoded UTF-8, while its `text/html` sibling declares
    /// `quoted-printable` properly — which is exactly why one decoded and the
    /// other did not. Obeying the header is correct and useless; 19 of 28
    /// messages in one archive run were written unreadable with every gate green.
    ///
    /// The risk of guessing is corrupting honest text: a 7bit document ABOUT
    /// quoted-printable, containing `=41`, must not silently become `A`. So the
    /// salvage is **self-validating** and fires only when all of these hold:
    ///
    /// - the part was NOT decoded already (declared 7bit / 8bit / binary)
    /// - it contains QP evidence — a `=XX` hex escape or a soft line break
    /// - the QP decode yields **valid UTF-8**
    /// - that decode recovers at least one **non-ASCII** scalar
    ///
    /// The last condition is what makes it safe: mislabelled QP exists in the
    /// wild precisely to carry non-ASCII, so a decode that produces only ASCII
    /// has nothing to gain and everything to lose, and is refused. `=41` decodes
    /// to pure ASCII → refused. `=E7` alone decodes to a lone continuation byte
    /// → not valid UTF-8 → refused.
    static func salvageMislabelledQuotedPrintable(
        _ data: Data,
        declaredEncoding: String
    ) -> Data {
        switch declaredEncoding.lowercased() {
        case "7bit", "8bit", "binary", "":
            break
        default:
            return data   // already decoded by its own declaration — never second-guess
        }
        guard ByteDecoding.isASCII(data) else { return data }   // honest 8-bit text, never QP
        let text = ByteDecoding.latin1String(data)
        guard text.range(of: #"=[0-9A-Fa-f]{2}"#, options: .regularExpression) != nil
                || text.range(of: #"=\r?\n"#, options: .regularExpression) != nil,
              let candidate = RFC822Parser.decodeQuotedPrintableBytes(text),
              candidate != data,
              let s = ByteDecoding.strictUTF8(candidate),
              s.unicodeScalars.contains(where: { !$0.isASCII })
        else { return data }
        return candidate
    }

    private static func decodeTransferEncoding(_ data: Data, encoding: String) -> Data {
        switch encoding.lowercased() {
        case "base64":
            // Byte level on purpose: this runs on every attachment, and a
            // `String` round trip costs several times the attachment's size.
            let cleaned = data.filter { $0 != 0x0D && $0 != 0x0A && $0 != 0x20 }
            return Data(base64Encoded: cleaned) ?? data

        case "quoted-printable":
            return RFC822Parser.decodeQuotedPrintableBytes(data) ?? data

        case "7bit", "8bit", "binary":
            return data

        default:
            return data
        }
    }
}
