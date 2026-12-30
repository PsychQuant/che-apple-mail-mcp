import CheMCPKit
import XCTest
@testable import CheAppleMailMCP

/// Exercise the same environment lookup as the stdio entry point. XCTest
/// restores stacked changes in reverse order, including after a thrown error.
private func setTestMailAppAccess(_ value: String?, on test: XCTestCase) {
    let key = "CHE_MAIL_APP_ACCESS"
    let previous = getenv(key).map { String(cString: $0) }
    if let value { setenv(key, value, 1) } else { unsetenv(key) }
    test.addTeardownBlock {
        if let previous { setenv(key, previous, 1) } else { unsetenv(key) }
    }
}

final class MailAccessPolicyTests: XCTestCase {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [String] = []
        func record(_ event: String) { lock.lock(); events.append(event); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return events }
    }

    private let calls = Calls()
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let sender = "owner@example.invalid"
    private let mutation: [String: Value] = [
        "id": .string("42"), "mailbox": .string("INBOX"), "account_name": .string("Fixture"),
        "read": .bool(true), "CHE_MAIL_APP_ACCESS": .string("auto")
    ]

    override func setUp() async throws {
        try await super.setUp()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let calls = self.calls
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in calls.record("script"); return "fixture" },
            refusal: { calls.record("compose"); return .accessibilityNotGranted },
            openURL: { _ in calls.record("open"); return true },
            scriptListRunner: { _ in calls.record("list"); return [] },
            automationGranted: false)
    }

    override func tearDown() async throws {
        await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
        try FileManager.default.removeItem(at: root)
        try await super.tearDown()
    }

    private func server(_ setting: String?) async throws -> CheAppleMailMCPServer {
        setTestMailAppAccess(setting, on: self)
        return try await CheAppleMailMCPServer(
            databasePath: root.appendingPathComponent("missing").path, initialSync: false,
            classificationDirectory: root.appendingPathComponent("state"),
            classificationLoader: { [calls] _ in
                calls.record("classification")
                throw MailError.operationFailed("test loader")
            }, accountMapping: ["UUID-A": sender])
    }

    // spectra-scenario: mail-access-policy / Invalid value
    // spectra-scenario: mail-access-policy / Invalid value / Typo in a restricted configuration
    func testInvalidSettingsFailWithoutEchoingTheValue() async throws {
        for raw in ["", "nevre", "Never", " auto", "never\n", "0", "arbitrary-value"] {
            do {
                _ = try await server(raw)
                XCTFail("unexpectedly accepted \(raw.debugDescription)")
            } catch {
                let text = error.localizedDescription
                for token in ["CHE_MAIL_APP_ACCESS", "auto", "never"] {
                    XCTAssertTrue(text.contains(token), text)
                }
                if raw == "nevre" || raw == "arbitrary-value" { XCTAssertFalse(text.contains(raw), text) }
            }
        }
        XCTAssertEqual(calls.all, [])
    }

    private func expectDisabled(_ server: CheAppleMailMCPServer, _ name: String,
                                _ args: [String: Value] = [:]) async {
        do {
            _ = try await server.executeToolCall(name: name, arguments: args)
            XCTFail("ran \(name) in never")
        } catch {
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("MAIL_APP_DISABLED") && text.contains(name), "\(name): \(text)")
        }
    }

    // spectra-scenario: mail-access-policy / Concurrent policies
    func testOnlyTheInstanceCreatedWithAccessCanUseMail() async throws {
        let restricted = try await server("never")
        let normal = try await server("auto")
        let unspecified = try await server(nil)
        nonisolated(unsafe) let test = self   // This test waits for the call and does nothing else meanwhile.
        let mutation = self.mutation
        async let blocked: Void = test.expectDisabled(restricted, "mark_read", mutation)
        async let allowed = normal.executeToolCall(name: "mark_read", arguments: mutation)
        let result = try await allowed
        await blocked
        XCTAssertEqual(result, "fixture")
        XCTAssertEqual(calls.all, ["script"])
        _ = try await unspecified.executeToolCall(name: "check_for_new_mail", arguments: [:])
        XCTAssertEqual(calls.all, ["script", "script"])
    }

    // spectra-scenario: mail-access-policy / A tool requires Mail
    func testEveryNativeOperationIsRefusedAtTheBoundary() async throws {
        let restricted = try await server("never")
        let native = [
            "classify_emails", "apply_email_classification", "mark_read",
            "flag_email", "set_flag_color", "set_background_color", "mark_as_junk", "move_email",
            "copy_email", "delete_email", "create_mailbox", "delete_mailbox", "import_mailbox",
            "create_rule", "delete_rule", "enable_rule", "check_for_new_mail", "synchronize_account",
            "open_mailto", "compose_email", "update_draft", "create_draft", "reply_email",
            "forward_email", "redirect_email"
        ]
        for name in native { await expectDisabled(restricted, name) }
        await expectDisabled(restricted, "open_mailto", ["url": .string("mailto:owner@example.invalid")])
        await expectDisabled(restricted, "classify_emails", ["ids": .array([.string("42")])])
        await expectDisabled(restricted, "apply_email_classification",
                             ["plan_id": .string("test-plan"), "ids": .array([.string("42")])])
        XCTAssertEqual(calls.all, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    // spectra-scenario: mail-access-policy / A tool requires Mail / Direct draft still needs Mail
    func testDirectDraftIsRefusedBeforeTheWriterOrGUI() async throws {
        let previous = getenv(DirectDraft.envKey).map { String(cString: $0) }
        setenv(DirectDraft.envKey, "1", 1)
        defer {
            if let previous { setenv(DirectDraft.envKey, previous, 1) } else { unsetenv(DirectDraft.envKey) }
        }
        let restricted = try await server("never")
        await expectDisabled(restricted, "create_draft", [
            "to": .array([.string(sender)]), "from_address": .string(sender),
            "subject": .string("test"), "body": .string("test"), "format": .string("plain"),
            "signature": .object(["mode": .string("none")])
        ])
        XCTAssertEqual(calls.all, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testUnknownToolRemainsUnknownAndLocalCalculationRuns() async throws {
        let restricted = try await server("never")
        do {
            _ = try await restricted.executeToolCall(name: "unknown_fixture", arguments: [:])
            XCTFail("accepted an unknown tool")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Unknown tool"))
        }
        let result = try await restricted.executeToolCall(name: "check_compose_length", arguments: [
            "to": .array([.string(sender)]), "subject": .string("test"), "body": .string("sample")
        ])
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any])
        XCTAssertEqual(calls.all, [])
    }

    func testForbiddenIdentityRefreshIsReportedEvenWithoutAnIndex() async throws {
        let restricted = try await server("never")
        await expectDisabled(restricted, "batch_export_emails_markdown", [
            "ids": .array([.string("42")]), "output_dir": .string(root.appendingPathComponent("out").path),
            "opts": .object(["refresh_identity": .bool(true)])
        ])
        XCTAssertEqual(calls.all, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testEveryToolHasExactlyOneRouteAndNewToolsAreBlockedByDefault() throws {
        let registered = CheAppleMailMCPServer.defineTools().map(\.name).sorted()
        XCTAssertEqual(MailToolRoute.allCases.flatMap(\.names).sorted(), registered)
        XCTAssertEqual(MailToolRoute.direct.names.sorted(), ["append_draft", "send_draft"])
        XCTAssertThrowsError(try MailAccessPolicy.never.checkTool("new_unclassified", registered: true)) {
            XCTAssertTrue($0.localizedDescription.contains("MAIL_APP_DISABLED"))
        }
    }

    // spectra-scenario: local-mail-readers / Known and unsupported local metadata
    func testLocalSettingsAndAutoFallbackUseOnlyTheSelectedSources() async throws {
        let info = root.appendingPathComponent("Info.plist")
        try PropertyListSerialization.data(fromPropertyList:
            ["CFBundleIdentifier": "com.apple.mail", "CFBundleShortVersionString": "16.0"],
            format: .binary, options: 0).write(to: info)
        let readers = LocalMailReaders(home: root, mailInfo: info)
        func fixture(_ policy: MailAccessPolicy) async throws -> CheAppleMailMCPServer {
            try await CheAppleMailMCPServer(databasePath: root.appendingPathComponent("missing").path,
                classificationDirectory: root, accountMapping: [:], appAccess: policy, localMailReaders: readers)
        }
        let local = try await fixture(.never)
        let metadata = try await directResult(local, "get_mail_app_info", [:])
        XCTAssertEqual(metadata["version"] as? String, "16.0")
        XCTAssertTrue(metadata["background_activity_count"] is NSNull)
        XCTAssertTrue(metadata["fetch_interval_minutes"] is NSNull)
        for name in ["list_signatures", "list_rules", "get_signature", "get_rule_details", "list_smtp_servers"] {
            do {
                _ = try await local.executeToolCall(name: name, arguments: ["name": .string("test")])
                XCTFail("unavailable settings cannot return an empty list")
            } catch { XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), name) }
        }
        XCTAssertTrue(calls.all.isEmpty)
        let auto = try await fixture(.auto)
        _ = try await auto.executeToolCall(name: "list_rules", arguments: [:])
        XCTAssertEqual(calls.all, ["list"])
        let data = root.appendingPathComponent("Library/Mail/V10/MailData")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: [["RuleName": "Local Rule"]],
            format: .binary, options: 0).write(to: data.appendingPathComponent("SyncedRules.plist"))
        for client in [local, auto] {
            let raw = try await client.executeToolCall(name: "list_rules", arguments: [:])
            let rules = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: String]]
            XCTAssertEqual(rules, [["name": "Local Rule"]])
        }
        XCTAssertEqual(calls.all, ["list"])
    }

    /// The same tool names and access annotations are registered with the setting absent, `auto`
    /// and `never`, and building the server with an absent index sends Mail nothing. This is
    /// in-process: the stdio probe is sent nothing past `initialize` (#623), so the `tools/list`
    /// frame itself is not exercised here.
    // spectra-scenario: mail-access-policy / Start without any mail applications
    func testTheSameToolsAreRegisteredUnderEverySettingWithoutMailWork() async throws {
        await MailController.shared.setTestSeams(scriptRunner: { _ in
            XCTFail("a script ran while the server was built"); throw MailError.operationFailed("test")
        }, refusal: nil, scriptListRunner: { _ in
            XCTFail("a list script ran while the server was built"); throw MailError.operationFailed("test")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        func listing(_ access: MailAccessPolicy?) async throws -> [String] {
            let server = try await CheAppleMailMCPServer(
                databasePath: root.appendingPathComponent("missing").path, classificationDirectory: root,
                accountMapping: [:], appAccess: access)
            // Sorted keys: the annotations encode with no fixed key order, so two listings of the
            // same tools could differ by key order alone (it failed about one run in four).
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try server.registeredTools.map { tool in
                let notes = try encoder.encode(tool.annotations)
                return "\(tool.name) \(String(decoding: notes, as: UTF8.self))"
            }.sorted()
        }
        let unset = try await listing(nil), auto = try await listing(.auto), never = try await listing(.never)
        XCTAssertEqual(unset.count, CheAppleMailMCPServer.defineTools().count)
        XCTAssertEqual(unset, auto)
        XCTAssertEqual(unset, never)
    }

    // spectra-scenario: special-mailbox-resolution / No account selector returns unified names unchanged
    // spectra-scenario: special-mailbox-resolution / account_id returns that account's special-mailbox real names
    // spectra-scenario: special-mailbox-resolution / account_id returns that account's special-mailbox real names / Gmail + iCloud multi-account
    // spectra-scenario: special-mailbox-resolution / Email-form account_name is resolved to a UUID
    // spectra-scenario: special-mailbox-resolution / Per-account inbox is resolved (deferral lifted by the #249 live check)
    // spectra-scenario: special-mailbox-resolution / A special-mailbox type absent for the account is omitted
    // spectra-scenario: special-mailbox-resolution / A special-mailbox type absent for the account is omitted / POP account with no junk mailbox
    // spectra-scenario: special-mailbox-resolution / outbox stays unified in per-account mode
    // spectra-scenario: special-mailbox-resolution / An account selector matching no account raises an actionable error
    func testNoConfiguredRolesPreservesNativeAccountScopeAndUnifiedResults() async throws {
        let account = try await CheAppleMailMCPServer(
            databasePath: root.appendingPathComponent("missing").path, classificationDirectory: root,
            accountMapping: ["G": sender], appAccess: .auto)
        let names = ["inbox", "sent", "drafts", "trash", "junk", "outbox"]
        await MailController.shared.setTestSeams(scriptRunner: { script in
            guard let match = names.first(where: { script.contains("get name of " + $0) }) else {
                throw MailError.operationFailed("unexpected operation")
            }
            return match.capitalized
        }, refusal: nil, scriptListRunner: { script in
            let data = [
                "G": ["G", "Google", "1", "草稿", "已寄出", "垃圾桶", "垃圾郵件", "INBOX"],
                "I": ["I", "iCloud", "1", "Drafts", "Sent", "Trash", "Junk", "Inbox"],
                "P": ["P", "Work", "1", "Drafts", "Sent", "Trash", "", ""]
            ]
            for (id, row) in data where script.contains("(id of acc) is \"\(id)\"") { return row }
            return ["", "", "0"]
        })
        let tool = "get_special_mailboxes"
        let unified = try await directResult(account, tool, [:])
        XCTAssertEqual(unified as? [String: String],
                       Dictionary(uniqueKeysWithValues: names.map { ($0, $0.capitalized) }))
        for field in [["account_id": Value.string("G")], ["account_name": Value.string(sender)]] {
            let object = try await directResult(account, tool, field)
            XCTAssertEqual(object as? [String: String],
                           ["account_id": "G", "account_name": "Google", "inbox": "INBOX", "drafts": "草稿",
                            "sent": "已寄出", "trash": "垃圾桶", "junk": "垃圾郵件"])
        }
        // The second account of the example: its own names, not the first account's.
        let icloud = try await directResult(account, tool, ["account_id": .string("I")])
        XCTAssertEqual(icloud as? [String: String],
                       ["account_id": "I", "account_name": "iCloud", "inbox": "Inbox", "drafts": "Drafts",
                        "sent": "Sent", "trash": "Trash", "junk": "Junk"])
        let pop = try await directResult(account, tool, ["account_id": .string("P")])
        XCTAssertEqual(pop as? [String: String], ["account_id": "P", "account_name": "Work",
                                                 "drafts": "Drafts", "sent": "Sent", "trash": "Trash"])
        do {
            _ = try await directResult(account, tool, ["account_id": .string("unknown")])
            XCTFail("unknown native account")
        } catch { XCTAssertTrue(error.localizedDescription.contains("list_accounts")) }
    }

    // spectra-scenario: message-composition / Format parameter omitted defaults to plain
    // spectra-scenario: message-composition / Plain body is delivered literally
    // spectra-scenario: message-composition / The direct-write source is unavailable to the other composing tools
    // spectra-scenario: message-composition / Plain body is not assigned via AppleScript content
    func testLocalDraftFlagDoesNotRedirectNativeComposeAndPlainBodyIsLiteral() async throws {
        let previous = getenv(DirectDraft.envKey).map { String(cString: $0) }
        setenv(DirectDraft.envKey, "1", 1)
        defer {
            if let previous { setenv(DirectDraft.envKey, previous, 1) } else { unsetenv(DirectDraft.envKey) }
        }
        let instance = try await server("auto")
        let scripts = Calls()
        // Fake transport only. No editor, user clipboard, or real recipient.
        await MailController.shared.setTestSeams(scriptRunner: { script in
            scripts.record(script)
            return "fixture"
        }, refusal: { nil })
        _ = try await instance.executeToolCall(name: "compose_email", arguments: [
            "subject": .string("fixture"), "body": .string("Hi\n\n*Regards*"), "to": .array([.string(sender)])
        ])
        let script = try XCTUnwrap(scripts.all.first)
        XCTAssertTrue(script.contains("mailto:"))
        XCTAssertTrue(script.removingPercentEncoding?.contains("Hi\n\n*Regards*") == true)
        XCTAssertFalse(script.contains("DIRECTDRAFT"))
        // The script a plain compose emits does not assign the body through `content`.
        for emitted in scripts.all {
            XCTAssertNil(emitted.range(of: #"set\s+(html\s+)?content\b"#, options: [.regularExpression, .caseInsensitive]), emitted)
            XCTAssertNil(emitted.range(of: #"\b(html )?content\s*:"#, options: .regularExpression), emitted)
        }
        XCTAssertEqual(scripts.all.count, 1)
        _ = try await instance.executeToolCall(name: "compose_email", arguments: [
            "subject": .string("fixture"), "body": .string("<b>bold</b>"),
            "format": .string("plain"), "to": .array([.string(sender)])
        ])
        XCTAssertEqual(scripts.all.count, 2)
        XCTAssertTrue(scripts.all.last?.removingPercentEncoding?.contains("body=<b>bold</b>") == true)
        // The other two composing tools of the scenario: what they send to Mail with the variable
        // set is exactly what they send with it unset, and none of it is the direct-write source.
        // The transport is the stand-in above, so no window opens and nothing is addressed to anyone.
        func scriptsOf(_ tool: String, _ arguments: [String: Value], variable: Bool) async -> [String] {
            if variable { setenv(DirectDraft.envKey, "1", 1) } else { unsetenv(DirectDraft.envKey) }
            let before = scripts.all.count
            let outcome: String
            do { outcome = "ok: " + (try await instance.executeToolCall(name: tool, arguments: arguments)) }
            catch { outcome = "error: \(error.localizedDescription)" }
            return Array(scripts.all.dropFirst(before)) + [outcome]
        }
        for (tool, extra) in [("reply_email", [String: Value]()),
                              ("forward_email", ["to": .array([.string(sender)])])] {
            var arguments: [String: Value] = ["id": .string("1"), "mailbox": .string("INBOX"),
                                              "account_name": .string(sender), "body": .string("note"),
                                              "save_as_draft": .bool(true)]
            arguments.merge(extra) { $1 }
            let set = await scriptsOf(tool, arguments, variable: true)
            let unset = await scriptsOf(tool, arguments, variable: false)
            XCTAssertGreaterThan(set.count, 1, "\(tool) went to Mail")
            XCTAssertEqual(set, unset, "\(tool) takes the same path with the variable set")
            XCTAssertFalse(set.contains { $0.contains("DIRECTDRAFT") }, "\(tool) used the direct-write source")
        }
        setenv(DirectDraft.envKey, "1", 1)
    }

    /// The direct-write variable is read in exactly three places, all on the `create_draft`
    /// path or its messages; the reply and forward handlers never read it. Together with the
    /// comparison above (same scripts and outcome with the variable set and unset), that is
    /// why reply and forward take Mail's editor path either way. This is a source check: the
    /// body reaching the editor is not exercised here.
    // spectra-scenario: message-composition / The direct-write source is unavailable to the other composing tools
    func testOnlyTheCreateDraftPathReadsTheDirectWriteVariable() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sources = root.appendingPathComponent("Sources")
        var readers: [String] = []
        for case let url as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("DirectDraft.isEnabled") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                readers.append(url.lastPathComponent)
            }
        }
        XCTAssertEqual(readers.sorted(), ["DirectDraftPath.swift", "MailtoCompose.swift", "Server.swift"])
        let server = try String(contentsOf: sources.appendingPathComponent("CheAppleMailMCP/Server.swift"), encoding: .utf8)
        let line = try XCTUnwrap(server.split(separator: "\n", omittingEmptySubsequences: false).firstIndex { $0.contains("DirectDraft.isEnabled") })
        let before = server.split(separator: "\n", omittingEmptySubsequences: false)[..<line]
        let lastCase = try XCTUnwrap(before.last { $0.trimmingCharacters(in: .whitespaces).hasPrefix("case \"") })
        XCTAssertTrue(lastCase.contains("\"create_draft\""), "the server reads it under: \(lastCase)")
        let controller = try String(contentsOf: sources.appendingPathComponent("CheAppleMailMCP/AppleScript/MailController.swift"), encoding: .utf8)
        XCTAssertFalse(controller.contains("DirectDraft"), "the reply and forward implementations never consult it")
    }

    func testExactlySixToolsPublishAnExplicitIMAPChoice() throws {
        var found = Set<String>()
        for tool in CheAppleMailMCPServer.defineTools() {
            guard case .object(let schema) = tool.inputSchema,
                  case .object(let properties)? = schema["properties"],
                  case .object(let choice)? = properties["transport"] else { continue }
            found.insert(tool.name)
            XCTAssertEqual(choice["enum"], .array([.string("mail"), .string("imap")]))
            XCTAssertEqual(choice["default"], .string("mail"))
            if tool.name == "create_draft" {
                for name in ["account_id", "from_name", "reply_to_message_id"] { XCTAssertNotNil(properties[name]) }
                guard case .object(let format)? = properties["format"] else { return XCTFail("missing format") }
                XCTAssertEqual(format["enum"], .array([.string("plain"), .string("html"), .string("markdown")]))
            } else {
                XCTAssertNotNil(properties["expected_message_id"])
            }
        }
        XCTAssertEqual(found, ["mark_read", "flag_email", "copy_email", "move_email", "delete_email", "create_draft"])
    }

    /// The IMAP path of these six tools has only run against test doubles: each description says so
    /// and names the issue where the live result will be recorded (deferred-live-verification.md).
    func testEveryIMAPChoiceCarriesTheNotYetRunCaveat() throws {
        for tool in CheAppleMailMCPServer.defineTools() {
            guard case .object(let schema) = tool.inputSchema,
                  case .object(let properties)? = schema["properties"],
                  properties["transport"] != nil else { continue }
            let text = tool.description ?? ""
            XCTAssertTrue(text.contains("NOT YET RUN AGAINST A REAL MAIL SERVER"), tool.name)
            XCTAssertTrue(text.contains("issue #790"), tool.name)
        }
    }

    // spectra-scenario: local-mail-readers / One mailbox with a quoted comma
    func testParseAddressToolsDoNotRequireMail() async throws {
        for mode in ["auto", "never"] {
            let instance = try await server(mode)
            for (name, expected) in [("extract_name_from_address", "Doe, Jane"),
                                     ("extract_address", "jane@example.invalid")] {
                let text = try await instance.executeToolCall(name: name, arguments: [
                    "address": .string(#""Doe, Jane" <jane@example.invalid>"#)
                ])
                XCTAssertEqual(text, expected)
                do {
                    _ = try await instance.executeToolCall(name: name, arguments: [
                        "address": .string("a@example.invalid, b@example.invalid")])
                    XCTFail("A list cannot be parsed as one address")
                } catch MailError.invalidParameter {}
            }
        }
        XCTAssertEqual(calls.all, [])
    }

    // spectra-scenario: mail-access-policy / Only a deliberate request selects IMAP
    func testInvalidOrUnsupportedTransportNeverDispatches() async throws {
        for mode in ["auto", "never"] {
            let instance = try await server(mode)
            for bad: Value in [.string("IMAP"), .string("smtp"), .string(""), .null, .bool(true),
                               .int(1), .double(1), .string("imapp"), .string("imap "), .array([.string("imap")])] {
                var args = mutation
                args["transport"] = bad
                do {
                    _ = try await instance.executeToolCall(name: "mark_read", arguments: args)
                    XCTFail("unexpected transport")
                } catch MailError.invalidParameter(let text) {
                    // The router's own refusal: the request never reached a tool.
                    XCTAssertTrue(text.hasPrefix("Invalid transport for mark_read"), text)
                }
            }
            do {
                _ = try await instance.executeToolCall(name: "check_for_new_mail",
                                                       arguments: ["transport": .string("imap")])
                XCTFail("unsupported transport")
            } catch MailError.invalidParameter(let text) { XCTAssertTrue(text.contains("transport")) }
        }
        XCTAssertEqual(calls.all, [])
    }

    func testExplicitIMAPDraftOnlyAppendsAndCanBeSubmittedSeparatelyInNever() async throws {
        let session = SendDraftFlowTests.FakeSession()
        let server = try await directServer(.never, session: session)
        var args = appendArgs
        args["from_address"] = args.removeValue(forKey: "account_name")
        args["transport"] = .string("imap")
        args["reply_to_message_id"] = .string("<parent@example.invalid>")
        let created = try await directResult(server, "create_draft", args)
        XCTAssertEqual(created["outcome"] as? String, "appended")
        XCTAssertEqual(session.appendedDrafts.count, 1)
        XCTAssertTrue(session.submitted.isEmpty)
        let id = try XCTUnwrap(created["message_id"] as? String)
        let sent = try await directResult(server, "send_draft", [
            "account_name": .string(sender), "message_id": .string(id)
        ])
        XCTAssertEqual(sent["outcome"] as? String, "submitted")
        XCTAssertEqual(calls.all, ["credential", "session", "credential", "session"])
    }

    // spectra-scenario: message-composition / Markdown is rejected with a named reason
    // spectra-scenario: message-composition / Markdown-mode compose does not claim signature preservation
    // spectra-scenario: message-composition / HTML is rejected with a named reason
    // spectra-scenario: message-composition / Invalid format value is rejected
    func testMailDraftStillRejectsRichTextBeforeAnySideEffect() async throws {
        let instance = try await server("auto")
        do {
            _ = try await instance.executeToolCall(name: "compose_email", arguments: [
                "subject": .string("fixture"), "body": .string("sample"), "to": .array([.string(sender)]),
                "format": .string("markdown")
            ])
            XCTFail("compose_email must reject Markdown before opening Mail")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("markdown"), message)
        }
        for format in ["markdown", "html", "rtf"] {
            for mode: Value? in [nil, .string("mail")] {
                var args: [String: Value] = ["to": .array([.string(sender)]), "subject": .string("test"),
                                              "body": .string("sample"), "format": .string(format)]
                args["transport"] = mode
                do {
                    _ = try await instance.executeToolCall(name: "create_draft", arguments: args)
                    XCTFail("Mail must refuse \(format)")
                } catch MailError.invalidParameter(let message) {
                    XCTAssertTrue(message.contains("plain"), message)
                    if format != "rtf" { XCTAssertTrue(message.contains(format), message) }
                }
            }
        }
        XCTAssertEqual(calls.all, [])
    }

    /// Under `never`, asking for Mail by name is refused like leaving the choice
    /// out: on all six tools that publish the choice, the draft tool included (#798).
    func testNeverRefusesAnExplicitMailTransportOnEveryToolThatOffersTheChoice() async throws {
        let instance = try await server("never")
        // Complete requests, by name: an incomplete one could be refused for another reason.
        let source: [String: Value] = ["id": .string("42"), "account_name": .string("Fixture")]
        let box = source.merging(["mailbox": .string("INBOX")]) { _, new in new }
        let transfer = source.merging(["from_mailbox": .string("INBOX"), "to_mailbox": .string("Archive")]) { _, new in new }
        let requests: [(String, [String: Value])] = [
            ("mark_read", box.merging(["read": .bool(true)]) { _, new in new }),
            ("flag_email", box.merging(["flagged": .bool(true)]) { _, new in new }),
            ("delete_email", box), ("move_email", transfer), ("copy_email", transfer),
            ("create_draft", ["to": .array([.string(sender)]), "subject": .string("Fixture"), "body": .string("offline")]),
        ]
        XCTAssertEqual(Set(requests.map(\.0)), Set(MailToolRoute.mailOrIMAP.names))
        for (name, args) in requests {
            await expectDisabled(instance, name, args.merging(["transport": .string("mail")]) { _, new in new })
            await expectDisabled(instance, name, args)
        }
        XCTAssertEqual(calls.all, [])
    }

    func testIMAPMutationsRequireLocalProofBeforeCredentials() async throws {
        let session = SendDraftFlowTests.FakeSession()
        let instance = try await directServer(.never, session: session)
        for action in ["mark_read", "flag_email", "move_email", "copy_email", "delete_email"] {
            var args: [String: Value] = ["id": .string("42"), "account_name": .string(sender),
                                         "account_id": .string("AAAAAAAA-2222-4333-8444-555555555555"),
                                         "transport": .string("imap")]
            if ["move_email", "copy_email"].contains(action) {
                args["from_mailbox"] = .string("INBOX")
                args["to_mailbox"] = .string("Archive")
            } else {
                args["mailbox"] = .string("INBOX")
            }
            if action == "mark_read" { args["read"] = .bool(true) }
            if action == "flag_email" { args["flagged"] = .bool(true) }
            do {
                _ = try await instance.executeToolCall(name: action, arguments: args)
                XCTFail("missing identity")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("IMAP_REFUSED"), error.localizedDescription)
            }
            await expectDisabled(instance, action, ["transport": .string("mail")])
        }
        XCTAssertEqual(calls.all, [])
        XCTAssertTrue(session.calls.isEmpty)
    }

    // MARK: - Direct transport. The injected services share only this test's
    // directory. A policy failure never needs a user credential or server.
    private func directServer(_ policy: MailAccessPolicy, session: any DirectTransportSession,
                              credential: String? = "test-only") async throws -> CheAppleMailMCPServer {
        let config = """
        {"accounts": [{"account_id": "AAAAAAAA-2222-4333-8444-555555555555", "address": "owner@example.invalid",
         "smtp": {"host": "smtp.example.invalid", "port": 465}, "imap": {"host": "imap.example.invalid", "port": 993},
         "sent_copy": "append", "allowed_from": []}]}
        """
        try Data(config.utf8).write(to: root.appendingPathComponent(DirectTransportConfig.fileName))
        let services = DirectTransportServices(
            stateDirectory: root, password: { [calls] _ in calls.record("credential"); return credential },
            openSession: { [calls] _, _ in calls.record("session"); return session })
        return try await CheAppleMailMCPServer(
            databasePath: root.appendingPathComponent("missing").path,
            classificationDirectory: root, accountMapping: [:], appAccess: policy,
            directTransport: services)
    }

    private var appendArgs: [String: Value] {
        ["account_name": .string(sender), "to": .array([.string(sender)]),
         "subject": .string("Fixture"), "body": .string("offline")]
    }

    private func receiptArgs(_ changes: [String: Value] = [:]) -> [String: Value] {
        let receipt: [String: Value] = [
            "outcome": .string("appended"), "uid": .int(501), "uid_validity": .int(700),
            "message_id": .string("<one@example.invalid>"), "mailbox": .string("INBOX"),
            "notes": .array([])
        ]
        return ["account_name": .string(sender), "account_id": .string("AAAAAAAA-2222-4333-8444-555555555555"),
                "transport": .string("imap"), "mailbox": .string("INBOX"), "read": .bool(true),
                "draft_receipt": .object(receipt.merging(changes) { _, new in new })]
    }

    /// The drafts lookup's own refusal reaches the caller on the receipt path as well (#781):
    /// the session did open, and the reason is the capability's letter case.
    func testADraftReceiptCarriesTheDraftsLookupRefusal() async throws {
        let f = VerifiedIMAPTests.Fixture()
        f.source[0].draft = true
        f.draftsRefusal = "the server lists SPECIAL-USE in another letter case, so the drafts mailbox is not looked up by name"
        let server = try await directServer(.never, session: f)
        do {
            _ = try await server.executeToolCall(name: "mark_read", arguments: receiptArgs())
            XCTFail("the refusal was lost")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("another letter case"), error.localizedDescription)
            XCTAssertFalse(error.localizedDescription.contains("Cannot open the direct transport session"), error.localizedDescription)
        }
        XCTAssertEqual(f.writes.count, 0)
    }

    // spectra-scenario: verified-imap-mutations / Receipt from a newly appended draft
    // spectra-scenario: verified-imap-mutations / Receipt from a newly appended draft / Receipt for UID 501
    func testDraftReceiptSupportsOnlyTheTwoFlagsAfterRecheckingTheRoleAndDraft() async throws {
        let f = VerifiedIMAPTests.Fixture()
        f.source[0].draft = true
        let server = try await directServer(.never, session: f)
        let marked = try await directResult(server, "mark_read", receiptArgs())
        XCTAssertEqual(marked["outcome"] as? String, "confirmed")
        XCTAssertTrue(f.didClose)
        var args = receiptArgs()
        args.removeValue(forKey: "read")
        args["flagged"] = .bool(false)
        let flagged = try await directResult(server, "flag_email", args)
        XCTAssertEqual(flagged["outcome"] as? String, "confirmed")
        XCTAssertEqual(f.writes, ["INBOX 501 seen true", "INBOX 501 flagged false"])
        f.source[0].draft = false
        do {
            _ = try await directResult(server, "mark_read", receiptArgs())
            XCTFail("an ordinary message cannot use a draft receipt")
        } catch { XCTAssertTrue(error.localizedDescription.contains("IMAP_REFUSED")) }
        f.source[0].draft = true
        f.draftRole = "Actual Drafts"
        do {
            _ = try await directResult(server, "flag_email", args)
            XCTFail("a different mailbox cannot use a draft receipt")
        } catch { XCTAssertTrue(error.localizedDescription.contains("IMAP_REFUSED")) }
        XCTAssertEqual(f.writes.count, 2)
    }

    func testUnusableDraftReceiptsDoNotStartAConnection() async throws {
        let f = VerifiedIMAPTests.Fixture()
        let server = try await directServer(.never, session: f)
        var mixed = receiptArgs()
        mixed["id"] = .string("42")
        var noAccount = receiptArgs()
        noAccount.removeValue(forKey: "account_id")
        let bad = [mixed, noAccount, receiptArgs(["outcome": .string("unknown")]),
                   receiptArgs(["uid": .null]), receiptArgs(["uid_validity": .int(0)]),
                   receiptArgs(["uid": .int(4294967295)]), receiptArgs(["uid": .bool(true)]),
                   receiptArgs(["notes": .object([:])]), receiptArgs(["notes": .array([.int(7)])]),
                   receiptArgs(["mailbox": .string("Archive")]), receiptArgs(["message_id": .string("not an ID")])]
        for request in bad {
            do {
                _ = try await server.executeToolCall(name: "mark_read", arguments: request)
                XCTFail("invalid receipt")
            } catch {}
        }
        var deletion = receiptArgs()
        deletion.removeValue(forKey: "read")
        do {
            _ = try await server.executeToolCall(name: "delete_email", arguments: deletion)
            XCTFail("delete must not accept a receipt")
        } catch {}
        XCTAssertEqual(calls.all, [])
        XCTAssertTrue(f.writes.isEmpty)
    }

    /// A receipt stands in for a local row only on the two flag tools: moving
    /// or copying by receipt is refused before a credential is read (#798).
    func testADraftReceiptCannotMoveOrCopy() async throws {
        let f = VerifiedIMAPTests.Fixture()
        f.source[0].draft = true
        let server = try await directServer(.never, session: f)
        for name in ["move_email", "copy_email"] {
            var args = receiptArgs()
            args.removeValue(forKey: "read")
            args.removeValue(forKey: "mailbox")
            args["from_mailbox"] = .string("INBOX")
            args["to_mailbox"] = .string("Archive")
            do {
                _ = try await server.executeToolCall(name: name, arguments: args)
                XCTFail("\(name) accepted a receipt")
            } catch MailError.invalidParameter(let text) {
                XCTAssertTrue(text.contains("draft_receipt"), text)
            }
        }
        XCTAssertEqual(calls.all, [])
        XCTAssertTrue(f.writes.isEmpty)
    }

    /// At the tool's entry: an account that does not agree with the row is
    /// refused before a credential is read (#798 verify). Reached through a
    /// receipt, whose row is the receipt itself; a row from the local index
    /// needs a mail store, which no test here has.
    func testAMutationWhoseAccountDisagreesIsRefusedAtTheToolBeforeTheCredential() async throws {
        let f = VerifiedIMAPTests.Fixture()
        f.source[0].draft = true
        let server = try await directServer(.never, session: f)
        var otherName = receiptArgs()
        otherName["account_name"] = .string("other@example.invalid")
        var unknownAccount = receiptArgs()
        unknownAccount["account_id"] = .string("CCCCCCCC-2222-4333-8444-555555555555")
        for (name, args) in [("account_name is not the configured address", otherName),
                             ("account_id is not configured", unknownAccount)] {
            do {
                _ = try await server.executeToolCall(name: "mark_read", arguments: args)
                XCTFail(name)
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("exact source mailbox"), "\(name): \(error.localizedDescription)")
            }
        }
        XCTAssertEqual(calls.all, [])
        XCTAssertTrue(f.writes.isEmpty)
    }

    /// While another direct operation holds the submission lock, a mutation
    /// reads no credential and opens no session (#798). Reached here through a
    /// receipt; the three tools that need a local row share the same `run`.
    func testAHeldSubmissionLockStopsAMutationBeforeTheCredential() async throws {
        let f = VerifiedIMAPTests.Fixture()
        f.source[0].draft = true
        let server = try await directServer(.never, session: f)
        var flag = receiptArgs()
        flag.removeValue(forKey: "read")
        flag["flagged"] = .bool(true)
        try await SendRecordStore(directory: root).withSubmissionLock {
            for (name, args) in [("mark_read", receiptArgs()), ("flag_email", flag)] {
                do {
                    _ = try await server.executeToolCall(name: name, arguments: args)
                    XCTFail("\(name) ran while the lock was held")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains("Another direct mail operation is in progress"),
                                  error.localizedDescription)
                }
            }
        }
        XCTAssertEqual(calls.all, [])
        XCTAssertTrue(f.writes.isEmpty)
        // Released: the same request goes through.
        let after = try await directResult(server, "mark_read", receiptArgs())
        XCTAssertEqual(after["outcome"] as? String, "confirmed")
    }

    private func directResult(_ server: CheAppleMailMCPServer, _ name: String,
                              _ args: [String: Value]) async throws -> [String: Any] {
        let raw = try await server.executeToolCall(name: name, arguments: args)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
    }

    // spectra-scenario: mail-access-policy / Configured account without an index
    func testExplicitTransportCreatesThenSendsOnlyTheSelectedDraftWithoutMail() async throws {
        for policy: MailAccessPolicy in [.never, .auto] {
            let session = SendDraftFlowTests.FakeSession()
            let server = try await directServer(policy, session: session)
            let stored = try await directResult(server, "append_draft", appendArgs)
            XCTAssertEqual(stored["outcome"] as? String, "appended")
            XCTAssertTrue(session.submitted.isEmpty)
            let id = try XCTUnwrap(stored["message_id"] as? String)
            let sent = try await directResult(server, "send_draft", [
                "account_name": .string(sender), "message_id": .string(id)
            ])
            XCTAssertEqual(sent["outcome"] as? String, "submitted")
            XCTAssertEqual(sent["message_id"] as? String, id)
            XCTAssertEqual(session.appendedDrafts.count, 1)
            XCTAssertEqual(session.submitted.count, 1)
            XCTAssertEqual(session.submitted.first?.to, [sender])
        }
        XCTAssertEqual(calls.all, Array(repeating: ["credential", "session"], count: 4).flatMap { $0 })
    }

    // spectra-scenario: mail-access-policy / Unavailable or uncertain transport
    func testUnavailableDirectTransportNeverRequestsMailOrAnotherAccount() async throws {
        let session = SendDraftFlowTests.FakeSession()
        let server = try await directServer(.never, session: session, credential: nil)
        for (name, args) in [("append_draft", appendArgs),
                             ("send_draft", ["account_name": .string(sender), "message_id": .string("<x@example.invalid>")])] {
            for configured in [false, true] {
                var request = args
                if !configured { request["account_name"] = .string("unknown@example.invalid") }
                do {
                    _ = try await server.executeToolCall(name: name, arguments: request)
                    XCTFail("Unexpected successful direct transport")
                } catch {
                    XCTAssertTrue(error.localizedDescription.contains(configured ? "no stored credential" : "not configured"))
                }
            }
        }
        XCTAssertEqual(calls.all, ["credential", "credential"])
        XCTAssertTrue(session.calls.isEmpty)
    }

    // spectra-scenario: mail-access-policy / Unavailable or uncertain transport
    func testUnknownWritesAreNotRepeatedOrRedirectedToMail() async throws {
        let session = SendDraftFlowTests.FakeSession()
        let server = try await directServer(.auto, session: session)
        session.appendDraftOutcome = .unknown(detail: "lost response")
        let first = try await directResult(server, "append_draft", appendArgs)
        XCTAssertEqual(first["outcome"] as? String, "unknown")
        XCTAssertEqual(session.calls.filter { $0 == "appendDraft:Drafts" }.count, 1)
        XCTAssertTrue(session.submitted.isEmpty)

        // A separate, successful request supplies a draft to test SMTP uncertainty.
        session.appendDraftOutcome = .appended(uid: 1, uidValidity: 1)
        let created = try await directResult(server, "append_draft", appendArgs)
        let id = try XCTUnwrap(created["message_id"] as? String)
        session.submitOutcome = .unknown(detail: "lost response")
        let sent = try await directResult(server, "send_draft", [
            "account_name": .string(sender), "message_id": .string(id)
        ])
        XCTAssertEqual(sent["outcome"] as? String, "unknown")
        XCTAssertEqual(session.submitted.count, 1)
        XCTAssertEqual(session.drafts.count, 1)
        XCTAssertEqual(calls.all, Array(repeating: ["credential", "session"], count: 3).flatMap { $0 })
    }
}
