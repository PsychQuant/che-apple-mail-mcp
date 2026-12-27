import Foundation

/// Why a capture cannot be reviewed. What this parser does not understand is refused: read as something else, two
/// different mails could count as the same.
public struct Unavailable: Error, Equatable, CustomStringConvertible {
    public let description: String
    init(_ description: String) { self.description = description }
}

typealias Bytes = ArraySlice<UInt8>

/// One MIME part of a captured mail, read strictly.
struct Part {
    indirect enum Content {
        case parts([Part])
        /// The mail inside a `message/rfc822` part.
        case message(Part)
        case data([UInt8])
    }

    struct Header: Equatable {
        let name: String   // lower case
        let value: String  // unfolded, without the space around it
    }

    let headers: [Header]
    let type: HeaderValue
    let disposition: HeaderValue?
    let content: Content

    func value(_ name: String) -> String { headers.first { $0.name == name }?.value ?? "" }

    var children: [Part] {
        switch content {
        case .parts(let parts): parts
        case .message(let part): [part]
        case .data: []
        }
    }
    /// This part and every part below it.
    var all: [Part] { [self] + children.flatMap(\.all) }

    static let maxParts = 256
    static let maxDepth = 16
    static let maxHeaders = 10_000

    init(mail: [UInt8]) throws(Unavailable) {
        // An empty line ends the headers of every mail. Without it the capture stopped before the text.
        guard Self.holdsEmptyLine(mail) else {
            throw Unavailable("the capture is empty or ends inside its headers")
        }
        var budget = Self.maxParts
        self = try Part(mail[...], depth: 0, isInDigest: false, &budget)
    }

    /// The budget is spent before a part is read, so an oversized tree is never built.
    private init(_ bytes: Bytes, depth: Int, isInDigest: Bool, _ budget: inout Int) throws(Unavailable) {
        budget -= 1
        guard budget >= 0, depth <= Self.maxDepth else { throw Unavailable("MIME part or depth limit exceeded") }
        let (headers, body) = try Self.split(bytes)
        for name in ["content-type", "content-transfer-encoding", "content-disposition", "content-id", "content-location", "content-base", "content-language"]
        where headers.count(where: { $0.name == name }) > 1 {
            throw Unavailable("ambiguous MIME headers")
        }
        func value(_ name: String) -> String? { headers.first { $0.name == name }?.value }
        self.headers = headers
        type = try HeaderValue(value("content-type") ?? (isInDigest ? "message/rfc822" : "text/plain"))
        guard type.value.wholeMatch(of: /[^\/]+\/[^\/]+/) != nil else { throw Unavailable("unreadable content type") }
        disposition = try value("content-disposition").map { value throws(Unavailable) in try HeaderValue(value) }
        guard disposition?.value.contains("/") != true else { throw Unavailable("unreadable content disposition") }

        let encoding = (value("content-transfer-encoding") ?? "7bit").lowercased()
        let isMultipart = type.value.hasPrefix("multipart/")
        guard isMultipart || ["message/rfc822", "message/global", "message/news"].contains(type.value) else {
            content = .data(try TransferEncoding.decode(body, encoding))
            return
        }
        guard ["7bit", "8bit", "binary"].contains(encoding) else { throw Unavailable("unsupported transfer encoding of a container") }
        // Some clients end a line at a bare carriage return, and find delimiters and headers that this reader does not.
        guard !Self.hasBareReturn(body) else { throw Unavailable("a bare carriage return between MIME parts") }
        guard isMultipart else {
            content = .message(try Part(body, depth: depth + 1, isInDigest: false, &budget))
            return
        }
        // RFC 2046 allows no space at the end. Some readers drop it and then find other delimiters.
        guard let boundary = type.parameters["boundary"], (1...70).contains(boundary.utf8.count), boundary.last != " ", boundary.last != "\t" else {
            throw Unavailable("multipart without a usable boundary")
        }
        var parts: [Part] = []
        for section in try Self.sections(body, Array(boundary.utf8), most: budget) {
            parts.append(try Part(section, depth: depth + 1, isInDigest: type.value == "multipart/digest", &budget))
        }
        content = .parts(parts)
    }

