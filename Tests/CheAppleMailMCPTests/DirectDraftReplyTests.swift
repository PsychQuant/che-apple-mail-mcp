import CheMCPKit
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #478 — the parts of a direct-written reply that need no store: the reference chain and its
/// headers, the quoted original, the two parameters, and the error of a reply that was not created.
final class DirectDraftReplyTests: XCTestCase {

    private let taipei = TimeZone(secondsFromGMT: 8 * 3600)!
    /// 2026-12-19 14:27:00 +08:00
    private let sent = Date(timeIntervalSince1970: 1_797_661_620)

    // MARK: - References

    // spec-example: message-composition / reference chains
    func testReferenceChains() {
        let cases: [(references: String, inReplyTo: String, expected: [String])] = [
            ("", "", ["p@x"]),
            ("<a@x> <b@x>", "<b@x>", ["a@x", "b@x", "p@x"]),
            ("", "<a@x>", ["a@x", "p@x"]),
            ("", "<a@x> <b@x>", ["p@x"]),
            ("", "<a@x> <\(String(repeating: "b", count: 994))@x>", ["p@x"]),   // two ids, one too long for our header
            ("", "<\(String(repeating: "b", count: 994))@x>", ["p@x"]),
            ("<a@x> <p@x> <a@x> <b@x>", "", ["a@x", "b@x", "p@x"]),
            ("<a@x> junk <b x@x> <c@x", "", ["a@x", "p@x"]),
            ("(see <c@x>) <a@x> \"<d@x>\" <not-an-id>", "", ["a@x", "p@x"]),
            ("<broken (see <c@x>) \"<d@x>\" <a@x>", "", ["a@x", "p@x"]),
            ("(unfinished (see <c@x>) <a@x>", "", ["a@x", "p@x"]),
        ]
        for c in cases {
            let chain = DirectDraftReply.chain(parent: "p@x", references: c.references, inReplyTo: c.inReplyTo)
            XCTAssertEqual(chain, c.expected, "\(c.references) | \(c.inReplyTo)")
            XCTAssertEqual(DirectDraftReply.headers(chain: chain), [
                "In-Reply-To: <p@x>", "References: " + c.expected.map { "<\($0)>" }.joined(separator: " "),
            ])
        }
    }

    func testIdsFromReceivedMailCannotAddHeaderLinesOrExceedTheLineLimit() {
        let long = String(repeating: "a", count: 1_200) + "@x"
        let chain = DirectDraftReply.chain(parent: "p@x", references: "<a@x\r\nBcc: c@x> <\u{0}@x> <é@x> <<b@x>> <\(long)> <ok@x>",
                                           inReplyTo: "")
        XCTAssertEqual(chain, ["b@x", "ok@x", "p@x"])
    }

    func testCommentsAndQuotedStringsInAReceivedHeaderAreSkipped() {
        let cases: [(header: String, ids: [String])] = [
            ("(a (b <c@x>) \\) <d@x>) <e@x>", ["e@x"]),
            ("\"a \\\" <c@x>\" <e@x>", ["e@x"]),
            ("( <a@x>", ["a@x"]), ("\" <a@x>", ["a@x"]), ("( \" <a@x> \"b\" <c@x>", ["a@x", "c@x"]),
            ("( \"(\" \\( (b <c@x>) <e@x>", ["e@x"]), ("( \"\\\" (b <c@x>)\" <e@x>", ["e@x"]), ("\" (b <c@x>) <e@x>", ["e@x"]),
            ("<(a)@x> <\"q\"@x>", ["(a)@x", "\"q\"@x"]), ("<@x> <a@> <@>", []), ("<a@b@c>", ["a@b@c"]),
            ("<bad(comment <c@x>)@x> <e@x>", ["e@x"]), ("<bad (see> <c@x>) <e@x>", ["e@x"]), ("<bad \"q> <c@x>\" <e@x>", ["e@x"]),
            ("( ( (a (<c@x>)) <d@x> (<f@x>) <e@x>", ["d@x", "e@x"]),
            ("<a(b<e@x>", ["e@x"]), ("<broken (see <c@x>)", []),
        ]
        for c in cases { XCTAssertEqual(DirectDraftReply.ids(c.header), c.ids, c.header) }
        let many = String(repeating: "(\"", count: 200_000)
        XCTAssertEqual(DirectDraftReply.ids(many + "<a@x>"), ["a@x"], "an unclosed opener is looked for once")
        XCTAssertEqual(DirectDraftReply.ids(String(repeating: "(", count: 200_000) + "a)<a@x>"), ["a@x"])
        XCTAssertEqual(DirectDraftReply.ids(String(repeating: "<a ", count: 200_000) + "<a@x>"), ["a@x"], "each token is reread once")
    }

