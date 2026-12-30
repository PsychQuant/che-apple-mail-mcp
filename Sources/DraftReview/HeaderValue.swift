import Foundation

/// `value; name=value; …`, as in Content-Type and Content-Disposition. Parameters that RFC 2231 splits or encodes are
/// put together, so that the same file name counts as the same in either form.
struct HeaderValue: Equatable {
    let value: String                  // lower case
    let parameters: [String: String]   // names in lower case

    init(_ text: String) throws(Unavailable) {
        var reader = Reader(rest: Array(text.utf8)[...])
        value = try reader.word(allowing: "/").lowercased()
        var raw: [String: String] = [:]
        reader.skipSpace()
        while reader.take(";") {
            reader.skipSpace()
            if reader.rest.isEmpty { break }   // `charset=utf-8;` is common and says nothing more
            let name = try reader.word().lowercased()
            reader.skipSpace()
            guard reader.take("=") else { throw Unavailable("a header parameter without a value") }
            reader.skipSpace()
            guard raw.updateValue(try reader.value(), forKey: name) == nil else { throw Unavailable("a header parameter is written twice") }
            reader.skipSpace()
        }
        guard reader.rest.isEmpty else { throw Unavailable("unreadable header parameters") }
        parameters = try Self.joined(raw)
    }

    private struct Reader {
        var rest: Bytes

        mutating func skipSpace() { rest = rest.drop { $0 == 0x20 || $0 == 0x09 } }

        mutating func take(_ character: Unicode.Scalar) -> Bool {
            guard rest.first == UInt8(ascii: character) else { return false }
            rest.removeFirst()
            return true
        }

        mutating func word(allowing extra: String = "") throws(Unavailable) -> String {
            let word = rest.prefix { (0x21...0x7E).contains($0) && (!#"()<>@,;:\"/[]?="#.utf8.contains($0) || extra.utf8.contains($0)) }
            guard !word.isEmpty else { throw Unavailable("unreadable header parameters") }
            rest = rest[word.endIndex...]
            return String(decoding: word, as: UTF8.self)
        }

        mutating func value() throws(Unavailable) -> String {
            guard take("\"") else { return try word() }
            var text: [UInt8] = []
            while let byte = rest.popFirst() {
                if byte == UInt8(ascii: "\"") { return String(decoding: text, as: UTF8.self) }
                if byte == UInt8(ascii: "\\") {
                    guard let next = rest.popFirst() else { break }
                    text.append(next)
                } else {
                    text.append(byte)
                }
            }
            throw Unavailable("a quoted header parameter without its end")
        }
    }

    // MARK: RFC 2231

    /// `name*=charset'language'text`, and `name*0`, `name*1*`, … in one.
    private static func joined(_ raw: [String: String]) throws(Unavailable) -> [String: String] {
        var whole: [String: String] = [:], pieces: [String: [Int: (text: String, isEncoded: Bool)]] = [:]
        for (key, text) in raw {
            guard let star = key.firstIndex(of: "*") else { whole[key] = text; continue }
            let name = String(key[..<star]), isEncoded = key.hasSuffix("*")
            let number = key[key.index(after: star)...].prefix(while: \.isNumber)
            guard !name.isEmpty, key == "\(name)*\(number)\(isEncoded && !number.isEmpty ? "*" : "")", let index = Int(number.isEmpty ? "-1" : number),   // -1: the whole value, not a piece
                  number.isEmpty || number == String(index),   // no `*00`
                  pieces[name, default: [:]].updateValue((text, isEncoded), forKey: index) == nil else {
                throw Unavailable("unreadable header parameters")
            }
        }
        for (name, numbered) in pieces {
            let isWhole = numbered.count == 1 && numbered[-1] != nil
            guard whole[name] == nil, isWhole || (numbered[-1] == nil && numbered.keys.max() == numbered.count - 1) else { throw Unavailable("a header parameter in pieces that do not fit") }
            var charset = "us-ascii", bytes: [UInt8] = []
            for index in isWhole ? -1..<0 : 0..<numbered.count {
                let piece = numbered[index]!
                guard piece.isEncoded else { bytes += piece.text.utf8; continue }
                var text = piece.text[...]
                if index <= 0 {
                    let fields = text.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                    guard fields.count == 3 else { throw Unavailable("an encoded header parameter without its charset") }
                    if !fields[0].isEmpty { charset = String(fields[0]) }
                    text = fields[2]
                }
                bytes += try percentDecoded(Array(text.utf8))
            }
            whole[name] = try Charset.decode(bytes, charset)
        }
        return whole
    }

    private static func percentDecoded(_ text: [UInt8]) throws(Unavailable) -> [UInt8] {
        var bytes: [UInt8] = [], index = 0
        while index < text.count {
            guard text[index] == UInt8(ascii: "%") else { bytes.append(text[index]); index += 1; continue }
            guard let byte = Hex.byte(text[(index + 1)...]) else { throw Unavailable("malformed escape in a header parameter") }
            bytes.append(byte)
            index += 3
        }
        return bytes
    }
}

enum Hex {
    /// The byte that the first two digits write.
    static func byte(_ digits: Bytes) -> UInt8? {
        guard digits.count >= 2, let high = digit(digits[digits.startIndex]), let low = digit(digits[digits.startIndex + 1]) else { return nil }
        return high << 4 | low
    }

    static func digit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30
        case 0x41...0x46: byte - 0x37
        case 0x61...0x66: byte - 0x57
        default: nil
        }
    }
}
