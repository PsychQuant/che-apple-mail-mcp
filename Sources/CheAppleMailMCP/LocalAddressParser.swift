import Foundation
import MailSQLite

enum LocalAddressParser {
    static func parse(_ input: String) throws -> (name: String, address: String) {
        let invalid = MailError.invalidParameter("address must contain one valid mailbox")
        // singleCanonical rejects extra mailboxes, comments joining atoms, loose
        // angles and unbalanced quotes. Keep the original case for extraction.
        guard input.utf8.count <= 8192, let canonical = EmailAddress.singleCanonical(input) else {
            throw invalid
        }
        let parsed = parseRecipient(clean(input, removeSpaces: false))
        let address = clean(parsed.address, removeSpaces: true)
        guard address.lowercased() == canonical, validAddress(address) else { throw invalid }
        guard let display = parsed.name else { return ("", address) }

        // Decode only after separating the address, so encoded punctuation
        // cannot become syntax. Check decoded controls too (encoded CRLF).
        let header = Data("Name: \(display)".utf8)
        guard let name = RFC822Parser.parseHeaders(from: header)["name"],
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { throw invalid }
        return (name, address)
    }

    /// The input has already passed the single-mailbox scan. Parentheses
    /// inside quotes are text, and quotes in nested comments are inert.
    private static func clean(_ input: String, removeSpaces: Bool) -> String {
        var result = String.UnicodeScalarView()
        var depth = 0, quoted = false, escaped = false, space = false
        for c in input.unicodeScalars {
            if escaped { escaped = false }
            else if c == "\\" && (depth > 0 || quoted) { escaped = true }
            else if !quoted && c == "(" { depth += 1; space = true; continue }
            else if depth > 0 && c == ")" { depth -= 1; continue }
            else if depth == 0 && c == "\"" { quoted.toggle() }
            else if !quoted && (c == " " || c == "\t") { space = true; continue }
            guard depth == 0 else { continue }
            if space && !removeSpaces && !result.isEmpty { result.append(" ") }
            space = false
            result.append(c)
        }
        return String(result)
    }

    private static func validAddress(_ address: String) -> Bool {
        let scalars = address.unicodeScalars
        guard address.utf8.count <= DirectDraft.maxAddressOctets,
              let at = scalars.lastIndex(of: "@") else { return false }
        let local = String(scalars[..<at]), host = String(scalars[scalars.index(after: at)...])
        guard !local.isEmpty, local.utf8.count <= 64, validHost(host) else { return false }
        if local.hasPrefix("\"") && local.hasSuffix("\"") {
            var escaped = false
            for c in local.unicodeScalars.dropFirst().dropLast() {
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { return false }
            }
            return !escaped && local.utf8.count > 2
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "!#$%&'*+-/=?^_`{|}~"))
        return local.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.allSatisfy(allowed.contains)
        }
    }

    static func validHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.utf8.count <= 253 else { return false }
        return host.unicodeScalars.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && String(label).utf8.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { $0 == "-" || CharacterSet.alphanumerics.contains($0) }
        }
    }
}