    func testAnIdFitsItsOwnHeaderLineExactly() {
        func id(_ octets: Int) -> String { String(repeating: "a", count: octets - 2) + "@x" }
        XCTAssertEqual(DirectDraftReply.ids("<\(id(995))> <\(id(996))>"), [id(995)])
        XCTAssertEqual(DirectDraftReply.ids("<p@x> <\(id(996))>", anyLength: true), ["p@x", id(996)], "the original's own header counts every id")
        func lines(_ chain: [String]) -> [Int] { DirectDraftReply.headers(chain: chain)[1].components(separatedBy: "\n").map(\.utf8.count) }
        XCTAssertEqual(lines([id(984), "p@x"]), [998, 6])
        XCTAssertEqual(lines([id(985), "p@x"]), [11, 988, 6], "folded right after the name")
        XCTAssertEqual(lines([id(995), "p@x"]), [11, 998, 6])
        XCTAssertEqual(try DirectDraftReply.parse(["reply_to_message_id": .string(id(995))], directEnabled: true)?.parentID, id(995))
        XCTAssertThrowsError(try DirectDraftReply.parse(["reply_to_message_id": .string(id(996))], directEnabled: true))
        func parentLines(_ octets: Int) -> [Int] { DirectDraftReply.headers(chain: [id(octets)])[0].components(separatedBy: "\n").map(\.utf8.count) }
        XCTAssertEqual(parentLines(983), [998])
        XCTAssertEqual(parentLines(984), [12, 987])
        XCTAssertEqual(parentLines(995), [12, 998])
    }

    // spec-example: message-composition / an id too long for a line is dropped alone
    func testAnIdTooLongForALineIsDroppedAlone() {
        let fits = String(repeating: "a", count: 993) + "@x", long = String(repeating: "a", count: 997) + "(@x"
        XCTAssertEqual([fits.utf8.count, long.utf8.count], [995, 1000])
        let chain = DirectDraftReply.chain(parent: "p@x", references: "<\(fits)> <\(long)> <ok@x> ) <next@x>", inReplyTo: "")
        XCTAssertEqual(chain, [fits, "ok@x", "next@x", "p@x"])
        XCTAssertEqual(DirectDraftReply.headers(chain: chain)[1].components(separatedBy: "\n").map(\.utf8.count).max(), 998)
    }

    // spec-example: message-composition / a long chain is cut and folded
    func testALongChainIsCutAndFolded() {
        let ids = (0..<150).map { i in String(format: "%03d", i) + String(repeating: "a", count: 53) + "@x" }
        XCTAssertEqual("<\(ids[0])>".utf8.count, 60)
        let chain = DirectDraftReply.chain(parent: "p@x", references: ids.map { "<\($0)>" }.joined(separator: " "), inReplyTo: "")
        XCTAssertEqual(chain.count, 100)
        XCTAssertEqual(chain.first, ids[0])
        XCTAssertEqual(chain[1], ids[52], "the last 98 of the original's chain, then its own id")
        XCTAssertEqual(chain.last, "p@x")
        let header = DirectDraftReply.headers(chain: chain)[1]
        let lines = header.components(separatedBy: "\n")
        XCTAssertLessThanOrEqual(lines.map(\.utf8.count).max() ?? 0, 998)
        XCTAssertTrue(lines.dropFirst().allSatisfy { $0.hasPrefix(" <") }, "folded between ids")
        XCTAssertEqual(header.replacingOccurrences(of: "\n ", with: " "),
                       "References: " + chain.map { "<\($0)>" }.joined(separator: " "))
    }

