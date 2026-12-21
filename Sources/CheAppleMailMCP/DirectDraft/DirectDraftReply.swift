import Foundation
import MailSQLite
import MCP

/// #478 — the parts of a direct-written reply: its two parameters, the original it answers, the
/// reference chain and the quoted text. The rows follow what Mail was observed to write for a reply
/// draft it builds itself (2026-12-19, #478). Everything taken from the original is received mail:
/// ids are used only when they are plain tokens, and its text enters the draft escaped.
enum DirectDraftReply {

    struct Request: Equatable {
        /// Without the angle brackets.
        let parentID: String
        let includeOriginal: Bool
    }

    struct Quote: Equatable {
        let attribution: String
        let text: String
    }

    /// The message a reply answers, ready to use.
    struct Original {
        let rowId: Int
        /// The draft's `References`, its own Message-ID last, without brackets.
        let chain: [String]
        let quote: Quote?
        /// Who sent it and when, for the tool result. Received text, on one line.
        let origin: String
        /// The files that were read to choose it, as they were before they were read.
        let files: [EmlxParser.FileState]
    }

    /// Why no original could be used: the reason of gate (10).
    struct Unusable: Error, Equatable {
        let reason: String
    }

    // MARK: - Parameters

    static let idKey = "reply_to_message_id"
    static let includeKey = "include_original"

    /// The reply arguments of `create_draft` without `transport=imap`; nil when the call is no reply.
    static func parse(_ arguments: [String: Value], directEnabled: Bool) throws -> Request? {
        guard let raw = arguments[idKey] else {
            guard arguments[includeKey] == nil else {
                throw MailError.invalidParameter("\(includeKey) on create_draft requires \(idKey)")
            }
            return nil
        }
        guard directEnabled else {
            throw MailError.invalidParameter("\(idKey) on create_draft requires transport=imap, or the experimental direct write "
                + "(\(DirectDraft.envKey)=1)")
        }
        guard let text = raw.stringValue, let id = messageID(text) else {
            throw MailError.invalidParameter("\(idKey) must be one Message-ID such as <parent@x.example>")
        }
        // SQLite's text binding and the header both end at a NUL, so neither would hold this subject.
        guard arguments["subject"]?.stringValue?.utf8.contains(0) != true else {
            throw MailError.invalidParameter("subject must not contain a NUL character in a reply (\(idKey))")
        }
        return Request(parentID: id, includeOriginal: try requireBool(arguments, key: includeKey, default: true))
    }

    /// One Message-ID, with or without angle brackets.
    private static func messageID(_ text: String) -> String? {
        let core = text.hasPrefix("<") && text.hasSuffix(">") ? String(text.dropFirst().dropLast()) : text
        return isMessageID(core) && fits(core, after: " ") ? core : nil
    }

    // MARK: - References

    /// The longest chain written: its first id and the last ones. A received header may hold any number.
    static let maxChain = 100

    /// Printable ASCII without spaces or angle brackets, with an `@` that has text on both sides. Real mail
    /// holds ids outside the RFC 5322 dot-atom form, so nothing more is asked of it.
    private static func isMessageID(_ id: String) -> Bool {
        id.utf8.allSatisfy { (33...126).contains($0) && $0 != 60 && $0 != 62 } && id.utf8.dropFirst().dropLast().contains(64)
    }

    /// Whether `<id>` after `text` stays within a header line.
    private static func fits(_ id: String, after text: String) -> Bool {
        text.utf8.count + id.utf8.count + 2 <= DirectDraft.maxLineOctets
    }

