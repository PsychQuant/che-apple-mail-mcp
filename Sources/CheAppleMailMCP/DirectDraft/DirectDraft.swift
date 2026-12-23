import CryptoKit
import Foundation

/// #472 — pure parts of the EXPERIMENTAL direct-draft path.
///
/// The #463 spike wrote a draft straight into Mail's local store and showed
/// that toggling the draft's own read status makes Mail upload it, with a
/// server copy indistinguishable from Mail's own drafts. This file holds what
/// needs no store or AppleScript: who is eligible, the MIME in the layout Mail
/// uses for drafts it saves, the .emlx framing, and the message-id hash the
/// Envelope Index keys on. Opt-in only: `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`.
enum DirectDraft {
    static let envKey = "CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT"

    static var isEnabled: Bool { ProcessInfo.processInfo.environment[envKey] == "1" }

    /// Mail's own first-save value for a draft (#463 S3/S5): read | draft (0x40)
    /// | 0x30000 | pending-sync (0x2000000) | high 0x2_0000_0000.
    static let draftFlags: Int64 = 8_623_685_697

    // MARK: - Eligibility (closed list — anything else takes the GUI path)

    enum Ineligible: Equatable {
        case disabled, format, attachments, bcc, noRecipient, displayNameControlCharacter, unsupportedAddress,
             emptySubject, missingFromAddress, fromNotBare, signature

        var reason: String {
            switch self {
            case .disabled: return "\(DirectDraft.envKey) is not set"
            case .format: return "the body cannot be rendered in its format (html with no visible text, or Markdown that cannot be parsed or is too long)"
            case .attachments: return "an attachment cannot be written directly"
            case .bcc: return "bcc is not written directly"
            case .noRecipient: return "no To recipient"
            case .displayNameControlCharacter: return "a recipient display name contains a control character"
            case .unsupportedAddress:
                return "a recipient is not a plain addr-spec of at most 254 octets, with an optional display name that has no unquoted comma and is not an empty quoted name"
            case .emptySubject: return "empty subject"
            case .missingFromAddress: return "from_address is required to pick the account"
            case .fromNotBare: return "from_address must be a bare address"
            case .signature: return "a named signature is applied only on the GUI path (#587)"
            }
        }
    }

    static func eligibility(enabled: Bool, format: BodyFormat, body: String = "", to: [String], cc: [String], bcc: [String],
                            attachmentsAreUsable: Bool = true, subject: String, fromAddress: String?,
                            signature: ComposeSignatureSelection = .mailDefault,
                            renderer: (String, BodyFormat) throws -> RenderedBody = { try renderBody($0, format: $1) }) -> Ineligible? {
        // A plain body always renders, so it is not rendered here; nothing is while disabled.
        eligibility(enabled: enabled, format: format,
                    bodyRenders: !enabled || format == .plain || (try? renderer(body, format)) != nil,
                    to: to, cc: cc, bcc: bcc, attachmentsAreUsable: attachmentsAreUsable, subject: subject,
                    fromAddress: fromAddress, signature: signature)
    }