    // MARK: - Quote

    private func quote(_ text: String) -> DirectDraftReply.Quote {
        .init(attribution: DirectDraftReply.attribution(sender: "Ann Lee <ann@x>", date: sent, traditionalChinese: false,
                                                        timeZone: taipei), text: text)
    }

    private func html(_ rendered: DirectDraft.RenderedBody) -> String { rendered.html }

    // spec-example: message-composition / the HTML of a plain reply
    func testTheHTMLOfAPlainReply() throws {
        let rendered = try DirectDraftReply.addQuote(quote("1 < 2\r\nbye"), to: DirectDraft.plainRendering("My answer"), format: .plain)
        XCTAssertEqual(rendered.plain, "")
        let after = try XCTUnwrap(rendered.html.range(of: "My answer\n").map { String(rendered.html[$0.upperBound...]) })
        XCTAssertEqual(after, "<br id=\"lineBreakAtBeginningOfMessage\"><div class=\"AppleOriginalContents\" style=\"direction: ltr;\"><br>"
            + "<blockquote type=\"cite\"><div>On 2026-12-19 14:27, Ann Lee wrote:</div><br class=\"Apple-interchange-newline\">"
            + "<div style=\"white-space: pre-wrap;\">1 &lt; 2<br>bye</div></blockquote></div><br>\n</body></html>")
    }

    // spec-example: message-composition / attribution lines
    func testAttributionLines() {
        func line(_ sender: String, _ date: Date?, _ chinese: Bool) -> String {
            DirectDraftReply.attribution(sender: sender, date: date, traditionalChinese: chinese, timeZone: taipei)
        }
        XCTAssertEqual(line("Ann Lee <ann@x>", sent, true), "Ann Lee 於 2026-12-19 14:27 寫道：")
        XCTAssertEqual(line("Ann Lee <ann@x>", nil, false), "Ann Lee wrote:")
        XCTAssertEqual(line("ann@x", sent, false), "On 2026-12-19 14:27, ann@x wrote:")
        XCTAssertEqual(line("Ann\r\nLee <ann@x>", nil, false), "Ann Lee wrote:", "one line, whatever the sender header holds")
    }

    // spec-example: message-composition / the first preferred languages that are Traditional Chinese
    func testTheFirstPreferredLanguagesThatAreTraditionalChinese() {
        for id in ["zh-Hant-TW", "zh-TW", "zh-HK", "zh-MO", "zh-Hant"] { XCTAssertTrue(DirectDraftReply.isTraditionalChinese(id), id) }
        for id in ["zh-Hans-MO", "zh-CN", "zh", "ja-JP", "en-TW", ""] { XCTAssertFalse(DirectDraftReply.isTraditionalChinese(id), id) }
    }

    // spec-example: message-composition / an HTML original is quoted without its markup
    func testAnHTMLOriginalIsQuotedWithoutItsMarkup() throws {
        let text = DirectDraftReply.quotedText(
            textBody: " \n", htmlBody: "<p>Hi <img src=\"https://x/t.gif\"><b>you</b></p></blockquote>")
        XCTAssertEqual(text, "Hi you")
        let rendered = try DirectDraftReply.addQuote(quote(text), to: DirectDraft.plainRendering("x"), format: .plain)
        XCTAssertFalse(rendered.html.contains("t.gif"))
        XCTAssertEqual(rendered.html.components(separatedBy: "</blockquote>").count - 1, 1)
        XCTAssertEqual(DirectDraftReply.quotedText(textBody: "plain wins", htmlBody: "<p>html</p>"), "plain wins")
        XCTAssertEqual(DirectDraftReply.quotedText(textBody: nil, htmlBody: "<img src=\"x\">"), "")
    }

