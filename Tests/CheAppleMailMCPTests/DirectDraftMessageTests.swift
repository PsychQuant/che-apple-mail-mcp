import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #472 — the pure parts of the experimental direct-draft path: eligibility,
/// the draft's MIME in the shape Mail stores its own drafts, the .emlx framing,
/// and the message-id hash the Envelope Index keys on.
final class DirectDraftMessageTests: XCTestCase {

    // MARK: - Eligibility

    private func check(enabled: Bool = true, format: BodyFormat = .plain, body: String = "", to: [String] = ["a@example.org"],
                       cc: [String] = [], bcc: [String] = [], attachmentsAreUsable: Bool = true,
                       subject: String = "S", from: String? = "me@example.org",
                       signature: ComposeSignatureSelection = .mailDefault) -> DirectDraft.Ineligible? {
        DirectDraft.eligibility(enabled: enabled, format: format, body: body, to: to, cc: cc, bcc: bcc,
                                attachmentsAreUsable: attachmentsAreUsable, subject: subject, fromAddress: from,
                                signature: signature)
    }

    func testEligibleWhenEverythingIsInTheVerifiedRange() {
        XCTAssertNil(check())
        XCTAssertNil(check(to: ["a@example.org", "b@example.org"], subject: "中文主旨"))
    }

    func testEachIneligibleReasonIsNamed() {
        XCTAssertEqual(check(enabled: false), .disabled)
        // #477: condition 1 is a rich body that cannot be rendered.
        XCTAssertEqual(check(format: .html, body: "<img src=\"x\">"), .format)
        // #479: condition 2 is an attachment that cannot be written, not any attachment.
        XCTAssertEqual(check(attachmentsAreUsable: false), .attachments)
        XCTAssertEqual(check(bcc: ["c@example.org"], attachmentsAreUsable: false), .attachments)
        XCTAssertEqual(check(bcc: ["c@example.org"]), .bcc)
        XCTAssertEqual(check(to: ["Ann\u{7F} <a@example.org>"]), .displayNameControlCharacter)
        XCTAssertEqual(check(to: []), .noRecipient)
        XCTAssertEqual(check(subject: ""), .emptySubject)
        XCTAssertEqual(check(from: nil), .missingFromAddress)
        XCTAssertEqual(check(from: ""), .missingFromAddress)
        XCTAssertEqual(check(from: "Me <me@example.org>"), .fromNotBare)
        // #322 verify: the direct write inserts no signature, which is exactly
        // none; a named one takes the GUI path (#587). mail_default is a gate.
        XCTAssertNil(check(signature: ComposeSignatureSelection(mode: .none)))
        XCTAssertEqual(check(signature: ComposeSignatureSelection(mode: .named, name: "Work")), .signature)
    }

    // spec-example: message-composition / recipient forms and their eligibility
    func testRecipientFormsAndTheirEligibility() {
        XCTAssertNil(check(cc: ["c@example.invalid"]))
        XCTAssertNil(check(to: ["Ann Lee <ann@example.invalid>"]))
        XCTAssertNil(check(to: ["<ann@example.invalid>"]))
        XCTAssertNil(check(cc: ["\"Doe, Jane\" <jane@example.invalid>"]))
        XCTAssertEqual(check(cc: ["Doe, Jane <jane@example.invalid>"]), .unsupportedAddress)
        XCTAssertEqual(check(to: ["Ann\nBcc: x@example.invalid <ann@example.invalid>"]), .displayNameControlCharacter)
        XCTAssertEqual(check(bcc: ["b@example.invalid"]), .bcc)
    }

    func testMalformedRecipientFormsTakeTheGuiPath() {
        XCTAssertEqual(check(to: ["A <a@example.invalid> <b@example.invalid>"]), .unsupportedAddress)
        XCTAssertEqual(check(cc: ["Ann <not-an-address>"]), .unsupportedAddress)
        XCTAssertEqual(check(cc: ["Ann <a\u{01}b@example.invalid>"]), .unsupportedAddress)
        XCTAssertEqual(check(to: ["Ann <" + String(repeating: "a", count: 250) + "@example.invalid>"]), .unsupportedAddress)
        XCTAssertEqual(check(cc: ["\"Doe\" <jane@example.invalid> extra"]), .unsupportedAddress)
        XCTAssertEqual(check(to: ["a@example.invalid"], cc: ["\"\" <jane@example.invalid>"]), .unsupportedAddress,
                       "an empty quoted name is not a name the store can hold")
    }

    func testTheFlagIsOffByDefault() {
        XCTAssertNil(ProcessInfo.processInfo.environment[DirectDraft.envKey])
        XCTAssertFalse(DirectDraft.isEnabled)
    }

    // MARK: - MIME