    // MARK: Lines

    private static func holdsEmptyLine(_ bytes: [UInt8]) -> Bool {
        var position = 0
        while position < bytes.count {
            let line = Line(in: bytes[...], at: position)
            if line.text.isEmpty { return true }
            position = line.next
        }
        return false
    }

    private static func hasBareReturn(_ bytes: Bytes) -> Bool {
        bytes.indices.contains { bytes[$0] == 0x0D && ($0 + 1 == bytes.endIndex || bytes[$0 + 1] != 0x0A) }
    }

    /// The header block and what follows the empty line.
    private static func split(_ bytes: Bytes) throws(Unavailable) -> ([Header], Bytes) {
        var fields: [[UInt8]] = [], position = bytes.startIndex
        while position < bytes.endIndex {
            let line = Line(in: bytes, at: position)
            position = line.next
            if line.text.isEmpty { break }
            guard line.text.allSatisfy({ $0 == 0x09 || (0x20...0x7E).contains($0) }) else {
                throw Unavailable("a header holds a control or non-ASCII character")
            }
            if line.text.first == 0x20 || line.text.first == 0x09 {
                guard !fields.isEmpty else { throw Unavailable("the first header line is a continuation") }
                fields[fields.count - 1] += line.text
            } else {
                guard fields.count < maxHeaders else { throw Unavailable("header limit exceeded") }
                fields.append(Array(line.text))
            }
        }
        return (try fields.map { field throws(Unavailable) in
            guard let colon = field.firstIndex(of: UInt8(ascii: ":")), colon > 0, field[..<colon].allSatisfy({ (0x21...0x7E).contains($0) }) else {
                throw Unavailable("a line of the header block is no header")
            }
            // Space inside the value stays: it can stand in a quoted file name.
            var value = field[(colon + 1)...].drop { $0 == 0x20 || $0 == 0x09 }
            while value.last == 0x20 || value.last == 0x09 { value.removeLast() }
            return Header(name: String(decoding: field[..<colon], as: UTF8.self).lowercased(), value: String(decoding: value, as: UTF8.self))
        }, bytes[position...])
    }

    /// The parts between the delimiter lines of a multipart body. The line end before a delimiter belongs to it. Text
    /// before the first and after the last delimiter is shown by no client and is left out.
    private static func sections(_ body: Bytes, _ boundary: [UInt8], most: Int) throws(Unavailable) -> [Bytes] {
        let delimiter = Array("--".utf8) + boundary
        var sections: [Bytes] = [], start: Int?, position = body.startIndex, previousEnd = body.startIndex
        while position < body.endIndex {
            let line = Line(in: body, at: position)
            if line.text.starts(with: delimiter) {
                var rest = line.text.dropFirst(delimiter.count)
                let isLast = rest.starts(with: Array("--".utf8))
                if isLast { rest = rest.dropFirst(2) }
                // RFC 2046 forbids other lines that start like this. Some readers end the part here and some do not.
                guard rest.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) else { throw Unavailable("a line that only starts like a multipart delimiter") }
                if let start {
                    guard sections.count < most else { throw Unavailable("MIME part limit exceeded") }
                    guard start <= previousEnd else { throw Unavailable("two multipart delimiters without a part between them") }
                    sections.append(body[start..<previousEnd])
                } else if isLast {
                    break
                }
                if isLast { return sections }
                start = line.next
            }
            previousEnd = line.text.endIndex
            position = line.next
        }
        throw Unavailable("multipart without its first or last delimiter")
    }
}

/// A line without its end, which is CR LF or LF.
struct Line {
    let text: Bytes
    let next: Int

    init(in bytes: Bytes, at start: Int) {
        guard let feed = bytes[start...].firstIndex(of: 0x0A) else {
            (text, next) = (bytes[start...], bytes.endIndex)
            return
        }
        let end = feed > start && bytes[feed - 1] == 0x0D ? feed - 1 : feed
        (text, next) = (bytes[start..<end], feed + 1)
    }
}