    /// The usable `<id>` tokens of a header value, in order. Comments in parentheses and quoted strings
    /// are skipped (RFC 5322 section 3.2); anything else that is no id is ignored. A `<` that begins no id
    /// is read as junk: what follows it is read again, so that it cannot hide where a comment begins.
    /// An id too long for a continuation line of its own is left out, unless `anyLength`.
    static func ids(_ header: String, anyLength: Bool = false) -> [String] {
        let bytes = Array(header.utf8)
        var found: [String] = []
        var start: Int?
        // An opener without an end is looked for once, so the scan stays linear. After an unclosed comment the
        // rest is read as comment text: quotes mean nothing, and `commentEnds` holds the comments that close.
        var commentEnds: [Int: Int]?
        var quoteIsUnclosed = false
        var i = 0
        while i < bytes.count {
            let c = bytes[i]
            if let open = start {
                guard c == 60 || c == 62 else { i += 1; continue }
                start = nil
                let id = c == 62 ? String(decoding: bytes[open..<i], as: UTF8.self) : ""
                guard isMessageID(id) else { i = open; continue }
                if anyLength || fits(id, after: " ") { found.append(id) }
            } else if c == 60 {
                start = i + 1
            } else if c == 40 {
                if let ends = commentEnds {
                    if let end = ends[i] { i = end; continue }
                } else {
                    let (end, inner) = commentEnd(bytes, from: i)
                    if let end { i = end; continue }
                    commentEnds = inner
                }
            } else if c == 92, commentEnds != nil {
                i += 1   // the next character is escaped, as `commentEnd` read it
            } else if c == 34, !quoteIsUnclosed, commentEnds == nil {
                if let end = quoteEnd(bytes, from: i) { i = end; continue }
                quoteIsUnclosed = true
            }
            i += 1
        }
        return found
    }

    /// Just past the comment that opens at `from`; when it has no end, the ends of the comments inside it.
    private static func commentEnd(_ bytes: [UInt8], from: Int) -> (end: Int?, inner: [Int: Int]) {
        var open: [Int] = []
        var ends: [Int: Int] = [:]
        var i = from
        while i < bytes.count {
            switch bytes[i] {
            case 92: i += 1   // the next character is escaped
            case 40: open.append(i)
            case 41:
                guard let start = open.popLast() else { break }
                if open.isEmpty { return (i + 1, [:]) }
                ends[start] = i + 1
            default: break
            }
            i += 1
        }
        return (nil, ends)
    }

    /// Just past the quoted string that opens at `from`, or nil when it has no end.
    private static func quoteEnd(_ bytes: [UInt8], from: Int) -> Int? {
        var i = from + 1
        while i < bytes.count {
            if bytes[i] == 92 { i += 2; continue }
            if bytes[i] == 34 { return i + 1 }
            i += 1
        }
        return nil
    }

