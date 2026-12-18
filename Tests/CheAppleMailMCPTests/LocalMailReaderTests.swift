import XCTest
@testable import CheAppleMailMCP

final class LocalMailReaderTests: XCTestCase {
    private typealias Row = [String: Any]
    private let local = "Library/Mail/V10/MailData"
    private let cloud = "Library/Mobile Documents/com~apple~mail/Data/V4"
    private let preferences = "Library/Containers/com.apple.mail/Data/Library/Preferences/com.apple.mail.plist"
    private let identifier = "11111111-1111-4111-8111-111111111111"
    private var home: URL!
    private var readers: LocalMailReaders!

    override func setUpWithError() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("local-mail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        home = root
        readers = LocalMailReaders(home: root, mailInfo: root.appendingPathComponent("Info.plist"))
    }

    private func write(_ data: Data, at path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    private func plist(_ object: Any, at path: String) throws {
        try write(PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0), at: path)
    }

    private func rows(_ tool: String) throws -> [Row] {
        try XCTUnwrap(readers.read(tool) as? [Row])
    }

    private func detail(_ tool: String, name: String? = nil) throws -> Row {
        try XCTUnwrap(readers.read(tool, name: name) as? Row)
    }

    private func unavailable(_ tool: String, name: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try readers.read(tool, name: name), file: file, line: line) { error in
            XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), file: file, line: line)
            XCTAssertTrue(error.localizedDescription.contains(tool), file: file, line: line)
            XCTAssertFalse(error.localizedDescription.contains("DO_NOT_DISCLOSE"), file: file, line: line)
            XCTAssertFalse(error.localizedDescription.contains(self.home.path), file: file, line: line)
        }
    }

    // spectra-scenario: local-mail-readers / One mailbox with a quoted comma
    func testOneMailbox() throws {
        let cases = [
            (#""Doe, Jane" <jane@example.invalid>"#, "Doe, Jane", "jane@example.invalid"),
            (#""A \"B\" (C)" <X+y@EXAMPLE.invalid>"#, #"A "B" (C)"#, "X+y@EXAMPLE.invalid"),
            ("王小明 (工作 (團隊)) <小明@信箱.台灣> (other@example.invalid)", "王小明", "小明@信箱.台灣"),
            ("=?UTF-8?B?5p6X?= =?UTF-8?Q?=E5=85=88=E7=94=9F?= <Lin@example.invalid>", "林先生", "Lin@example.invalid"),
            (" user+Tag@example.invalid (note) ", "", "user+Tag@example.invalid"),
            ("<user@example.invalid>", "", "user@example.invalid"),
            (#""a,b@x"@example.invalid"#, "", #""a,b@x"@example.invalid"#)
        ]
        for (input, name, address) in cases {
            let result = try LocalAddressParser.parse(input)
            XCTAssertEqual(result.name, name, input)
            XCTAssertEqual(result.address, address, input)
        }
    }

    func testUnsafeAndAmbiguousAddressesAreRefused() {
        for input in [
            "a@b.invalid, c@d.invalid", "A <a@b.invalid> <c@d.invalid>", "a@b.invalid <c@d.invalid>",
            "A <a@b.invalid> trailing", "a@b.invalid\nBcc: other@example.invalid", "a\rb@c.invalid",
            "a@b.invalid\u{2028}x", "a@b.invalid\0", "=?utf-8?Q?A=0D=0AB?= <a@example.invalid>",
            "Bad, Name <a@b.invalid>", "\"unclosed <a@b.invalid>", "x (unterminated <a@b.invalid>",
            "", "<>", "x", "a@b@c", "a..b@x.invalid", "a@x..invalid", "a@-x.invalid", "a@x.invalid:",
            "x(comment)y@example.invalid", "a@b.invalid;", "group: a@b.invalid;", "a@b.invalid,",
        ] {
            XCTAssertThrowsError(try LocalAddressParser.parse(input), input) { error in
                guard case MailError.invalidParameter = error else { return XCTFail("wrong error for \(input)") }
            }
        }
    }

    // spectra-scenario: local-mail-readers / Known and unsupported local metadata
    func testMissingAndMalformedSourcesCannotMasqueradeAsEmptyResults() throws {
        for tool in ["list_rules", "list_signatures", "list_smtp_servers", "get_mail_app_info"] {
            unavailable(tool)
        }
        try plist([["Unknown": "DO_NOT_DISCLOSE"]], at: "\(local)/SyncedRules.plist")
        try plist([["SignatureName": "Missing ID"]], at: "\(local)/Signatures/AllSignatures.plist")
        try plist(["Other": []], at: preferences)
        try plist(["CFBundleIdentifier": "other", "CFBundleShortVersionString": "16.0"], at: "Info.plist")
        for tool in ["list_rules", "list_signatures", "list_smtp_servers", "get_mail_app_info"] {
            unavailable(tool)
        }
    }

    func testHTMLSignatureIsDecodedAsTextWithoutScriptsStylesOrRemoteAttributes() throws {
        let record = ["SignatureName": "工作", "SignatureUniqueId": identifier]
        let message = """
        Content-Type: text/html; charset=utf-8
        Content-Transfer-Encoding: quoted-printable

        <html><head><style>DO_NOT_DISCLOSE</style></head><body><!-- <div>DO_NOT_DISCLOSE</div> -->\
        <div>=E6=9E=97 &amp; Lee<br>Team &#x31;</div><script>if (a < b) DO_NOT_DISCLOSE</script>\
        <img src=3D"https://DO_NOT_DISCLOSE.invalid/tracker"></body></html>
        """
        for folder in [cloud, local] {
            try plist([record], at: "\(folder)/Signatures/AllSignatures.plist")
            try write(Data(message.utf8), at: "\(folder)/Signatures/\(identifier).mailsignature")
            let names = try rows("list_signatures")
            XCTAssertEqual(names.compactMap { $0["name"] as? String }, ["工作"])
            let signature = try detail("get_signature", name: "工作")
            XCTAssertEqual(signature["name"] as? String, "工作")
            XCTAssertEqual(signature["content"] as? String, "林 & Lee\nTeam 1")
        }
        try write(Data("Content-Type: text/plain\n\nChanged".utf8), at: "\(cloud)/Signatures/\(identifier).mailsignature")
        unavailable("get_signature", name: "工作")
        try plist([], at: "\(cloud)/Signatures/AllSignatures.plist")
        unavailable("list_signatures")
    }

    func testSignatureNeedsOneVerifiedIDAndALocalRegularFile() throws {
        let path = "\(local)/Signatures/AllSignatures.plist"
        let record = ["SignatureName": "Plain", "SignatureUniqueId": identifier]
        try plist([record], at: path)
        let signaturePath = "\(local)/Signatures/\(identifier).mailsignature"
        let message = "Content-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: base64\r\n\r\nSGVsbG8="
        try write(Data(message.utf8), at: signaturePath)
        let signature = try detail("get_signature", name: "Plain")
        XCTAssertEqual(signature["content"] as? String, "Hello")
        unavailable("get_signature", name: "DO_NOT_DISCLOSE")
        try plist([record, ["SignatureName": "Plain", "SignatureUniqueId": UUID().uuidString]], at: path)
        unavailable("get_signature", name: "Plain")
        try plist([["SignatureName": "Plain", "SignatureUniqueId": "../DO_NOT_DISCLOSE"]], at: path)
        unavailable("get_signature", name: "Plain")
        try plist([record], at: path)
        try write(Data("malformed".utf8), at: signaturePath)
        unavailable("get_signature", name: "Plain")
        try write(Data(message.utf8), at: "secret")
        let url = home.appendingPathComponent(signaturePath)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: home.appendingPathComponent("secret"))
        unavailable("get_signature", name: "Plain")
    }

    func testSettingsRejectDirectoryLinksAndOversizedFiles() throws {
        try plist([["SignatureName": "Other", "SignatureUniqueId": identifier]], at: "elsewhere/AllSignatures.plist")
        let directory = home.appendingPathComponent(local)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("Signatures"),
                                                   withDestinationURL: home.appendingPathComponent("elsewhere"))
        unavailable("list_signatures")
        try plist(["DeliveryAccounts": [], "Padding": Data(count: 4 * 1024 * 1024)], at: preferences)
        unavailable("list_smtp_servers")
    }

    func testInvalidTransferEncodingOrConflictingHeadersNeverReturnRawSignatureBytes() throws {
        let index = [["SignatureName": "Test", "SignatureUniqueId": identifier]]
        try plist(index, at: "\(local)/Signatures/AllSignatures.plist")
        let file = "\(local)/Signatures/\(identifier).mailsignature"
        for suffix in ["Content-Transfer-Encoding: base64\n\n!DO_NOT_DISCLOSE!",
                       "Content-Transfer-Encoding: quoted-printable\n\n=ZZ",
                       "content-type: text/html\n\n<p>DO_NOT_DISCLOSE",
                       "Content-Transfer-Encoding: 8bit\r\nContent-Transfer-Encoding: 7bit\r\n\r\nDO_NOT_DISCLOSE"] {
            try write(Data("Content-Type: text/plain\n\(suffix)".utf8), at: file)
            unavailable("get_signature", name: "Test")
        }
        try write(Data("Content-Type: text/plain\n\nDO_NOT_DISCLOSE".utf8), at: file)
        try FileManager.default.linkItem(at: home.appendingPathComponent(file), to: home.appendingPathComponent("hardlink"))
        unavailable("get_signature", name: "Test")
    }

    func testExplicitEmptyListsAndLegacyRulesWithInlineActivation() throws {
        try plist([], at: "\(local)/Signatures/AllSignatures.plist")
        try plist(["DeliveryAccounts": []], at: preferences)
        let legacy = "\(local)/MessageRules.plist"
        try plist([], at: legacy)
        for tool in ["list_signatures", "list_rules", "list_smtp_servers"] { XCTAssertTrue(try rows(tool).isEmpty) }
        let record: Row = ["RuleName": "Legacy", "Active": false, "AllCriteriaMustBeSatisfied": false,
                           "ShouldStopEvaluatingRules": true]
        try plist([record], at: legacy)
        let entry = try detail("get_rule_details", name: "Legacy")
        XCTAssertEqual(entry["enabled"] as? Bool, false)
        XCTAssertEqual(entry["all_conditions_must_be_met"] as? Bool, false)
        XCTAssertEqual(entry["stop_evaluating_rules"] as? Bool, true)
        try plist([], at: "\(cloud)/SyncedRules.plist")
        unavailable("list_rules")
    }

    func testRulesJoinExplicitActiveStateByIDAndRefuseUnprovenFlags() throws {
        let path = "\(local)/SyncedRules.plist"
        let rule: Row = ["RuleName": "Archive", "RuleId": identifier, "AllCriteriaMustBeSatisfied": true,
                         "ShouldStopEvaluatingRules": false]
        try plist([rule], at: path)
        let names = try rows("list_rules")
        XCTAssertEqual(names.compactMap { $0["name"] as? String }, ["Archive"])
        unavailable("get_rule_details", name: "Archive")
        try plist([identifier: true], at: "\(local)/RulesActiveState.plist")
        let details = try detail("get_rule_details", name: "Archive")
        XCTAssertEqual(details["name"] as? String, "Archive")
        XCTAssertEqual(details["enabled"] as? Bool, true)
        XCTAssertEqual(details["all_conditions_must_be_met"] as? Bool, true)
        XCTAssertEqual(details["stop_evaluating_rules"] as? Bool, false)
        try plist([identifier: "unknown"], at: "\(local)/RulesActiveState.plist")
        unavailable("get_rule_details", name: "Archive")
        try plist([rule, rule], at: path)
        unavailable("get_rule_details", name: "Archive")
    }

    // spectra-scenario: local-mail-readers / Known and unsupported local metadata / SMTP metadata only
    func testSMTPResponseIncludesOnlyDisplayNameAndHostname() throws {
        let server = ["AccountName": "Work", "Hostname": "smtp.example.invalid", "AccountType": "SMTPAccount",
                      "Username": "DO_NOT_DISCLOSE", "Password": "DO_NOT_DISCLOSE"]
        try plist(["DeliveryAccounts": [server]], at: preferences)
        let results = try rows("list_smtp_servers")
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(try XCTUnwrap(results.first as? [String: String]), ["name": "Work", "server_name": "smtp.example.invalid"])
        for field in ["Hostname", "AccountName"] {
            var unsafe = server
            unsafe[field] = "smtp://user:DO_NOT_DISCLOSE@example.invalid"
            try plist(["DeliveryAccounts": [unsafe]], at: preferences)
            unavailable("list_smtp_servers")
        }
    }

    func testOnlyTheMailBundleVersionIsObservableLocally() throws {
        try plist(["CFBundleIdentifier": "com.apple.mail", "CFBundleShortVersionString": "16.0"], at: "Info.plist")
        let app = try detail("get_mail_app_info")
        XCTAssertEqual(app["version"] as? String, "16.0")
        XCTAssertTrue(app["fetch_interval_minutes"] is NSNull)
        XCTAssertTrue(app["background_activity_count"] is NSNull)
    }

    /// A nested template does not end the hidden region at its own end tag (#777 round 2).
    func testASignatureWithNestedTemplatesKeepsTheirTextHidden() throws {
        XCTAssertEqual(try LocalMailReaders.signatureText(from: "<template><template>inner</template>hidden</template>Shown"), "Shown")
        XCTAssertEqual(try LocalMailReaders.signatureText(from: "<template><p>a</p></template><div>Name</div>"), "Name")
        XCTAssertEqual(try LocalMailReaders.signatureText(from: "<style>a < b</style>Text"), "Text")
        // Inside a template, the content of script, style and textarea is text: an end tag
        // written in it ends nothing.
        for html in ["<template><script>const s = \"</template>\";</script>Draft-only</template>Shown",
                     "<template><textarea></template></textarea>Hidden</template>Shown",
                     "<template><template><style>a{content:'</template>'}</style></template><p>Hidden</p></template><p>Shown</p>",
                     // In head as in template; with the slash form; and an end tag whose quoted value holds `>`.
                     "<head><script>const s = \"</head>\"; const note = \"private\";</script></head><body>Shown</body>",
                     "<template><script/>let s = \"</template>\";</script>Hidden</template>Shown",
                     "<template><textarea>x</textarea data-note=\"> </template>\">private</template>Shown",
                     // A template inside head is counted: its `</head>` text ends nothing.
                     "<head><template></head>Hidden</template></head><body>Shown</body>"] {
            XCTAssertEqual(try LocalMailReaders.signatureText(from: html), "Shown", html)
        }
        // A visible textarea shows its content as written.
        XCTAssertEqual(try LocalMailReaders.signatureText(from: "<textarea>Keep <b>this</b></textarea>"), "Keep <b>this</b>")
    }
}