    private let date = Date(timeIntervalSince1970: 1_791_083_098)   // 2026-10-04 11:04:58 +0800
    private let doc = UUID(uuidString: "AF580473-AFC6-4962-B350-9A60D2BAF125")!
    private let local = UUID(uuidString: "0E5F3C1A-1111-4222-8333-944455556666")!
    private let boundary = UUID(uuidString: "9685C001-8FB1-45DF-BCD1-AD7AB5F8542C")!

    private func build(subject: String = "Hello", body: String = "Line one", name: String? = "Me Example",
                       to: [String] = ["a@example.org", "b@example.org"], cc: [String] = []) -> DirectDraft.Message {
        DirectDraft.buildMessage(fromName: name, fromAddress: "me@example.org", to: to, cc: cc,
                                 subject: subject, body: body, date: date, documentUUID: doc,
                                 messageIdLocalPart: local, boundary: boundary,
                                 mailVersion: "16.0 (3901.200.41)",
                                 timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
    }

    private func text(_ m: DirectDraft.Message) -> String { String(decoding: m.mime, as: UTF8.self) }

    func testHeadersFollowMailsDraftLayout() {
        let s = text(build())
        let header = String(s[..<s.range(of: "\n\n")!.lowerBound])
        let names = header.split(separator: "\n").filter { !$0.hasPrefix("\t") && !$0.hasPrefix(" ") }
            .map { String($0.split(separator: ":", maxSplits: 1)[0]) }
        XCTAssertEqual(names, ["Subject", "Mime-Version", "Content-Type", "X-Apple-Base-Url",
                               "X-Universally-Unique-Identifier", "X-Apple-Mail-Remote-Attachments", "From",
                               "X-Apple-Windows-Friendly", "Date", "X-Apple-Mail-Signature", "Message-Id",
                               "X-Uniform-Type-Identifier", "To"])
        XCTAssertTrue(header.contains("Mime-Version: 1.0 (Mac OS X Mail 16.0 \\(3901.200.41\\))"))
        XCTAssertTrue(header.contains("X-Universally-Unique-Identifier: AF580473-AFC6-4962-B350-9A60D2BAF125"))
        XCTAssertTrue(header.contains("Date: Sun, 4 Oct 2026 11:04:58 +0800"))
        XCTAssertTrue(header.contains("Message-Id: <0E5F3C1A-1111-4222-8333-944455556666@example.org>"))
        XCTAssertTrue(header.contains("X-Uniform-Type-Identifier: com.apple.mail-draft"))
        XCTAssertTrue(header.contains("From: Me Example <me@example.org>"))
        XCTAssertTrue(header.contains("To: a@example.org, b@example.org"))
        XCTAssertFalse(s.contains("\r"), ".emlx stores LF line endings")
    }

    // MARK: - To and Cc headers (#476)

    private func headerBlock(_ m: DirectDraft.Message) -> String {
        let s = text(m)
        return String(s[..<s.range(of: "\n\n")!.lowerBound])
    }

    /// The unfolded value of one header field, or nil when the message has none.
    private func headerValue(_ m: DirectDraft.Message, _ field: String) -> String? {
        var fields: [String] = []
        for line in headerBlock(m).components(separatedBy: "\n") {
            if line.hasPrefix(" ") || line.hasPrefix("\t"), !fields.isEmpty { fields[fields.count - 1] += line }
            else { fields.append(line) }
        }
        return fields.first { $0.hasPrefix(field + ": ") }.map { String($0.dropFirst(field.count + 2)) }
    }

    /// RFC 2047 `B` words joined by folding whitespace, decoded; other text kept.
    private func decodeWords(_ value: String) -> String {
        let pattern = try! NSRegularExpression(pattern: "=\\?utf-8\\?B\\?([A-Za-z0-9+/=]*)\\?=(?:\\s+(?==\\?utf-8\\?))?")
        var out = value
        while let m = pattern.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
              let whole = Range(m.range, in: out), let b64 = Range(m.range(at: 1), in: out),
              let data = Data(base64Encoded: String(out[b64])) {
            out.replaceSubrange(whole, with: String(decoding: data, as: UTF8.self))
        }
        return out
    }

    // spec-example: message-composition / headers for a named To and a non-ASCII Cc
    func testHeadersForANamedToAndANonAsciiCc() {
        let m = build(to: ["Ann Lee <ann@example.invalid>", "bob@example.invalid"], cc: ["王小明 <ming@example.invalid>"])
        let header = headerBlock(m)
        XCTAssertTrue(header.contains("\nTo: Ann Lee <ann@example.invalid>, bob@example.invalid"), header)
        let cc = try? XCTUnwrap(headerValue(m, "Cc"))
        XCTAssertEqual(cc.map(decodeWords), "王小明 <ming@example.invalid>")
        XCTAssertFalse(header.contains("王小明"), "non-ASCII names go out as encoded words")
        let names = header.split(separator: "\n").filter { !$0.hasPrefix("\t") && !$0.hasPrefix(" ") }
            .map { String($0.split(separator: ":", maxSplits: 1)[0]) }
        XCTAssertEqual(names.suffix(2), ["To", "Cc"], "Cc follows To")
    }

    // spec-example: message-composition / a bare To with no Cc keeps its header
    func testABareToWithNoCcKeepsItsHeader() {
        let header = headerBlock(build(to: ["a@example.invalid", "b@example.invalid"]))
        XCTAssertTrue(header.hasSuffix("\nTo: a@example.invalid, b@example.invalid"), header)
        XCTAssertFalse(header.contains("\nCc:"))
    }

    // spec-example: message-composition / a long Cc list folds one mailbox per line
    func testALongCcListFoldsOneMailboxPerLine() {
        let cc = (10..<50).map { "Person Number \($0) <person\($0)@example.invalid>" }
        let m = build(to: ["a@example.invalid"], cc: cc)
        XCTAssertLessThanOrEqual(headerBlock(m).components(separatedBy: "\n").map(\.utf8.count).max() ?? 0, 998)
        XCTAssertEqual(headerValue(m, "Cc"), cc.joined(separator: ", "), "unfolding gives every mailbox in order")
        let ccLines = headerBlock(m).components(separatedBy: "\n").drop { !$0.hasPrefix("Cc: ") }
        XCTAssertEqual(ccLines.count, 40, "one mailbox per line")
    }

    func testQuotedNamesKeepTheirQuotesAndALongAsciiNameIsEncoded() {
        let quoted = build(to: ["\"Doe, Jane\" <jane@example.invalid>"])
        XCTAssertEqual(headerValue(quoted, "To"), "\"Doe, Jane\" <jane@example.invalid>")
        let longName = Array(repeating: "Long Name", count: 120).joined(separator: " ")   // 1,199 ASCII octets
        let m = build(to: ["\(longName) <x@example.invalid>"])
        XCTAssertLessThanOrEqual(headerBlock(m).components(separatedBy: "\n").map(\.utf8.count).max() ?? 0, 998)
        XCTAssertEqual(headerValue(m, "To").map(decodeWords), "\(longName) <x@example.invalid>")
    }

    /// The header lines of `field`, from its own line to the last continuation line.
    private func fieldLines(_ m: DirectDraft.Message, _ field: String) -> [String] {
        let lines = headerBlock(m).components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix(field + ": ") }) else { return [] }
        var out = [lines[start]]
        for line in lines[(start + 1)...] {
            guard line.hasPrefix(" ") || line.hasPrefix("\t") else { break }
            out.append(line)
        }
        return out
    }

    /// Unfolds a one-mailbox `To:` header and decodes it the way a reader does: the phrase
    /// before the last `<` is unquoted (quoted string) or RFC 2047-decoded with the repository's
    /// own decoder; the address is what the angle brackets hold.
    private func decodedMailbox(_ m: DirectDraft.Message) -> (name: String, address: String)? {
        guard let value = headerValue(m, "To"), let lt = value.lastIndex(of: "<"), value.hasSuffix(">") else { return nil }
        let phrase = value[..<lt].trimmingCharacters(in: .whitespaces)
        let address = String(value[value.index(after: lt)..<value.index(before: value.endIndex)])
        if phrase.hasPrefix("\"") {
            return parseRecipient("\(phrase) <x@example.invalid>").name.map { ($0, address) }
        }
        // RFC 5322 section 3.2.2: a reader collapses the whitespace between unquoted words.
        if !phrase.contains("=?") {
            return (phrase.split(whereSeparator: { $0 == " " }).joined(separator: " "), address)
        }
        return (RFC822Parser.decodeRFC2047(phrase), address)
    }

    // spec-example: message-composition / hostile display names round-trip within the line limits
    func testHostileDisplayNamesRoundTripWithinTheLineLimits() throws {
        let names = [
            "Ann Lee", "Ann  Lee", "Doe, Jane", "He said \"hi\" \\ ok", "=?utf-8?B?QW5u?=", "王小明",
            String(repeating: "a", count: 300),
            String(repeating: "b", count: 490) + "=?utf-8?" + String(repeating: "c", count: 502),
            "e" + String(repeating: "\u{301}", count: 60),
        ]
        for name in names {
            let entry = name.contains("\"") || name.contains(",") || name.contains("\\")
                ? "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\" <x@example.invalid>"
                : "\(name) <x@example.invalid>"
            XCTAssertNil(check(to: [entry]), "eligible: \(name.prefix(40))")
            let m = build(to: [entry])
            for line in headerBlock(m).components(separatedBy: "\n") {
                XCTAssertLessThanOrEqual(line.utf8.count, 998, "998 octets: \(name.prefix(40))")
                if line.contains("=?utf-8?B?") && line.contains("?=") && !line.contains("\"") {
                    XCTAssertLessThanOrEqual(line.count, 76, "76 characters with an encoded word: \(line.prefix(80))")
                }
            }
            let decoded = try XCTUnwrap(decodedMailbox(m), "no mailbox for \(name.prefix(40))")
            XCTAssertEqual(Array(decoded.name.utf8), Array(name.utf8), "the reader gets the stored name back, byte for byte")
            XCTAssertEqual(decoded.address, "x@example.invalid")
        }
        // A name with quotes and a backslash goes out quoted, with quoted-pairs (wire form, not only round trip).
        let escaped = build(to: ["\"He said \\\"hi\\\" \\\\ ok\" <x@example.invalid>"])
        XCTAssertEqual(fieldLines(escaped, "To"), ["To: \"He said \\\"hi\\\" \\\\ ok\" <x@example.invalid>"])
        // A name shaped like an encoded word goes out as an outer encoded word, not quoted.
        let lookalike = build(to: ["=?utf-8?B?QW5u?= <x@example.invalid>"])
        XCTAssertTrue(fieldLines(lookalike, "To").first?.hasPrefix("To: =?utf-8?B?") == true, headerBlock(lookalike))
        XCTAssertFalse(headerBlock(lookalike).contains("\"=?utf-8?B?QW5u?=\""))
    }

    // spec-example: message-composition / a name with two spaces is quoted
    func testANameWithTwoSpacesIsQuoted() throws {
        let m = build(to: ["\"Ann  Lee\" <ann@example.invalid>"])
        XCTAssertEqual(fieldLines(m, "To"), ["To: \"Ann  Lee\" <ann@example.invalid>"])
        let decoded = try XCTUnwrap(decodedMailbox(m))
        XCTAssertEqual(decoded.name, "Ann  Lee")
    }

    // spec-example: message-composition / a name with a trailing space is quoted
    func testANameWithATrailingSpaceIsQuoted() throws {
        let m = build(to: ["\"Ann \" <ann@example.invalid>"])
        XCTAssertEqual(fieldLines(m, "To"), ["To: \"Ann \" <ann@example.invalid>"])
        XCTAssertEqual(try XCTUnwrap(decodedMailbox(m)).name, "Ann ")
        let leading = build(to: ["\" Ann\" <ann@example.invalid>"])
        XCTAssertEqual(try XCTUnwrap(decodedMailbox(leading)).name, " Ann")
    }

    // spec-example: message-composition / names of 200 and 201 octets
    func testNamesOf200And201Octets() {
        let at200 = String(repeating: "a", count: 200), at201 = String(repeating: "a", count: 201)
        let plain = headerBlock(build(to: ["\(at200) <x@example.invalid>"]))
        XCTAssertTrue(plain.contains("To: \(at200) <x@example.invalid>"), plain)
        let encoded = headerBlock(build(to: ["\(at201) <x@example.invalid>"]))
        XCTAssertTrue(encoded.contains("To: =?utf-8?B?"), encoded)
        XCTAssertFalse(encoded.contains(at200), "the letters are not written as given")
    }

    // spec-example: message-composition / a short encoded name and a bare address go on separate lines
    func testAShortEncodedNameAndABareAddressGoOnSeparateLines() {
        let m = build(to: ["a@example.invalid"], cc: ["王小明 <ming@example.invalid>", "bob@example.invalid"])
        XCTAssertEqual(fieldLines(m, "Cc"), ["Cc: =?utf-8?B?546L5bCP5piO?=", " <ming@example.invalid>,", " bob@example.invalid"])
    }

    func testABareAngleAddressIsWrittenBare() {
        XCTAssertEqual(headerValue(build(to: ["<ann@example.invalid>"]), "To"), "ann@example.invalid")
    }

    // spectra-scenario: message-composition / Plain body written directly is escaped
    func testAsciiBodyIsSevenBitHtmlWithAnEmptyPlainPart() {
        XCTAssertTrue(text(build(body: "<b>bold</b>")).contains("&lt;b&gt;bold&lt;/b&gt;"))
        let s = text(build(body: "a < b & c\nsecond"))
        XCTAssertFalse(s.contains("<blockquote"))
        XCTAssertEqual(s.components(separatedBy: "Apple-Mail=_9685C001-8FB1-45DF-BCD1-AD7AB5F8542C").count - 1, 4,
                       "declaration + two part delimiters + closing delimiter")
        XCTAssertTrue(s.contains("Content-Type: text/plain;\n\tcharset=us-ascii\n\n\n--"), "empty plain part, as Mail stores drafts")
        XCTAssertTrue(s.contains("a &lt; b &amp; c<br>\nsecond"), "escaped, newlines as <br>")
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/html;\n\tcharset=us-ascii"))
    }

    // MARK: - Line length (#588)

    /// RFC 5322 §2.1.1: a line is at most 998 octets, line ending excluded.
    private func longestLine(_ m: DirectDraft.Message) -> Int {
        m.mime.split(separator: 0x0A, omittingEmptySubsequences: false).map(\.count).max() ?? 0
    }

    private func htmlPart(_ s: String) throws -> String {
        try XCTUnwrap(s.components(separatedBy: "charset=utf-8\n\n").last?
            .components(separatedBy: "\n--Apple-Mail=").first)
    }

    func testALongAsciiLineIsQuotedPrintableAndNoLineExceeds998Octets() throws {
        let line = String(repeating: "abcdefghij", count: 200)   // 2,000 ASCII characters
        let m = build(body: "short\n" + line)
        let s = text(m)
        XCTAssertLessThanOrEqual(longestLine(m), 998, "RFC 5322 §2.1.1")
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;\n\tcharset=utf-8"))
        let decoded = try XCTUnwrap(RFC822Parser.decodeQuotedPrintableBytes(try htmlPart(s)))
        XCTAssertTrue(String(decoding: decoded, as: UTF8.self).contains("short<br>\n" + line), "the body decodes back unchanged")
    }

    func testALongLineDraftKeepsTheEmlxByteCountOfItsMime() throws {
        let m = build(body: String(repeating: "abcdefghij", count: 200))
        let emlx = DirectDraft.emlx(mime: m.mime, flags: DirectDraft.draftFlags, date: date)
        let firstLine = emlx.prefix { $0 != 0x0A }
        XCTAssertEqual(String(decoding: firstLine, as: UTF8.self).trimmingCharacters(in: .whitespaces), String(m.mime.count))
        XCTAssertEqual(m.size, m.mime.count)
        XCTAssertEqual(try EmlxFormat.extractMessageData(from: emlx), m.mime)
    }

    func testAnHtmlLineOfExactly998OctetsStaysSevenBit() {
        // The last body line has no `<br>`, so the html line is the body line itself.
        let m = build(body: "first\n" + String(repeating: "x", count: 998))
        XCTAssertEqual(longestLine(m), 998)
        XCTAssertTrue(text(m).contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/html;\n\tcharset=us-ascii"))
    }

    func testAnHtmlLineOf999OctetsIsQuotedPrintable() {
        let m = build(body: "first\n" + String(repeating: "x", count: 999))
        XCTAssertLessThanOrEqual(longestLine(m), 998)
        XCTAssertTrue(text(m).contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;\n\tcharset=utf-8"))
    }

    func testEscapingCountsTowardTheLineLength() {
        // 300 `&` become 1,500 octets of `&amp;` in the html.
        let m = build(body: String(repeating: "&", count: 300))
        XCTAssertLessThanOrEqual(longestLine(m), 998)
        XCTAssertTrue(text(m).contains("Content-Transfer-Encoding: quoted-printable"))
    }

    // MARK: - Long header lines (#622)

    private func header(_ m: DirectDraft.Message) -> String {
        let s = text(m)
        return String(s[..<s.range(of: "\n\n")!.lowerBound])
    }

    func testALongRecipientListFoldsAfterCommasAndRoundTrips() {
        let recipients = (0..<300).map { "user\($0)@example.org" }
        let m = build(to: recipients)
        XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
        XCTAssertTrue(header(m).contains(",\n "), "folded after a comma")
        XCTAssertEqual(RFC822Parser.parseHeaders(from: m.mime)["to"], recipients.joined(separator: ", "))
    }

    func testARecipientLineThatFitsStaysOnOneLine() {
        // "To: " plus 994 octets of list is exactly 998.
        var list = ["a@example.org"]
        while list.joined(separator: ", ").utf8.count < 960 { list.append("b@example.org") }
        let padding = 994 - list.joined(separator: ", ").utf8.count - 2 - "@example.org".utf8.count
        list.append(String(repeating: "c", count: padding) + "@example.org")
        let line = "To: " + list.joined(separator: ", ")
        XCTAssertEqual(line.utf8.count, 998)
        XCTAssertTrue(header(build(to: list)).contains(line))
        XCTAssertFalse(header(build(to: list + ["d@example.org"])).contains(line + ", d@example.org"), "one more address folds")
    }

    func testALongAsciiSubjectFoldsAtSpacesAndRoundTrips() {
        let subject = Array(repeating: "word", count: 500).joined(separator: " ")
        let m = build(subject: subject)
        XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
        XCTAssertFalse(header(m).contains("=?utf-8?"), "plain text while a space can fold it")
        XCTAssertEqual(RFC822Parser.parseHeaders(from: m.mime)["subject"], subject)
    }

    func testASubjectWithNoUsableSpaceGoesOutAsEncodedWords() {
        let subject = String(repeating: "x", count: 2000)
        let m = build(subject: subject)
        XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
        XCTAssertTrue(header(m).contains("=?utf-8?B?"))
        XCTAssertEqual(RFC822Parser.parseHeaders(from: m.mime)["subject"], subject)
    }

    func testRepeatedSpacesInALongSubjectSurviveAndNoLineIsOnlySpaces() {
        let subject = Array(repeating: "word  word", count: 200).joined(separator: "  ")
        let m = build(subject: subject)
        XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
        XCTAssertEqual(RFC822Parser.parseHeaders(from: m.mime)["subject"], subject)
        XCTAssertFalse(header(m).components(separatedBy: "\n").contains { !$0.isEmpty && $0.allSatisfy { $0 == " " } })
    }

    /// The verify's regression: encoded words already hold line breaks, and
    /// folding them again put a blank line inside the header block.
    func testALongNonASCIISubjectKeepsItsHeaderBlockIntact() {
        for subject in [String(repeating: "測", count: 300), String(repeating: "é ", count: 500) + "x"] {
            let m = build(subject: subject)
            XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
            let h = header(m)
            XCTAssertTrue(h.hasPrefix("Subject: =?utf-8?B?"))
            XCTAssertTrue(h.hasSuffix("To: a@example.org, b@example.org"), "the rest of the headers stay in the block")
            XCTAssertEqual(RFC822Parser.parseHeaders(from: m.mime)["subject"], subject)
        }
    }

    func testLongRunsOfSpacesInAnAsciiSubjectStayUnderTheLimit() {
        for subject in ["a" + String(repeating: " ", count: 1100) + "b",
                        "a" + String(repeating: " ", count: 1100),
                        String(repeating: " ", count: 1100)] {
            let m = build(subject: subject)
            XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
            XCTAssertTrue(header(m).hasSuffix("To: a@example.org, b@example.org"))
        }
    }

    func testAnAddressLongerThanAPathTakesTheGUIPath() {
        let long = String(repeating: "x", count: 243) + "@example.org"   // 255 octets
        XCTAssertEqual(long.utf8.count, 255)
        XCTAssertEqual(check(to: [long]), .unsupportedAddress)
        XCTAssertNil(check(to: [String(long.dropFirst())]), "254 octets is a legal path")
    }

    func testSpacesAroundARecipientAreNotWritten() {
        // Eligibility compares the trimmed address, so the raw entry can be longer.
        let raw = String(repeating: " ", count: 1100) + "a@example.org"
        XCTAssertNil(check(to: [raw]))
        let m = build(to: [raw, "b@example.org "])
        XCTAssertLessThanOrEqual(longestLine(m), DirectDraft.maxLineOctets)
        XCTAssertTrue(header(m).hasSuffix("To: a@example.org, b@example.org"))
    }

    func testAShortSubjectAndRecipientAreUnchanged() {
        let h = header(build(subject: "Hello there", to: ["a@example.org", "b@example.org"]))
        XCTAssertTrue(h.hasPrefix("Subject: Hello there\n"))
        XCTAssertTrue(h.hasSuffix("To: a@example.org, b@example.org"))
    }

    func testNonAsciiSubjectAndBodyRoundTripThroughTheRepoDecoders() throws {
        let subject = "測試草稿：直接寫入 — 這是一個比較長的主旨，用來確認會被拆成多個 encoded word"
        let body = "第一行 café\n第二行，含 = 等號與 很長的中文句子會被軟換行切開但解碼後必須完全一樣。"
        let m = build(subject: subject, body: body, name: "鄭澈 Che Cheng")
        let s = text(m)
        let header = String(s[..<s.range(of: "\n\n")!.lowerBound])
        XCTAssertTrue(header.unicodeScalars.allSatisfy { $0.isASCII }, "headers are pure ASCII on the wire")
        let subjectLine = header.components(separatedBy: "\nMime-Version:")[0].replacingOccurrences(of: "Subject: ", with: "")
        XCTAssertEqual(RFC822Parser.decodeRFC2047(subjectLine.replacingOccurrences(of: "\n ", with: " ")), subject)
        XCTAssertTrue(header.contains("<me@example.org>"))
        XCTAssertTrue(header.contains("=?utf-8?B?"), "the non-ASCII display name is an encoded word")
        let htmlPart = try XCTUnwrap(s.components(separatedBy: "charset=utf-8\n\n").last?
            .components(separatedBy: "\n--Apple-Mail=").first)
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;\n\tcharset=utf-8"))
        XCTAssertTrue(htmlPart.split(separator: "\n").allSatisfy { $0.count <= 76 }, "QP lines are at most 76 chars")
        let decoded = try XCTUnwrap(RFC822Parser.decodeQuotedPrintableBytes(htmlPart))
        let html = String(decoding: decoded, as: UTF8.self)
        XCTAssertTrue(html.contains("第一行 café<br>\n第二行，含 = 等號與 很長的中文句子會被軟換行切開但解碼後必須完全一樣。"))
    }

    // MARK: - .emlx and the index keys

    func testEmlxFramingMatchesMailsLayout() throws {
        let m = build()
        let emlx = DirectDraft.emlx(mime: m.mime, flags: DirectDraft.draftFlags, date: date)
        let firstLine = emlx.prefix { $0 != 0x0A }
        XCTAssertEqual(String(decoding: firstLine, as: UTF8.self), String(m.mime.count).padding(toLength: 10, withPad: " ", startingAt: 0))
        XCTAssertEqual(try EmlxFormat.extractMessageData(from: emlx), m.mime, "the repo's own .emlx reader gets the MIME back")
        let trailer = String(decoding: emlx.suffix(from: firstLine.count + 1 + m.mime.count), as: UTF8.self)
        XCTAssertTrue(trailer.contains("<key>flags</key>\n\t<integer>8623685697</integer>"))
        XCTAssertTrue(trailer.contains("<key>date-received</key>\n\t<integer>1791083098</integer>"))
        XCTAssertEqual(m.size, m.mime.count)
    }

    func testMessageIdHashIsTheLeadingEightMD5BytesLittleEndianSigned() {
        XCTAssertEqual(DirectDraft.messageIdHash("0E5F3C1A-1111-4222-8333-944455556666@example.org"), 1571834967991677254)
        XCTAssertEqual(DirectDraft.messageIdHash("probe@example.invalid"), 2030007984244379960)
        XCTAssertEqual(build().messageIdNoBrackets, "0E5F3C1A-1111-4222-8333-944455556666@example.org")
    }

    // MARK: - Rich bodies (#477)

    private func buildRich(_ body: String, _ format: BodyFormat) throws -> String {
        let rendered = try DirectDraft.renderBody(body, format: format)
        let m = DirectDraft.buildMessage(fromName: "Me Example", fromAddress: "me@example.org", to: ["a@example.org"],
                                         subject: "Hello", rendered: rendered, date: date, documentUUID: doc,
                                         messageIdLocalPart: local, boundary: boundary,
                                         mailVersion: "16.0 (3901.200.41)",
                                         timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
        return text(m)
    }

    /// The content of the part of the given type, between its blank line and the next delimiter.
    private func partContent(_ s: String, _ type: String) throws -> String {
        let marker = "--Apple-Mail=_9685C001-8FB1-45DF-BCD1-AD7AB5F8542C"
        let part = try XCTUnwrap(s.components(separatedBy: marker).first { $0.contains("Content-Type: text/\(type);") })
        let afterHeaders = try XCTUnwrap(part.range(of: "\n\n"))
        return String(part[afterHeaders.upperBound...].dropLast())   // the "\n" before the delimiter
    }

    // spec-example: message-composition / Markdown gives strong text in HTML and its words in plain text
    func testMarkdownGivesStrongTextInHTMLAndItsWordsInPlainText() throws {
        let s = try buildRich("**Hi** there", .markdown)
        let html = try partContent(s, "html")
        XCTAssertTrue(html.contains("<strong>Hi</strong> there"), html)
        XCTAssertTrue(html.hasPrefix("<html><head></head><body dir=\"auto\""), html)
        XCTAssertTrue(html.hasSuffix("</body></html>"), html)
        XCTAssertEqual(try partContent(s, "plain"), "Hi there")
        XCTAssertTrue(s.contains("Content-Type: multipart/alternative;"))
    }

    // spec-example: message-composition / HTML keeps the caller's markup and gets a plain alternative
    func testHTMLKeepsTheCallersMarkupAndGetsAPlainAlternative() throws {
        let s = try buildRich("<p>Hello <b>you</b></p>", .html)
        XCTAssertEqual(try partContent(s, "html"), "<p>Hello <b>you</b></p>")
        XCTAssertEqual(try partContent(s, "plain"), "Hello you")
    }

    // spec-example: message-composition / a plain body keeps its layout
    func testAPlainBodyKeepsItsLayout() throws {
        let marker = "Apple-Mail=_9685C001-8FB1-45DF-BCD1-AD7AB5F8542C"
        let expected = "--\(marker)\nContent-Transfer-Encoding: 7bit\nContent-Type: text/plain;\n\tcharset=us-ascii\n\n\n"
            + "--\(marker)\nContent-Transfer-Encoding: 7bit\nContent-Type: text/html;\n\tcharset=us-ascii\n\n"
            + "<html><head></head><body dir=\"auto\" style=\"overflow-wrap: break-word; -webkit-nbsp-mode: space; "
            + "line-break: after-white-space;\">\na &lt; b<br>\nc\n</body></html>\n"
            + "--\(marker)--\n"
        for s in [try buildRich("a < b\nc", .plain), text(build(body: "a < b\nc"))] {
            let body = try XCTUnwrap(s.range(of: "\n\n").map { String(s[$0.upperBound...]) })
            XCTAssertEqual(body, expected)
        }
    }

    // spec-example: message-composition / a plain body holding a NUL is quoted-printable
    func testAPlainBodyHoldingANulIsQuotedPrintable() throws {
        let s = text(build(body: "a\u{0}b"))
        XCTAssertEqual(try partContent(s, "plain"), "")
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/plain;"), s)
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;"), s)
        XCTAssertTrue(try partContent(s, "html").contains("=00"))
    }

    // spec-example: message-composition / heading and list markers stay literal
    func testHeadingAndListMarkersStayLiteral() throws {
        let s = try buildRich("# Title\n- item", .markdown)
        let html = try partContent(s, "html")
        XCTAssertTrue(html.contains("# Title"), html)
        XCTAssertTrue(html.contains("- item"), html)
        XCTAssertFalse(html.contains("<h1"), html)
        XCTAssertFalse(html.contains("<li"), html)
    }

    // spec-example: message-composition / a too-large Markdown source is refused before parsing
    func testATooLargeMarkdownSourceIsRefusedBeforeParsing() {
        let body = String(repeating: "a", count: AppendDraftTool.maxBodyOctets + 1)
        XCTAssertThrowsError(try DirectDraft.renderBody(body, format: .markdown,
                                                        markdownParser: { _ in XCTFail("the parser must not run"); return ("", "") }))
        XCTAssertThrowsError(try DirectDraft.renderBody(body, format: .html))
        XCTAssertNoThrow(try DirectDraft.renderBody(body, format: .plain), "plain has no limit")
        var parsed = 0
        XCTAssertNoThrow(try DirectDraft.renderBody("**hi**", format: .markdown,
                                                    markdownParser: { _ in parsed += 1; return ("hi", "<strong>hi</strong>") }))
        XCTAssertEqual(parsed, 1)
    }

    func testATrailingCRInAPlainBodyStaysSevenBit() {
        let s = text(build(body: "a\r"))
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/html;"), s)
    }

    // spec-example: message-composition / a NUL in caller HTML makes the HTML part quoted-printable
    func testANulInCallerHTMLMakesTheHTMLPartQuotedPrintable() throws {
        let s = try buildRich("<p>a\u{0}b</p>", .html)
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;"), s)
        XCTAssertTrue(try partContent(s, "html").contains("=00"))
    }

    // spec-example: message-composition / a bare CR is encoded and a CRLF line of 998 octets stays 7bit
    func testABareCRIsEncodedAndACRLFLineOf998OctetsStays7bit() throws {
        let bare = try buildRich("<p>a\rb</p>", .html)
        XCTAssertTrue(bare.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;"), bare)
        XCTAssertTrue(try partContent(bare, "html").contains("=0D"))
        let long = try buildRich(String(repeating: "a", count: 998) + "\r\nx", .html)
        XCTAssertTrue(long.contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/html;"), "CRLF is a line ending")
        let over = try buildRich(String(repeating: "a", count: 999) + "\r\nx", .html)
        XCTAssertTrue(over.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;"))
    }

    // spec-example: message-composition / a plain line of 998 octets ending in a CR is 7bit
    func testAPlainLineOf998OctetsEndingInACRIs7bit() {
        let s = text(build(body: String(repeating: "a", count: 998) + "\r"))
        XCTAssertTrue(s.contains("Content-Transfer-Encoding: 7bit\nContent-Type: text/html;"), "the shell's LF completes the CRLF")
        let over = text(build(body: String(repeating: "a", count: 999) + "\r"))
        XCTAssertTrue(over.contains("Content-Transfer-Encoding: quoted-printable\nContent-Type: text/html;"))
    }

    // spec-example: message-composition / CJK Markdown decodes to its text in both parts
    func testCJKMarkdownDecodesToItsTextInBothParts() throws {
        let s = try buildRich("**你好**", .markdown)
        func decoded(_ type: String) throws -> String {
            let bytes = try XCTUnwrap(RFC822Parser.decodeQuotedPrintableBytes(try partContent(s, type)))
            return try XCTUnwrap(String(data: bytes, encoding: .utf8))
        }
        XCTAssertEqual(try decoded("plain"), "你好")
        XCTAssertTrue(try decoded("html").contains("<strong>你好</strong>"))
    }

    func testANonASCIIRichBodyIsQuotedPrintableUTF8InBothParts() throws {
        let s = try buildRich("**你好**", .markdown)
        XCTAssertEqual(s.components(separatedBy: "Content-Transfer-Encoding: quoted-printable\nContent-Type: text/").count - 1, 2, s)
        XCTAssertFalse(s.contains("charset=us-ascii"))
    }

    func testAnImageOnlyHTMLBodyCannotBeRendered() {
        XCTAssertThrowsError(try DirectDraft.renderBody("<img src=\"x\">", format: .html))
        XCTAssertNoThrow(try DirectDraft.renderBody("", format: .html))
    }
}
