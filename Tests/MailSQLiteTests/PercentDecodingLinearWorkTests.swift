import XCTest
@testable import MailSQLite

/// #724: decoding a percent-encoded parameter must do work linear in the length of the value, and its
/// output must not change.
///
/// The differential tests compare `MIMEParser.decodePercentEncoded` with the algorithm as it stood before
/// #724, kept below as a test-only reference. The work-count tests run the shipped loop over a collection
/// that counts every step and every look, so no clock is involved and measuring the rest of the value in
/// any form (`distance`, `count`, an unbounded `index(_:offsetBy:)`) shows.
final class PercentDecodingLinearWorkTests: XCTestCase {

    // MARK: - Differential

    private static let charsets = ["utf-8", "iso-8859-1", "us-ascii", "big5", "nosuch"]

    private func assertSame(_ input: String, charsets: [String] = ["utf-8"], file: StaticString = #filePath, line: UInt = #line) {
        for charset in charsets {
            let expected = PercentReference.decode(input, charset: charset)
            let actual = MIMEParser.decodePercentEncoded(input, charset: charset)
            // By scalar: `String ==` compares canonical equivalence.
            if expected.map({ Array($0.unicodeScalars) }) != actual.map({ Array($0.unicodeScalars) }) {
                XCTFail("decodePercentEncoded diverged from the pre-#724 algorithm on \(String(reflecting: input)) as \(charset): "
                        + "expected \(String(reflecting: expected)), got \(String(reflecting: actual))", file: file, line: line)
            }
        }
    }

    func testFixturesMatchTheReference() {
        for input in ["", "plain.txt", "%E4%B8%AD%E6%96%87.pdf", "%e4%b8%ad", "caf%E9.txt", "%", "%4", "%41", "a%", "a%4", "a%41",
                      "%%41", "%4%41", "%ZZ", "%+5", "% 5", "%5 ", "100%.txt", "%\u{FF14}\u{FF11}", "中%20文", "e\u{301}%41", "%41\u{301}",
                      "%4\u{301}1", "%\u{301}41", "a\r\nb", "%\r\n1", "%4\r\n", "\r\n", "%0D%0A", "%00", "%A4%A4", "%EF%BB%BFa", "👩\u{200D}👧%41"] {
            assertSame(input, charsets: Self.charsets)
        }
    }

    /// Every string of up to five pieces that matter to the decoder.
    func testEveryShortStringOverASmallAlphabetMatchesTheReference() {
        let alphabet = ["%", "4", "1", "E", "g", "+", "\r\n", "é", "\u{FF11}", "\u{301}"]
        var count = 0
        func extend(_ prefix: String, _ remaining: Int) {
            assertSame(prefix)
            count += 1
            if remaining == 0 { return }
            for c in alphabet { extend(prefix + c, remaining - 1) }
        }
        extend("", 5)
        XCTAssertGreaterThan(count, 100_000)
    }

    func testSeededRandomValuesMatchTheReference() {
        var rng = SplitMix64(seed: 0x724_0724)
        // Mostly well formed, because one malformed escape makes the whole value nil.
        let good = ["%41", "%E4%B8%AD", "%e9", "%20", "a", ".pdf", "é", "中", "\r\n", " ", "\u{301}", "=?utf-8?Q?x?="]
        let bad = ["%", "%4", "%+5", "%ZZ", "%\u{FF14}\u{FF11}", "%4\u{301}1"]
        var decoded = 0
        for _ in 0..<6000 {
            var value = ""
            let spoiled = rng.next() % 3 == 0
            for _ in 0..<Int(rng.next() % 40) {
                value += spoiled && rng.next() % 16 == 0 ? bad[Int(rng.next() % UInt64(bad.count))]
                    : good[Int(rng.next() % UInt64(good.count))]
            }
            if MIMEParser.decodePercentEncoded(value, charset: "iso-8859-1") != nil { decoded += 1 }
            assertSame(value, charsets: Self.charsets)
        }
        XCTAssertGreaterThan(decoded, 3000, "most of the corpus should reach the end of the decoder")
    }

    // MARK: - Work count

