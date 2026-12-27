import Foundation

/// The Markdown of one message as the command staged it, and the links in it that have to change when it moves.
struct StagedMail {
    let bytes: [UInt8]

    // MARK: Frontmatter

    /// The values of the fields that the archive repeats, once for every line that has them.
    struct Front { var messageIDs: [Text] = [], dates: [Text] = [], threads: [Text] = [] }

    /// The lines between the first `---` and the next one.
    func front() throws -> Front {
        guard String(validating: bytes, as: UTF8.self) != nil else { throw ArchiveError("staged markdown is not UTF-8") }
        var front = Front(), isInside = false
        for var line in bytes.split(separator: 0x0A, omittingEmptySubsequences: false) {
            if line.last == 0x0D { line.removeLast() }
            if line.elementsEqual("---".utf8) {
                if isInside { return front }
                isInside = true
                continue
            }
            guard isInside else { break }
            if let value = Self.value(of: "message_id", in: line), let id = Self.unquoted(value), !id.contains(UInt8(ascii: "\"")) { front.messageIDs.append(text(id)) }
            if let value = Self.value(of: "date", in: line) { front.dates.append(text(value)) }
            if let value = Self.value(of: "thread_key", in: line), let key = Self.unquoted(value) { front.threads.append(text(key)) }
        }
        throw ArchiveError("staged markdown needs frontmatter")
    }

    private func text(_ bytes: ArraySlice<UInt8>) -> Text { Text(String(decoding: bytes, as: UTF8.self)) }

    private static func value(of field: String, in line: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        line.starts(with: (field + ":").utf8) ? trimmed(line.dropFirst(field.utf8.count + 1)) : nil
    }
    private static func unquoted(_ value: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
        value.count >= 2 && value.first == UInt8(ascii: "\"") && value.last == UInt8(ascii: "\"") ? value.dropFirst().dropLast() : nil
    }
    private static func trimmed(_ value: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var value = value.drop { $0 == 0x20 || $0 == 0x09 }
        while value.last == 0x20 || value.last == 0x09 { value.removeLast() }
        return value
    }

    // MARK: Links

    /// What stands after the last `](` before a `)`. An open one before it in the mail begins no link.
    private var inlineLinks: [ArraySlice<UInt8>] {
        var links: [ArraySlice<UInt8>] = [], start: Int?
        for index in bytes.indices.dropFirst() {
            if bytes[index] == UInt8(ascii: "("), bytes[index - 1] == UInt8(ascii: "]") { start = index + 1 }
            if bytes[index] == UInt8(ascii: ")"), let begin = start {
                links.append(bytes[begin...])
                start = nil
            }
        }
        return links
    }

