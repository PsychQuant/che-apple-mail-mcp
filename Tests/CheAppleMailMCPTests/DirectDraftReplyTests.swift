import MCP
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
            ("<a@x> <p@x> <a@x> <b@x>", "", ["a@x", "b@x", "p@x"]),
            ("<a@x> junk <b x@x> <c@x", "", ["a@x", "p@x"]),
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
        let rendered = DirectDraftReply.addQuote(quote("1 < 2\r\nbye"), to: DirectDraft.plainRendering("My answer"), format: .plain)
        XCTAssertEqual(rendered.plain, "")
        let after = try XCTUnwrap(rendered.html.range(of: "My answer\n").map { String(rendered.html[$0.upperBound...]) })
        XCTAssertEqual(after, "<br id=\"lineBreakAtBeginningOfMessage\"><div class=\"AppleOriginalContents\" style=\"direction: ltr;\"><br>"
            + "<blockquote type=\"cite\"><div>On 2026-12-19 14:27, Ann Lee wrote:</div><br class=\"Apple-interchange-newline\">"
            + "<div>1 &lt; 2<br>\nbye</div></blockquote></div><br>\n</body></html>")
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

    // spec-example: message-composition / an HTML original is quoted without its markup
    func testAnHTMLOriginalIsQuotedWithoutItsMarkup() {
        let text = DirectDraftReply.quotedText(
            textBody: " \n", htmlBody: "<p>Hi <img src=\"https://x/t.gif\"><b>you</b></p></blockquote>")
        XCTAssertEqual(text, "Hi you")
        let rendered = DirectDraftReply.addQuote(quote(text), to: DirectDraft.plainRendering("x"), format: .plain)
        XCTAssertFalse(rendered.html.contains("t.gif"))
        XCTAssertEqual(rendered.html.components(separatedBy: "</blockquote>").count - 1, 1)
        XCTAssertEqual(DirectDraftReply.quotedText(textBody: "plain wins", htmlBody: "<p>html</p>"), "plain wins")
        XCTAssertEqual(DirectDraftReply.quotedText(textBody: nil, htmlBody: "<img src=\"x\">"), "")
    }

    func testMarkupInTheOriginalsTextAndSenderIsEscaped() {
        let hostile = DirectDraftReply.Quote(
            attribution: DirectDraftReply.attribution(sender: "\"</div><script>\" <ann@x>", date: nil, traditionalChinese: false, timeZone: taipei),
            text: "</blockquote><script>alert(1)</script>")
        let rendered = DirectDraftReply.addQuote(hostile, to: DirectDraft.plainRendering("x"), format: .plain)
        XCTAssertFalse(rendered.html.contains("<script>"), rendered.html)
        XCTAssertEqual(rendered.html.components(separatedBy: "</blockquote>").count - 1, 1)
    }

    // spec-example: message-composition / a Markdown reply quotes in both parts
    func testAMarkdownReplyQuotesInBothParts() throws {
        let rendered = DirectDraftReply.addQuote(quote("a\n\nb"), to: try DirectDraft.renderBody("**Yes**", format: .markdown), format: .markdown)
        XCTAssertEqual(rendered.plain, "Yes\n\nOn 2026-12-19 14:27, Ann Lee wrote:\n> a\n>\n> b")
        let strong = try XCTUnwrap(rendered.html.range(of: "<strong>Yes</strong>"))
        let cite = try XCTUnwrap(rendered.html.range(of: "<blockquote type=\"cite\">"))
        XCTAssertLessThan(strong.upperBound, cite.lowerBound)
    }

    // spec-example: message-composition / the quote goes inside the body element of an HTML reply
    func testTheQuoteGoesInsideTheBodyElementOfAnHTMLReply() throws {
        let whole = DirectDraftReply.addQuote(
            quote("a"), to: try DirectDraft.renderBody("<html><body><p>Yes</p></BODY></html>", format: .html), format: .html)
        XCTAssertTrue(whole.html.hasPrefix("<html><body><p>Yes</p><br id=\"lineBreakAtBeginningOfMessage\">"), whole.html)
        XCTAssertTrue(whole.html.hasSuffix("</blockquote></div><br>\n</BODY></html>"), whole.html)
        let fragment = DirectDraftReply.addQuote(quote("a"), to: try DirectDraft.renderBody("<p>Yes</p>", format: .html), format: .html)
        XCTAssertTrue(fragment.html.hasPrefix("<p>Yes</p><br id="), fragment.html)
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
        for bad in [Value.string("<a@x> <b@x>"), .string("p@x\r\nBcc: c@x"), .string(""), .string("<>"), .int(1),
                    .string(String(repeating: "a", count: 1_200) + "@x")] {
            XCTAssertTrue(refusal(["reply_to_message_id": bad]).contains("reply_to_message_id"))
        }
        XCTAssertTrue(refusal(["include_original": .bool(false)]).contains("include_original"))
        XCTAssertTrue(refusal(["include_original": .bool(false)], false).contains("include_original"))
        XCTAssertTrue(refusal(["reply_to_message_id": .string("p@x"), "include_original": .string("no")]).contains("include_original"))
    }

    // MARK: - Refusal

    // spec-example: message-composition / a plain reply with Bcc
    func testAPlainReplyWithBcc() async throws {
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
            for claim in ["did not create", "Nothing was written", "Nothing was created"] { XCTAssertFalse(message.contains(claim), message) }
        }
    }

    // MARK: - Description

    // spec-example: message-composition / the reply caveat of create_draft
    func testTheReplyCaveatOfCreateDraft() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "create_draft" })
        let text = try XCTUnwrap(tool.description)
        for part in ["reply_to_message_id", "longer thread", "conversation view", "#480", "NOT YET RUN AGAINST A REAL MAIL STORE"] {
            XCTAssertTrue(text.contains(part), "missing \(part)")
        }
        XCTAssertFalse(text.contains("this tool sets no In-Reply-To/References"))
        guard case .object(let schema) = tool.inputSchema, case .object(let props)? = schema["properties"] else { return XCTFail("schema") }
        XCTAssertNotNil(props["include_original"])
        guard case .object(let reply)? = props["reply_to_message_id"], case .string(let words)? = reply["description"] else { return XCTFail("reply") }
        XCTAssertTrue(words.contains("CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT"), words)
    }
}