    func testMarkupInTheOriginalsTextAndSenderIsEscaped() throws {
        let hostile = DirectDraftReply.Quote(
            attribution: DirectDraftReply.attribution(sender: "\"</div><script>\" <ann@x>", date: nil, traditionalChinese: false, timeZone: taipei),
            text: "</blockquote><script>alert(1)</script>")
        let rendered = try DirectDraftReply.addQuote(hostile, to: DirectDraft.plainRendering("x"), format: .plain)
        XCTAssertFalse(rendered.html.contains("<script>"), rendered.html)
        XCTAssertEqual(rendered.html.components(separatedBy: "</blockquote>").count - 1, 1)
    }

    // spec-example: message-composition / received markup next to combining scalars
    func testReceivedMarkupNextToCombiningScalars() throws {
        func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }
        for mark in ["\u{301}", "\u{FE0F}"] {
            XCTAssertEqual(scalars(DirectDraft.escapeHTML("<\(mark)>\(mark)&\(mark)\"\(mark)")),
                           scalars("&lt;\(mark)&gt;\(mark)&amp;\(mark)\"\(mark)"))
        }
        XCTAssertEqual(scalars(DirectDraft.escapeHTML("\u{600}<b>\r\n")), scalars("\u{600}&lt;b&gt;\r\n"))
        XCTAssertEqual(DirectDraft.escapeHTML("a < b & c > \"d\""), "a &lt; b &amp; c &gt; \"d\"", "ordinary text as before")

