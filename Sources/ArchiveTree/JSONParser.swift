/// Reads JSON as the archives need it: a key that is written twice is an error, because one of the two would be lost.
struct JSONParser {
    enum Problem: Error { case malformed(String), unstorableKey }

    /// An index has three levels of its own.
    static let maxDepth = 200

    private let bytes: [UInt8]
    private let isLenient: Bool
    private let maxDepth: Int
    private var position = 0

    /// `lenient` is for looking into a damaged index: the last of two equal keys counts, and a key with half of a
    /// surrogate pair is left out.
    static func parse(_ bytes: [UInt8], lenient: Bool = false, maxDepth: Int = maxDepth) throws(Problem) -> JSON {
        guard String(validating: bytes, as: UTF8.self) != nil else { throw .malformed("not UTF-8") }
        var parser = JSONParser(bytes: bytes, isLenient: lenient, maxDepth: maxDepth)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { parser.position = 3 }
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.position == bytes.count else { throw parser.malformed("text after the value") }
        return value
    }

    private init(bytes: [UInt8], isLenient: Bool, maxDepth: Int) {
        (self.bytes, self.isLenient, self.maxDepth) = (bytes, isLenient, maxDepth)
    }

    private var next: UInt8? { position < bytes.count ? bytes[position] : nil }

    private func malformed(_ what: String) -> Problem { .malformed("\(what) at byte \(position)") }

    private mutating func skipSpace() { while let next, [0x20, 0x09, 0x0A, 0x0D].contains(next) { position += 1 } }

    private mutating func take(_ character: Unicode.Scalar) -> Bool {
        guard next == UInt8(ascii: character) else { return false }
        position += 1
        return true
    }

    private mutating func value(depth: Int) throws(Problem) -> JSON {
        guard depth < maxDepth else { throw malformed("nested too deeply") }
        skipSpace()
        switch next {
        case UInt8(ascii: "{"): return .object(try object(depth: depth))
        case UInt8(ascii: "["): return .array(try array(depth: depth))
        case UInt8(ascii: "\""):
            let start = position, (text, isWhole) = try string()
            return isWhole ? .string(text) : .literal(String(decoding: bytes[start..<position], as: UTF8.self))
        case let byte? where byte == UInt8(ascii: "-") || (0x30...0x39).contains(byte): return .literal(try number())
        default:
            for (word, value) in [("true", JSON.bool(true)), ("false", .bool(false)), ("null", .null)]
            where bytes[position...].starts(with: word.utf8) {
                position += word.utf8.count
                return value
            }
            throw malformed("no value")
        }
    }

    private mutating func object(depth: Int) throws(Problem) -> JSON.Object {
        var object = JSON.Object()
        position += 1
        skipSpace()
        if take("}") { return object }
        repeat {
            skipSpace()
            guard next == UInt8(ascii: "\"") else { throw malformed("no key") }
            let (key, isWhole) = try string()
            guard isWhole || isLenient else { throw .unstorableKey }
            guard object[key] == nil || isLenient else { throw malformed("duplicate JSON key") }
            skipSpace()
            guard take(":") else { throw malformed("no colon") }
            let value = try value(depth: depth + 1)
            if isWhole { object[key] = value }
            skipSpace()
        } while take(",")
        guard take("}") else { throw malformed("no end of an object") }
        return object
    }

    private mutating func array(depth: Int) throws(Problem) -> [JSON] {
        var array: [JSON] = []
        position += 1
        skipSpace()
        if take("]") { return array }
        repeat {
            array.append(try value(depth: depth + 1))
            skipSpace()
        } while take(",")
        guard take("]") else { throw malformed("no end of an array") }
        return array
    }

    private mutating func number() throws(Problem) -> String {
        let start = position
        func isDigit(_ byte: UInt8?) -> Bool { byte.map { (0x30...0x39).contains($0) } ?? false }
        func digits(_ parser: inout JSONParser) throws(Problem) {
            guard isDigit(parser.next) else { throw parser.malformed("malformed number") }
            while isDigit(parser.next) { parser.position += 1 }
        }
        _ = take("-")
        if take("0") {
            if isDigit(next) { throw malformed("malformed number") }
        } else {
            try digits(&self)
        }
        if take(".") { try digits(&self) }
        if take("e") || take("E") {
            if !take("+") { _ = take("-") }
            try digits(&self)
        }
        return String(decoding: bytes[start..<position], as: UTF8.self)
    }

    /// The text, and false when it holds half of a surrogate pair, which no text can.
    private mutating func string() throws(Problem) -> (Text, isWhole: Bool) {
        var text: [UInt8] = [], isWhole = true
        position += 1
        while let byte = next {
            position += 1
            switch byte {
            case UInt8(ascii: "\""): return (Text(String(decoding: text, as: UTF8.self)), isWhole)
            case UInt8(ascii: "\\"):
                guard let escape = next else { throw malformed("no end of a string") }
                position += 1
                switch escape {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): text.append(escape)
                case UInt8(ascii: "b"): text.append(0x08)
                case UInt8(ascii: "f"): text.append(0x0C)
                case UInt8(ascii: "n"): text.append(0x0A)
                case UInt8(ascii: "r"): text.append(0x0D)
                case UInt8(ascii: "t"): text.append(0x09)
                case UInt8(ascii: "u"):
                    var code = try hexadecimal()
                    if (0xD800..<0xDC00).contains(code), bytes[position...].starts(with: #"\u"#.utf8) {
                        let first = position
                        position += 2
                        let low = try hexadecimal()
                        if (0xDC00..<0xE000).contains(low) {
                            code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
                        } else {
                            position = first
                        }
                    }
                    if Unicode.Scalar(code) == nil { isWhole = false }
                    text += String(Character(Unicode.Scalar(code) ?? "\u{FFFD}")).utf8
                default: throw malformed("unknown escape")
                }
            case 0..<0x20: throw malformed("control character in a string")
            default: text.append(byte)
            }
        }
        throw malformed("no end of a string")
    }

    private mutating func hexadecimal() throws(Problem) -> UInt32 {
        var code: UInt32 = 0
        for _ in 0..<4 {
            switch next {
            case let digit? where (0x30...0x39).contains(digit): code = code << 4 | UInt32(digit - 0x30)
            case let digit? where (0x61...0x66).contains(digit | 0x20): code = code << 4 | UInt32((digit | 0x20) - 0x57)
            default: throw malformed("malformed escape")
            }
            position += 1
        }
        return code
    }
}