    /// The closed list with condition 1 already decided by the caller, who rendered the body
    /// once and keeps the result for the message (#477 verify), and with condition 2 decided by the
    /// caller, who checked the files (#479).
    static func eligibility(enabled: Bool, format: BodyFormat, bodyRenders: Bool, to: [String], cc: [String], bcc: [String],
                            attachmentsAreUsable: Bool = true, subject: String, fromAddress: String?,
                            signature: ComposeSignatureSelection = .mailDefault) -> Ineligible? {
        guard enabled else { return .disabled }
        // #477: Markdown and HTML are written directly too; condition 1 is a rich body that cannot be rendered.
        guard bodyRenders else { return .format }
        guard attachmentsAreUsable else { return .attachments }
        // #476: Mail's store keeps no Bcc recipient in `recipients`, so a Bcc is not written directly:
        // a plain call that is not a reply goes to the GUI path, a rich one (#477) or a reply (#478) fails.
        guard bcc.isEmpty else { return .bcc }
        guard !to.isEmpty else { return .noRecipient }
        // Condition 5 across every entry, then condition 6: the first condition that holds is reported.
        let entries = to + cc
        if entries.contains(where: { parseRecipient($0).name?.unicodeScalars.contains(where: isControl) == true }) {
            return .displayNameControlCharacter
        }
        for raw in entries {
            if let problem = recipientProblem(raw) { return problem }
        }
        guard !subject.isEmpty else { return .emptySubject }
        guard let from = fromAddress, !from.isEmpty else { return .missingFromAddress }
        let parsedFrom = parseRecipient(from)
        guard parsedFrom.name == nil, from.trimmingCharacters(in: .whitespaces) == parsedFrom.address,
              isSimpleAddrSpec(parsedFrom.address) else { return .fromNotBare }
        // #322: the direct write inserts no signature yet (#587). That is
        // exactly `none`; a named one is left to the GUI path, which applies it.
        // mail_default is checked per account once the account is known.
        guard signature.mode != .named else { return .signature }
        return nil
    }

