import CryptoKit
import Foundation

/// A JSON value that keeps what it does not have to understand: the order of keys and the spelling of numbers.
indirect enum JSON: Equatable {
    /// A number, or a string that holds half of a surrogate pair, as it was written.
    case literal(String)
    case string(Text)
    case bool(Bool)
    case null
    case array([JSON])
    case object(Object)

    struct Object: Equatable {
        private(set) var keys: [Text] = []
        private var values: [Text: JSON] = [:]

        init() {}

        subscript(key: Text) -> JSON? {
            get { values[key] }
            set {
                if values[key] == nil, newValue != nil { keys.append(key) }
                if newValue == nil { keys.removeAll { $0 == key } }
                values[key] = newValue
            }
        }
        var pairs: [(key: Text, value: JSON)] { keys.map { ($0, values[$0]!) } }
        static func == (one: Object, other: Object) -> Bool { one.values == other.values }
    }

    var object: Object? { if case .object(let object) = self { object } else { nil } }
    var array: [JSON]? { if case .array(let array) = self { array } else { nil } }
    var text: Text? { if case .string(let text) = self { text } else { nil } }
    /// An array of strings and nothing else.
    var texts: [Text]? {
        guard let array else { return nil }
        let texts = array.compactMap(\.text)
        return texts.count == array.count ? texts : nil
    }

    static func texts(_ texts: some Sequence<Text>) -> JSON { .array(texts.map(JSON.string)) }

    // MARK: Writing

    /// The bytes that Python's `json.dumps(value, ensure_ascii=False, indent=2)` writes, with sorted keys for files. A
    /// job that the Python version left unfinished holds hashes of exactly these bytes.
    func encoded(sorted: Bool) -> [UInt8] {
        var out: [UInt8] = []
        write(to: &out, indent: 0, sorted)
        out.append(0x0A)
        return out
    }

    private func write(to out: inout [UInt8], indent: Int, _ sorted: Bool) {
        func line(_ indent: Int) { out.append(0x0A); out += [UInt8](repeating: 0x20, count: 2 * indent) }
        switch self {
        case .literal(let literal): out += literal.utf8
        case .string(let text): Self.write(text, to: &out)
        case .bool(let value): out += (value ? "true" : "false").utf8
        case .null: out += "null".utf8
        case .array(let array):
            out.append(UInt8(ascii: "["))
            for (index, value) in array.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                line(indent + 1)
                value.write(to: &out, indent: indent + 1, sorted)
            }
            if !array.isEmpty { line(indent) }
            out.append(UInt8(ascii: "]"))
        case .object(let object):
            out.append(UInt8(ascii: "{"))
            for (index, key) in (sorted ? object.keys.sorted() : object.keys).enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                line(indent + 1)
                Self.write(key, to: &out)
                out += ": ".utf8
                object[key]!.write(to: &out, indent: indent + 1, sorted)
            }
            if !object.keys.isEmpty { line(indent) }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func write(_ text: Text, to out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        for byte in text.string.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out += #"\""#.utf8
            case UInt8(ascii: "\\"): out += #"\\"#.utf8
            case 0x08: out += #"\b"#.utf8
            case 0x09: out += #"\t"#.utf8
            case 0x0A: out += #"\n"#.utf8
            case 0x0C: out += #"\f"#.utf8
            case 0x0D: out += #"\r"#.utf8
            case 0..<0x20: out += #"\u00"#.utf8 + hexadecimal(byte)
            default: out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

func sha256(_ bytes: [UInt8]) -> Text { hex(SHA256.hash(data: bytes)) }
func hex(_ digest: SHA256.Digest) -> Text { Text(String(decoding: digest.flatMap(hexadecimal), as: UTF8.self)) }
func hexadecimal(_ byte: UInt8) -> [UInt8] {
    let digits = Array("0123456789abcdef".utf8)
    return [digits[Int(byte >> 4)], digits[Int(byte & 15)]]
}
