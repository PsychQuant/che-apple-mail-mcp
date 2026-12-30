import XCTest
@testable import MailSQLite

/// #773 — the pure checks behind the lookup of a damaged attachment name.
final class AttachmentPartNumberTests: XCTestCase {

    private func numbers(_ body: String, contentType: String = "multipart/mixed; boundary=BB") -> [String]? {
        MIMEParser.numberedAttachments(Data(body.utf8), headers: ["content-type": contentType])?
            .map { "\($0.number) \($0.filename ?? "-")" }
    }

    private let text = "Content-Type: text/plain\n\nhi\n"
    private func named(_ name: String) -> String {
        "Content-Type: application/pdf; name=\"\(name)\"\n\n\n"
    }

    // MARK: Part numbers

    func testNumbersFollowTheTree() {
        let inner = "Content-Type: multipart/related; boundary=CC\n\n"
            + "--CC\n\(text)--CC\n\(named("in.pdf"))--CC--\n"
        XCTAssertEqual(
            numbers("preamble\n--BB\n\(inner)--BB\n\(named("a.pdf"))--BB \t\n\(text)--BB\n\(named("b.pdf"))--BB--\n"),
            ["1.2 in.pdf", "2 a.pdf", "4 b.pdf"])
    }

    func testAMessageThatIsOneAttachmentIsPartOne() {
        XCTAssertEqual(numbers("JVBERi0=", contentType: "application/pdf; name=\"a.pdf\""), ["1 a.pdf"])
    }

    func testAnUncertainTreeHasNoNumbers() {
        let good = "--BB\n\(text)--BB\n\(named("a.pdf"))"
        XCTAssertEqual(numbers(good + "--BB--\n"), ["2 a.pdf"])
        XCTAssertNil(numbers(good), "no closing boundary: the last part may be cut")
        XCTAssertNil(numbers("--BB\n" + good + "--BB--\n"), "empty child")
        XCTAssertNil(numbers("--BB\nno header block\n" + good + "--BB--\n"))
        XCTAssertNil(numbers("--BB\n\(text)--BB2\n\(named("a.pdf"))--BB--\n"), "another boundary with this prefix")
        XCTAssertNil(numbers("--BB\n\(text)x --BB\n\(named("a.pdf"))--BB--\n"), "boundary inside a line")
        XCTAssertNil(numbers(good + "--BB--more\n"))
        XCTAssertNil(numbers("--BB--\n"), "no child")
        XCTAssertNil(numbers(good + "--BB--\n", contentType: "multipart/mixed"), "no boundary parameter")
        var deep = named("a.pdf")
        for level in 0..<MIMEParser.maxMultipartDepth {
            deep = "Content-Type: multipart/mixed; boundary=L\(level)x\n\n--L\(level)x\n\(deep)--L\(level)x--\n"
        }
        XCTAssertNil(numbers("--BB\n\(deep)--BB--\n"), "deeper than the parser reads")
    }

    // MARK: Damaged names

    /// Two names that can be one name, at least one of them damaged.
    private func isRendition(_ a: String, _ b: String) -> Bool {
        var matcher = DamagedNameMatcher()
        guard let x = matcher.name(a), let y = matcher.name(b) else { return false }
        return (x.isDamaged || y.isDamaged) && matcher.fits(x, y)
    }

    func testRenditions() {
        let full = "活動報名表(補充說明)1150507(請老師填寫115夏天課表).pdf"
        for damaged in [
            "活動報名表(補充說明)1150507 (?????? 115? 天課表).pdf",
            "????? (????)1150507(??????115????).pdf",
            "\u{FFFD}動報名表(補充說明)1150507(請老師填寫115夏天課表).pdf",
            "??(補充說明)1150507(?115夏天課表).pdf",             // fewer marks than characters
            "????????????????(補充說明)1150507(請老師填寫115夏天課表).pdf",  // more
        ] {
            XCTAssertTrue(isRendition(damaged, full), damaged)
            XCTAssertTrue(isRendition(full, damaged), damaged)
        }
        XCTAssertTrue(isRendition("活??.pdf", "?動報.pdf"))
    }