        let hostile = "<\u{301}/blockquote>\u{FE0F}&\u{301}lt;\u{600}<script>\"\u{301}"
        let quote = DirectDraftReply.Quote(
            attribution: DirectDraftReply.attribution(sender: "\"\(hostile.replacingOccurrences(of: "\"", with: ""))\" <ann@x>", date: nil,
                                                      traditionalChinese: false, timeZone: taipei), text: hostile)
        let own = DirectDraft.plainRendering("x")
        let html = try DirectDraftReply.addQuote(quote, to: own, format: .plain).html
        let empty = try DirectDraftReply.addQuote(.init(attribution: "", text: ""), to: own, format: .plain).html
        for mark in ["<", ">"] as [Unicode.Scalar] {
            XCTAssertEqual(html.unicodeScalars.filter { $0 == mark }.count, empty.unicodeScalars.filter { $0 == mark }.count, "\(mark)")
        }
        XCTAssertEqual(html.unicodeScalars.filter { $0 == "\u{600}" }.count, 1, "other scalars of the text stay; the attribution drops format characters (#847)")

        // The plain-text alternative of HTML decodes character references; the quote escapes the result.
        let decoded = DirectDraftReply.quotedText(textBody: nil, htmlBody: "<p>&lt;script&gt;&lt;&#x301;/blockquote&gt;</p>")
        XCTAssertTrue(decoded.contains("<script>"), decoded)
        let fromHTML = try DirectDraftReply.addQuote(.init(attribution: "", text: decoded), to: own, format: .plain).html
        XCTAssertEqual(fromHTML.unicodeScalars.filter { $0 == "<" }.count, empty.unicodeScalars.filter { $0 == "<" }.count, fromHTML)

        // A quotation mark after a link's address, with a combining scalar after it.
        XCTAssertEqual(scalars(DirectDraft.escapeHTMLAttribute("https://x.example/\"\u{301}a")), scalars("https://x.example/&quot;\u{301}a"))
        let link = try IMAPMIMEDraftBody.markdown("[a](<https://x.example/\"\u{301}onmouseover=1>)").html
        XCTAssertEqual(link.unicodeScalars.filter { $0 == "\"" }.count, try IMAPMIMEDraftBody.markdown("[a](https://x.example/)").html.unicodeScalars.filter { $0 == "\"" }.count, link)
    }

    // spec-example: message-composition / a Markdown reply quotes in both parts
    func testAMarkdownReplyQuotesInBothParts() throws {
        let rendered = try DirectDraftReply.addQuote(quote("a\n\nb"), to: try DirectDraft.renderBody("**Yes**", format: .markdown), format: .markdown)
        XCTAssertEqual(rendered.plain, "Yes\n\nOn 2026-12-19 14:27, Ann Lee wrote:\n> a\n>\n> b")
        let strong = try XCTUnwrap(rendered.html.range(of: "<strong>Yes</strong>"))
        let cite = try XCTUnwrap(rendered.html.range(of: "<blockquote type=\"cite\">"))
        XCTAssertLessThan(strong.upperBound, cite.lowerBound)
    }

    // spec-example: message-composition / the quote goes inside the body element of an HTML reply
    func testTheQuoteGoesInsideTheBodyElementOfAnHTMLReply() throws {
        let whole = try DirectDraftReply.addQuote(
            quote("a"), to: try DirectDraft.renderBody("<html><body><p>Yes</p></BODY></html>", format: .html), format: .html)
        XCTAssertTrue(whole.html.hasPrefix("<html><body><p>Yes</p><br id=\"lineBreakAtBeginningOfMessage\">"), whole.html)
        XCTAssertTrue(whole.html.hasSuffix("</blockquote></div><br>\n</BODY></html>"), whole.html)
        let fragment = try DirectDraftReply.addQuote(quote("a"), to: try DirectDraft.renderBody("<p>Yes</p>", format: .html), format: .html)
        XCTAssertTrue(fragment.html.hasPrefix("<p>Yes</p><br id="), fragment.html)
    }

    // spec-example: message-composition / the quote goes before the end tag of the body, not before its look-alikes
    func testTheQuoteGoesBeforeTheEndTagOfTheBodyNotBeforeItsLookAlikes() throws {
        func html(_ body: String) throws -> String {
            try DirectDraftReply.addQuote(quote("a"), to: .init(plain: "", html: body), format: .html).html
        }
        let commented = try html("<body><p>Yes</p></body><!-- </body> -->")
        XCTAssertTrue(commented.hasPrefix("<body><p>Yes</p><br id=") && commented.hasSuffix("</div><br>\n</body><!-- </body> -->"), commented)
        for body in ["<p>Yes</p><!-- </body> -->", "<p title=\"</body>\">Yes</p>", "<style></body></style><p>Yes</p>",
                     "<TITLE></body></title ><p>Yes</p >", "1 < 2 <", "a <3 b", "", "<!-- - -- a -->x", "<html><body ><p>Yes</p>",
                     "<!DOCTYPE html><ul><li>Yes</li><li>x</li></ul><table border=1><tr><td nowrap>a</td></tr></table><img src='x'/><br/><hr>",
                     "<a href=https://x/y?a style=\"color: red\" data-a_b.c:d='\">'>l</a>"] {
            XCTAssertEqual(try html(body).hasPrefix(body + "<br id="), true, body)
        }
        for (body, after) in [("<html><body>Yes</body></html>", "</body></html>"), ("<html>Yes</html>\n", "</html>\n"),
                              ("<body>Yes</body> <!-- x --> </html> <!-- y -->", "</body> <!-- x --> </html> <!-- y -->")] {
            XCTAssertTrue(try html(body).hasSuffix("</div><br>\n" + after), body)
        }
    }

    func testEveryBodyThisToolRendersIsInTheClosedForm() throws {
        for markdown in ["**a** _b_ `c` ~~d~~ [l](https://x/?a=1&b=\"2\")", "1 < 2 <b> </div> <!-- x", "# h\n\n- a\n\n> q", "<script>x</script>"] {
            XCTAssertNoThrow(try DirectDraftReply.addQuote(quote("a"), to: DirectDraft.renderBody(markdown, format: .markdown), format: .markdown), markdown)
            XCTAssertNoThrow(try DirectDraftReply.addQuote(quote("a"), to: DirectDraft.plainRendering(markdown), format: .plain), markdown)
        }
    }

    // spec-example: message-composition / an HTML body outside the closed form
    func testAnHTMLBodyOutsideTheClosedForm() throws {
        for body in [
            // not closed, or not in order
            "<p>Yes</p><!-- open", "<p>Yes</p><style>p{}", "<p>Yes</p><a href=\"x", "<div hidden><p>Yes</p>", "<body><div>Yes</body>",
            "<b><i>Yes</b></i>", "<div/>Yes", "<li>Yes", "<p>Yes", "<b><li>Yes</b>", "<p>a<p>b</p>", "<ul><li>a<li>b</ul>", "a</b>", "</p>",
            "<body>Yes</body><div>More</body>", "<body>Yes</body>More", "<body>a</body></body>", "</html></body>", "<body><body>", "<div><body></div>",
            "<html>a</html><p>b</p>", "<body>Yes</body><!-- open", "<body>Yes</body> <",
            // read differently by different readers
            "<!-- note --!><div hidden>Yes<!-- tail -->", "<!-- note --!><div hidden> -->", "<!--><div hidden>-->", "<!---><div hidden>-->", "<!-- <!-- -->", "<?x>", "<!x>", "<![CDATA[x]]>",
            "a</3> b", "1 < 2 </", "<div =\"><div hidden>\">Yes</div>", "<p a=b\"c>x</p>", "<p a= b>x</p>", "<p \"a\">x</p>", "<p a=\"b\"c>x</p>", "<p / a>x</p>",
            "<p a=>x</p>", "<p\u{B}>x</p>", "</p a>", "<style>a</style a>b</style>", "<title>a</titles></title>",
            // not listed
            "<svg></svg>", "<math></math>", "<noscript></noscript>", "<template></template>", "<script></script>", "<textarea></textarea>",
            "<iframe></iframe>", "<frameset></frameset>", "<select></select>", "<form></form>", "<plaintext>", "<x-a></x-a>", "<input>", "<p></p-a>", "<object></object>",
        ] {
            XCTAssertThrowsError(try DirectDraftReply.addQuote(quote("a"), to: .init(plain: "", html: body), format: .html), body) {
                XCTAssertTrue(($0 as? DirectDraftReply.Unusable)?.reason.contains("include_original: false") == true, "\($0)")
            }
        }
    }

    func testThePlaceOfTheQuoteIsFoundInLinearTime() {
        let many = 50_000
        func repeated(_ s: String) -> String { String(repeating: s, count: many) }
        let nested = repeated("<div>") + "x" + repeated("</div>")
        XCTAssertEqual(StrictHTMLBody.placeAfterBody(nested), nested.endIndex)
        XCTAssertNil(StrictHTMLBody.placeAfterBody(repeated("<div>")))
        XCTAssertNil(StrictHTMLBody.placeAfterBody("<!--" + repeated("- ")))
        XCTAssertNil(StrictHTMLBody.placeAfterBody("<style>" + repeated("</")))
    }

    // spec-example: message-composition / the whitespace of a plain-text original
    func testTheWhitespaceOfAPlainTextOriginal() throws {
        XCTAssertEqual(DirectDraftReply.quotedText(textBody: "  code\r\nx\r\n\r\n", htmlBody: nil), "  code\nx")
        let shown = try DirectDraftReply.addQuote(quote("  code\n\tx"), to: DirectDraft.plainRendering("y"), format: .plain).html
        XCTAssertTrue(shown.contains("<div style=\"white-space: pre-wrap;\">  code<br>\tx</div>"), shown)
    }

    // MARK: - Message

    func testReplyHeadersStandInTheHeaderBlockAndOthersCarryNone() throws {
        func text(_ chain: [String]) -> String {
            let m = DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: ["a@example.org"], subject: "Re: Plan",
                                             rendered: DirectDraft.plainRendering("x"), replyChain: chain, date: sent, documentUUID: UUID(),
                                             messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (1)")
            return String(decoding: m.mime, as: UTF8.self)
        }
        let header = try XCTUnwrap(text(["a@x", "p@x"]).components(separatedBy: "\n\n").first)
        XCTAssertTrue(header.contains("\nIn-Reply-To: <p@x>\nReferences: <a@x> <p@x>\n"), header)
        XCTAssertTrue(header.contains("Subject: Re: Plan"), header)
        let plain = text([])
        XCTAssertFalse(plain.contains("In-Reply-To") || plain.contains("References"), plain)
    }

    // MARK: - Parameters

    // spec-example: message-composition / reply parameters
    func testReplyParameters() throws {
        func parse(_ args: [String: Value], _ enabled: Bool = true) throws -> DirectDraftReply.Request? {
            try DirectDraftReply.parse(args, directEnabled: enabled)
        }
        func refusal(_ args: [String: Value], _ enabled: Bool = true, line: UInt = #line) -> String {
            do { _ = try parse(args, enabled); XCTFail("accepted: \(args)", line: line); return "" }
            catch MailError.invalidParameter(let message) { return message }
            catch { XCTFail("\(error)", line: line); return "" }
        }
        XCTAssertNil(try parse([:]))
        XCTAssertNil(try parse([:], false))
        let off = refusal(["reply_to_message_id": .string("<p@x>")], false)
        XCTAssertTrue(off.contains("transport=imap") && off.contains("CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT"), off)
        XCTAssertEqual(try parse(["reply_to_message_id": .string("p@x")]), .init(parentID: "p@x", includeOriginal: true))
        XCTAssertEqual(try parse(["reply_to_message_id": .string("<p@x>"), "include_original": .bool(false)]),
                       .init(parentID: "p@x", includeOriginal: false))
        for bad in [Value.string("<a@x> <b@x>"), .string("p@x\r\nBcc: c@x"), .string(""), .string("<>"), .string("not-an-id"), .string("12345"), .string("@x"), .int(1),
                    .string(String(repeating: "a", count: 1_200) + "@x")] {
            XCTAssertTrue(refusal(["reply_to_message_id": bad]).contains("reply_to_message_id"))
        }
        XCTAssertTrue(refusal(["reply_to_message_id": .string("p@x"), "subject": .string("Re: Plan\u{0}B")]).contains("subject"))
        XCTAssertNil(try parse(["subject": .string("a\u{0}b")]), "a draft that is no reply is not changed")
        XCTAssertTrue(refusal(["include_original": .bool(false)]).contains("include_original"))
        XCTAssertTrue(refusal(["include_original": .bool(false)], false).contains("include_original"))
        XCTAssertTrue(refusal(["reply_to_message_id": .string("p@x"), "include_original": .string("no")]).contains("include_original"))
    }

    // spec-example: message-composition / a rich reply without the variable is refused by its reply parameter
    func testARichReplyWithoutTheVariableIsRefusedByItsReplyParameter() async throws {
        try XCTSkipIf(DirectDraft.isEnabled, "the variable is set in this environment")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reply-dispatch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let server = try await CheAppleMailMCPServer(databasePath: dir.appendingPathComponent("none").path, classificationDirectory: dir,
                                                     accountMapping: [:], appAccess: .auto)
        for format in ["markdown", "html", "plain"] {
            do {
                _ = try await server.executeToolCall(name: "create_draft", arguments: [
                    "to": .array([.string("a@example.invalid")]), "subject": .string("Re: Plan"), "body": .string("x"),
                    "format": .string(format), "reply_to_message_id": .string("<p@x>"),
                ])
                XCTFail("accepted: \(format)")
            } catch MailError.invalidParameter(let message) {
                for part in ["reply_to_message_id", "transport=imap", "CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT"] {
                    XCTAssertTrue(message.contains(part), "\(format), missing \(part): \(message)")
                }
            }
        }
    }

    /// The tool's own call hands the parsed reply to the direct write; a live entry point would ask Mail.
    func testTheToolHandsTheReplyToTheDirectWrite() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/CheAppleMailMCP/Server.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "case \"create_draft\":\n            let signature")).lowerBound
        let end = try XCTUnwrap(source.range(of: "case \"update_draft\":", range: start..<source.endIndex)).lowerBound
        let call = source[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for part in ["let reply = try DirectDraftReply.parse(arguments, directEnabled: directEnabled)", "isReply: reply != nil,", "signature: signature, reply: reply)"] {
            XCTAssertEqual(call.components(separatedBy: part).count - 1, 1, part)
        }
    }

    // MARK: - Refusal

    func testTheErrorOfAPlainReplyWithBcc() async throws {
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, isReply: true,
                direct: { .notAttempted(.ineligible(.bcc)) }, gui: { XCTFail("no GUI for a reply"); return "gui" })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            for part in ["reply_to_message_id", "bcc is not written directly", "transport: \"imap\"", "reply_email", "Nothing was written"] {
                XCTAssertTrue(message.contains(part), "missing \(part): \(message)")
            }
            XCTAssertFalse(message.contains("GUI path]"), message)
            XCTAssertFalse(message.contains("format: \"plain\""), "it is plain already: \(message)")
        }
    }

    func testAReversedReplyDoesNotClaimThatNothingExists() async throws {
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .markdown, isReply: true,
                direct: { .fellBack("x; the write was rolled back") }, gui: { XCTFail("no GUI"); return "gui" })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("reply_to_message_id") && message.contains("\"markdown\""), message)
            XCTAssertTrue(message.contains("check the Drafts mailbox"), message)
            XCTAssertTrue(message.contains("leave reply_to_message_id and include_original out"), message)
            for claim in ["did not create", "Nothing was written", "Nothing was created"] { XCTAssertFalse(message.contains(claim), message) }
        }
    }

    // spec-example: message-composition / a failed write that leaves its file behind is not called rolled back
    func testAWriteThatWasNotFullyReversedNeverTakesTheGUIPath() async throws {
        for (format, isReply) in [(BodyFormat.plain, false), (.plain, true), (.markdown, false), (.html, true)] {
            do {
                _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: format, isReply: isReply,
                    direct: { .notAttempted(.insert("x; the draft's message file is still there", reversed: false)) },
                    gui: { XCTFail("no GUI"); return "gui" })
                XCTFail("expected the refusal")
            } catch MailError.invalidParameter(let message) {
                for part in ["could not be fully reversed", "no upload was requested", "check the Drafts mailbox", "message file is still there"] {
                    XCTAssertTrue(message.contains(part), "missing \(part): \(message)")
                }
                for claim in ["rolled back", "Nothing was written", "GUI path]"] { XCTAssertFalse(message.contains(claim), message) }
                XCTAssertEqual(message.contains("reply_to_message_id"), isReply, message)
                XCTAssertEqual(message.contains("\"\(format.rawValue)\""), format != .plain, message)
            }
        }
        let text = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true,
            direct: { .notAttempted(.insert("x")) }, gui: { "gui" })
        XCTAssertTrue(text.hasPrefix("gui") && text.contains("rolled back: x"), text)
    }

    // MARK: - Description

    // spec-example: message-composition / the reply caveat of create_draft
    func testTheReplyCaveatOfCreateDraft() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "create_draft" })
        let text = try XCTUnwrap(tool.description)
        // Only the passage about the reply counts: another caveat of this description also names #480.
        let start = try XCTUnwrap(text.range(of: "With reply_to_message_id, a transport=mail call")).lowerBound
        let end = try XCTUnwrap(text.range(of: "before sending.", range: start..<text.endIndex)).upperBound
        let caveat = text[start..<end]
        for part in ["longer thread", "conversation view", "#480", "NOT YET RUN AGAINST A REAL MAIL STORE"] {
            XCTAssertTrue(caveat.contains(part), "missing \(part): \(caveat)")
        }
        XCTAssertLessThan(caveat.utf8.count, 900, "the passage is the reply caveat only")
        XCTAssertTrue(caveat.contains("quotes the original unless include_original is false"), String(caveat))
        XCTAssertFalse(text.contains("this tool sets no In-Reply-To/References"))
        guard case .object(let schema) = tool.inputSchema, case .object(let props)? = schema["properties"] else { return XCTFail("schema") }
        XCTAssertNotNil(props["include_original"])
        guard case .object(let reply)? = props["reply_to_message_id"], case .string(let words)? = reply["description"] else { return XCTFail("reply") }
        XCTAssertTrue(words.contains("CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT"), words)
    }
}
