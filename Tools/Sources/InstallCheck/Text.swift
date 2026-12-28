/// The text of a README is read scalar by scalar: a `Character` can join a quote, a `#` or a line end with what stands
/// next to it, and a command would hide behind that.
typealias Text = [Unicode.Scalar]

extension Unicode.Scalar {
    var isSpace: Bool { properties.isWhitespace }
    var isDigit: Bool { properties.generalCategory == .decimalNumber }
    /// A letter, a number or `_`.
    var isWord: Bool {
        if isASCII { return self == "_" || ("0"..."9").contains(self) || ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return properties.numericType != nil
        }
    }
    var isOperator: Bool { "();&|".unicodeScalars.contains(self) }
    var isArrow: Bool { self == "<" || self == ">" }
    var isQuote: Bool { self == "'" || self == "\"" }
}

extension RandomAccessCollection where Element == Unicode.Scalar, Index == Int {
    var string: String { String(String.UnicodeScalarView(self)) }

    /// Lower case, for comparing with the words of a command: the letters that fold to one of theirs are folded too.
    var folded: Text {
        flatMap { scalar -> Text in
            switch scalar {
            case "ſ": Text("s".unicodeScalars)
            case "ﬅ", "ﬆ": Text("st".unicodeScalars)
            default: scalar.isASCII ? [scalar.lowered] : Text(scalar.properties.lowercaseMapping.unicodeScalars)
            }
        }
    }

    func starts(with text: String, at index: Int) -> Bool { self[index...].starts(with: text.unicodeScalars) }

    func holds(_ text: String) -> Bool { indices.contains { starts(with: text, at: $0) } }

    var trimmed: Text {
        guard let first = firstIndex(where: { !$0.isSpace }), let last = lastIndex(where: { !$0.isSpace }) else { return [] }
        return Text(self[first...last])
    }

    /// The pieces between separators, without empty ones.
    func words(separatedBy isSeparator: (Unicode.Scalar) -> Bool) -> [Text] { split(whereSeparator: isSeparator).map { Text($0) } }
}

private extension Unicode.Scalar {
    var lowered: Unicode.Scalar { ("A"..."Z").contains(self) ? Unicode.Scalar(UInt8(value) + 32) : self }
}
