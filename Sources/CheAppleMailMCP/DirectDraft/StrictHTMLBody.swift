import Foundation

/// Where a quote can be added to a caller's HTML body so that it stands after the body and outside every
/// element of it (#478). How a browser repairs irregular HTML cannot be followed here case by case, so only
/// a closed form is read, one that no repair rule touches. Anything else has no place, and the reply is
/// refused rather than quoted somewhere unexpected. The form is listed in the `message-composition` spec,
/// Requirement: Direct-write reply drafts.
struct StrictHTMLBody {

    private static let void: Set<String> = ["base", "br", "col", "hr", "img", "link", "meta", "wbr"]
    private static let rawText: Set<String> = ["style", "title"]
    private static let containers: Set<String> = [
        "a", "abbr", "address", "article", "aside", "b", "bdi", "bdo", "big", "blockquote", "caption", "center", "cite",
        "code", "colgroup", "dd", "del", "details", "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "font", "footer",
        "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "i", "ins", "kbd", "li", "main", "mark", "nav", "ol", "p", "pre",
        "q", "s", "samp", "section", "small", "span", "strike", "strong", "sub", "summary", "sup", "table", "tbody", "td",
        "tfoot", "th", "thead", "time", "tr", "tt", "u", "ul", "var",
    ]
    private static let spaces: Set<UInt8> = [9, 10, 12, 13, 32]
    /// What an unquoted attribute value may not hold: quotes, `<`, `=`, `>` and the backquote.
    private static let notInUnquotedValue: Set<UInt8> = [34, 39, 60, 61, 62, 96]

    private struct NotInTheForm: Error {}

    private let bytes: [UInt8]
    private var i = 0
    private var open: [String] = []
    /// `html` and `body` need no end tag, stand once, and only outside every other element.
    private var documentTags: Set<String> = []
    private var place: Int?

    private init(_ html: String) { bytes = Array(html.utf8) }

    /// Before the `</body>` end tag, else before `</html>`, else the end of the input; nil when the body is
    /// not in the closed form.
    static func placeAfterBody(_ html: String) -> String.Index? {
        var body = StrictHTMLBody(html)
        do { try body.read() } catch { return nil }
        guard body.open.isEmpty else { return nil }
        return body.place.map { html.utf8.index(html.startIndex, offsetBy: $0) } ?? html.endIndex
    }

    private mutating func read() throws {
        while i < bytes.count {
            guard let tagStart = bytes[i...].firstIndex(of: 60) else { return try readText(upTo: bytes.count) }
            try readText(upTo: tagStart)
            i = tagStart + 1
            let next: UInt8 = i < bytes.count ? bytes[i] : 32   // a `<` at the very end is text
            switch next {
            case 33: try readDeclaration()
            case 47: i += 1; try readEndTag(from: tagStart)
            case 63: throw NotInTheForm()
            case let c where Self.isLetter(c): try readStartTag()
            default: if place != nil { throw NotInTheForm() }   // a `<` that is text
            }
        }
    }

    /// After `</body>` or `</html>` only white space, comments and `</html>` may follow.
    private mutating func readText(upTo end: Int) throws {
        if place != nil, !bytes[min(i, end)..<end].allSatisfy(Self.spaces.contains) { throw NotInTheForm() }
        i = max(i, end)
    }

    /// `<!doctype …>`, or a comment that every reader ends at the same `-->`.
    private mutating func readDeclaration() throws {
        guard bytes[i...].starts(with: Array("!--".utf8)) else {
            let word = bytes[(i + 1)...].prefix(7).map(Self.lower)
            guard word == Array("doctype".utf8), place == nil, let end = bytes[i...].firstIndex(of: 62) else { throw NotInTheForm() }
            i = end + 1
            return
        }
        let start = i + 3
        var at = start
        while let dash = bytes[at...].firstIndex(of: 45) {
            let rest = bytes[dash...]
            if rest.starts(with: Array("-->".utf8)) {
                let content = bytes[start..<dash]
                guard content.first != 62, !content.starts(with: [45, 62]) else { throw NotInTheForm() }
                i = dash + 3
                return
            }
            // `--!>` ends a comment too, and `<!--` inside one is read differently by different readers.
            let nested = dash >= start + 2 && bytes[dash - 2] == 60 && bytes[dash - 1] == 33
            guard !rest.starts(with: Array("--!>".utf8)), !nested else { throw NotInTheForm() }
            at = dash + 1
        }
        throw NotInTheForm()
    }