    /// What stands after `[name]:` at the start of a line, up to the end of that line or of the next one with text.
    private var referenceLinks: [ArraySlice<UInt8>] {
        func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }
        return bytes.split(separator: 0x0A).compactMap { line in
            let name = line.drop(while: isSpace)
            guard name.first == UInt8(ascii: "["), let end = name.firstIndex(of: UInt8(ascii: "]")), end > name.startIndex + 1,
                  name[end...].dropFirst().first == UInt8(ascii: ":") else { return nil }
            return bytes[(end + 2)...].drop(while: isSpace).prefix { $0 != 0x0A }
        }
    }

    /// Where the links to one of `urls` are, none of which holds a parenthesis. An open parenthesis before them in the
    /// mail does not hide them.
    private func exactLinks(to urls: Set<Text>) -> [Range<Int>] {
        let longest = urls.map(\.string.utf8.count).max() ?? 0
        return bytes.indices.dropLast().compactMap { index in
            guard bytes[index] == UInt8(ascii: "]"), bytes[index + 1] == UInt8(ascii: "(") else { return nil }
            let rest = bytes[(index + 2)...].prefix(longest + 1)
            guard let end = rest.firstIndex(of: UInt8(ascii: ")")), urls.contains(Text(String(decoding: rest[..<end], as: UTF8.self))) else { return nil }
            return rest.startIndex..<end
        }
    }

    func links(to url: String) -> Bool { !exactLinks(to: [Text(url)]).isEmpty }

    /// The staged attachment has to be linked in one spelling only, or a link would point nowhere after the move.
    func requireOneSpelling(of url: String, for attachment: Text, from markdown: Text, in stage: Text) throws {
        let expected = Path.resolved(Path.join(stage, attachment)), folder = Path.parent(Path.join(stage, markdown))
        func leadsThere(_ link: ArraySlice<UInt8>) -> Bool {
            guard let path = Self.localPath(link) else { return false }
            return Path.resolved(Path.join(folder, path)) == expected
        }
        guard !referenceLinks.contains(where: leadsThere),
              !inlineLinks.contains(where: { !$0.starts(with: (url + ")").utf8) && leadsThere($0) }) else {
            throw ArchiveError("noncanonical attachment link; use a plain URL-encoded inline link")
        }
    }

    /// The decoded path at the start of `link`, without a scheme and a host. It ends at a space, or at a parenthesis that
    /// it did not open. What is longer than any path leads nowhere.
    private static func localPath(_ link: ArraySlice<UInt8>) -> Text? {
        func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0D).contains(byte) }
        var url = link.drop(while: isSpace).prefix(3 * Int(PATH_MAX) + 2)
        if url.first == UInt8(ascii: "<"), let end = url.firstIndex(of: UInt8(ascii: ">")), end > url.startIndex + 1 {
            url = url[(url.startIndex + 1)..<end]
        } else {
            var open = 0
            url = url.prefix { byte in
                if byte == UInt8(ascii: "(") { open += 1 }
                if byte == UInt8(ascii: ")") { open -= 1 }
                return !isSpace(byte) && open >= 0
            }
        }
        let letters = url.prefix { (0x61...0x7A).contains($0 | 0x20) || (0x30...0x39).contains($0) || "+-.".utf8.contains($0) }
        if let first = letters.first, (0x61...0x7A).contains(first | 0x20), url[letters.endIndex...].first == UInt8(ascii: ":") { return nil }
        guard !url.starts(with: "//".utf8) || url.starts(with: "///".utf8) else { return nil }
        let path = url.prefix { $0 != UInt8(ascii: "?") && $0 != UInt8(ascii: "#") }
        return path.isEmpty ? nil : Text(URLPath.decoded(path))
    }

    /// The Markdown with every link to a key of `replacements` led to its value.
    func replacing(_ replacements: [Text: String]) -> [UInt8] {
        var out: [UInt8] = [], done = 0
        for link in exactLinks(to: Set(replacements.keys)) {
            out += bytes[done..<link.lowerBound] + replacements[Text(String(decoding: bytes[link], as: UTF8.self))]!.utf8
            done = link.upperBound
        }
        return out + bytes[done...]
    }
}

enum URLPath {
    static func encoded(_ path: Text) -> String {
        String(decoding: path.string.utf8.flatMap { byte -> [UInt8] in
            let isPlain = (0x61...0x7A).contains(byte | 0x20) || (0x30...0x39).contains(byte) || "_.-~/".utf8.contains(byte)
            guard !isPlain else { return [byte] }
            return [UInt8(ascii: "%")] + hexadecimal(byte).map { $0 >= 0x61 ? $0 - 0x20 : $0 }
        }, as: UTF8.self)
    }

    static func decoded(_ path: ArraySlice<UInt8>) -> String {
        func digit(_ byte: UInt8) -> UInt8? {
            (0x30...0x39).contains(byte) ? byte - 0x30 : (0x61...0x66).contains(byte | 0x20) ? (byte | 0x20) - 0x57 : nil
        }
        var out: [UInt8] = [], index = path.startIndex
        while index < path.endIndex {
            if path[index] == UInt8(ascii: "%"), index + 2 < path.endIndex, let high = digit(path[index + 1]), let low = digit(path[index + 2]) {
                out.append(high << 4 | low)
                index += 3
            } else {
                out.append(path[index])
                index += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
