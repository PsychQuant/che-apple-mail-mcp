import XCTest
@testable import MailSQLite

/// #773 — the two pure checks behind the lookup of a damaged attachment name.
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

    func testRenditions() {
        let full = "活動報名表(補充說明)1150507(請老師填寫115夏天課表).pdf"
        for damaged in [
            "活動報名表(補充說明)1150507 (?????? 115? 天課表).pdf",
            "????? (????)1150507(??????115????).pdf",
            "\u{FFFD}動報名表(補充說明)1150507(請老師填寫115夏天課表).pdf",
            "??(補充說明)1150507(?115夏天課表).pdf",             // fewer marks than characters
            "????????????????(補充說明)1150507(請老師填寫115夏天課表).pdf",  // more
        ] {
            XCTAssertTrue(EmlxParser.isRendition(damaged, full), damaged)
            XCTAssertTrue(EmlxParser.isRendition(full, damaged), damaged)
        }
        XCTAssertTrue(EmlxParser.isRendition("活??.pdf", "?動報.pdf"))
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
            XCTAssertFalse(EmlxParser.isRendition(a, b), "\(a) / \(b)")
            XCTAssertFalse(EmlxParser.isRendition(b, a), "\(b) / \(a)")
        }
    }
}
