import Darwin
import CheMCPKit
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// No real credential, SMTP transaction, IMAP server or Mail process.
final class IMAPMIMEDraftTests: XCTestCase {
    private let id = "AAAAAAAA-2222-4333-8444-555555555555"
    private let session = SendDraftFlowTests.FakeSession()
    private let connections = ManagedAtomicCounter()
    private let lookups = ManagedAtomicCounter()
    private var args: [String: Value] {
        ["transport": .string("imap"), "account_id": .string(id),
         "to": .array([.string("a@x.example")]), "subject": .string("測試主旨"), "body": .string("正文第一行\n第二行")]
    }

    private func fixture(secondAccount: Bool = false) throws -> DirectTransportServices {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mime-draft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var account: [String: Any] = [
            "account_id": id, "address": "owner@x.example", "sent_copy": "append",
            "smtp": ["host": "smtp.example", "port": 465], "imap": ["host": "imap.example", "port": 993],
            "allowed_from": ["alias@x.example"]
        ]
        var accounts = [account]
        if secondAccount {
            account["account_id"] = "BBBBBBBB-2222-4333-8444-555555555555"
            account["address"] = "other@x.example"
            accounts.append(account)
        }
        try JSONSerialization.data(withJSONObject: ["accounts": accounts])
            .write(to: dir.appendingPathComponent(DirectTransportConfig.fileName))
        return DirectTransportServices(stateDirectory: dir, password: { [lookups] address in
            lookups.increment()
            XCTAssertEqual(address, "owner@x.example")
            return "secret-fixture-password"
        }, openSession: { [connections, session] account, password in
            connections.increment()
            XCTAssertEqual(account.address, "owner@x.example")
            XCTAssertEqual(password, "secret-fixture-password")
            return session
        })
    }

    private func create(_ args: [String: Value], _ services: DirectTransportServices) async throws -> [String: Any] {
        let raw = try await IMAPMIMEDraftTool.run(args, services: services)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
    }