    private mutating func readEndTag(from tagStart: Int) throws {
        let tag = readName()
        skipSpaces()
        guard i < bytes.count, bytes[i] == 62 else { throw NotInTheForm() }
        i += 1
        if tag == "body" || tag == "html" {
            guard open.isEmpty, documentTags.insert("/" + tag).inserted, !(tag == "body" && place != nil) else { throw NotInTheForm() }
            if place == nil { place = tagStart }
        } else {
            guard place == nil, open.last == tag else { throw NotInTheForm() }
            open.removeLast()
        }
    }

    private mutating func readStartTag() throws {
        guard place == nil else { throw NotInTheForm() }
        let tag = readName()
        try readAttributes()
        if tag == "html" || tag == "body" {
            guard open.isEmpty, documentTags.insert(tag).inserted else { throw NotInTheForm() }
        } else if Self.rawText.contains(tag) {
            try readRawText(tag)
        } else if Self.containers.contains(tag) {
            open.append(tag)
        } else if !Self.void.contains(tag) {
            throw NotInTheForm()
        }
    }

    /// From the tag's name to just past its `>`: each attribute after white space, as `name`, `name=value`,
    /// `name="value"` or `name='value'`, and an optional `/` at the end.
    private mutating func readAttributes() throws {
        while true {
            let before = i
            skipSpaces()
            guard i < bytes.count else { throw NotInTheForm() }
            if bytes[i] == 47 { i += 1; guard i < bytes.count, bytes[i] == 62 else { throw NotInTheForm() } }
            if bytes[i] == 62 { i += 1; return }
            guard i > before, Self.isLetter(bytes[i]) else { throw NotInTheForm() }
            while i < bytes.count, Self.isLetter(bytes[i]) || (48...57).contains(bytes[i]) || [45, 46, 58, 95].contains(bytes[i]) { i += 1 }
            guard i < bytes.count, bytes[i] == 61 else { continue }
            i += 1
            guard i < bytes.count else { throw NotInTheForm() }
            if bytes[i] == 34 || bytes[i] == 39 {
                guard let end = bytes[(i + 1)...].firstIndex(of: bytes[i]) else { throw NotInTheForm() }
                i = end + 1
            } else {
                let value = i
                while i < bytes.count, !Self.spaces.contains(bytes[i]), !Self.notInUnquotedValue.contains(bytes[i]) { i += 1 }
                guard i > value else { throw NotInTheForm() }
            }
        }
    }

    /// The content of `style` and `title` up to the first `</` that its own name follows.
    private mutating func readRawText(_ tag: String) throws {
        while let start = bytes[i...].firstIndex(of: 60) {
            i = start + 1
            guard i < bytes.count, bytes[i] == 47 else { continue }
            i += 1
            guard bytes[i...].prefix(tag.utf8.count).map(Self.lower) == Array(tag.utf8) else { continue }
            i += tag.utf8.count
            skipSpaces()
            guard i < bytes.count, bytes[i] == 62 else { throw NotInTheForm() }
            i += 1
            return
        }
        throw NotInTheForm()
    }

    /// Letters and digits, in lower case; a name that goes on with anything else is refused by what follows it.
    private mutating func readName() -> String {
        let start = i
        while i < bytes.count, Self.isLetter(bytes[i]) || (48...57).contains(bytes[i]) { i += 1 }
        return String(decoding: bytes[start..<i].map(Self.lower), as: UTF8.self)
    }

    private mutating func skipSpaces() { while i < bytes.count, Self.spaces.contains(bytes[i]) { i += 1 } }
    private static func isLetter(_ byte: UInt8) -> Bool { (65...90).contains(byte) || (97...122).contains(byte) }
    private static func lower(_ byte: UInt8) -> UInt8 { (65...90).contains(byte) ? byte | 0x20 : byte }
}
