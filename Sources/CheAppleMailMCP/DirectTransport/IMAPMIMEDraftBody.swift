import Foundation

/// Writes RFC 5322 wire bytes directly. HTML is never handed to WebKit or
/// an attributed-string HTML importer, and attachments are opaque bytes.
enum IMAPMIMEDraftBody {
    static let noVisibleText = "HTML needs visible text for the plain-text alternative"

    static func encode(headers: [String], body: String, format: BodyFormat,
                       files: [IMAPMIMEDraftAttachment]) throws -> Data {
        let plain: String
        let html: String?
        switch format {
        case .plain:
            plain = body
            html = nil
        case .html:
            plain = plainAlternative(body)
            html = body
            if !body.isEmpty, plain.isEmpty {
                throw MailError.invalidParameter(noVisibleText)
            }
        case .markdown:
            (plain, html) = try markdown(body)
        }

        let headerBlock = headers.joined(separator: "\n")
        guard headerBlock.utf8.split(separator: 10).allSatisfy({ $0.count <= DirectDraft.maxLineOctets }) else {
            throw MailError.invalidParameter("A draft header cannot be folded within the mail line length limit")
        }
        var output = Data()
        func put(_ line: String) {
            output.append(contentsOf: line.utf8)
            output.append(contentsOf: [13, 10])
        }
        func text(_ text: String, type: String) {
            let part = DraftMessage.bodyPart(text)
            put("Content-Type: text/\(type); charset=utf-8")
            put("Content-Transfer-Encoding: \(part.encoding)")
            put("")
            output.append(part.bytes)
        }
        func beginMultipart(_ subtype: String) -> String {
            let token = "=_\(UUID().uuidString)"
            put("Content-Type: multipart/\(subtype); boundary=\"\(token)\"")
            put("")
            put("--\(token)")
            return token
        }
        put(headerBlock.replacingOccurrences(of: "\n", with: "\r\n"))
        let mixed = files.isEmpty ? nil : beginMultipart("mixed")
        if let html {
            let alternative = beginMultipart("alternative")
            text(plain, type: "plain")
            put("--\(alternative)")
            text(html, type: "html")
            put("--\(alternative)--")
        } else {
            text(plain, type: "plain")
        }
        if let mixed {
            for file in files {
                try Task.checkCancellation()
                // RFC 2231 extended parameter. Encoding every byte also
                // protects delimiters, quotes, percent signs and spaces.
                let name = file.filename.utf8.map { String(format: "%%%02X", $0) }.joined()
                put("--\(mixed)")
                put("Content-Type: application/octet-stream")
                put("Content-Disposition: attachment; filename*=UTF-8''\(name)")
                put("Content-Transfer-Encoding: base64")
                put("")
                let bytes = try file.read()
                output.append(bytes.base64EncodedData(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed]))
                put("")
            }
            put("--\(mixed)--")
        }
        return output
    }

    /// Extract a legible text alternative in one pass without executing
    /// scripts, resolving references or treating the document as XML.
    ///
    /// Three kinds of markup end in three different ways (#785): a comment at
    /// its `-->`; the content of `script`, `style` and `title`, which is not
    /// markup, at that element's first end tag; and any tag, an end tag
    /// included, at its first `>` outside a quoted value. Reading a comment as
    /// a tag made a `>` inside it end it early, and an apostrophe inside it
    /// swallow the text after it. This is not an HTML parser: the spec's
    /// examples say what is promised.
    static func plainAlternative(_ html: String) -> String {
        let bytes = Array(html.utf8)
        let breaks: Set<String> = ["br", "p", "div", "tr", "li", "hr", "h1", "h2", "h3", "h4", "h5", "h6"]
        let rawText: Set<String> = ["script", "style", "title"]
        // What may stand in `head`. Any other start tag begins the body, whose
        // `</head>` and `<body>` HTML lets an author leave out.
        let headContent: Set<String> = ["head", "html", "title", "meta", "link", "style", "script", "base", "noscript", "template"]
        let comment = Array("<!--".utf8)
        // The elements whose content is left out, innermost last: `head` only
        // at the bottom, `template` at any depth.
        var hidden: [String] = []
        var text: [UInt8] = []
        var i = 0
        while i < bytes.count {
            guard bytes[i] == 60, i + 1 < bytes.count,
                  [33, 47, 63].contains(bytes[i + 1]) || (65...90).contains(bytes[i + 1]) || (97...122).contains(bytes[i + 1]) else {
                if hidden.isEmpty { text.append(bytes[i]) }
                i += 1
                continue
            }
            if bytes[i...].starts(with: comment) {
                // The search starts at the opener's own dashes: `<!-->` and
                // `<!--->` are empty comments. One without an end hides the rest.
                i = index(after: Array("-->".utf8), in: bytes, from: i + 2) ?? bytes.count
                continue
            }
            if bytes[i + 1] == 33 || bytes[i + 1] == 63 {
                // `<!DOCTYPE …>` and `<?…>` are declarations, not start tags: they show nothing
                // and begin nothing, the body after an unclosed `head` included.
                i = endOfTag(in: bytes, from: i + 2)
                continue
            }
            i += 1
            let closing = bytes[i] == 47
            if closing { i += 1 }
            let start = i
            // A name ends at an HTML space, `/` or `>`; any other byte, a
            // vertical tab included, is part of it.
            while i < bytes.count, !nameEnd.contains(bytes[i]) { i += 1 }
            // ASCII case only: Unicode lowercasing would read KELVIN SIGN as `k`.
            let tag = String(decoding: bytes[start..<i].prefix(16).map { (65...90).contains($0) ? $0 | 0x20 : $0 }, as: UTF8.self)
            i = endOfTag(in: bytes, from: i)
            // `/>` is not read as self-closing, in `svg` and `math` either:
            // telling needs the element's namespace, which this scan does not
            // have, and guessing wrong showed hidden text. It hides instead.
            if !closing, hidden == ["head"], !headContent.contains(tag) {
                hidden.removeLast()
            }
            if !closing, rawText.contains(tag) {
                i = endOfRawText(tag, in: bytes, from: i)
            } else if !closing, tag == "textarea" {
                // Its content is text, not markup: a `</template>` in it ends
                // nothing. Shown as written unless it stands in a hidden element.
                let bounds = rawTextBounds(tag, in: bytes, from: i)
                if hidden.isEmpty { text.append(contentsOf: bytes[i..<bounds.content]) }
                i = bounds.after
            } else if !closing, tag == "template" || (tag == "head" && hidden.isEmpty) {
                hidden.append(tag)
            } else if closing, tag == hidden.last {
                hidden.removeLast()
            } else if hidden.isEmpty, breaks.contains(tag), !text.isEmpty, text.last != 10 {
                text.append(10)
            }
        }
        let raw = String(decoding: text, as: UTF8.self)
        let decoded = CFXMLCreateStringByUnescapingEntities(nil, raw as CFString, ["nbsp": " "] as CFDictionary) as String?
        return (decoded ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Where a `div` added after the body stands outside every element of it (#478): before the last `</body`
    /// end tag, or the end of the input when there is none. Nil when another element is still open there (an
    /// open `p` is not counted: a `div` ends it), elements overlap, the input ends inside a comment, a tag or
    /// an element whose content is not markup, or it holds `svg`, `math` or `frameset`, whose content follows
    /// other rules. A `</body>` in a comment, an attribute value, a script or a `template` is not the end tag.
    static func endOfBody(_ html: String) -> String.Index? {
        let bytes = Array(html.utf8)
        var elements = OpenElements()
        var bodyEnd: Int?
        var i = 0
        // False where nothing after this point can give a later place.
        var readable = true
        while readable, let tagStart = bytes[i...].firstIndex(of: 60) {
            i = tagStart + 1
            guard i < bytes.count else { break }   // a `<` at the very end is text
            let closing = bytes[i] == 47
            if closing { i += 1 }
            guard i < bytes.count else { readable = false; break }
            guard (65...90).contains(bytes[i]) || (97...122).contains(bytes[i]) else {
                guard closing || bytes[i] == 33 || bytes[i] == 63 else { continue }   // a `<` that is text
                let comment = !closing && bytes[i...].starts(with: Array("!--".utf8))
                if let end = index(after: Array((comment ? "-->" : ">").utf8), in: bytes, from: comment ? i + 1 : i) { i = end }
                else { readable = false }
                continue
            }
            let name = i
            while i < bytes.count, !nameEnd.contains(bytes[i]) { i += 1 }
            let tag = String(decoding: bytes[name..<i].map { (65...90).contains($0) ? $0 | 0x20 : $0 }, as: UTF8.self)
            let end = endOfTagFound(in: bytes, from: i)
            i = end.end
            if !end.found {
                readable = false
            } else if closing, tag == "body" {
                guard !elements.inTemplate else { continue }
                if elements.allowADivAfterThem { bodyEnd = tagStart } else { readable = false }
            } else if closing {
                readable = elements.close(tag)
            } else if OpenElements.otherRules.contains(tag) {
                readable = false
            } else if OpenElements.notMarkup.contains(tag) {
                let bounds = rawTextBounds(tag, in: bytes, from: i)
                readable = bounds.after > bounds.content   // else it has no end tag
                i = bounds.after
            } else {
                elements.open(tag)
            }
        }
        if let bodyEnd { return html.utf8.index(html.startIndex, offsetBy: bodyEnd) }
        return readable && elements.allowADivAfterThem ? html.endIndex : nil
    }

    /// The elements open while `endOfBody` reads. Every step takes constant time on average, whatever the depth.
    private struct OpenElements {
        static let notMarkup: Set<String> = ["script", "style", "title", "textarea", "xmp", "iframe", "noembed", "noframes"]
        static let otherRules: Set<String> = ["svg", "math", "frameset", "plaintext"]
        /// No content, or an element that is there whether or not its tags are.
        private static let notTracked: Set<String> = [
            "html", "head", "body", "area", "base", "basefont", "bgsound", "br", "col", "embed", "frame", "hr", "img",
            "input", "keygen", "link", "meta", "param", "source", "track", "wbr",
        ]
        /// Their end tag may be left out; the end tag of the element around them then closes them.
        private static let optionalEnd: Set<String> = [
            "p", "li", "dt", "dd", "rt", "rp", "optgroup", "option", "colgroup", "caption", "thead", "tbody", "tfoot", "tr", "td", "th",
        ]
        private static let endsP: Set<String> = [
            "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset",
            "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "main",
            "menu", "nav", "ol", "p", "pre", "section", "summary", "table", "ul",
        ]
        private var names: [String] = []
        private var counts: [String: Int] = [:]

        var inTemplate: Bool { counts["template", default: 0] > 0 }
        var allowADivAfterThem: Bool { names.isEmpty || names == ["p"] }

        private mutating func pop() { counts[names.removeLast(), default: 0] -= 1 }

        mutating func open(_ tag: String) {
            if names.last == "p", Self.endsP.contains(tag) { pop() }
            guard !Self.notTracked.contains(tag) else { return }
            names.append(tag)
            counts[tag, default: 0] += 1
        }

        /// False when the end tag closes an element that another one, still open, stands in the way of.
        mutating func close(_ tag: String) -> Bool {
            guard counts[tag, default: 0] > 0 else { return true }   // closes nothing
            while let last = names.last, last != tag {
                guard tag == "template" || Self.optionalEnd.contains(last) else { return false }   // a template ends with all in it
                pop()
            }
            pop()
            return true
        }
    }

    /// What ends a tag's name: an HTML space character, `/` or `>`.
    private static let nameEnd: Set<UInt8> = [9, 10, 12, 13, 32, 47, 62]

    /// From just after a tag's name: the index just past its `>`, where a `>`
    /// inside a quoted value does not count. The end of the input when the tag
    /// has no end.
    private static func endOfTag(in bytes: [UInt8], from: Int) -> Int {
        endOfTagFound(in: bytes, from: from).end
    }

    /// As `endOfTag`, and whether a `>` outside a quoted value was found at all.
    private static func endOfTagFound(in bytes: [UInt8], from: Int) -> (end: Int, found: Bool) {
        let spaces: Set<UInt8> = [9, 10, 12, 13, 32]
        var i = from
        var quote: UInt8?
        // After `=` (spaces allowed) a value starts: a quote there opens a quoted value, any
        // other character an unquoted one. An unquoted value runs to the next space or `>`;
        // quotes and `=` inside it are part of it (`title=it's`, `data-note=a='b`).
        var valueStarts = false
        var unquoted = false
        while i < bytes.count {
            let c = bytes[i]
            i += 1
            if let open = quote {
                if c == open { quote = nil }
            } else if unquoted {
                if c == 62 { return (i, true) }
                if spaces.contains(c) { unquoted = false }
            } else if c == 62 {
                return (i, true)
            } else if valueStarts {
                if spaces.contains(c) { continue }
                valueStarts = false
                if c == 34 || c == 39 { quote = c } else { unquoted = true }
            } else if c == 61 {
                valueStarts = true
            }
        }
        return (i, false)
    }

    /// The index just past the first `needle` at or after `from`, or nil.
    private static func index(after needle: [UInt8], in bytes: [UInt8], from: Int) -> Int? {
        var i = from
        while i + needle.count <= bytes.count {
            if bytes[i..<(i + needle.count)].elementsEqual(needle) { return i + needle.count }
            i += 1
        }
        return nil
    }

    /// The index just past the first end tag of the element `tag` (given in
    /// lower case, letters only) whose content starts at `from` and is not
    /// markup; the end of the input when there is no end tag.
    private static func endOfRawText(_ tag: String, in bytes: [UInt8], from: Int) -> Int {
        rawTextBounds(tag, in: bytes, from: from).after
    }

    /// Where the content that starts at `from` ends (`content`, the `<` of the element's first
    /// end tag) and where reading goes on (`after`, just past that end tag). Both are the end
    /// of the input when there is no end tag: the content then runs to the end.
    private static func rawTextBounds(_ tag: String, in bytes: [UInt8], from: Int) -> (content: Int, after: Int) {
        let name = Array(tag.utf8)
        var i = from
        while i + 2 + name.count < bytes.count {
            if bytes[i] == 60, bytes[i + 1] == 47,
               zip(bytes[(i + 2)...], name).allSatisfy({ ($0 | 0x20) == $1 }) {
                let after = i + 2 + name.count
                // The name ends at an HTML space, `/` or `>`: `</scripts>` and
                // `</style` followed by a vertical tab are not the end tag.
                // An end tag that never reaches a `>` outside quotes is not one. Its scan ran to
                // the end of the input, so no later candidate can end either: the content runs
                // to the end. Stopping here keeps the scan linear.
                if nameEnd.contains(bytes[after]) {
                    let tag = endOfTagFound(in: bytes, from: after)
                    return tag.found ? (i, tag.end) : (bytes.count, bytes.count)
                }
            }
            i += 1
        }
        return (bytes.count, bytes.count)
    }

    /// Foundation's inline Markdown parser keeps the author's line breaks.
    /// Convert only local text attributes and safe links, never fetch images.
    /// Also the direct write's Markdown renderer (#477).
    static func markdown(_ body: String) throws -> (plain: String, html: String) {
        let source = try AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        var html = "<div style=\"white-space:pre-wrap\">"
        for run in source.runs {
            var part = DirectDraft.escapeHTML(String(source[run.range].characters))
            if let style = run.inlinePresentationIntent {
                if style.contains(.code) { part = "<code>\(part)</code>" }
                if style.contains(.stronglyEmphasized) { part = "<strong>\(part)</strong>" }
                if style.contains(.emphasized) { part = "<em>\(part)</em>" }
                if style.contains(.strikethrough) { part = "<s>\(part)</s>" }
            }
            if let link = run.link, ["http", "https", "mailto"].contains(link.scheme?.lowercased() ?? "") {
                let url = DirectDraft.escapeHTML(link.absoluteString).replacingOccurrences(of: "\"", with: "&quot;")
                part = "<a href=\"\(url)\">\(part)</a>"
            }
            html.append(part)
            guard html.utf8.count <= AppendDraftTool.maxBodyOctets else {
                throw MailError.invalidParameter("The HTML rendered from the Markdown exceeds the draft body limit of \(AppendDraftTool.maxBodyOctets) octets")
            }
        }
        html += "</div>"
        return (String(source.characters), html)
    }
}