    /// Conditions 5 and 6 of the closed eligibility list for one To or Cc entry (#476).
    /// Any form the parser does not take apart cleanly is condition 6, and the GUI path,
    /// which validates recipients itself, decides about it.
    static func recipientProblem(_ raw: String) -> Ineligible? {
        let parsed = parseRecipient(raw)
        if let name = parsed.name, name.unicodeScalars.contains(where: isControl) {
            return .displayNameControlCharacter
        }
        // Folding cannot split an address, so its length is bounded here (#622).
        guard !parsed.address.unicodeScalars.contains(where: isControl), isSimpleAddrSpec(parsed.address),
              parsed.address.utf8.count <= maxAddressOctets else { return .unsupportedAddress }
        if parsed.name == nil {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            // Whitespace inside the angle brackets is not part of the address (#476).
            let inner = trimmed.hasPrefix("<") && trimmed.hasSuffix(">")
                ? String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces) : nil
            guard trimmed == parsed.address || inner == parsed.address else { return .unsupportedAddress }
        } else if hasUnquotedDisplayNameComma(raw) {
            // #411: the GUI path refuses an unquoted comma in a name; the direct write must not accept it.
            return .unsupportedAddress
        }
        return nil
    }

    /// A C0 control character or DEL. In a header they would end the line or be rejected.
    static func isControl(_ scalar: Unicode.Scalar) -> Bool { scalar.value < 0x20 || scalar.value == 0x7F }

    /// Whether the direct write, which inserts no signature, gives what the
    /// selection asks for: always for none; for mail_default only when Mail
    /// lists no signature for the account (an unreadable list is not "none").
    static func signatureAllowsDirectWrite(_ signature: ComposeSignatureSelection, accountSignatureIDs: [String]?) -> Bool {
        switch signature.mode {
        case .none: return true
        case .named: return false
        case .mailDefault: return accountSignatureIDs?.isEmpty == true
        }
    }

    // MARK: - MIME

    /// The two parts of the draft's `multipart/alternative` body (#477).
    struct RenderedBody: Equatable {
        let plain: String
        let html: String
    }

    /// Mail's own `<html>`/`<body>` shell around the draft's HTML.
    static func htmlDocument(_ inner: String) -> String {
        "<html><head></head><body dir=\"auto\" style=\"overflow-wrap: break-word; "
            + "-webkit-nbsp-mode: space; line-break: after-white-space;\">\n" + inner + "\n</body></html>"
    }

    /// The body in its format, rendered by the explicit IMAP draft path's renderer so that a
    /// `create_draft` call renders the same on both paths (#477, choice A). `plain` keeps the
    /// layout Mail writes (#472): an empty plain part and the escaped text in the shell.
    static func renderBody(_ body: String, format: BodyFormat,
                           markdownParser: (String) throws -> (plain: String, html: String) = IMAPMIMEDraftBody.markdown)
        throws -> RenderedBody {
        // A rich body over the IMAP draft body limit is refused before any parser sees it
        // (#477 verify round 3); the rendered HTML keeps its own limit. Plain has none.
        if format != .plain, body.utf8.count > AppendDraftTool.maxBodyOctets {
            throw MailError.invalidParameter("The \(format.rawValue) body exceeds the draft body limit of \(AppendDraftTool.maxBodyOctets) octets")
        }
        switch format {
        case .plain:
            return plainRendering(body)
        case .markdown:
            let rendered = try markdownParser(body)
            return RenderedBody(plain: rendered.plain, html: htmlDocument(rendered.html))
        case .html:
            let plain = IMAPMIMEDraftBody.plainAlternative(body)
            if !body.isEmpty, plain.isEmpty { throw MailError.invalidParameter(IMAPMIMEDraftBody.noVisibleText) }
            return RenderedBody(plain: plain, html: body)
        }
    }

    /// The `plain` layout: an empty plain part and the escaped lines joined by `<br>`.
    static func plainRendering(_ body: String) -> RenderedBody {
        RenderedBody(plain: "", html: htmlDocument(body.components(separatedBy: "\n").map(escapeHTML).joined(separator: "<br>\n")))
    }

    /// One `text/<type>` part: `7bit` `us-ascii` when `isSevenBitSafe`, `quoted-printable`
    /// `utf-8` otherwise (#588, #477). An empty plain part is what Mail writes.
    static func textPart(_ content: String, type: String) -> String {
        return isSevenBitSafe(content)
            ? "Content-Transfer-Encoding: 7bit\nContent-Type: text/\(type);\n\tcharset=us-ascii\n\n\(content)"
            : "Content-Transfer-Encoding: quoted-printable\nContent-Type: text/\(type);\n\tcharset=utf-8\n\n"
                + quotedPrintable(Data(content.utf8))
    }

    /// Whether a part can go out as `7bit` (RFC 2045 §2.7): ASCII, no NUL, no carriage return
    /// outside a CRLF pair, and no line longer than `maxLineOctets` with its LF or CRLF ending
    /// excluded (#477 verify).
    static func isSevenBitSafe(_ content: String) -> Bool {
        // One pass over the UTF-8 view, without copying it (#477 verify round 3).
        var lineLength = 0
        var pendingCR = false
        for b in content.utf8 {
            if pendingCR {
                guard b == 0x0A else { return false }   // a carriage return not followed by a line feed
                pendingCR = false
                lineLength = 0
                continue
            }
            switch b {
            case 0x0A: lineLength = 0
            case 0x0D: pendingCR = true
            case 0x00, 0x80...: return false
            default:
                lineLength += 1
                if lineLength > maxLineOctets { return false }
            }
        }
        return !pendingCR
    }

    struct Message {
        let mime: Data
        let messageIdNoBrackets: String
        var size: Int { mime.count }
    }

    /// The longest line RFC 5322 §2.1.1 allows, in octets, line ending excluded.
    static let maxLineOctets = 998

    /// The SMTP path limit for an address (RFC 5321 §4.5.3.1.3).
    static let maxAddressOctets = 254

    /// The draft in the layout Mail writes for drafts it saves (#472 design):
    /// `multipart/alternative` with an empty `text/plain` part and the body in
    /// `text/html`, LF line endings, `X-Uniform-Type-Identifier: com.apple.mail-draft`.
    /// Non-ASCII goes out as UTF-8: RFC 2047 encoded words in headers,
    /// quoted-printable in the body. An ASCII body with a line over
    /// `maxLineOctets` goes out as quoted-printable too (#588).
    static func buildMessage(fromName: String?, fromAddress: String, to: [String], cc: [String] = [],
                             subject: String, body: String,
                             date: Date, documentUUID: UUID, messageIdLocalPart: UUID, boundary: UUID,
                             mailVersion: String, timeZone: TimeZone = .current) -> Message {
        // A plain body always renders.
        buildMessage(fromName: fromName, fromAddress: fromAddress, to: to, cc: cc, subject: subject,
                     rendered: plainRendering(body), date: date, documentUUID: documentUUID,
                     messageIdLocalPart: messageIdLocalPart, boundary: boundary, mailVersion: mailVersion,
                     timeZone: timeZone)
    }

    /// The draft with an already rendered body (#477): the plain part and the HTML part. A reply
    /// also carries `In-Reply-To` and `References` (#478).
    static func buildMessage(fromName: String?, fromAddress: String, to: [String], cc: [String] = [],
                             subject: String, rendered: RenderedBody, replyChain: [String] = [],
                             attachments: [DirectDraftAttachment] = [], date: Date, documentUUID: UUID, messageIdLocalPart: UUID, boundary: UUID,
                             mailVersion: String, timeZone: TimeZone = .current) -> Message {
        let domain = fromAddress.split(separator: "@").last.map(String.init) ?? "localhost"
        let messageId = "\(messageIdLocalPart.uuidString)@\(domain)"
        let marker = "Apple-Mail=_\(boundary.uuidString)"
        let versionComment = mailVersion
            .replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)")

        let headers = [
            subjectHeader(subject),
            "Mime-Version: 1.0 (Mac OS X Mail \(versionComment))",
            "Content-Type: multipart/alternative;\n\tboundary=\"\(marker)\"",
            "X-Apple-Base-Url: x-msg://16/",
            "X-Universally-Unique-Identifier: \(documentUUID.uuidString)",
            "X-Apple-Mail-Remote-Attachments: YES",
            "From: \(formatMailbox(name: fromName, address: fromAddress))",
            "X-Apple-Windows-Friendly: 1",
            "Date: \(rfc5322Date(date, timeZone: timeZone))",
            "X-Apple-Mail-Signature: ",
        ] + DirectDraftReply.headers(chain: replyChain) + [
            "Message-Id: <\(messageId)>",
            "X-Uniform-Type-Identifier: com.apple.mail-draft",
            addressHeader("To", to),
        ] + (cc.isEmpty ? [] : [addressHeader("Cc", cc)])

        // RFC 5322 §2.1.1 limits a line to 998 octets (line ending excluded), and a 7bit part
        // does not fold, so a part with a longer line goes out as quoted-printable (#588).
        // Short ASCII parts keep the 7bit layout Mail itself writes (#472).
        var mime = Data((headers.joined(separator: "\n") + "\n\n"
            + "--\(marker)\n\(textPart(rendered.plain, type: "plain"))\n--\(marker)\n").utf8)
        let html = "\(textPart(rendered.html, type: "html"))\n"
        if attachments.isEmpty {
            mime.append(Data(html.utf8))
        } else {
            // #479: the HTML and the files it refers to, as Mail groups them.
            let related = "Apple-Mail=_\(UUID().uuidString)"
            mime.append(Data("Content-Type: multipart/related;\n\ttype=\"text/html\";\n\tboundary=\"\(related)\"\n\n--\(related)\n\(html)".utf8))
            for file in attachments {
                mime.append(Data("--\(related)\n".utf8))
                mime.append(file.part)
            }
            mime.append(Data("--\(related)--\n\n".utf8))
        }
        mime.append(Data("--\(marker)--\n".utf8))
        return Message(mime: mime, messageIdNoBrackets: messageId)
    }

    // MARK: - .emlx and index keys

    /// `<byte count padded to 10>\n<message><plist>` — the framing Mail uses.
    static func emlx(mime: Data, flags: Int64, date: Date) -> Data {
        let seconds = Int64(date.timeIntervalSince1970)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \t<key>date-last-viewed</key>
        \t<integer>\(seconds)</integer>
        \t<key>date-received</key>
        \t<integer>\(seconds)</integer>
        \t<key>flags</key>
        \t<integer>\(flags)</integer>
        </dict>
        </plist>

        """
        var out = Data((String(mime.count).padding(toLength: 10, withPad: " ", startingAt: 0) + "\n").utf8)
        out.append(mime)
        out.append(Data(plist.utf8))
        return out
    }

    /// `messages.message_id`: the first 8 bytes of MD5(Message-Id without the
    /// angle brackets), read little-endian as a signed 64-bit integer (#463 S3,
    /// matched on 400/400 existing rows).
    static func messageIdHash(_ messageIdNoBrackets: String) -> Int64 {
        let digest = Array(Insecure.MD5.hash(data: Data(messageIdNoBrackets.utf8)))
        var value: UInt64 = 0
        for i in (0..<8).reversed() { value = (value << 8) | UInt64(digest[i]) }
        return Int64(bitPattern: value)
    }

    // MARK: - Encoders

    /// The `Subject:` line. Encoded words fold themselves, so only a plain ASCII
    /// subject is folded here, at its spaces. One that folding cannot bring under
    /// the limit (a run with no space, a long run of spaces) goes out as encoded
    /// words too (#622). `foldedHeaderLine` must never see encoded words: they
    /// already hold line breaks, and folding them again ends the header block.
    static func subjectHeader(_ subject: String) -> String {
        let encoded = encodeHeaderText(subject)
        let line = "Subject: \(encoded)"
        guard encoded == subject, line.utf8.count > maxLineOctets else { return line }
        let folded = foldedHeaderLine(line)
        let fits = folded.components(separatedBy: "\n").allSatisfy { $0.utf8.count <= maxLineOctets }
        return fits ? folded : "Subject: \(encodedWords(subject))"
    }

    /// Fold a header line at its spaces so no physical line passes
    /// `maxLineOctets` (RFC 5322 §2.1.1). A line that fits comes back unchanged,
    /// so every message that was already legal keeps Mail's layout (#622). The
    /// break goes before a space, which unfolding turns back into that space,
    /// and only before a word: a continuation line must not be all whitespace.
    static func foldedHeaderLine(_ line: String) -> String {
        guard line.utf8.count > maxLineOctets else { return line }
        var lines: [String] = []
        var current = ""
        for (index, word) in line.components(separatedBy: " ").enumerated() {
            if index == 0 {
                current = word
            } else if !word.isEmpty, current.utf8.count + 1 + word.utf8.count > maxLineOctets,
                      current.contains(where: { $0 != " " }) {
                lines.append(current)
                current = " \(word)"
            } else {
                current += " \(word)"
            }
        }
        lines.append(current)
        return lines.joined(separator: "\n")
    }

    static func encodeHeaderText(_ text: String) -> String {
        if text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) { return text }
        return encodedWords(text)
    }

    /// RFC 2047 `B` encoded words of at most 45 UTF-8 bytes each (60 base64
    /// characters), split on character boundaries (between scalars only inside a character
    /// longer than 45 bytes) and folded with LF + space.
    static func encodedWords(_ text: String) -> String {
        var words: [String] = []
        var chunk = Data()
        // A character longer than one word holds is split between its scalars (#476), so no
        // word passes 45 bytes; any other character stays whole, as before.
        func add(_ bytes: Data) {
            if chunk.count + bytes.count > 45, !chunk.isEmpty {
                words.append("=?utf-8?B?\(chunk.base64EncodedString())?=")
                chunk = Data()
            }
            chunk.append(bytes)
        }
        for character in text {
            let bytes = Data(String(character).utf8)
            if bytes.count > 45 {
                for scalar in character.unicodeScalars { add(Data(String(scalar).utf8)) }
            } else {
                add(bytes)
            }
        }
        if !chunk.isEmpty { words.append("=?utf-8?B?\(chunk.base64EncodedString())?=") }
        return words.joined(separator: "\n ")
    }

    /// The longest display name, in octets, written as given; a longer one goes out as
    /// encoded words, which fold themselves (#476).
    static let maxPlainNameOctets = 200

    /// One mailbox of a `To:` or `Cc:` header, and whether its name went out as encoded words.
    struct RenderedMailbox: Equatable {
        let text: String
        let encoded: Bool
    }

    /// #476: how a recipient goes into a header is decided from the name alone. Printable ASCII
    /// without `=?` and at most `maxPlainNameOctets` is written as given (quoted when it holds an
    /// RFC 5322 special); any other name is written as encoded words, so a reader decodes exactly
    /// the stored name, and its angle address goes on its own line so that no line holding an
    /// encoded word passes 76 characters (RFC 2047 section 2).
    static func renderMailbox(name: String?, address: String) -> RenderedMailbox {
        guard let name, !name.isEmpty else { return RenderedMailbox(text: address, encoded: false) }
        let printable = name.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7F }
        if printable, !name.contains("=?"), name.utf8.count <= maxPlainNameOctets {
            // A reader collapses the whitespace between unquoted words and drops it at their
            // edges, so two spaces in a row, or a space at the start or end, need a quoted
            // string to survive (RFC 5322 section 3.2.2).
            guard name.contains("  ") || name.hasPrefix(" ") || name.hasSuffix(" ") else {
                return RenderedMailbox(text: formatMailbox(name: name, address: address), encoded: false)
            }
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return RenderedMailbox(text: "\"\(escaped)\" <\(address)>", encoded: false)
        }
        return RenderedMailbox(text: "\(encodedWords(name))\n <\(address)>", encoded: true)
    }

    /// A `To:` or `Cc:` line (#476). It folds only between mailboxes, between the encoded words
    /// of one name, and before an encoded name's angle address. A list of bare addresses folds as
    /// before (#622, so a bare To keeps its bytes); a list with display names that does not fit one
    /// line, or that holds an encoded name, goes one mailbox per line.
    static func addressHeader(_ field: String, _ entries: [String]) -> String {
        let parsed = entries.map { parseRecipient($0) }
        let mailboxes = parsed.map { renderMailbox(name: $0.name, address: $0.address) }
        let line = "\(field): \(mailboxes.map(\.text).joined(separator: ", "))"
        if parsed.allSatisfy({ $0.name == nil }) { return foldedHeaderLine(line) }
        if !mailboxes.contains(where: \.encoded), line.utf8.count <= maxLineOctets { return line }
        return "\(field): \(mailboxes.map(\.text).joined(separator: ",\n "))"
    }

    static func formatMailbox(name: String?, address: String) -> String {
        guard let name, !name.isEmpty else { return address }
        if !name.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) {
            return "\(encodedWords(name)) <\(address)>"
        }
        let specials = CharacterSet(charactersIn: "()<>[]:;@\\,.\"")
        if name.rangeOfCharacter(from: specials) != nil {
            let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\" <\(address)>"
        }
        return "\(name) <\(address)>"
    }

    static func rfc5322Date(_ date: Date, timeZone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return f.string(from: date)
    }

    /// By scalar, as an HTML reader sees the text: `replacingOccurrences` leaves a `<` that a combining
    /// scalar follows as it is (#478).
    static func escapeHTML(_ line: String) -> String {
        escape(line, ["&": "&amp;", "<": "&lt;", ">": "&gt;"])
    }

    /// For a value between double quotes.
    static func escapeHTMLAttribute(_ value: String) -> String {
        escape(value, ["&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;"])
    }

    private static func escape(_ text: String, _ references: [Unicode.Scalar: String]) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if let reference = references[scalar] { result.append(contentsOf: reference.unicodeScalars) } else { result.append(scalar) }
        }
        return String(result)
    }

    /// Quoted-printable (RFC 2045) over LF-separated lines: soft breaks keep
    /// every line at most 76 characters and never split an `=XX` escape.
    static func quotedPrintable(_ data: Data) -> String {
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        return lines.map { line -> String in
            var tokens: [String] = []
            let bytes = Array(line)
            for (i, b) in bytes.enumerated() {
                let last = i == bytes.count - 1
                if (b == 0x20 || b == 0x09) && !last {
                    tokens.append(String(UnicodeScalar(b)))
                } else if b >= 33 && b <= 126 && b != 0x3D {
                    tokens.append(String(UnicodeScalar(b)))
                } else {
                    tokens.append(String(format: "=%02X", b))
                }
            }
            var out: [String] = []
            var current = ""
            for t in tokens {
                if current.count + t.count > 75 {
                    out.append(current + "=")
                    current = ""
                }
                current += t
            }
            out.append(current)
            return out.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}
