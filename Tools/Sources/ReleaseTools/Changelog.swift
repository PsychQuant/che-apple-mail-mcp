import Foundation

/// The repository's single definition of "a released CHANGELOG header" (#349, #900).
///
/// `VersionTests`, `ManifestVersionTests` and `scripts/release.sh` used to answer that question with three parsers
/// that could disagree: one accepted `## [2.27.0-rc1]`, and all of them read a `## [9.9.9]` line inside a fenced code
/// block as a release.
///
/// A released header is a line matching `## [MAJOR.MINOR.PATCH]`, with ASCII decimal components, outside any fenced
/// code block and any HTML comment. A `-rc1` or `+build` suffix is not a released version: the tag check refuses such
/// tags, so accepting one here would let a prerelease become what `AppVersion.current` is measured against.
public struct Changelog {
    public struct Entry: Equatable, Sendable {
        /// The line of the header, from 1.
        public let line: Int
        public let header: String
        public let version: String
    }

    private typealias Scalars = [Unicode.Scalar]
    private struct Line {
        let raw: Scalars
        /// The line with its comments blanked; nil inside a fenced code block.
        let visible: Scalars?
        var version: String? { visible.flatMap(Changelog.releasedVersion) }
    }
    private let lines: [Line]

    public init(_ text: String) {
        lines = Self.scan(text)
    }

    /// Nil when the bytes are not UTF-8.
    public init?(_ data: Data) {
        guard let text = String(validating: data, as: UTF8.self) else { return nil }
        self.init(text)
    }

    public var newest: String? { lines.lazy.compactMap(\.version).first }

    public func has(_ version: String) -> Bool {
        lines.contains { $0.version.map { sameBytes($0, version) } ?? false }
    }

    public var entries: [Entry] {
        lines.enumerated().compactMap { index, line in
            line.version.map { Entry(line: index + 1, header: Self.string(Self.trimmedEnd(line.visible!)), version: $0) }
        }
    }

    /// The body between this version's header and the next level-2 header, without blank lines at either end; nil when
    /// the version has no released header.
    public func notes(_ version: String) -> String? {
        guard let start = lines.firstIndex(where: { $0.version.map { sameBytes($0, version) } ?? false }) else { return nil }
        // Any level-2 header ends the section, `## [Unreleased]` included, which is not a version.
        var body = lines[(start + 1)...].prefix { line in !(line.visible.map(Self.isLevelTwoHeader) ?? false) }.map(\.raw)
        while let first = body.first, first.allSatisfy(Self.isBlank) { body.removeFirst() }
        while let last = body.last, last.allSatisfy(Self.isBlank) { body.removeLast() }
        return body.map(Self.string).joined(separator: "\n")
    }

    // MARK: - Lines

    private static func scan(_ text: String) -> [Line] {
        var fence: (mark: Unicode.Scalar, length: Int)?
        var comment = false
        return split(text).map { raw in
            if let open = fence {
                if closes(raw, open) { fence = nil }
                return Line(raw: raw, visible: nil)
            }
            if !comment, let opened = opensFence(raw) {
                fence = opened
                return Line(raw: raw, visible: nil)
            }
            return Line(raw: raw, visible: maskingComments(raw, &comment))
        }
    }

    /// Lines end at LF, CRLF or CR. Scalars, not Characters: CRLF is one Character.
    private static func split(_ text: String) -> [Scalars] {
        var lines: [Scalars] = [[]]
        var afterReturn = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" && afterReturn { afterReturn = false; continue }
            afterReturn = scalar == "\r"
            if scalar == "\n" || scalar == "\r" { lines.append([]) } else { lines[lines.count - 1].append(scalar) }
        }
        return lines
    }

    private static func run(of mark: Unicode.Scalar, in line: Scalars, from start: Int) -> Int {
        line[start...].prefix { $0 == mark }.count
    }

    /// The indentation of a fence: at most three spaces.
    private static func fenceStart(_ line: Scalars) -> Int? {
        let spaces = run(of: " ", in: line, from: 0)
        return spaces <= 3 && spaces < line.count ? spaces : nil
    }

    private static func opensFence(_ line: Scalars) -> (Unicode.Scalar, Int)? {
        guard let start = fenceStart(line) else { return nil }
        let mark = line[start]
        guard mark == "`" || mark == "~" else { return nil }
        let length = run(of: mark, in: line, from: start)
        // The info string of a backtick fence holds no backtick; otherwise the line is a code span.
        guard length >= 3, mark == "~" || !line[(start + length)...].contains("`") else { return nil }
        return (mark, length)
    }

    private static func closes(_ line: Scalars, _ fence: (mark: Unicode.Scalar, length: Int)) -> Bool {
        guard let start = fenceStart(line), line[start] == fence.mark else { return false }
        let length = run(of: fence.mark, in: line, from: start)
        return length >= fence.length && line[(start + length)...].allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Blanks the comments of a line in place, which keeps heading columns; a comment marker in a code span is text.
    private static func maskingComments(_ line: Scalars, _ active: inout Bool) -> Scalars {
        var result = line
        var position = 0
        while position < line.count {
            if active {
                let end = index(of: ["-", "-", ">"], in: line, from: position)
                let stop = end.map { $0 + 3 } ?? line.count
                for index in position..<stop { result[index] = " " }
                position = stop
                active = end == nil
            } else if starts(with: ["<", "!", "-", "-"], in: line, at: position) {
                active = true
            } else if line[position] == "`" {
                let length = run(of: "`", in: line, from: position)
                position += length
                var closing = position
                while closing < line.count {
                    let found = run(of: "`", in: line, from: closing)
                    if found == length { position = closing + found; break }
                    closing += max(found, 1)
                }
            } else {
                position += 1
            }
        }
        return result
    }

    private static func starts(with token: Scalars, in line: Scalars, at position: Int) -> Bool {
        line[position...].starts(with: token)
    }

    private static func index(of token: Scalars, in line: Scalars, from start: Int) -> Int? {
        (start..<line.count).first { starts(with: token, in: line, at: $0) }
    }

    // MARK: - Headers

    private static func isLevelTwoHeader(_ line: Scalars) -> Bool {
        line.count > 2 && line[0] == "#" && line[1] == "#" && (line[2] == " " || line[2] == "\t")
    }

    private static func releasedVersion(_ line: Scalars) -> String? {
        let line = trimmedEnd(line)
        guard isLevelTwoHeader(line) else { return nil }
        var rest = line[2...].drop { $0 == " " || $0 == "\t" }
        guard rest.first == "[", let close = rest.firstIndex(of: "]") else { return nil }
        let version = string(rest[(rest.startIndex + 1)..<close])
        rest = rest[(close + 1)...].drop { $0 == " " || $0 == "\t" }
        guard rest.first == nil || rest.first == "-", ReleaseVersion.isPlain(version) else { return nil }
        return version
    }

    private static func isBlank(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }

    private static func trimmedEnd(_ line: Scalars) -> Scalars {
        Scalars(line[..<((line.lastIndex { !isBlank($0) } ?? -1) + 1)])
    }

    private static func string(_ scalars: some Sequence<Unicode.Scalar>) -> String {
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars)
        return String(text)
    }
}
