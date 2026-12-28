import Foundation

/// The rules of `get_mail_log_events`, written a second time from their description. The live check compares the server
/// with them, so they must not use the server's code.
public enum MailLogRules {
    /// Whether text holds something shaped like an email address, a UUID or a Message-ID. The placeholders of a log
    /// template are blanked first: `<%{public}@@%{public}@>` is a template for a Message-ID, not one.
    public static func holdsIdentifier(_ text: String) -> Bool {
        let placeholder = /%(?:\{[^}]*\})?[-+ #0]*[0-9*]*(?:\.[0-9*]+)?(?:hh|h|ll|l|z|t|j|q|L)?[A-Za-z@]/
        let blank = text.replacing(placeholder.matchingSemantics(.unicodeScalar), with: "PH")
            .replacing(/PH(?:@PH)+/.matchingSemantics(.unicodeScalar), with: "PH")
        let messageID = /<[^<>\s@]+@[^<>\s]+>/
        return holdsEmail(blank) || holdsUUID(blank)
            || blank.contains(messageID.matchingSemantics(.unicodeScalar))
    }

    /// Five groups of hexadecimal digits that no letter, digit or `_` continues. By hand: `\b` of Swift's Regex puts word
    /// boundaries elsewhere than the rule does.
    private static func holdsUUID(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars), groups = [8, 4, 4, 4, 12]
        func isWord(_ index: Int) -> Bool {
            guard scalars.indices.contains(index) else { return false }
            switch scalars[index].properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
            default: return scalars[index] == "_" || scalars[index].properties.numericType != nil
            }
        }
        return scalars.indices.contains { start in
            guard !isWord(start - 1) else { return false }
            var index = start
            for (number, count) in groups.enumerated() {
                if number > 0 {
                    guard index < scalars.count, scalars[index] == "-" else { return false }
                    index += 1
                }
                guard index + count <= scalars.count, scalars[index..<(index + count)].allSatisfy(\.properties.isASCIIHexDigit) else { return false }
                index += count
            }
            return !isWord(index)
        }
    }

    public static func holdsEmail(_ text: String) -> Bool {
        text.contains(/[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/.matchingSemantics(.unicodeScalar))
    }

    public static let longestMessage = 8_192

    /// What the detailed mode shows of a message: all of it, or the longest prefix of at most 8,192 UTF-8 bytes that ends
    /// next to white space, just before `<` or just after `>`.
    public static func shown(_ message: String) -> String {
        guard message.utf8.count > longestMessage else { return message }
        let scalars = Array(message.unicodeScalars)
        var used = 0, end = 0
        while end < scalars.count, used + UTF8.width(scalars[end]) <= longestMessage {
            used += UTF8.width(scalars[end])
            end += 1
        }
        while end > 0 {
            let before = scalars[end - 1], after = end < scalars.count ? scalars[end] : nil
            if isSpace(before) || before == ">" || after.map({ isSpace($0) || $0 == "<" }) ?? false { break }
            end -= 1
        }
        return String(String.UnicodeScalarView(scalars[..<end]))
    }

    /// The white space that both `CharacterSet` and ICU's `\s` know on macOS 27.2; U+200B is not in it. If a later system
    /// changes either set, the live check reports a mismatch first, which is the safe direction.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000: true
        default: false
        }
    }

    /// Whether a line of the connection log is the server's receipt for an uploaded draft: the line's own `Read: `, at its
    /// start or behind Mail's connection header, a tag of digits and dots, the code, and nothing after it.
    public static func isReceipt(_ message: String) -> Bool {
        let text = Array(message.utf8), read = Array("Read: ".utf8)
        var start = 0
        if !text.starts(with: read) {
            guard text.first == UInt8(ascii: "["), let open = text.firstRange(of: Array("] <".utf8)),
                  let close = text[open.upperBound...].firstRange(of: Array("]> ".utf8)),
                  !text[..<close.lowerBound].contains(UInt8(ascii: "\n")),
                  text[close.upperBound...].starts(with: read) else { return false }
            start = close.upperBound
        }
        let rest = String(decoding: text[(start + read.count)...], as: UTF8.self)
        let receipt = /(?=[0-9.]{1,16} )[0-9]+(?:\.[0-9]+)* OK \[APPENDUID \([\s\x1C-\x1F]*[0-9]+[\s\x1C-\x1F]*(?:,[\s\x1C-\x1F]*[0-9]+[\s\x1C-\x1F]*)+\)\][\s\x1C-\x1F]*/
        return rest.wholeMatch(of: receipt.matchingSemantics(.unicodeScalar)) != nil
    }
}