    private func refused(_ args: [String: Value], _ services: DirectTransportServices,
                         file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await create(args, services)
            XCTFail("unexpected direct draft", file: file, line: line)
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("secret-fixture-password"), file: file, line: line)
        }
        XCTAssertEqual(connections.value, 0, file: file, line: line)
        XCTAssertTrue(session.calls.isEmpty, file: file, line: line)
    }

    private func parts(_ mime: Data) throws -> [MIMEPart] {
        let start = try XCTUnwrap(RFC822Parser.headerBodySplitOffset(in: mime))
        return MIMEParser.parseAllParts(Data(mime[start...]), headers: RFC822Parser.parseHeaders(from: mime))
    }

    // spectra-scenario: imap-mime-drafts / A named recipient and reply reference
    // spectra-scenario: imap-mime-drafts / A named recipient and reply reference / Named Cc round trip
    func testNamedRecipientsAndReplyRoundTripWithoutSMTPOrMail() async throws {
        let services = try fixture()
        var input = args
        input["to"] = .array([.string("陳小明 <a@x.example>"), .string(#""Doe, \"Jane\"" <jane@x.example>"#)])
        input["cc"] = .array([.string("李同學 <cc@x.example>")])
        input["bcc"] = .array([.string("密件 <hidden@x.example>")])
        input["from_address"] = .string("alias@x.example")
        input["from_name"] = .string("寄件人")
        input["reply_to_message_id"] = .string("<parent@x.example>")
        input["signature"] = .object(["mode": .string("none")])
        let result = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        let headers = RFC822Parser.parseHeaders(from: mime)
        XCTAssertEqual(result["outcome"] as? String, "appended")
        XCTAssertEqual(result["message_id"] as? String, headers["message-id"])
        XCTAssertTrue(headers["message-id"]?.hasSuffix("@x.example>") == true)
        XCTAssertEqual(headers["subject"], "測試主旨")
        XCTAssertEqual(headers["from"], "寄件人 <alias@x.example>")
        XCTAssertEqual(headers["to"], #"陳小明 <a@x.example>, "Doe, \"Jane\"" <jane@x.example>"#)
        XCTAssertEqual(headers["cc"], "李同學 <cc@x.example>")
        XCTAssertEqual(headers["bcc"], "密件 <hidden@x.example>")
        XCTAssertEqual(headers["in-reply-to"], "<parent@x.example>")
        XCTAssertEqual(headers["references"], "<parent@x.example>")
        XCTAssertNil(headers["x-uniform-type-identifier"])
        XCTAssertFalse(headers.keys.contains { $0.hasPrefix("x-apple-") })
        let decoded = try XCTUnwrap(try parts(mime).first)
        XCTAssertEqual(decoded.contentType, "text/plain")
        XCTAssertEqual(String(decoding: decoded.decodedData, as: UTF8.self), "正文第一行\r\n第二行\r\n")
        XCTAssertEqual(session.calls, ["draftsMailbox", "appendDraft:Drafts"])
        XCTAssertEqual(lookups.value, 1)
        XCTAssertEqual(connections.value, 1)
        XCTAssertNil(try RFC822Parser.parseHeaders(from: BccRemoval.strip(mime))["bcc"])
    }

    func testFoldingDoesNotSplitAQuotedNameOrEncodedWord() async throws {
        let services = try fixture()
        var input = args
        let name = String(repeating: "林😀", count: 25)
        let many = (0..<100).map { i in Value.string("\"\(name), \(i)\" <n\(i)@x.example>") }
        input["to"] = .array(many)
        input["subject"] = .string(String(repeating: "a", count: 2_000))
        _ = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        let wire = String(decoding: mime, as: UTF8.self)
        XCTAssertTrue(wire.utf8.allSatisfy { $0 < 128 })
        XCTAssertFalse(wire.replacingOccurrences(of: "\r\n", with: "").contains { $0 == "\r" || $0 == "\n" })
        XCTAssertTrue(wire.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 998 })
        let to = try XCTUnwrap(try BccRemoval.fields(in: mime).first { $0.name == "to" })
        XCTAssertEqual(BccRemoval.addressList(inFieldValue: to.value), 100)
        XCTAssertEqual(RFC822Parser.parseHeaders(from: mime)["subject"], String(repeating: "a", count: 2_000))
    }

    func testExplicitSenderWithoutIDAndHTMLAlternative() async throws {
        let services = try fixture()
        var input = args
        input.removeValue(forKey: "account_id")
        input["from_address"] = .string("alias@x.example")
        input["format"] = .string("html")
        input["reply_to_message_id"] = .string("id@x.example")
        let html = "<p>測試 &amp; <strong>文字</strong></p><br><p>下一行</p>"
        input["body"] = .string(html)
        _ = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        XCTAssertEqual(RFC822Parser.parseHeaders(from: mime)["references"], "<id@x.example>")
        let parts = try parts(mime)
        XCTAssertEqual(parts.map(\.contentType), ["text/plain", "text/html"])
        let plain = String(decoding: try XCTUnwrap(parts.first).decodedData, as: UTF8.self)
        XCTAssertTrue(plain.contains("測試 & 文字"), plain)
        XCTAssertTrue(plain.contains("下一行"))
        XCTAssertFalse(plain.contains("<strong>"))
        let actual = String(decoding: try XCTUnwrap(parts.last).decodedData, as: UTF8.self)
        XCTAssertEqual(actual.trimmingCharacters(in: .newlines), html)
    }

    // spec-example: imap-mime-drafts / HTML to plain alternative
    // spectra-scenario: imap-mime-drafts / A comment holds a greater-than sign or an apostrophe / HTML to plain alternative
    func testThePlainAlternativeLeavesOutCommentsAndHiddenElements() {
        let rows: [(html: String, plain: String)] = [
            ("<p>a</p><!-- x > y -->b", "a\nb"),
            ("<!-- don't -->visible", "visible"),
            ("<template><p>secret</p></template>shown", "shown"),
            ("<template><template>a</template>b</template>c", "c"),
            ("<TEMPLATE>x</Template>y", "y"),
            ("<templates>x</templates>", "x"),
            ("<script>if (a < b) { x(\"</p>\") }</script>ok", "ok"),
            ("<style>p > a { content: \"'\" } a<b {}</style>ok", "ok"),
            ("<script>s = \"<a\"; t = 1</script>ok", "ok"),
            ("<script>a</scripts>b</SCRIPT >ok", "ok"),
            ("<head><title>t</title><script>x = \"</head>\"</script></head>body", "body"),
            ("a<!-- b", "a"),
            ("<!-->x", "x"),
            ("<p title=\"a > b\">c</p>", "c"),
            ("1 < 2 and 3 > 2", "1 < 2 and 3 > 2"),
            ("<!DOCTYPE html><p>x</p>", "x"),
            ("<!--->x", "x"),
            ("<head><title>Using <script> tags</title></head><body>Visible</body>", "Visible"),
            ("<head><title>Notes <!-- draft</title></head>visible", "visible"),
            ("<head><title>x </head>hidden</title></head>shown", "shown"),
            ("<title>t</title>shown", "shown"),
            ("<style>p{}</style data-note=\"a > b\">shown", "shown"),
            ("<head><template></head>hidden</template></head>shown", "shown"),
            ("a<svg><style data-note=x/>p{}</style></svg>shown", "ashown"),
            ("a<svg><style/>p{}</svg>hidden", "a"),
            ("a<svg><template/></svg>hidden", "a"),
            ("<template>a</template\u{0B}>b</template>shown", "shown"),
            ("<head><title>t</title><body>shown</body>", "shown"),
            ("<script><!--<script></script>rest", "rest"),
        ]
        for row in rows {
            XCTAssertEqual(IMAPMIMEDraftBody.plainAlternative(row.html), row.plain, row.html)
        }
    }

    /// A vertical tab after the name is not an HTML space: that is not the end tag.
    func testOnlyAnHTMLSpaceEndsTheNameOfARawTextEndTag() {
        XCTAssertEqual(IMAPMIMEDraftBody.plainAlternative("<style>a</style\u{0B}>hidden</style>ok"), "ok")
        XCTAssertEqual(IMAPMIMEDraftBody.plainAlternative("<style>a</style\t>ok"), "ok")
    }

    /// Three shapes the scan read wrongly (#785, round 2 of #777): a body that starts without
    /// `</head>` or `<body>`, an apostrophe in an unquoted attribute value, and a `</template>`
    /// that is text inside a `textarea`.
    // spec-example: imap-mime-drafts / Omitted tags, unquoted values and textarea
    func testOmittedTagsUnquotedValuesAndTextareaKeepTheVisibleText() {
        let rows: [(html: String, plain: String)] = [
            ("<html><head><title>Notes</title><p>Visible</p></html>", "Visible"),
            ("<head><meta charset=utf-8><link rel=x><style>p{}</style><div>Shown</div>", "Shown"),
            ("<p data-note=O'Reilly>Visible</p>", "Visible"),
            ("<a href=x title=it's>Link</a> after", "Link after"),
            ("<p title='a>b'>kept</p>", "kept"),
            ("<template><textarea></template></textarea>secret</template>shown", "shown"),
            ("<textarea>a </b> c</textarea> end", "a </b> c end"),
            // A textarea without an end tag runs to the end; one whose end tag holds a quoted `</`.
            ("<textarea>a </b> c", "a </b> c"),
            ("<textarea>A</textarea data-note=\"</b>\"> end", "A end"),
            // An `=` inside an unquoted value starts no new value.
            ("<p data-note=a='b>Visible</p>", "Visible"),
            ("<p data-note=x='>Visible</p>", "Visible"),
            ("<p a = 'x>y' b=c>kept</p>", "kept"),
            // A declaration is not a start tag: it does not begin the body.
            ("<head><!DOCTYPE html><meta charset=utf-8>head-only</head>Shown", "Shown"),
            ("<head><?xml version=1?>hidden</head>Shown", "Shown"),
            // An end tag that never reaches `>` is not one: the content runs to the end.
            ("<textarea>A </textarea unfinished", "A </textarea unfinished"),
            // The last `>` sits in a quote that never closes: still no end tag.
            ("<textarea>A </textarea data-note=\">", "A </textarea data-note=\">"),
            // Names are compared by ASCII case only: KELVIN SIGN is not the letter k.
            ("<head><lin\u{212A}>Shown</lin\u{212A}>", "Shown"),
        ]
        for row in rows {
            XCTAssertEqual(IMAPMIMEDraftBody.plainAlternative(row.html), row.plain, row.html)
        }
    }

    /// Many end-tag candidates that never reach `>` are read in one pass, not one rescan each
    /// (round 5 of #777: the round 4 fix made this quadratic).
    func testManyUnfinishedEndTagsAreReadInLinearTime() {
        let body = "<textarea>" + String(repeating: "</textarea x", count: 8_000)
        let started = Date()
        let plain = IMAPMIMEDraftBody.plainAlternative(body)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, "the scan rescanned the tail for every candidate")
        XCTAssertTrue(plain.hasPrefix("</textarea x</textarea x"))
        XCTAssertEqual(plain.count, ("</textarea x" as String).count * 8_000)
    }

    // spec-example: imap-mime-drafts / Bodies without visible text
    // spectra-scenario: imap-mime-drafts / The HTML body has no visible text / Bodies without visible text
    func testAnHTMLBodyWithoutVisibleTextIsRefusedBeforeConnecting() async throws {
        let services = try fixture()
        for body in ["<template>preview</template>", "<!-- only a comment -->", "<head><title>t</title></head>"] {
            var input = args
            input["format"] = .string("html")
            input["body"] = .string(body)
            await refused(input, services)
            XCTAssertEqual(lookups.value, 0, body)
            do {
                _ = try await create(input, services)
            } catch {
                XCTAssertTrue("\(error)".contains(IMAPMIMEDraftBody.noVisibleText), "\(error)")
            }
        }
    }

    /// The sender is checked before the body's visible text (#785 verify round 2).
    func testAnUnknownSenderIsReportedBeforeAMissingVisibleText() async throws {
        let services = try fixture()
        var input = args
        input["format"] = .string("html")
        input["body"] = .string("<!-- only a comment -->")
        input["account_id"] = .string("not-configured")
        do {
            _ = try await create(input, services)
            XCTFail("unexpected direct draft")
        } catch {
            XCTAssertFalse("\(error)".contains(IMAPMIMEDraftBody.noVisibleText), "\(error)")
        }
        XCTAssertEqual(lookups.value, 0)
        XCTAssertEqual(connections.value, 0)
    }

    func testMarkdownHasPlainAndEscapedFormattedAlternatives() async throws {
        let services = try fixture()
        var input = args
        input["format"] = .string("markdown")
        input["body"] = .string("**測試** & [連結](https://example.invalid/) [拒絕](javascript:bad)")
        _ = try await create(input, services)
        let parts = try parts(XCTUnwrap(session.appendedDrafts.first))
        XCTAssertEqual(parts.map(\.contentType), ["text/plain", "text/html"])
        let plain = String(decoding: try XCTUnwrap(parts.first).decodedData, as: UTF8.self)
        XCTAssertTrue(plain.contains("測試"))
        let html = String(decoding: try XCTUnwrap(parts.last).decodedData, as: UTF8.self)
        XCTAssertTrue(html.contains("<strong>測試</strong>"), html)
        XCTAssertTrue(html.contains("&amp;"))
        XCTAssertTrue(html.contains("href=\"https://example.invalid/\""))
        XCTAssertFalse(html.contains("javascript:"))
    }

    // spectra-scenario: message-composition / Plain IMAP draft keeps tags literal
    func testPlainTextDoesNotInterpretLiteralTags() async throws {
        var input = args
        input["format"] = .string("plain")
        input["body"] = .string("<b>bold</b>")
        _ = try await create(input, fixture())
        let parts = try parts(XCTUnwrap(session.appendedDrafts.first))
        XCTAssertEqual(parts.map(\.contentType), ["text/plain"])
        XCTAssertEqual(try XCTUnwrap(parts.first?.decodedData), Data("<b>bold</b>\r\n".utf8))
    }

    // spectra-scenario: message-composition / Markdown-mode compose does not claim signature preservation
    func testRefusalsPrecedeCredentialsAndConnection() async throws {
        let services = try fixture()
        var markdown = args
        markdown["format"] = .string("markdown")
        markdown["signature"] = .object(["mode": .string("mail_default")])
        await refused(markdown, services)
        let cases: [(String, Value)] = [
            ("transport", .string("mail")), ("smtp", .string("other")), ("account_id", .null),
            ("account_id", .string("not-configured")), ("from_address", .string("other@x.example")),
            ("from_name", .string("name\r\nCc: x@y.example")), ("subject", .string("bad\u{0}header")),
            ("to", .array([.string("\"Bad\nName\" <a@x.example>")])),
            ("to", .array([.string("a@x.example, hidden@x.example")])),
            ("cc", .array([.string("a@x.example, Other <other@x.example>")])),
            ("cc", .array([.int(2)])), ("bcc", .array([.string("bad")])), ("body", .string("\u{0}")),
            ("signature", .object(["mode": .string("mail_default")])),
            ("signature", .object(["mode": .string("named"), "name": .string("test")])),
            ("format", .string("rich-text")), ("format", .int(1)), ("attachments", .array([.bool(true)])),
            ("to", .array(Array(repeating: .string("a@x.example"), count: 101))),
            ("subject", .string(String(repeating: "界", count: 667))),
            ("body", .string(String(repeating: "a", count: 5_000_001)))
        ]
        for (field, value) in cases {
            var input = args
            input[field] = value
            await refused(input, services)
        }
        for id in ["<a@x.example", "a@b>", "a@@b", "<id@x.example>\nBcc: someone@x.example",
                   "two@x.example id@y.example", "bad..<id@x>", "no-id", String(repeating: "x", count: 998) + "@x"] {
            var input = args
            input["reply_to_message_id"] = .string(id)
            await refused(input, services)
        }
        var input = args
        input["to"] = .array([])
        input["reply_to_message_id"] = .string("<parent@x.example>")
        await refused(input, services)
        XCTAssertEqual(lookups.value, 0)
    }

    func testFromAddressMustChooseOneAccount() async throws {
        let services = try fixture(secondAccount: true)
        var input = args
        input.removeValue(forKey: "account_id")
        await refused(input, services)
        input["from_address"] = .string("alias@x.example")
        await refused(input, services)
        XCTAssertEqual(lookups.value, 0)
    }

    func testUnknownAppendDoesNotRetryAndScrubsServerDetails() async throws {
        let services = try fixture()
        session.draftsMailboxName = "Drafts secret-fixture-password"
        session.appendDraftOutcome = .unknown(detail: "drop secret-fixture-password")
        let result = try await create(args, services)
        XCTAssertEqual(result["outcome"] as? String, "unknown")
        XCTAssertNotNil(result["message_id"] as? String)
        XCTAssertEqual(session.calls, ["draftsMailbox", "appendDraft:Drafts secret-fixture-password", "searchMessageID"])
        XCTAssertFalse(String(describing: result).contains("secret-fixture-password"))
        XCTAssertEqual(connections.value, 1)
    }

    func testTheSubmissionLockBlocksDraftCreation() async throws {
        let services = try fixture()
        try await SendRecordStore(directory: services.stateDirectory).withSubmissionLock {
            await refused(args, services)
        }
        XCTAssertEqual(lookups.value, 0)
    }

    func testUnavailableCloudFileIsNotAnEligibleLocalAttachment() {
        var info = stat()
        info.st_mode = S_IFREG
        info.st_nlink = 1
        XCTAssertTrue(IMAPMIMEDraftAttachment.isLocalFile(info))
        info.st_flags = UInt32(SF_DATALESS)
        XCTAssertFalse(IMAPMIMEDraftAttachment.isLocalFile(info))
    }

    func testFileReplacedOrResizedBetweenValidationAndReadIsRejected() async throws {
        let root = try attachmentRoot()
        let file = root.appendingPathComponent("same-name")
        try Data("before".utf8).write(to: file)
        let files = try await IMAPMIMEDraftAttachment.validate([file.path])
        let initial = try XCTUnwrap(files.first)
        try Data("swap!!".utf8).write(to: file, options: .atomic)
        XCTAssertThrowsError(try initial.read())
        let replacement = try await IMAPMIMEDraftAttachment.validate([file.path])
        XCTAssertEqual(truncate(file.path, 1), 0)
        let prior = try XCTUnwrap(replacement.first)
        XCTAssertThrowsError(try prior.read())
    }

    func testFilenameCannotBeReinterpretedByANestedHeaderDecoder() async throws {
        let root = try attachmentRoot()
        // A second RFC 2047 decoding pass would change this name to "../other".
        let name = "=?utf-8?B?Li4vb3RoZXI=?="
        XCTAssertEqual(MIMEParser.decodeRFC2047IfApplicable(name), "../other")
        let file = root.appendingPathComponent(name)
        try Data("local".utf8).write(to: file)
        var input = args
        input["attachments"] = .array([.string(file.path)])
        await refused(input, try fixture())
    }

    func testEncodedWordsStayBoundedForCombiningCharactersAndLiteralTokens() async throws {
        let services = try fixture()
        let name = "e" + String(repeating: "\u{301}", count: 70)
        var input = args
        input["to"] = .array([.string("\(name) <a@x.example>")])
        input["subject"] = .string("=?utf-8?B?YWJj?=")
        _ = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        let headers = RFC822Parser.parseHeaders(from: mime)
        XCTAssertEqual(headers["subject"], "=?utf-8?B?YWJj?=")
        XCTAssertEqual(headers["to"], "\(name) <a@x.example>")
        for (_, value) in try BccRemoval.fields(in: mime) {
            for word in value.split(separator: " ") where word.hasPrefix("=?") {
                XCTAssertLessThanOrEqual(word.utf8.count, 75)
            }
        }
    }

    func testConnectionFailureDoesNotExposeThePasswordOrReportAnAppend() async throws {
        let environment = try fixture()
        let failure = DirectTransportServices(stateDirectory: environment.stateDirectory,
                                               password: environment.password, openSession: { _, password in
            throw SwiftMailSession.Failure(description: "failed \(password)")
        })
        let result = try await create(args, failure)
        XCTAssertEqual(result["outcome"] as? String, "not_appended")
        XCTAssertNotNil(result["message_id"] as? String)
        XCTAssertFalse(String(describing: result).contains("secret-fixture-password"))
        XCTAssertTrue(session.calls.isEmpty)
    }

    func testNoNewAddressIsAddedWhenOnlyBccIsSupplied() async throws {
        let services = try fixture()
        var input = args
        input["to"] = .array([])
        input["bcc"] = .array([.string("bcc@x.example")])
        _ = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        let headers = RFC822Parser.parseHeaders(from: mime)
        XCTAssertEqual(headers["bcc"], "bcc@x.example")
        XCTAssertNil(headers["to"])
        XCTAssertNil(headers["cc"])
        XCTAssertNil(headers["references"])
        XCTAssertNil(headers["in-reply-to"])
    }

    // The IMAP attachment check refuses any symbolic link in a path, and the
    // outbound policy denies /var and /private. /tmp and $TMPDIR (/var/folders)
    // fail both; so does a directory next to the test bundle when the package is
    // checked out under $TMPDIR, as the local CI gate does (#820). The user's
    // caches directory is neither, wherever the package is checked out.
    private func attachmentRoot() throws -> URL {
        let fm = FileManager.default
        AttachmentHomeRule.homeOverride = "/no-home"   // these files stand in Library, which is refused (#479)
        addTeardownBlock { AttachmentHomeRule.homeOverride = nil }
        let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: true)
        let root = caches.appendingPathComponent("che-apple-mail-mcp-MIME-test-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        // A home directory reached through a symbolic link would make the
        // attachment check fail later with an unrelated message; stop here instead.
        guard let resolved = realpath(root.path, nil) else {
            throw AttachmentRootError(message: "realpath failed for \(root.path): errno \(errno)")
        }
        let real = String(cString: resolved)
        free(resolved)
        guard real == root.path else {
            throw AttachmentRootError(message: "the attachment root \(root.path) resolves to \(real); "
                + "it must have no symbolic link in its path")
        }
        let previous = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", root.path, 1)
        addTeardownBlock {
            if let previous { setenv("MAIL_MCP_ATTACHMENT_ROOTS", previous, 1) }
            else { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") }
        }
        return root
    }

    private struct AttachmentRootError: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    // spectra-scenario: imap-mime-drafts / A draft has an attachment
    // spectra-scenario: imap-mime-drafts / A draft has an attachment / Binary and empty files
    func testFilenameAndBinaryBytesRoundTripAlongsideAlternativeBody() async throws {
        let services = try fixture()
        let root = try attachmentRoot()
        let names = ["中文檔名 %\"; .pdf", "data.bin", "empty.txt"]
        let contents = [Data([0, 2, 255, 10, 13, 0]), Data((0...255).map(UInt8.init)), Data()]
        let files = names.map { root.appendingPathComponent($0) }
        for (url, bytes) in zip(files, contents) { try bytes.write(to: url) }
        var input = args
        input["format"] = .string("html")
        input["body"] = .string("<p>純文字</p>")
        input["attachments"] = .array(files.map { .string($0.path) })
        _ = try await create(input, services)
        let mime = try XCTUnwrap(session.appendedDrafts.first)
        let parts = try parts(mime)
        XCTAssertEqual(Array(parts.prefix(2)).map(\.contentType), ["text/plain", "text/html"])
        let attachments = parts.filter { $0.contentDisposition == "attachment" }
        XCTAssertEqual(attachments.compactMap(\.filename), names)
        XCTAssertEqual(attachments.map(\.decodedData), contents)
        XCTAssertFalse(String(decoding: mime, as: UTF8.self).contains(root.path))
        XCTAssertEqual(session.calls, ["draftsMailbox", "appendDraft:Drafts"])
    }

    func testRefusesUnsafeFilesAndBoundsBytesBeforeConnecting() async throws {
        let services = try fixture()
        let root = try attachmentRoot()
        let fm = FileManager.default
        let folder = root.appendingPathComponent("child")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("safe")
        try Data("file".utf8).write(to: file)
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        let linkedFolder = root.appendingPathComponent("folderLink")
        try fm.createSymbolicLink(at: linkedFolder, withDestinationURL: folder)
        let hard = root.appendingPathComponent("hard")
        let copy = root.appendingPathComponent("copy")
        try Data().write(to: copy)
        try fm.linkItem(at: copy, to: hard)
        let fifo = root.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let unsafe = root.appendingPathComponent("bad\r\nBcc.txt")
        try Data().write(to: unsafe)
        let large = root.appendingPathComponent("big")
        try Data().write(to: large)
        XCTAssertEqual(truncate(large.path, 10 * 1_048_576 + 1), 0)
        let outside = services.stateDirectory.appendingPathComponent("outside")
        try Data().write(to: outside)
        for path in [link.path, linkedFolder.appendingPathComponent("safe").path, hard.path, folder.path,
                     fifo.path, unsafe.path, large.path, outside.path, folder.path + "/./safe",
                     file.path + "\0end", "relative.txt", "/etc/hosts"] {
            var input = args
            input["attachments"] = .array([.string(file.path), .string(path)])
            await refused(input, services)
        }
        XCTAssertEqual(truncate(large.path, 8 * 1_048_576), 0)
        for paths in [[large.path, large.path], Array(repeating: file.path, count: 51)] {
            var input = args
            input["attachments"] = .array(paths.map { .string($0) })
            await refused(input, services)
        }
        XCTAssertEqual(lookups.value, 0, "An unsafe file must be refused before any credential lookup")
    }
}