    /// The scalars looked at or stepped over while the shipped loop decodes `value`.
    private func work(_ value: String) -> Int {
        let text = CountingCharacters(value)
        let bytes = MIMEParser.percentDecodedBytes(text)
        XCTAssertEqual(bytes, MIMEParser.percentDecodedBytes(value))
        return text.work.count
    }

    /// Four times the value must take at most about four times the work, and no more than a few looks per scalar.
    private func assertLinear(_ label: String, _ make: (Int) -> String, file: StaticString = #filePath, line: UInt = #line) {
        let small = make(400), large = make(1600)
        let w1 = work(small), w4 = work(large)
        XCTAssertGreaterThan(w1, small.count, "\(label): the counter saw no pass over the value", file: file, line: line)
        XCTAssertLessThanOrEqual(w4, w1 * 4 + w1 / 2 + 64, "\(label): work grew faster than linearly (\(w1) -> \(w4))", file: file, line: line)
        XCTAssertLessThanOrEqual(w4, large.unicodeScalars.count * 3, "\(label): more than three looks per scalar", file: file, line: line)
    }

    func testWorkIsLinearInTheLengthOfTheValue() {
        assertLinear("escapes only") { String(repeating: "%41", count: $0) }
        assertLinear("escapes and text") { String(repeating: "%E4%B8%AD-a", count: $0) }
        assertLinear("text only") { String(repeating: "abc", count: $0) }
        assertLinear("escapes, then a truncated one") { String(repeating: "%41", count: $0) + "%4" }
        assertLinear("escapes, then one long Character") { String(repeating: "%41", count: $0) + "e" + String(repeating: "\u{301}", count: $0) }
    }

    /// The counter must see the loop that #724 replaced; otherwise the test above proves nothing.
    func testTheCounterSeesTheAlgorithmBefore724() {
        let small = CountingCharacters(String(repeating: "%41", count: 100)), large = CountingCharacters(String(repeating: "%41", count: 400))
        XCTAssertEqual(PercentReference.bytes(small), [UInt8](repeating: 0x41, count: 100))
        XCTAssertEqual(PercentReference.bytes(large), [UInt8](repeating: 0x41, count: 400))
        XCTAssertGreaterThan(large.work.count, small.work.count * 10)
    }
}

/// A text that counts how often it is read. Only the requirements of `Collection` are given, so `distance`,
/// `count` and every `index(_:offsetBy:…)` go through `index(after:)`. A Character counts as its scalars.
private struct CountingCharacters: Collection {
    final class Work { var count = 0 }
    let base: String
    let work = Work()

    init(_ base: String) { self.base = base }

    var startIndex: String.Index { base.startIndex }
    var endIndex: String.Index { base.endIndex }
    func index(after i: String.Index) -> String.Index {
        work.count += base[i].unicodeScalars.count
        return base.index(after: i)
    }
    subscript(position: String.Index) -> Character {
        work.count += base[position].unicodeScalars.count
        return base[position]
    }
}

/// The decoder as it stood before #724 (quadratic on purpose), split like the shipped one.
private enum PercentReference {
    static func decode(_ encoded: String, charset: String) -> String? {
        guard let bytes = bytes(encoded) else { return nil }
        let textEncoding = RFC822Parser.stringEncoding(for: charset)
        return ByteDecoding.string(from: Data(bytes), encoding: textEncoding)
            ?? ByteDecoding.strictUTF8(Data(bytes))
    }

    static func bytes<Text: Collection>(_ encoded: Text) -> [UInt8]? where Text.Element == Character {
        var bytes: [UInt8] = []
        var idx = encoded.startIndex
        while idx < encoded.endIndex {
            let ch = encoded[idx]
            if ch == "%" {
                let hexStart = encoded.index(after: idx)
                guard encoded.distance(from: hexStart, to: encoded.endIndex) >= 2 else {
                    return nil
                }
                let lowStart = encoded.index(after: hexStart)
                guard let byte = HexEscape.byte(encoded[hexStart], encoded[lowStart]) else { return nil }
                bytes.append(byte)
                idx = encoded.index(after: lowStart)
            } else if let scalar = ch.asciiValue {
                bytes.append(scalar)
                idx = encoded.index(after: idx)
            } else {
                bytes.append(contentsOf: String(ch).utf8)
                idx = encoded.index(after: idx)
            }
        }
        return bytes
    }
}