    func testNotRenditions() {
        for (a, b) in [
            ("活動報名表.pdf", "活動報名表.pdf"),        // nothing damaged: not this lookup's case
            ("活動 報名表.pdf", "活動報名表.pdf"),
            ("???.pdf", "活動表.docx"),
            ("???1.pdf", "活動表2.pdf"),
            ("???.pdf", "abc.pdf"),                      // a mark never stands for ASCII
            ("活??.pdf", "課程表.pdf"),
            ("活動?.pdf", "活動.pdf"),                   // every mark stands for something
            ("活動.pdf", "活動?.pdf"),
            ("?", ""), ("", ""), ("   ", "?"),
            (String(repeating: "?", count: 1025), String(repeating: "活", count: 1025)),
        ] {
            XCTAssertFalse(isRendition(a, b), "\(a) / \(b)")
            XCTAssertFalse(isRendition(b, a), "\(b) / \(a)")
        }
    }

    /// The definition, written out as the table of all pairings: a pair is the same
    /// character twice, or a mark and a non-ASCII character or a mark. The next pair
    /// moves on in both names, or in one of them between two pairs that rest on a mark.
    private func isRenditionByDefinition(_ a: [Character], _ b: [Character]) -> Bool {
        guard !a.isEmpty, !b.isEmpty, a.contains("?") || b.contains("?") else { return false }
        func marked(_ x: Character, _ y: Character) -> Bool {
            (x == "?" && (y == "?" || !y.isASCII)) || (y == "?" && !x.isASCII)
        }
        var table = [[Bool]](repeating: [Bool](repeating: false, count: b.count), count: a.count)
        for i in a.indices {
            for j in b.indices where a[i] == b[j] || marked(a[i], b[j]) {
                table[i][j] = i == 0 && j == 0
                    || (i > 0 && j > 0 && table[i - 1][j - 1])
                    || (marked(a[i], b[j]) && i > 0 && table[i - 1][j] && marked(a[i - 1], b[j]))
                    || (marked(a[i], b[j]) && j > 0 && table[i][j - 1] && marked(a[i], b[j - 1]))
            }
        }
        return table[a.count - 1][b.count - 1]
    }

    func testTheMatcherFollowsTheDefinition() {
        func words(_ alphabet: [Character], upTo length: Int) -> [[Character]] {
            var all: [[Character]] = [[]], last = all
            for _ in 0..<length {
                last = last.flatMap { word in alphabet.map { word + [$0] } }
                all += last
            }
            return all
        }
        var fitting = 0
        for (left, right) in [
            (words(["?", "活", "a"], upTo: 4), words(["?", "活", "a"], upTo: 4)),
            (words(["?", "活", "動"], upTo: 4), words(["?", "活", "動"], upTo: 4)),
            // Marks on one side: characters between two runs have to be searched for.
            (words(["?", "活", "動"], upTo: 5).filter { $0.first == "?" && $0.last == "?" },
             words(["活", "動"], upTo: 6)),
        ] {
            var matcher = DamagedNameMatcher()
            let a = left.map { ($0, matcher.name(String($0))!) }, b = right.map { ($0, matcher.name(String($0))!) }
            for (x, preparedX) in a {
                for (y, preparedY) in b {
                    let expected = isRenditionByDefinition(x, y)
                    let found = (preparedX.isDamaged || preparedY.isDamaged) && matcher.fits(preparedX, preparedY)
                    if found != expected { XCTFail("\(String(x)) / \(String(y)): \(found)") }
                    if expected { fitting += 1 }
                }
            }
        }
        XCTAssertGreaterThan(fitting, 500)
    }

    /// Names that keep a comparison busy until the end. The table above needs a step for
    /// every pair of characters: 1,000,000 for these.
    func testAComparisonGrowsWithTheLengthNotItsSquare() {
        let half = String(repeating: "活", count: 500)
        for (a, b, fits) in [
            ("?" + half + "動?", half + half, false),       // searched for at every place
            (String(repeating: "?", count: 1000), half + half, true),
            (String(repeating: "?活", count: 500), half + half, true),
            (String(repeating: "?a", count: 500), String(repeating: "活a", count: 499) + "活b", false),
            (half + "?" + half, half + "??" + half, true),
        ] {
            var matcher = DamagedNameMatcher()
            let x = matcher.name(a)!, y = matcher.name(b)!
            XCTAssertEqual(matcher.fits(x, y), fits, "\(a.prefix(4))")
            XCTAssertEqual(matcher.fits(y, x), fits, "\(a.prefix(4))")
            XCTAssertLessThan(matcher.steps, 2 * 4 * (a.count + b.count), "\(a.prefix(4))")
        }
    }
}
