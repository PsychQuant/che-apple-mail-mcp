/// Decodes HTML character references: `claude&nbsp;plugin` is copied as a command. The names are those that stand for a
/// space or an ASCII character. Any other name stays as it is written, so that its `&` and `;` still end a command.
enum CharacterReferences {
    private static let named: [String: String] = [
        "AMP": "&", "amp": "&", "GT": ">", "gt": ">", "LT": "<", "lt": "<", "QUOT": "\"", "quot": "\"", "nbsp": "\u{A0}",
        "apos;": "'", "ast;": "*", "bsol;": "\\", "colon;": ":", "comma;": ",", "commat;": "@", "DiacriticalGrave;": "`",
        "dollar;": "$", "emsp13;": "\u{2004}", "emsp14;": "\u{2005}", "emsp;": "\u{2003}", "ensp;": "\u{2002}", "equals;": "=",
        "excl;": "!", "fjlig;": "fj", "grave;": "`", "hairsp;": "\u{200A}", "Hat;": "^", "lbrace;": "{", "lbrack;": "[",
        "lcub;": "{", "lowbar;": "_", "lpar;": "(", "lsqb;": "[", "MediumSpace;": "\u{205F}", "midast;": "*", "NewLine;": "\n",
        "NonBreakingSpace;": "\u{A0}", "num;": "#", "numsp;": "\u{2007}", "percnt;": "%", "period;": ".", "plus;": "+",
        "puncsp;": "\u{2008}", "quest;": "?", "rbrace;": "}", "rbrack;": "]", "rcub;": "}", "rpar;": ")", "rsqb;": "]",
        "semi;": ";", "sol;": "/", "Tab;": "\t", "ThickSpace;": "\u{205F}\u{200A}", "thinsp;": "\u{2009}",
        "ThinSpace;": "\u{2009}", "UnderBar;": "_", "verbar;": "|", "vert;": "|", "VerticalLine;": "|",
        "VeryThinSpace;": "\u{200A}"
    ]
    /// These need no `;`, so more text may follow them at once; a `;` after one belongs to it.
    private static let open = ["quot", "QUOT", "nbsp", "amp", "AMP", "lt", "LT", "gt", "GT"]

    /// Names that only start like one of those, and stand for another symbol.
    private static let symbols: Set<String> = [
        "gtcc", "gtcir", "gtdot", "gtlPar", "gtquest", "gtrapprox", "gtrarr", "gtrdot", "gtreqless", "gtreqqless",
        "gtrless", "gtrsim", "ltcc", "ltcir", "ltdot", "lthree", "ltimes", "ltlarr", "ltquest", "ltrPar", "ltri",
        "ltrie", "ltrif"
    ]

    static func decoded(_ text: Text) -> Text {
        guard text.contains("&") else { return text }
        var result = Text(), index = 0
        while index < text.count {
            if text[index] == "&", let (value, end) = reference(in: text, after: index + 1) {
                result += value
                index = end
            } else {
                result.append(text[index])
                index += 1
            }
        }
        return result
    }

    private static func reference(in text: Text, after start: Int) -> (Text, end: Int)? {
        guard start < text.count else { return nil }
        if text[start] == "#" { return number(in: text, after: start + 1) }
        let name = text[start...].prefix(32).prefix { !"\t\n\u{C} <&#;".unicodeScalars.contains($0) }
        let isClosed = !name.isEmpty && name.endIndex < text.count && text[name.endIndex] == ";"
        if isClosed, let value = named[name.string + ";"] { return (Text(value.unicodeScalars), name.endIndex + 1) }
        if isClosed, symbols.contains(name.string) { return (["\u{FFFD}"], name.endIndex + 1) }
        guard let prefix = open.first(where: { name.string.unicodeScalars.starts(with: $0.unicodeScalars) }) else { return nil }
        let end = start + prefix.unicodeScalars.count
        return (Text(named[prefix]!.unicodeScalars), isClosed && end == name.endIndex ? end + 1 : end)
    }

    private static func number(in text: Text, after start: Int) -> (Text, end: Int)? {
        let isHex = start < text.count && (text[start] == "x" || text[start] == "X")
        let digits = text[(isHex ? start + 1 : start)...].prefix {
            $0.isASCII && (isHex ? $0.properties.isASCIIHexDigit : $0.isDigit)
        }
        guard !digits.isEmpty else { return nil }
        let end = digits.endIndex < text.count && text[digits.endIndex] == ";" ? digits.endIndex + 1 : digits.endIndex
        guard let code = UInt32(digits.string, radix: isHex ? 16 : 10), code != 0, let scalar = Unicode.Scalar(code) else {
            return (["\u{FFFD}"], end)
        }
        switch code {
        case 0x80...0x9F: return (["\u{FFFD}"], end)   // read as Windows-1252: no space and no ASCII character
        case 0x1...0x8, 0xB, 0xE...0x1F, 0x7F, 0xFDD0...0xFDEF: return ([], end)
        case _ where code & 0xFFFE == 0xFFFE: return ([], end)   // no character, as the ones above
        default: return ([scalar], end)
        }
    }
}
