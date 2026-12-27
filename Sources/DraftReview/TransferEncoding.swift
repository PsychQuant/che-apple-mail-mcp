import Foundation

enum TransferEncoding {
    static func decode(_ body: Bytes, _ encoding: String) throws(Unavailable) -> [UInt8] {
        switch encoding {
        case "7bit":
            guard body.allSatisfy({ (1..<0x80).contains($0) }) else { throw Unavailable("non-ASCII 7bit input") }
            return Array(body)
        case "8bit":
            guard !body.contains(0) else { throw Unavailable("a NUL in 8bit input") }
            return Array(body)
        case "binary": return Array(body)
        case "quoted-printable": return try quotedPrintable(body)
        case "base64":
            let text = body.filter { $0 != 0x0D && $0 != 0x0A }
            // Foundation takes `YWFh==`, with padding that nothing needs.
            guard text.count.isMultiple(of: 4), let data = Data(base64Encoded: Data(text)) else { throw Unavailable("malformed base64") }
            return Array(data)
        default: throw Unavailable("unsupported transfer encoding")
        }
    }

    /// ASCII with hexadecimal escapes and soft line ends. No bare `=`, control character or white space at a line's end:
    /// decoders disagree about those.
    private static func quotedPrintable(_ body: Bytes) throws(Unavailable) -> [UInt8] {
        var bytes: [UInt8] = [], index = body.startIndex
        bytes.reserveCapacity(body.count)
        func isLineEnd(_ index: Int) -> Bool {
            index == body.endIndex || body[index] == 0x0A || body[index] == 0x0D && index + 1 < body.endIndex && body[index + 1] == 0x0A
        }
        while index < body.endIndex {
            let byte = body[index]
            switch byte {
            case UInt8(ascii: "="):
                if let value = Hex.byte(body[(index + 1)...]) {
                    bytes.append(value)
                    index += 3
                    continue
                }
                guard index + 1 < body.endIndex, isLineEnd(index + 1) else { throw Unavailable("malformed quoted-printable escape") }
                index += body[index + 1] == 0x0D ? 3 : 2
                continue
            case 0x0D: guard isLineEnd(index) else { throw Unavailable("invalid quoted-printable bytes") }
            case 0x20, 0x09: guard !isLineEnd(index + 1) else { throw Unavailable("quoted-printable trailing whitespace") }
            case 0x0A, 0x21...0x7E: break
            default: throw Unavailable("invalid quoted-printable bytes")
            }
            bytes.append(byte)
            index += 1
        }
        return bytes
    }
}

enum Charset {
    static func decode(_ bytes: [UInt8], _ name: String) throws(Unavailable) -> String {
        let text: String?
        switch name.lowercased() {
        case "us-ascii", "ascii": text = bytes.allSatisfy { $0 < 0x80 } ? String(decoding: bytes, as: UTF8.self) : nil
        case "utf-8", "utf8": text = String(validating: bytes, as: UTF8.self)
        default:
            let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard encoding != kCFStringEncodingInvalidId else { throw Unavailable("unknown charset") }
            text = String(data: Data(bytes), encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
        }
        guard let text else { throw Unavailable("text could not be decoded with its charset") }
        return text
    }
}