    /// RFC 5322 §3.6.4: the parent's chain, or its single `In-Reply-To`, then the parent itself.
    static func chain(parent: String, references: String, inReplyTo: String) -> [String] {
        var earlier = ids(references)
        if references.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            earlier = ids(inReplyTo, anyLength: true).count == 1 ? ids(inReplyTo) : []
        }
        var seen: Set<String> = [parent]
        earlier = earlier.filter { seen.insert($0).inserted }
        if earlier.count > maxChain - 1 {
            earlier = [earlier[0]] + earlier.suffix(maxChain - 2)
        }
        return earlier + [parent]
    }

    /// `In-Reply-To` and `References`, folded between ids; a short `References` stays on one line.
    static func headers(chain: [String]) -> [String] {
        guard let parent = chain.last else { return [] }
        let ids = chain.map { "<\($0)>" }
        let line = "References: " + ids.joined(separator: " ")
        let references = line.utf8.count <= DirectDraft.maxLineOctets ? line
            : "References:" + (fits(chain[0], after: "References: ") ? " " : "\n ") + ids.joined(separator: "\n ")
        return ["In-Reply-To:" + (fits(parent, after: "In-Reply-To: ") ? " " : "\n ") + "<\(parent)>", references]
    }

    // MARK: - Quote

    /// Whether a language identifier is Traditional Chinese: by its script, or by its region when it names none.
    static func isTraditionalChinese(_ identifier: String) -> Bool {
        Locale.Language(identifier: identifier).maximalIdentifier.hasPrefix("zh-Hant")
    }

    /// One line naming who wrote the original and when. Mail localizes its own line; only the
    /// Traditional Chinese wording was observed, so every other language gets English.
    static func attribution(sender: String, date: Date?, traditionalChinese: Bool, timeZone: TimeZone) -> String {
        let parsed = parseRecipient(oneLine(sender))
        let name = parsed.name ?? parsed.address
        let when = date.map { timestamp($0, timeZone) }
        if traditionalChinese { return when.map { "\(name) 於 \($0) 寫道：" } ?? "\(name) 寫道：" }
        return when.map { "On \($0), \(name) wrote:" } ?? "\(name) wrote:"
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: CharacterSet.controlCharacters.union(.newlines)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func timestamp(_ date: Date, _ timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// The original's plain text without the line breaks at its end, or the plain-text alternative of its HTML; "" when it has none.
    static func quotedText(textBody: String?, htmlBody: String?) -> String {
        var text = lineEnds(textBody ?? "")
        guard text.contains(where: { !$0.isWhitespace }) else { return lineEnds(IMAPMIMEDraftBody.plainAlternative(htmlBody ?? "")) }
        while text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    private static func lineEnds(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The caller's body with the quote after and outside it, in the markup Mail was observed to
    /// use. `plain` keeps its empty plain part (#472). Throws `Unusable` for an HTML body outside
    /// the form `StrictHTMLBody` reads.
    static func addQuote(_ quote: Quote, to rendered: DirectDraft.RenderedBody, format: BodyFormat) throws -> DirectDraft.RenderedBody {
        guard let end = StrictHTMLBody.placeAfterBody(rendered.html) else {
            throw Unusable(reason: "the quote can be added only to HTML in a strict form: common mail elements, each closed by its "
                + "own end tag in order, without scripts, forms, svg or unusual comments and attributes; correct the body, or pass include_original: false")
        }
        let lines = lineEnds(quote.text).components(separatedBy: "\n")
        let markup = "<br id=\"lineBreakAtBeginningOfMessage\"><div class=\"AppleOriginalContents\" style=\"direction: ltr;\"><br>"
            + "<blockquote type=\"cite\"><div>\(DirectDraft.escapeHTML(quote.attribution))</div><br class=\"Apple-interchange-newline\">"
            // pre-wrap keeps the spaces; a line break is the <br> alone, or it would show twice.
            + "<div style=\"white-space: pre-wrap;\">\(lines.map(DirectDraft.escapeHTML).joined(separator: "<br>"))</div></blockquote></div><br>"
        var html = rendered.html
        html.insert(contentsOf: end == html.endIndex ? markup : markup + "\n", at: end)
        guard format != .plain else { return DirectDraft.RenderedBody(plain: rendered.plain, html: html) }
        let quoted = lines.map { $0.isEmpty ? ">" : "> \($0)" }
        return DirectDraft.RenderedBody(
            plain: ([rendered.plain, "", quote.attribution] + quoted).joined(separator: "\n"), html: html)
    }

    // MARK: - The original

    /// A row for each copy is read before one is used, so their number has a limit.
    static let maxCopies = 50
    static let maxRows = 1000

    /// Every row that carries the requested Message-ID, and those of the account. Its sender chose that id, so
    /// it names no message by itself, and a message in another account is never used.
    static func rows(_ request: Request, reader: EnvelopeIndexReader, accountUUID: String) throws
        -> (all: [EnvelopeIndexReader.MessageLocation], own: [EnvelopeIndexReader.MessageLocation]) {
        let all: [EnvelopeIndexReader.MessageLocation]
        do { all = try reader.messages(withMessageIdHash: DirectDraft.messageIdHash(request.parentID), limit: maxRows + 1) }
        catch { throw Unusable(reason: "the index could not be searched for the original: \(error.localizedDescription)") }
        guard !all.isEmpty else { throw Unusable(reason: "no local message has this Message-ID") }
        guard all.count <= maxRows else { throw Unusable(reason: "more than \(maxRows) messages have this Message-ID") }
        let own = all.filter { isIn(account: accountUUID, mailboxURL: $0.mailboxURL) }
        guard !own.isEmpty else {
            throw Unusable(reason: "only another account has a message with this Message-ID; reply with the from_address of that account")
        }
        return (all, own)
    }

    /// The paths of the account's Junk and Trash mailboxes, as Mail's own objects confirm them (#376). A name
    /// alone proves neither, so without the proof no copy can be told from one in Junk.
    static func junkAndTrash(names: [String: Any], mailboxes: [(path: String, components: [String])], accountUUID: String,
                             controller: any DirectDraftMailControl) async throws -> [[String]] {
        func unconfirmed(_ why: String) -> Unusable { Unusable(reason: "the Junk and Trash mailboxes of the account could not be confirmed: \(why)") }
        let roles = ["junk", "trash"]
        var leaves: [(key: String, leaf: String)] = []
        for role in roles {
            guard let leaf = names[role] as? String, !leaf.isEmpty else { throw unconfirmed("Mail named no \(role) mailbox") }
            leaves.append((role, leaf))
        }
        let candidates = specialMailboxPathCandidates(leaves: leaves, mailboxes: mailboxes)
        let proof: SpecialMailboxPathProof
        do { proof = try await controller.confirmSpecialMailboxPaths(accountId: accountUUID, candidates: candidates) }
        catch { throw unconfirmed(error.localizedDescription) }
        switch SmartMailboxMessages.confirmedRowComponents(roles: roles, candidates: candidates, proof: proof) {
        case .success(let paths): return Array(paths.values)
        case .failure(let why): throw unconfirmed(why.text)
        }
    }

    /// The one message the rows outside `excluded` hold copies of, read from the index and the `.emlx` files only.
    static func original(_ request: Request, rows: [EnvelopeIndexReader.MessageLocation], excluding excluded: [[String]],
                         traditionalChinese: Bool, timeZone: TimeZone = .current) throws -> Original {
        let usable = rows.filter { row in
            let path = MailboxURL.decode(row.mailboxURL)?.pathComponents ?? []
            return !excluded.contains { $0.count <= path.count && SmartMailboxMessages.sameComponents($0, Array(path.prefix($0.count))) }
        }
        guard !usable.isEmpty else { throw Unusable(reason: "the message stands only in Junk or Trash; move it to another mailbox first") }
        guard usable.count <= maxCopies else { throw Unusable(reason: "more than \(maxCopies) messages have this Message-ID") }

        var first: (row: EnvelopeIndexReader.MessageLocation, content: EmailContent)?, complete: EmailContent?
        var partial = false
        var files: [EmlxParser.FileState] = []
        for row in usable {
            let content: EmailContent
            do {
                // Looked at before it is read, so that a change in between is noticed under the write lock.
                guard let file = EmlxParser.fileState(rowId: row.rowId, mailboxURL: row.mailboxURL) else {
                    throw MailSQLiteError.emlxNotFound(messageId: row.rowId, path: "no message file")
                }
                files.append(file)
                content = try EmlxParser.readEmail(rowId: row.rowId, mailboxURL: row.mailboxURL)
            } catch {
                Diagnostics.emit("create_draft: the original of a reply could not be read for rowId=\(row.rowId): \(error.localizedDescription)\n")
                throw Unusable(reason: usable.count == 1 ? "the original's message file is missing or unreadable"
                    : "the message file of one of \(usable.count) messages with this Message-ID is missing or unreadable, so they cannot be compared")
            }
            // The index row and the file must name the same message.
            guard ids(content.messageId, anyLength: true) == [request.parentID] else { continue }
            if let first, let what = difference(first.content, content) ?? complete.flatMap({ difference($0, content) }) {
                throw Unusable(reason: "different messages have this Message-ID (they differ in \(what)), so it does not say which one is meant; "
                    + "delete the one that is not meant, or write the draft without \(idKey)")
            }
            if first == nil { first = (row, content) }
            if content.fromPartialEmlx { partial = true } else if complete == nil { complete = content }
        }
        guard let (row, content) = first else { throw Unusable(reason: "no message file holds exactly the requested Message-ID") }
        guard !request.includeOriginal || !partial else {
            throw Unusable(reason: "the original, or a copy of it, is only partly downloaded; open it in Mail first, or pass include_original: false")
        }
        let sent = row.dateSent.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            ?? ISO8601DateFormatter().date(from: EmailMarkdownRenderer.rfc822ToISO8601(content.date))
        return Original(
            rowId: row.rowId,
            chain: chain(parent: request.parentID, references: content.references, inReplyTo: content.inReplyTo),
            quote: request.includeOriginal ? try quote(content, sent: sent, traditionalChinese: traditionalChinese, timeZone: timeZone) : nil,
            origin: origin(sender: content.sender, rawSender: (try? EmlxParser.rawSender(rowId: row.rowId, mailboxURL: row.mailboxURL)) ?? "",
                           sent: sent, timeZone: timeZone), files: files)
    }

    /// The most scalars of a received name that the tool result repeats.
    static let maxNameScalars = 200

    /// Who sent the original and when, for the tool result. All of it is received text. The address comes first
    /// and whole, or the text says that none can be read; what else stands in `From` follows between quotation
    /// marks that it cannot end, with its label and the note of a cut outside them. `rawSender` is the header
    /// before its encoded words are decoded, because only there do quotes, commas and brackets mark an address.
    static func origin(sender: String, rawSender: String, sent: Date?, timeZone: TimeZone) -> String {
        let when = sent.map { ", sent \(timestamp($0, timeZone))" } ?? ", date unknown"
        // A quotation mark or bracket that a combining scalar joins is one the address reader does not see.
        let isHidden = rawSender.contains { $0.unicodeScalars.count > 1 && $0.unicodeScalars.contains { "\"\\<>(),;:@".unicodeScalars.contains($0) } }
        let address = isHidden ? nil : EmailAddress.canonical(rawSender).flatMap { address in shownAddress(address).map { (address, $0) } }
        let shown = address?.1 ?? "a sender whose address cannot be read"
        let authors = EmailAddress.allCanonical(rawSender).count
        let first = address != nil && authors > 1 ? ", the first of \(authors) senders" : ""
        // The name alone when the two readings agree on the address; else the whole header.
        let parsed = parseRecipient(oneLine(sender))
        let agree = first.isEmpty && parsed.address.lowercased() == address?.0
        let text = agree ? parsed.name ?? "" : oneLine(sender)
        guard !text.isEmpty else { return shown + first + when }
        let cut = text.unicodeScalars.count > maxNameScalars
        let start = String(String.UnicodeScalarView(text.unicodeScalars.prefix(maxNameScalars)))
        return "\(shown)\(first) (\(agree ? "display name" : "From header"), received text"
            + (cut ? ", cut to its first \(maxNameScalars) characters" : "") + ": \(quoted(start)))\(when)"
    }

    /// An address as the tool result shows it: as it is when it is plain, else between quotation marks; nil for
    /// one longer than any address in use (64 + 1 + 255 octets, RFC 5321 section 4.5.3.1) or with control characters.
    private static func shownAddress(_ address: String) -> String? {
        guard address.utf8.count <= 320, oneLine(address) == address else { return nil }
        let marks = Set("\"\\<>()[],;:".utf8)
        return address.utf8.allSatisfy({ (33...126).contains($0) && !marks.contains($0) }) ? address : quoted(address)
    }

    /// Between quotation marks, with a backslash before each quotation mark and backslash. By scalar: a
    /// combining scalar after one does not hide it.
    private static func quoted(_ text: String) -> String {
        "\"" + text.unicodeScalars.map { $0 == "\"" || $0 == "\\" ? "\\\($0)" : String($0) }.joined() + "\""
    }

    /// In what two messages with one Message-ID differ; nil for two copies of one message. Compared octet by
    /// octet but for line endings, which a server may change. The body of a partial download says nothing.
    private static func difference(_ a: EmailContent, _ b: EmailContent) -> String? {
        func same(_ a: String?, _ b: String?) -> Bool { lineEnds(a ?? "").utf8.elementsEqual(lineEnds(b ?? "").utf8) }
        if !same(a.sender, b.sender) { return "sender" }
        if !same(a.date, b.date) { return "date" }
        if !same(a.subject, b.subject) { return "subject" }
        if !same(a.references, b.references) { return "References" }
        if !same(a.inReplyTo, b.inReplyTo) { return "In-Reply-To" }
        guard !a.fromPartialEmlx, !b.fromPartialEmlx else { return nil }
        if !same(a.textBody, b.textBody) { return "text" }
        return same(a.htmlBody, b.htmlBody) ? nil : "HTML"
    }

    /// Whether a mailbox URL belongs to the account: its authority, not a match anywhere in the URL.
    static func isIn(account: String, mailboxURL: String) -> Bool {
        MailboxURL.decode(mailboxURL)?.accountUUID.caseInsensitiveCompare(account) == .orderedSame
    }

    private static func quote(_ content: EmailContent, sent: Date?, traditionalChinese: Bool, timeZone: TimeZone) throws -> Quote {
        let text = quotedText(textBody: content.textBody, htmlBody: content.htmlBody)
        guard !text.isEmpty else { throw Unusable(reason: "the original has no text to quote; pass include_original: false") }
        guard text.utf8.count <= AppendDraftTool.maxBodyOctets else {
            throw Unusable(reason: "the original's text exceeds the draft body limit of \(AppendDraftTool.maxBodyOctets) octets; pass include_original: false")
        }
        return Quote(attribution: attribution(sender: content.sender, date: sent,
                                              traditionalChinese: traditionalChinese, timeZone: timeZone), text: text)
    }

    /// What the tool result says about the reply.
    static func disclosure(_ original: Original) -> String {
        " [reply to message \(original.rowId) from \(original.origin): In-Reply-To and References set; the original is "
            + (original.quote == nil ? "not quoted]" : "quoted as plain text]")
    }
}
