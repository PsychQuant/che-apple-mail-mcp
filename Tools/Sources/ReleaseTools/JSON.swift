/// A strict JSON reader that keeps every member of an object (#900). A key that is written twice has no agreed
/// meaning: some readers take the first value and some the last, so a release check must be able to see both.
public indirect enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    /// As written: a release check never calculates with a number.
    case number(String)
    case string(String)
    case array([JSON])
    case object([Member])

    public struct Member: Equatable, Sendable {
        public let key: String
        public let value: JSON
    }

    public struct Malformed: Error, Equatable, CustomStringConvertible {
        public let description: String
        /// Where in the file, in bytes from 0.
        public let offset: Int
    }

    /// Every value written under this key, in order; empty for anything that is not an object.
    public func values(_ key: String) -> [JSON] {
        guard case .object(let members) = self else { return [] }
        return members.filter { sameBytes($0.key, key) }.map(\.value)
    }

    public init(parsing bytes: some Sequence<UInt8>) throws(Malformed) {
        var reader = Reader(bytes: Array(bytes))
        self = try reader.document()
    }

    private struct Reader {
        static let deepest = 200
        let bytes: [UInt8]
        var position = 0

        func malformed(_ reason: String) -> Malformed { Malformed(description: reason, offset: position) }
        var next: UInt8? { position < bytes.count ? bytes[position] : nil }

        mutating func document() throws(Malformed) -> JSON {
            let value = try value(depth: 0)
            skipSpace()
            guard next == nil else { throw malformed("text after the value") }
            return value
        }

        mutating func skipSpace() {
            while let byte = next, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { position += 1 }
        }

        mutating func take(_ byte: Unicode.Scalar) -> Bool {
            guard next == UInt8(ascii: byte) else { return false }
            position += 1
            return true
        }

        mutating func value(depth: Int) throws(Malformed) -> JSON {
            guard depth < Self.deepest else { throw malformed("nested too deeply") }
            skipSpace()
            switch next {
            case UInt8(ascii: "{"): return .object(try members(depth))
            case UInt8(ascii: "["): return .array(try elements(depth))
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): return try word("true", .bool(true))
            case UInt8(ascii: "f"): return try word("false", .bool(false))
            case UInt8(ascii: "n"): return try word("null", .null)
            default: return .number(try number())
            }
        }

        mutating func word(_ word: String, _ value: JSON) throws(Malformed) -> JSON {
            guard bytes[position...].starts(with: word.utf8) else { throw malformed("not a value") }
            position += word.utf8.count
            return value
        }

        mutating func members(_ depth: Int) throws(Malformed) -> [Member] {
            var members: [Member] = []
            position += 1
            skipSpace()
            if take("}") { return members }
            while true {
                skipSpace()
                guard next == UInt8(ascii: "\"") else { throw malformed("no key in quotes") }
                let key = try string()
                skipSpace()
                guard take(":") else { throw malformed("no colon after a key") }
                members.append(Member(key: key, value: try value(depth: depth + 1)))
                skipSpace()
                if take("}") { return members }
                guard take(",") else { throw malformed("no comma or } after a member") }
            }
        }

        mutating func elements(_ depth: Int) throws(Malformed) -> [JSON] {
            var elements: [JSON] = []
            position += 1
            skipSpace()
            if take("]") { return elements }
            while true {
                elements.append(try value(depth: depth + 1))
                skipSpace()
                if take("]") { return elements }
                guard take(",") else { throw malformed("no comma or ] after an element") }
            }
        }

        mutating func digits() -> Int {
            let start = position
            while let byte = next, (0x30...0x39).contains(byte) { position += 1 }
            return position - start
        }

        mutating func number() throws(Malformed) -> String {
            let start = position
            _ = take("-")
            if !take("0") { guard digits() > 0 else { throw malformed("not a value") } }
            if take(".") { guard digits() > 0 else { throw malformed("no digit after the point") } }
            if take("e") || take("E") {
                if !take("+") { _ = take("-") }
                guard digits() > 0 else { throw malformed("no digit in the exponent") }
            }
            return String(decoding: bytes[start..<position], as: UTF8.self)
        }

        mutating func string() throws(Malformed) -> String {
            position += 1
            var text: [UInt8] = []
            while let byte = next {
                position += 1
                switch byte {
                case UInt8(ascii: "\""):
                    guard let string = String(validating: text, as: UTF8.self) else { throw malformed("not UTF-8") }
                    return string
                case UInt8(ascii: "\\"): text.append(contentsOf: try escape().utf8)
                case 0..<0x20: throw malformed("a control character in a string")
                default: text.append(byte)
                }
            }
            throw malformed("a string without its end")
        }

        mutating func escape() throws(Malformed) -> String {
            guard let byte = next else { throw malformed("a string without its end") }
            position += 1
            switch byte {
            case UInt8(ascii: "\""): return "\""
            case UInt8(ascii: "\\"): return "\\"
            case UInt8(ascii: "/"): return "/"
            case UInt8(ascii: "b"): return "\u{8}"
            case UInt8(ascii: "f"): return "\u{C}"
            case UInt8(ascii: "n"): return "\n"
            case UInt8(ascii: "r"): return "\r"
            case UInt8(ascii: "t"): return "\t"
            case UInt8(ascii: "u"):
                var code = try unit()
                if (0xD800..<0xDC00).contains(code), take("\\"), take("u") {
                    let low = try unit()
                    guard (0xDC00..<0xE000).contains(low) else { throw malformed("half a surrogate pair") }
                    code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
                }
                guard let scalar = Unicode.Scalar(code) else { throw malformed("half a surrogate pair") }
                return String(Character(scalar))
            default: throw malformed("an unknown escape")
            }
        }

        mutating func unit() throws(Malformed) -> UInt32 {
            guard position + 4 <= bytes.count else { throw malformed("a short \\u escape") }
            var code: UInt32 = 0
            for byte in bytes[position..<(position + 4)] {
                guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue else { throw malformed("a bad \\u escape") }
                code = code << 4 + UInt32(digit)
            }
            position += 4
            return code
        }
    }
}
