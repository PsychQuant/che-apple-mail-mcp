/// Markup that clients show in different ways, or that a mail should not hold. A limited check: it reads tags and
/// attributes, renders nothing and loads nothing.
enum HTMLRisks: String, Codable, CaseIterable {
    case activeMarkup = "active_markup", appleWrapper = "apple_wrapper", citeQuote = "cite_quote"
    case clientDependentCSS = "client_dependent_css", remoteResource = "remote_resource"

    static func found(in html: String) -> Set<HTMLRisks> {
        var risks: Set<HTMLRisks> = [], reader = Reader(text: Array(html.unicodeScalars))
        while let (tag, attributes) = reader.nextTag() {
            func values(_ name: String) -> [String] { attributes.filter { $0.name == name }.map { $0.value.lowercased() } }
            if tag == "blockquote", values("type").contains("cite") { risks.insert(.citeQuote) }
            if values("class").contains(where: { $0.contains("apple-mail-urlshare") }) { risks.insert(.appleWrapper) }
            if tag == "style" || !values("style").isEmpty { risks.insert(.clientDependentCSS) }
            if ["script", "iframe", "object", "embed", "form"].contains(tag) || attributes.contains(where: { $0.name.hasPrefix("on") }) {
                risks.insert(.activeMarkup)
            }
            let sources = values("src") + values("background") + values("srcset").flatMap { $0.split(separator: ",").map(String.init) }
            if sources.contains(where: isRemote) { risks.insert(.remoteResource) }
        }
        return risks
    }

    private static func isRemote(_ address: String) -> Bool {
        // Browsers drop tabs and line ends inside an address, and white space before it.
        let start = address.unicodeScalars.lazy.filter { $0.value > 0x20 }.prefix(6)
        return ["http:", "https:", "//"].contains { start.starts(with: $0.unicodeScalars) }
    }

    private struct Reader {
        let text: [Unicode.Scalar]
        var position = 0

        private var current: Unicode.Scalar? { position < text.count ? text[position] : nil }
        private static func isSpace(_ scalar: Unicode.Scalar) -> Bool { [" ", "\t", "\n", "\r", "\u{C}"].contains(scalar) }
        private static func isLetter(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) }

        private mutating func take(while matches: (Unicode.Scalar) -> Bool) -> String {
            let start = position
            while let current, matches(current) { position += 1 }
            return String(String.UnicodeScalarView(text[start..<position]))
        }

        /// The next start tag; text in `script` and `style` holds none.
        mutating func nextTag() -> (String, [(name: String, value: String)])? {
            while let scalar = current {
                position += 1
                guard scalar == "<" else { continue }
                if text[position...].starts(with: "!--".unicodeScalars) {
                    skip(past: "-->")
                } else if let next = current, Self.isLetter(next) {
                    let name = take { !Self.isSpace($0) && $0 != "/" && $0 != ">" }.lowercased()
                    let attributes = attributes()
                    // In SVG `<style/>` ends itself. In HTML it does not, and then its text is read as tags: rather too many.
                    let endsItself = position >= 2 && text[position - 2] == "/"
                    if name == "script" || name == "style", !endsItself { skipText(of: name) }
                    return (name, attributes)
                }
            }
            return nil
        }

        /// `</stylex>` does not end a style.
        private mutating func skipText(of name: String) {
            repeat {
                skip(past: "</\(name)")
            } while current.map { !Self.isSpace($0) && $0 != "/" && $0 != ">" } ?? false
        }

        private mutating func skip(past end: String) {
            skip(to: end)
            position = min(position + end.unicodeScalars.count, text.count)
        }

        private mutating func skip(to end: String) {
            let end = Array(end.unicodeScalars)
            while position < text.count, !text[position...].prefix(end.count).elementsEqual(end, by: { $0.properties.lowercaseMapping == String($1) }) {
                position += 1
            }
        }

        private mutating func attributes() -> [(name: String, value: String)] {
            var attributes: [(name: String, value: String)] = []
            while true {
                _ = take { Self.isSpace($0) || $0 == "/" }
                guard let scalar = current else { return attributes }
                if scalar == ">" { position += 1; return attributes }
                position += 1   // the first character belongs to the name, also when it is `=`
                let name = String(scalar) + take { !Self.isSpace($0) && !["/", ">", "="].contains($0) }
                _ = take(while: Self.isSpace)
                var value = ""
                if current == "=" {
                    position += 1
                    _ = take(while: Self.isSpace)
                    if let quote = current, quote == "\"" || quote == "'" {
                        position += 1
                        value = take { $0 != quote }
                        position = min(position + 1, text.count)
                    } else {
                        value = take { !Self.isSpace($0) && $0 != ">" }
                    }
                }
                attributes.append((name.lowercased(), Self.decoded(value)))
            }
        }

        /// The character references that can write an address or a keyword in another way.
        private static func decoded(_ value: String) -> String {
            value.replacing(/&(?:(?:#0*([0-9]{1,7})|#[xX]0*([0-9A-Fa-f]{1,6}));?|(colon|sol|Tab|NewLine);)/) { match in
                if let name = match.3 { return ["colon": ":", "sol": "/", "Tab": "\t", "NewLine": "\n"][String(name)]! }
                let code = match.1.flatMap { UInt32($0) } ?? match.2.map { $0.utf8.reduce(0) { $0 << 4 | UInt32(Hex.digit($1) ?? 0) } }
                return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "\u{FFFD}"
            }
        }
    }
}
