import XCTest
import Foundation
import CheMCPKit
@testable import CheAppleMailMCP

final class ServerSchemaTests: XCTestCase {

    func testDraftDescriptionsExplainTransientIdsAndTheLiveKeyCaveat() throws {
        for name in ["list_drafts", "update_draft"] {
            let description = try XCTUnwrap(try XCTUnwrap(tool(named: name)).description)
            for phrase in ["ROWID", "autosave", "synchronization", "subject_match", "unique"] {
                XCTAssertTrue(description.contains(phrase), name + ": missing " + phrase)
            }
        }
        let create = try XCTUnwrap(try XCTUnwrap(tool(named: "create_draft")).description)
        XCTAssertTrue(create.contains("window open"))
        XCTAssertTrue(create.contains("Message-ID"))
        XCTAssertTrue(create.contains("both ROWID and RFC Message-ID changed"))
        let update = try XCTUnwrap(tool(named: "update_draft"))
        let properties = try XCTUnwrap(propertiesObject(of: update))
        for name in ["draft_id", "subject_match"] {
            guard let value = properties[name], case .object(let schema) = value,
                  let description = schema["description"], case .string(let text) = description else {
                return XCTFail("missing selector description")
            }
            XCTAssertTrue(text.contains("stable"), name + ": state the identity limit")
        }
    }

    private func tool(named name: String) -> Tool? {
        CheAppleMailMCPServer.defineTools().first { $0.name == name }
    }

    private func propertiesObject(of tool: Tool) -> [String: Value]? {
        guard case .object(let schema) = tool.inputSchema,
              let propsValue = schema["properties"],
              case .object(let props) = propsValue else { return nil }
        return props
    }

    private func requiredArray(of tool: Tool) -> [String]? {
        guard case .object(let schema) = tool.inputSchema,
              let requiredValue = schema["required"],
              case .array(let arr) = requiredValue else { return nil }
        return arr.compactMap { value in
            if case .string(let s) = value { return s }
            return nil
        }
    }

    private func enumValues(on property: Value) -> [String]? {
        guard case .object(let propObj) = property,
              let enumValue = propObj["enum"],
              case .array(let arr) = enumValue else { return nil }
        return arr.compactMap { value in
            if case .string(let s) = value { return s }
            return nil
        }
    }

    private func assertFormatParameter(toolName: String) {
        guard let t = tool(named: toolName) else {
            XCTFail("Tool \(toolName) not found")
            return
        }

        guard let props = propertiesObject(of: t) else {
            XCTFail("Tool \(toolName) missing properties object")
            return
        }
        guard let formatProp = props["format"] else {
            XCTFail("Tool \(toolName) missing 'format' property")
            return
        }

        // Mail composing stays plain. Only explicit IMAP draft creation adds formats.
        let formats = toolName == "create_draft" ? ["plain", "html", "markdown"] : ["plain"]
        XCTAssertEqual(enumValues(on: formatProp), formats, toolName)

        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(
            required.contains("format"),
            "Tool \(toolName) must NOT mark format as required"
        )
    }

    func testComposeEmail_advertisesFormatEnum() {
        assertFormatParameter(toolName: "compose_email")
    }

    func testCreateDraft_advertisesFormatEnum() {
        assertFormatParameter(toolName: "create_draft")
    }

    func testCreateDraft_advertisesCcBccParameters() {
        // #107: create_draft gained optional cc / bcc — both must appear in
        // the schema's properties, and neither may be in `required`.
        guard let t = tool(named: "create_draft"),
              let props = propertiesObject(of: t) else {
            XCTFail("create_draft schema missing")
            return
        }
        XCTAssertNotNil(props["cc"], "create_draft must advertise a cc property")
        XCTAssertNotNil(props["bcc"], "create_draft must advertise a bcc property")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("cc"), "cc must stay optional")
        XCTAssertFalse(required.contains("bcc"), "bcc must stay optional")
    }

    private func descriptionText(of property: Value) -> String? {
        guard case .object(let obj) = property,
              case .string(let text)? = obj["description"] else { return nil }
        return text
    }

    /// #510 — `create_draft` does not thread. The description is what a calling
    /// agent reads before it calls, so it states what is actually known and no
    /// more (PR #514 verify, round 1):
    ///
    /// - this tool sets no `In-Reply-To`/`References`, so a reply drafted here is
    ///   a fresh compose. That is a statement about this tool's code.
    /// - it must NOT say "cannot set": RFC 6068 lets a mailto URL carry
    ///   `In-Reply-To`, this tool just does not build it, and whether Mail honors
    ///   it is untested.
    /// - it must NOT say a `reply_email` draft "stays in the thread": that
    ///   draft's headers were read back, but Mail's conversation view was never
    ///   checked (#43 / #47).
    /// - it names the tool whose draft carries the headers, and what that tool
    ///   lacks, so a caller who needs a sender account is not sent there blind.
    func testCreateDraftDescription_saysItDoesNotThread_andPointsToReplyEmail() {
        guard let t = tool(named: "create_draft") else {
            XCTFail("create_draft tool missing")
            return
        }
        let d = t.description ?? ""
        XCTAssertTrue(d.contains("Does NOT thread"),
                      "create_draft description must state the negative itself, not just mention the headers (#510)")
        XCTAssertTrue(d.contains("sets no In-Reply-To/References"),
                      "create_draft description must name the threading headers it does not set (#510)")
        XCTAssertTrue(d.contains("reply_email"),
                      "create_draft description must point to reply_email for replies (#510)")
        XCTAssertTrue(d.contains("save_as_draft"),
                      "create_draft description must name reply_email's draft mode (#510)")
        XCTAssertTrue(d.contains("no from_address"),
                      "create_draft description must say what reply_email lacks (#510)")
        XCTAssertTrue(d.contains("has not been tested"),
                      "create_draft description must keep the untested mailto In-Reply-To caveat (#510)")
        XCTAssertFalse(d.contains("original message's account"),
                       "which account Mail replies from is Mail's choice and was not verified (#510)")
        XCTAssertFalse(d.contains("cannot set"),
                       "mailto can carry In-Reply-To (RFC 6068); 'cannot' is an over-claim (#510)")
        XCTAssertFalse(d.contains("stays in the thread"),
                       "a reply_email draft's conversation-view grouping was never verified (#43/#47)")
    }

    /// #510 — `reply_all: true` used to fail at AppleScript compile time, before
    /// Mail was touched, so it could never send. Now that it compiles, the default
    /// `save_as_draft: false` SENDS to every recipient of the original. The schema
    /// a calling agent reads must say so.
    func testReplyEmail_replyAllDescription_warnsASendReachesEveryRecipient() {
        guard let t = tool(named: "reply_email"),
              let props = propertiesObject(of: t),
              let replyAll = props["reply_all"],
              let d = descriptionText(of: replyAll) else {
            XCTFail("reply_email reply_all property description missing")
            return
        }
        XCTAssertTrue(d.contains("SENT to every recipient"),
                      "reply_all must warn that a send reaches every recipient of the original (#510)")
        XCTAssertTrue(d.contains("save_as_draft"),
                      "reply_all must point to save_as_draft as the way to review first (#510)")
        XCTAssertTrue((t.description ?? "").contains("no from_address"),
                      "reply_email must say it has no from_address, since create_draft sends callers here (#510)")
        XCTAssertTrue((t.description ?? "").contains("#461"),
                      "reply_email must tell callers to read a saved draft back, since #461 is unresolved (#510)")
        XCTAssertTrue(d.contains("not yet checked live"),
                      "reply_all must say the send reach is the worst case and not yet checked live (#510)")
    }

    func testReplyEmail_advertisesFormatEnum() {
        assertFormatParameter(toolName: "reply_email")
    }

    func testForwardEmail_advertisesFormatEnum() {
        assertFormatParameter(toolName: "forward_email")
    }

    // MARK: - check_for_new_mail / synchronize_account account_id escape hatch (#191)

    /// Both action tools must advertise an optional `account_id` (the escape hatch the
    /// #176 sweep gave the 14 message tools); account_name stays required only where it
    /// was before (synchronize_account), never account_id.
    func testCheckForNewMail_advertisesOptionalAccountId() {
        guard let t = tool(named: "check_for_new_mail"), let props = propertiesObject(of: t) else {
            XCTFail("check_for_new_mail schema missing"); return
        }
        XCTAssertNotNil(props["account_id"], "check_for_new_mail must advertise account_id (#191)")
        XCTAssertNotNil(props["account_name"], "check_for_new_mail must still advertise account_name")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("account_id"), "account_id must stay optional")
        XCTAssertFalse(required.contains("account_name"), "check_for_new_mail account_name stays optional (check-all)")
    }

    func testSynchronizeAccount_advertisesOptionalAccountId() {
        guard let t = tool(named: "synchronize_account"), let props = propertiesObject(of: t) else {
            XCTFail("synchronize_account schema missing"); return
        }
        XCTAssertNotNil(props["account_id"], "synchronize_account must advertise account_id (#191)")
        XCTAssertNotNil(props["account_name"], "synchronize_account must still advertise account_name")
        // #191 verify R1: account_id is a genuine standalone escape hatch, so account_name
        // is NO LONGER unconditionally required — the handler enforces "at least one of
        // account_name / account_id" instead. Neither is in the schema `required` list.
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("account_name"),
                       "account_name must be optional now (account_id-only sync is allowed, #191 verify)")
        XCTAssertFalse(required.contains("account_id"), "account_id must stay optional")
    }

    // MARK: - get_account_info / list_mailboxes account_id escape hatch (#202)

    /// The two read tools the #176/#191 sweep missed must advertise the same
    /// optional `account_id` escape hatch so an email-form account_name (or a
    /// UUID-only caller) can be served. account_name stays where it was.
    func testGetAccountInfo_advertisesOptionalAccountId() {
        guard let t = tool(named: "get_account_info"), let props = propertiesObject(of: t) else {
            XCTFail("get_account_info schema missing"); return
        }
        XCTAssertNotNil(props["account_id"], "get_account_info must advertise account_id (#202)")
        XCTAssertNotNil(props["account_name"], "get_account_info must still advertise account_name")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("account_id"), "account_id must stay optional")
    }

    func testListMailboxes_advertisesOptionalAccountId() {
        guard let t = tool(named: "list_mailboxes"), let props = propertiesObject(of: t) else {
            XCTFail("list_mailboxes schema missing"); return
        }
        XCTAssertNotNil(props["account_id"], "list_mailboxes must advertise account_id (#202)")
        XCTAssertNotNil(props["account_name"], "list_mailboxes must still advertise account_name")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("account_id"), "account_id must stay optional")
    }

    // MARK: - #177 summary projection + batch message_id

    /// #177: the `search_emails` `projection` enum must advertise `summary`.
    /// Source-scan (the schema `Value` navigation is ambiguous to type-check).
    func testSearchEmails_projectionAdvertisesSummary() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)
        XCTAssertTrue(source.contains("'summary' (envelope"),
                      "search_emails projection schema must advertise the 'summary' triage shape (#177)")
    }

    /// #177: the `export_emails_markdown` schema must advertise `skip_message_ids_path`.
    func testExportEmailsMarkdown_advertisesSkipMessageIdsPath() {
        guard let t = tool(named: "export_emails_markdown"), let props = propertiesObject(of: t) else {
            XCTFail("export_emails_markdown schema missing"); return
        }
        XCTAssertNotNil(props["skip_message_ids_path"],
                        "export_emails_markdown must advertise skip_message_ids_path (#177)")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("skip_message_ids_path"), "skip_message_ids_path is optional")
    }

    // #177: LocalReadPolicyTests exercises message_id on both batch response paths.

    // MARK: - reply_email new optional params (issue #33)

    func testReplyEmail_advertisesCcAdditionalAttachmentsAndSaveAsDraft() throws {
        guard let tool = tool(named: "reply_email"),
              let props = propertiesObject(of: tool),
              let required = requiredArray(of: tool) else {
            XCTFail("reply_email schema missing or malformed")
            return
        }

        XCTAssertNotNil(props["cc_additional"], "reply_email schema MUST advertise `cc_additional`")
        XCTAssertNotNil(props["attachments"], "reply_email schema MUST advertise `attachments`")
        XCTAssertNotNil(props["save_as_draft"], "reply_email schema MUST advertise `save_as_draft`")

        // Required list must NOT change (backward compat).
        XCTAssertEqual(
            Set(required),
            Set(["id", "mailbox", "account_name", "body"]),
            "reply_email required params MUST stay {id, mailbox, account_name, body}; new params are optional"
        )
    }

    // MARK: - parseBodyFormat (handler dispatch behavior)

    func testParseBodyFormat_nilReturnsPlain() throws {
        XCTAssertEqual(try parseBodyFormat(nil), .plain)
    }

    func testParseBodyFormat_emptyReturnsPlain() throws {
        XCTAssertEqual(try parseBodyFormat(""), .plain)
    }

    func testParseBodyFormat_validValues() throws {
        XCTAssertEqual(try parseBodyFormat("plain"), .plain)
        // markdown / html are refused BY NAME (#304) — see
        // ComposeRefusalTests.testParseBodyFormat_rejectsRichTextByName.
    }

    func testParseBodyFormat_invalidValueThrows() {
        XCTAssertThrowsError(try parseBodyFormat("rtf")) { error in
            guard let mailErr = error as? MailError,
                  case .invalidParameter(let msg) = mailErr else {
                XCTFail("Expected MailError.invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("plain"), "error message must name the permitted value")
            XCTAssertTrue(msg.contains("rtf"), "error message must include the offending value")
        }
    }

    // MARK: - requireMessageId (#50 — id injection hardening)

    private func assertInvalidMessageId(_ arguments: [String: Value],
                                        expectedFragment: String,
                                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try requireMessageId(arguments), file: file, line: line) { error in
            guard let mailErr = error as? MailError,
                  case .invalidParameter(let msg) = mailErr else {
                XCTFail("Expected MailError.invalidParameter, got \(error)", file: file, line: line)
                return
            }
            XCTAssertTrue(msg.contains(expectedFragment),
                          "error '\(msg)' must contain '\(expectedFragment)'",
                          file: file, line: line)
        }
    }

    func testRequireMessageId_acceptsValidNumericString() throws {
        XCTAssertEqual(try requireMessageId(["id": .string("123")]), "123")
        XCTAssertEqual(try requireMessageId(["id": .string("0")]), "0")
        // Mail.app message IDs are Int64-range; verify large values pass.
        XCTAssertEqual(try requireMessageId(["id": .string("9223372036854775807")]),
                       "9223372036854775807")  // Int64.max
    }

    func testRequireMessageId_missingKeyThrows() {
        assertInvalidMessageId([:], expectedFragment: "required")
    }

    func testRequireMessageId_emptyStringThrows() {
        assertInvalidMessageId(["id": .string("")], expectedFragment: "non-empty")
    }

    func testRequireMessageId_nonNumericStringThrows() {
        assertInvalidMessageId(["id": .string("abc")], expectedFragment: "abc")
        assertInvalidMessageId(["id": .string("12abc")], expectedFragment: "12abc")
        assertInvalidMessageId(["id": .string("12.5")], expectedFragment: "12.5")
    }

    func testRequireMessageId_injectionAttemptThrows() {
        // Issue #50 attack vector: AppleScript predicate-injection via crafted id.
        // Without validation, this would interpolate as
        //   `whose id is 123 whose subject is "x" or true or whose name is`
        // and `or true` short-circuits returning the wrong message.
        assertInvalidMessageId(
            ["id": .string("123 whose subject is \"x\" or true")],
            expectedFragment: "whose subject"
        )
    }

    func testRequireMessageId_whitespaceTrimmedRejected() {
        // Strict: leading/trailing whitespace not accepted (Int("123 ") returns nil
        // because Swift's Int initializer doesn't trim).
        assertInvalidMessageId(["id": .string("123 ")], expectedFragment: "123 ")
        assertInvalidMessageId(["id": .string(" 123")], expectedFragment: " 123")
    }

    func testRequireMessageId_nonStringTypeThrows() {
        // arguments["id"] returns nil for missing key; non-string Value types
        // also return nil from .stringValue accessor → same path as missing.
        assertInvalidMessageId(["id": .int(123)], expectedFragment: "required")
        assertInvalidMessageId(["id": .bool(true)], expectedFragment: "required")
        assertInvalidMessageId(["id": .null], expectedFragment: "required")
    }

    // MARK: - decodeAccountId (#111 — non-string account_id silent-degrade)

    func testDecodeAccountId_stringValueReturned() {
        XCTAssertEqual(
            decodeAccountId(["account_id": .string("UUID-A")], tool: "save_attachment"),
            "UUID-A")
    }

    func testDecodeAccountId_absentKeyReturnsNil() {
        // No account_id supplied — legitimate "use the legacy path", no warning.
        XCTAssertNil(decodeAccountId([:], tool: "save_attachment"))
    }

    func testDecodeAccountId_explicitNullReturnsNil() {
        // JSON null is an explicit "no account_id" — nil, no warning.
        XCTAssertNil(decodeAccountId(["account_id": .null], tool: "save_attachment"))
    }

    func testDecodeAccountId_nonStringTypesReturnNil() {
        // Present-but-non-string: the #111 silent-degrade trap. decodeAccountId
        // returns nil (falls back to account_name) AND emits a stderr warning —
        // the return contract is pinned here; the warning is a stderr side effect.
        XCTAssertNil(decodeAccountId(["account_id": .int(12345)], tool: "save_attachment"))
        XCTAssertNil(decodeAccountId(["account_id": .bool(true)], tool: "mark_read"))
        XCTAssertNil(decodeAccountId(["account_id": .double(3.14)], tool: "move_email"))
        XCTAssertNil(decodeAccountId(["account_id": .array([.string("x")])], tool: "delete_email"))
    }

    func testDecodeAccountId_emptyStringReturnedVerbatim() {
        // Empty string is still a string — returned as-is; resolveMsgRef /
        // resolveMailboxRef treat "" the same as nil downstream (the !isEmpty guard).
        XCTAssertEqual(decodeAccountId(["account_id": .string("")], tool: "save_attachment"), "")
    }

    /// Capture everything written to stderr (fd 2) while `body` runs. The #111
    /// fix's whole purpose is a *side effect* (the `WARN:` line) — a
    /// return-value-only assertion cannot tell the fix from its absence, so the
    /// two tests below redirect fd 2 through a pipe to pin the warning itself.
    private func captureStderr(_ body: () -> Void) -> String {
        let pipe = Pipe()
        let savedFD = dup(STDERR_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        body()
        dup2(savedFD, STDERR_FILENO)
        close(savedFD)
        try? pipe.fileHandleForWriting.close()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self)
    }

    func testDecodeAccountId_nonStringEmitsStderrWarning() {
        // A present-but-non-string account_id MUST produce an actionable stderr
        // warning — not degrade silently (the #111 defect). Pins the write
        // against a future edit that drops it or blanks the message.
        let captured = captureStderr {
            _ = decodeAccountId(["account_id": .int(12345)], tool: "save_attachment")
        }
        XCTAssertTrue(captured.contains("WARN:"), "expected a WARN line, got: \(captured)")
        XCTAssertTrue(captured.contains("save_attachment"), "warning must name the offending tool")
        XCTAssertTrue(captured.contains("integer"), "warning must name the received type")
    }

    func testDecodeAccountId_nullAndAbsentEmitNoWarning() {
        // Explicit JSON null and an absent key both legitimately mean "no
        // account_id supplied" — they must stay silent. Pins the `isNull`
        // guard against removal, which would spuriously warn on every null.
        XCTAssertEqual(
            captureStderr { _ = decodeAccountId(["account_id": .null], tool: "save_attachment") },
            "", "explicit JSON null must not warn")
        XCTAssertEqual(
            captureStderr { _ = decodeAccountId([:], tool: "save_attachment") },
            "", "absent account_id must not warn")
    }

    // MARK: - fastPathFallthroughLog (#100 — observability for the nil-return branch)

    func testFastPathFallthroughLog_rowIdNotIndexedIsNeutralMiss() {
        // The nil-return branch fires legitimately for every EWS/Exchange
        // account — the message must read as a neutral "miss", never "failed".
        let line = fastPathFallthroughLog(tool: "get_email", rowId: 273214, reason: .rowIdNotIndexed)
        XCTAssertTrue(line.contains("fast path miss"), "got: \(line)")
        XCTAssertTrue(line.contains("get_email"))
        XCTAssertTrue(line.contains("rowId=273214"))
        XCTAssertTrue(line.contains("Envelope Index"))
        XCTAssertTrue(line.contains("EWS/Exchange"), "must flag the legitimate #9 case")
        XCTAssertFalse(line.contains("failed"), "nil-return is a miss, not a failure — must not cry wolf")
        XCTAssertTrue(line.hasSuffix("\n"))
    }

    func testFastPathFallthroughLog_errorReportsDetail() {
        let line = fastPathFallthroughLog(tool: "get_email", rowId: 99,
                                          reason: .error("emlx file not found"))
        XCTAssertTrue(line.contains("fast path failed"), "got: \(line)")
        XCTAssertTrue(line.contains("emlx file not found"))
        XCTAssertTrue(line.contains("rowId=99"))
    }

    func testFastPathFallthroughLog_perItemSuffix() {
        let single = fastPathFallthroughLog(tool: "get_email", rowId: 1, reason: .rowIdNotIndexed)
        XCTAssertTrue(single.hasSuffix("AppleScript\n"), "single-item form has no 'for this item'")
        let batch = fastPathFallthroughLog(tool: "get_emails_batch", rowId: 1,
                                           reason: .rowIdNotIndexed, perItem: true)
        XCTAssertTrue(batch.hasSuffix("AppleScript for this item\n"))
    }

    func testFastPathFallthroughLog_errorByteEquivalentToLegacyInline() {
        // The `.error` case must reproduce the pre-#100 inline catch-branch
        // strings byte-for-byte, so routing the throw path through the helper
        // is a pure refactor.
        let rowId = 42
        let detail = "boom"
        XCTAssertEqual(
            fastPathFallthroughLog(tool: "get_email", rowId: rowId, reason: .error(detail)),
            "SQLite get_email fast path failed for rowId=\(rowId): "
                + "\(detail); falling through to AppleScript\n")
        XCTAssertEqual(
            fastPathFallthroughLog(tool: "get_emails_batch", rowId: rowId,
                                   reason: .error(detail), perItem: true),
            "SQLite get_emails_batch fast path failed for rowId=\(rowId): "
                + "\(detail); falling through to AppleScript for this item\n")
    }

    func testLogFastPathFallthrough_writesToStderr() {
        // The whole point of #100 is that the nil-return fall-through is no
        // longer silent — pin the actual stderr write.
        let captured = captureStderr {
            logFastPathFallthrough(tool: "get_email", rowId: 555, reason: .rowIdNotIndexed)
        }
        XCTAssertTrue(captured.contains("fast path miss"), "got: \(captured)")
        XCTAssertTrue(captured.contains("rowId=555"))
    }

    // MARK: - saveAttachmentAppleEventHint (#103 — actionable -10000 error)

    func testSaveAttachmentAppleEventHint_minus10000_probabilistic() {
        // localCopyConfirmedMissing=false → Tier 1 did not independently prove
        // the cause, so the message is hedged ("usually").
        let msg = saveAttachmentAppleEventHint(
            code: -10000, accountName: "owner@example.invalid",
            rawMessage: "Mail got an error: AppleEvent handler failed.",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("save_attachment failed"), "got: \(msg)")
        XCTAssertTrue(msg.contains("-10000"))
        XCTAssertTrue(msg.contains("Mail got an error: AppleEvent handler failed."),
                      "must echo the raw AppleScript message")
        XCTAssertTrue(msg.contains("owner@example.invalid"), "recovery step must name the account")
        XCTAssertTrue(msg.contains("synchronize_account"), "must cross-reference the MCP tool")
        XCTAssertTrue(msg.contains("Rebuild"))
        XCTAssertTrue(msg.contains("usually"), "unconfirmed cause must stay hedged")
    }

    func testSaveAttachmentAppleEventHint_minus10000_definitiveWhenConfirmedMissing() {
        // localCopyConfirmedMissing=true → Tier 1 already threw attachmentNotFound,
        // so the MCP states the cause definitively, not "usually".
        let msg = saveAttachmentAppleEventHint(
            code: -10000, accountName: "owner@example.invalid",
            rawMessage: "AppleEvent handler failed.",
            localCopyConfirmedMissing: true) ?? ""
        XCTAssertTrue(msg.contains("already confirmed"), "got: \(msg)")
        XCTAssertTrue(msg.contains("absent from the local Mail store"))
        XCTAssertFalse(msg.contains("usually"), "a confirmed cause must not be hedged")
    }

    func testSaveAttachmentAppleEventHint_unknownCodesReturnNil() {
        // #173 widened the hint to -10000 / -1719 / -1728. Any OTHER code
        // still rethrows unchanged so unanticipated diagnostics are not masked.
        XCTAssertNil(saveAttachmentAppleEventHint(
            code: 0, accountName: "a@b.com", rawMessage: "", localCopyConfirmedMissing: false))
        XCTAssertNil(saveAttachmentAppleEventHint(
            code: -1700, accountName: "a@b.com", rawMessage: "coercion failed",
            localCopyConfirmedMissing: false))
    }

    // MARK: - saveAttachmentAppleEventHint #173 expansion (-1719 / -1728)

    func testSaveAttachmentAppleEventHint_minus1719_actionable() {
        let msg = saveAttachmentAppleEventHint(
            code: -1719, accountName: "Google",
            rawMessage: "Can't get mailbox 1 of account id \"E51B96AC\" whose name = \"[Gmail]/全部郵件\". Invalid index.",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("-1719"), "got: \(msg)")
        XCTAssertTrue(msg.contains("Invalid index"),
                      "must echo the raw AppleScript message so diagnostics are not masked")
        XCTAssertTrue(msg.contains("account_id"),
                      "recovery must point at the UUID disambiguation parameter")
        XCTAssertTrue(msg.contains("search_emails"),
                      "recovery must anchor the mailbox string to search_emails output")
    }

    func testSaveAttachmentAppleEventHint_minus1728_explainsNamespaceMismatch() {
        let msg = saveAttachmentAppleEventHint(
            code: -1728, accountName: "kiki@example.com",
            rawMessage: "Can't get account \"kiki@example.com\".",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("-1728"), "got: \(msg)")
        XCTAssertTrue(msg.contains("Can't get account"),
                      "must echo the raw AppleScript message")
        XCTAssertTrue(msg.contains("account_id"),
                      "recovery must point at the UUID parameter")
        XCTAssertTrue(msg.contains("list_accounts"),
                      "recovery must say where to discover the UUID")
        XCTAssertTrue(msg.lowercased().contains("description"),
                      "must explain account_name matches Mail's account description, not the email")
    }

    // MARK: - Hint discrimination on the failing object class (verify PR #187)
    //
    // -1719 fires for any zero-match `first … whose` filter and -1728 for any
    // failed named access — a single asserted cause per code misdirects
    // recovery. The hint must route on the object class the raw AppleScript
    // message names, with precedence message → mailbox → account.

    func testHint_minus1719_staleMessageId_routesToSearchEmailsRefresh() {
        let msg = saveAttachmentAppleEventHint(
            code: -1719, accountName: "Google",
            rawMessage: "Can't get message 1 of mailbox \"全部郵件\" of mailbox \"[Gmail]\" of account id \"E51B96AC\". Invalid index.",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("MESSAGE"),
                      "a message-lookup failure must be attributed to the message, not the mailbox; got:\n\(msg)")
        XCTAssertTrue(msg.contains("stale"),
                      "must explain the id may be stale")
        XCTAssertTrue(msg.contains("Re-run search_emails"),
                      "recovery must be a fresh search, not mailbox debugging")
    }

    func testHint_minus1728_missingChainSegment_routesToMailboxNotAccount() {
        // Post-#174, a missing nested segment fails as NAMED access → -1728
        // ("Can't get mailbox \"X\" of …") — the old code-keyed hint lectured
        // about the account namespace, which cannot help here.
        let msg = saveAttachmentAppleEventHint(
            code: -1728, accountName: "Google",
            rawMessage: "Can't get mailbox \"草稿\" of mailbox \"[Gmail]\" of account id \"E51B96AC\".",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("MAILBOX"),
                      "-1728 naming a mailbox must route to mailbox guidance; got:\n\(msg)")
        XCTAssertTrue(msg.contains("list_mailboxes"))
        XCTAssertFalse(msg.contains("ACCOUNT selector"),
                       "must not lecture about the account namespace when the mailbox failed")
    }

    func testHint_unrecognizedRawMessage_fallsBackToHedgedCombined() {
        let msg = saveAttachmentAppleEventHint(
            code: -1719, accountName: "Google",
            rawMessage: "Some opaque AppleScript failure.",
            localCopyConfirmedMissing: false) ?? ""
        XCTAssertTrue(msg.contains("could not be resolved"),
                      "unrecognized raw text must get the hedged combined hint; got:\n\(msg)")
        XCTAssertTrue(msg.contains("Some opaque AppleScript failure."),
                      "raw message must still be echoed")
    }

    func testSaveAttachmentAppleEventHint_minus10000_textUnchangedBy173() {
        // The #103 contract for -10000 must stay BYTE-identical through the
        // #173 guard widening — full golden-string compare for both variants
        // (verify PR #187 finding 6: keyword locks let wording drift).
        let hedged = saveAttachmentAppleEventHint(
            code: -10000, accountName: "a@b", rawMessage: "x",
            localCopyConfirmedMissing: false)
        XCTAssertEqual(hedged, """
        save_attachment failed: Mail.app's save-attachment handler raised an error \
        (-10000, AppleEvent handler failed — "x"). For save_attachment this usually \
        means the attachment's binary is not in the local Mail cache and Mail.app \
        could not re-fetch it from the IMAP server. Recovery options:
        (1) Re-fetch the message: call the synchronize_account MCP tool for \
        "a@b" (or in Mail.app: Mailbox menu → Take All Accounts Online, then \
        Synchronize "a@b"), then retry save_attachment.
        (2) In Mail.app: select the affected mailbox, then Mailbox menu → Rebuild.
        (3) Manual fallback: open the message in Mail.app and use the attachment's \
        "Save Attachment…" / drag-out, which forces Mail.app to fetch the binary.
        If the local copy IS present, check free space in the server's temporary \
        directory, where Mail saves into a private stage first (#402).
        """)
        let confirmed = saveAttachmentAppleEventHint(
            code: -10000, accountName: "a@b", rawMessage: "x",
            localCopyConfirmedMissing: true)
        XCTAssertEqual(confirmed, """
        save_attachment failed: Mail.app's save-attachment handler raised an error \
        (-10000, AppleEvent handler failed — "x"). The SQLite + .emlx fast path \
        already confirmed the attachment's binary is absent from the local Mail \
        store (no inline copy in the .emlx, no externalised copy in the Attachments \
        cache), so Mail.app had to re-fetch it from the IMAP server — and that \
        fetch failed. Recovery options:
        (1) Re-fetch the message: call the synchronize_account MCP tool for \
        "a@b" (or in Mail.app: Mailbox menu → Take All Accounts Online, then \
        Synchronize "a@b"), then retry save_attachment.
        (2) In Mail.app: select the affected mailbox, then Mailbox menu → Rebuild.
        (3) Manual fallback: open the message in Mail.app and use the attachment's \
        "Save Attachment…" / drag-out, which forces Mail.app to fetch the binary.
        If the local copy IS present, check free space in the server's temporary \
        directory, where Mail saves into a private stage first (#402).
        """)
    }

    // MARK: - save_attachment handler wiring (verify PR #187 finding 7)
    //
    // resolveAccountIdForTool is unit-tested in isolation; this
    // structural pin (same discipline as #139's MailboxCrudScriptBuilderTests)
    // catches the "handler stopped threading the resolver's result" regression
    // that the isolated unit tests cannot see.

    func testSaveAttachmentHandler_threadsResolvedAccountId() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // CheAppleMailMCPTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)
        guard let caseStart = source.range(of: "case \"save_attachment\":") else {
            XCTFail("save_attachment case not found in Server.swift")
            return
        }
        let tail = source[caseStart.upperBound...]
        let caseBody = tail.range(of: "\n        case \"").map { String(tail[..<$0.lowerBound]) }
            ?? String(tail)
        XCTAssertTrue(caseBody.contains("resolveAccountId("),
                      "handler must call the resolver before Tier 2")
        XCTAssertTrue(caseBody.contains("accountId: resolvedAccountId"),
                      "handler must thread the resolver's result into saveAttachment")
    }

    // MARK: - chokepoint email→UUID handler wiring (#176)
    //
    // #176 generalized resolveAccountIdForTool across the AppleScript-routed
    // write handlers. These structural pins (same discipline as #139/#178/#187)
    // catch a handler silently reverting to raw decodeAccountId, which would
    // re-open the -1728 email→description gap for that tool.

    func testWriteHandlers_threadResolveAccountIdForTool() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)

        func caseBody(_ tool: String) -> String? {
            guard let start = source.range(of: "case \"\(tool)\":") else { return nil }
            let tail = source[start.upperBound...]
            return tail.range(of: "\n        case \"").map { String(tail[..<$0.lowerBound]) } ?? String(tail)
        }

        // ALL 14 AppleScript-routed handlers threaded in #176 — full regression
        // net (verify PR #190 finding: a 4/14 sample let 10 handlers silently
        // revert). list_drafts is included explicitly: it is the one wrapped
        // tool that does NOT route through resolveAccountRef (its own
        // ListDraftsScriptBuilder), so it is least transitively protected.
        for tool in ["mark_read", "flag_email", "set_flag_color", "set_background_color",
                     "mark_as_junk", "move_email", "copy_email", "delete_email",
                     "reply_email", "forward_email", "redirect_email",
                     "create_mailbox", "delete_mailbox", "list_drafts"] {
            guard let body = caseBody(tool) else {
                XCTFail("\(tool) case not found in Server.swift"); continue
            }
            XCTAssertTrue(
                body.contains("try resolveAccountId(accountId: decodeAccountId"),
                "\(tool) handler must thread resolveAccountId over decodeAccountId (#176); "
                + "a raw decodeAccountId re-opens the -1728 email→description gap")
        }
    }

    /// #202: the two read handlers the #176/#191 sweep missed must thread
    /// resolveAccountIdForTool too — structural pin so a future edit can't drop
    /// the email→UUID wiring (which re-opens the -1728 / silent return-all gap).
    func testReadHandlers202_threadResolveAccountIdForTool() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)

        func caseBody(_ tool: String) -> String? {
            guard let start = source.range(of: "case \"\(tool)\":") else { return nil }
            let tail = source[start.upperBound...]
            return tail.range(of: "\n        case \"").map { String(tail[..<$0.lowerBound]) } ?? String(tail)
        }

        for tool in ["get_account_info", "list_mailboxes"] {
            guard let body = caseBody(tool) else {
                XCTFail("\(tool) case not found in Server.swift"); continue
            }
            XCTAssertTrue(
                body.contains("try resolveAccountId(accountId: decodeAccountId"),
                "\(tool) handler must thread resolveAccountId over decodeAccountId (#202)")
        }
    }

    /// #191: the two action handlers must thread resolveAccountId too (structural
    /// pin, same discipline — they use gated forms not matched by the #176 literal above).
    /// Locks the email→UUID wiring so a future edit can't silently revert to a bare
    /// description selector. (Handler behaviour isn't actor-unit-testable; resolveAccountIdForTool
    /// itself is covered by the #176 suite — this pins that the wiring stays connected.)
    func testSyncCheckHandlers_threadResolveAccountIdForTool() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)

        // Bound the case body to the NEXT case; a missing next-case sentinel returns nil
        // (XCTFail below) rather than falling back to the whole file — otherwise the
        // assertions could false-pass on resolveAccountIdForTool from an unrelated handler
        // (#191 verify R2 finding 10). Both target tools are mid-switch, so the sentinel
        // is always present; this guards against a future edit moving them to the end.
        func caseBody(_ tool: String) -> String? {
            guard let start = source.range(of: "case \"\(tool)\":") else { return nil }
            let tail = source[start.upperBound...]
            guard let next = tail.range(of: "\n        case \"") else { return nil }
            return String(tail[..<next.lowerBound])
        }

        for tool in ["check_for_new_mail", "synchronize_account"] {
            guard let body = caseBody(tool) else {
                XCTFail("\(tool) case body not bounded in Server.swift (missing next-case sentinel)"); continue
            }
            XCTAssertTrue(body.contains("resolveAccountId("),
                          "\(tool) handler must thread resolveAccountId (#191); a raw "
                          + "decodeAccountId / bare account_name re-opens the -1728 email→description gap")
            XCTAssertTrue(body.contains("accountId:"),
                          "\(tool) handler must pass the resolved accountId into the controller method (#191)")
        }
    }

    // MARK: - attachment destination (#178, #402 — authorize and safely create before either tier)

    func testEnsureSaveDestinationDirectory_createsMissingParent() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ensuredir-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        // Nested parent that does not exist yet.
        let savePath = base.appendingPathComponent("a/b/c/report.pdf").path
        let parent = URL(fileURLWithPath: savePath).deletingLastPathComponent().path
        XCTAssertFalse(fm.fileExists(atPath: parent), "precondition: parent absent")

        try AttachmentDestination(savePath: savePath, allowedRoots: [NSTemporaryDirectory()])

        var isDir: ObjCBool = false
        XCTAssertTrue(fm.fileExists(atPath: parent, isDirectory: &isDir) && isDir.boolValue,
                      "parent directory must exist after ensure")
    }

    func testEnsureSaveDestinationDirectory_idempotentOnExisting() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ensuredir-\(UUID().uuidString)")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let savePath = base.appendingPathComponent("report.pdf").path
        // Parent (base) already exists — must not throw, must not disturb it.
        XCTAssertNoThrow(try AttachmentDestination(savePath: savePath, allowedRoots: [NSTemporaryDirectory()]))
        XCTAssertNoThrow(try AttachmentDestination(savePath: savePath, allowedRoots: [NSTemporaryDirectory()]))  // twice = idempotent
    }

    func testEnsureSaveDestinationDirectory_rejectsMalformedPaths() throws {
        // verify PR #189 / DA finding: empty / relative / trailing-slash save_path
        // makes deletingLastPathComponent resolve to cwd or strip the leaf, so the
        // claimed "mkdir -p makes a later -10000 trustworthy" invariant would be
        // false. These must be rejected at the boundary as invalidParameter.
        for bad in ["", "report.pdf", "relative/sub/report.pdf", "/tmp/wantdir/"] {
            XCTAssertThrowsError(try AttachmentDestination(savePath: bad, allowedRoots: [NSTemporaryDirectory()]),
                                 "must reject malformed save_path \"\(bad)\"") { error in
                guard case AttachmentDestinationError.rejected = error else {
                    XCTFail("expected AttachmentDestinationError.rejected for \"\(bad)\", got \(error)")
                    return
                }
                let msg = error.localizedDescription
                XCTAssertTrue(msg.contains("save_path") && msg.contains("absolute"),
                              "error must explain the absolute-file-path requirement; got: \(msg)")
            }
        }
    }

    func testEnsureSaveDestinationDirectory_throwsActionableWhenParentUnwritable() throws {
        // verify PR #189 codex MEDIUM: an existing-but-unwritable parent makes
        // createDirectory a no-op success yet the write still fails → Tier 2's
        // misleading -10000. Must surface as actionable operationFailed instead.
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ensuredir-\(UUID().uuidString)")
        let ro = base.appendingPathComponent("ro")
        try fm.createDirectory(at: ro, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: ro.path)  // r-x, no write
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ro.path)
            try? FileManager.default.removeItem(at: base)
        }
        let savePath = ro.appendingPathComponent("report.pdf").path

        XCTAssertThrowsError(try AttachmentDestination(savePath: savePath, allowedRoots: [NSTemporaryDirectory()])) { error in
            guard case AttachmentDestinationError.io = error else {
                XCTFail("expected AttachmentDestinationError.io, got \(error)")
                return
            }
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("writable"),
                          "error must name the writability problem; got: \(msg)")
        }
    }

    func testEnsureSaveDestinationDirectory_throwsActionableWhenParentUncreatable() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ensuredir-\(UUID().uuidString)")
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        // Make a FILE, then try to use a path *under* that file as a directory —
        // createDirectory(withIntermediateDirectories:) cannot turn a file into a dir.
        let blocker = base.appendingPathComponent("iam-a-file")
        try Data("x".utf8).write(to: blocker)
        let savePath = blocker.appendingPathComponent("sub/report.pdf").path

        // A path that cannot be resolved cannot be authorized: it is refused as
        // a destination, not reported as a write problem (#402 verify).
        XCTAssertThrowsError(try AttachmentDestination(savePath: savePath, allowedRoots: [NSTemporaryDirectory()])) { error in
            guard case AttachmentDestinationError.rejected = error else {
                XCTFail("expected AttachmentDestinationError.rejected, got \(error)")
                return
            }
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("save_path"),
                          "error must name the save_path parent problem; got: \(msg)")
            XCTAssertTrue(msg.lowercased().contains("permission") || msg.contains("directory"),
                          "error must be actionable about the directory; got: \(msg)")
        }
    }

    func testSaveAttachmentHandler_ensuresDestinationDirectoryBeforeTier1() throws {
        // Structural pin (#178, same discipline as the resolver wiring test):
        // the handler must mkdir -p the save_path parent BEFORE the Tier 1
        // fast-path, so a missing dir never reaches Tier 2's misleading -10000.
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)
        guard let caseStart = source.range(of: "case \"save_attachment\":") else {
            XCTFail("save_attachment case not found"); return
        }
        let tail = source[caseStart.upperBound...]
        let caseBody = tail.range(of: "\n        case \"").map { String(tail[..<$0.lowerBound]) } ?? String(tail)
        guard let ensureIdx = caseBody.range(of: "AttachmentDestination(savePath:")?.lowerBound else {
            XCTFail("handler must construct AttachmentDestination"); return
        }
        // Must come before the Tier 1 fast-path call.
        if let tier1Idx = caseBody.range(of: "EmlxParser.attachmentData(")?.lowerBound {
            XCTAssertTrue(ensureIdx < tier1Idx,
                          "AttachmentDestination must be prepared BEFORE Tier 1 extraction")
        }
    }

    // MARK: - resolveAccountIdForTool (#173 — email→UUID normalization)

    func testResolveAccountId_passthroughWhenAccountIdProvided() throws {
        let result = try resolveAccountIdForTool(
            accountId: "UUID-X", accountName: "anything@example.com",
            uuidsForEmail: { _ in XCTFail("lookup must not run when accountId is given"); return [] })
        XCTAssertEqual(result, "UUID-X")
    }

    func testResolveAccountId_nonEmailName_skipsLookup() throws {
        let result = try resolveAccountIdForTool(
            accountId: nil, accountName: "Google",
            uuidsForEmail: { _ in XCTFail("lookup must not run for non-email names"); return [] })
        XCTAssertNil(result, "Non-email account_name keeps the legacy display_name path")
    }

    func testResolveAccountId_singleMatch_upgradesToUuid() throws {
        let result = try resolveAccountIdForTool(
            accountId: nil, accountName: "alice@example.com",
            uuidsForEmail: { email in
                XCTAssertEqual(email, "alice@example.com")
                return ["UUID-A"]
            })
        XCTAssertEqual(result, "UUID-A",
                       "Exactly one match must upgrade to the account id selector")
    }

    func testResolveAccountId_emptyAccountId_treatedAsNil() throws {
        let result = try resolveAccountIdForTool(
            accountId: "", accountName: "alice@example.com",
            uuidsForEmail: { _ in ["UUID-A"] })
        XCTAssertEqual(result, "UUID-A")
    }

    func testResolveAccountId_noMatch_fallsBackToLegacy() throws {
        let result = try resolveAccountIdForTool(
            accountId: nil, accountName: "nobody@example.com",
            uuidsForEmail: { _ in [] })
        XCTAssertNil(result)
    }

    func testResolveAccountId_multipleMatches_throwsListingCandidates() {
        // The #173 scenario: iCloud catch-all + Google both present the same
        // address — auto-picking would silently target the wrong account.
        XCTAssertThrowsError(try resolveAccountIdForTool(
            accountId: nil, accountName: "dup@example.com",
            uuidsForEmail: { _ in ["UUID-A", "UUID-Z"] })) { error in
            let msg = String(describing: error)
            XCTAssertTrue(msg.contains("UUID-A") && msg.contains("UUID-Z"),
                          "error must list every candidate UUID; got: \(msg)")
            XCTAssertTrue(msg.contains("account_id"),
                          "error must tell the caller which parameter resolves the ambiguity")
            XCTAssertTrue(msg.contains("list_accounts"),
                          "error must say where to inspect the candidates")
        }
    }

    func testMailErrorOperationFailed_describesVerbatim() {
        // operationFailed must surface its message verbatim — no "AppleScript
        // error (N):" prefix — so the actionable #103 hint reaches the caller intact.
        let err = MailError.operationFailed("recovery: do X then Y")
        XCTAssertEqual(err.errorDescription, "recovery: do X then Y")
    }

    // MARK: - crossValidateAttachments savable stamping (#105)

    func testCrossValidateAttachments_stampsSavableAndOmitsUnknown() {
        let rows: [[String: Any]] = [
            ["name": "present.pdf", "attachment_id": "1"],
            ["name": "missing.pdf", "attachment_id": "2"],
            ["name": "unknown.pdf", "attachment_id": "3"],
            ["name": "stale.pdf", "attachment_id": "4"],   // not in realNames → dropped
        ]
        let realNames: Set<String> = ["present.pdf", "missing.pdf", "unknown.pdf"]
        // unknown.pdf is intentionally absent from the savability map.
        let savability = ["present.pdf": true, "missing.pdf": false]
        let out = crossValidateAttachments(
            sqliteAttachments: rows, realNames: realNames, savability: savability)

        XCTAssertEqual(out.count, 3, "stale.pdf not in realNames must be dropped")
        func entry(_ name: String) -> [String: Any]? {
            out.first { $0["name"] as? String == name }
        }
        XCTAssertEqual(entry("present.pdf")?["savable"] as? Bool, true)
        XCTAssertEqual(entry("missing.pdf")?["savable"] as? Bool, false)
        XCTAssertNil(entry("unknown.pdf")?["savable"],
                     "absent from savability → savable omitted (unknown), never guessed")
    }

    func testCrossValidateAttachments_emptySavabilityOmitsField() {
        // The .emlx-parse-failure fallback passes no savability — every entry
        // must pass through with no `savable` key (old-caller behavior).
        let rows: [[String: Any]] = [["name": "a.pdf", "attachment_id": "1"]]
        let out = crossValidateAttachments(sqliteAttachments: rows, realNames: ["a.pdf"])
        XCTAssertEqual(out.count, 1)
        XCTAssertNil(out[0]["savable"], "empty savability → field omitted")
    }

    // MARK: - parseBodyFormatArgument (handles MCP Value type)

    func testParseBodyFormatArgument_nilReturnsPlain() throws {
        XCTAssertEqual(try parseBodyFormatArgument(nil), .plain)
    }

    func testParseBodyFormatArgument_stringValid() throws {
        XCTAssertEqual(try parseBodyFormatArgument(.string("plain")), .plain)
    }

    func testParseBodyFormatArgument_integerRejected() {
        XCTAssertThrowsError(try parseBodyFormatArgument(.int(42))) { error in
            guard let mailErr = error as? MailError,
                  case .invalidParameter(let msg) = mailErr else {
                XCTFail("Expected MailError.invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("must be a string"), "error message must call out type mismatch")
        }
    }

    func testParseBodyFormatArgument_booleanRejected() {
        XCTAssertThrowsError(try parseBodyFormatArgument(.bool(true)))
    }

    // MARK: - requireBool / optionalStringArray (#35 — type-strict handler validation)

    func testRequireBool_validBoolReturnsValue() throws {
        XCTAssertEqual(try requireBool(["k": .bool(true)], key: "k", default: false), true)
        XCTAssertEqual(try requireBool(["k": .bool(false)], key: "k", default: true), false)
    }

    func testRequireBool_missingKeyReturnsDefault() throws {
        XCTAssertEqual(try requireBool([:], key: "k", default: true), true)
        XCTAssertEqual(try requireBool([:], key: "k", default: false), false)
    }

    func testRequireBool_nullValueReturnsDefault() throws {
        // Caller emitted explicit `null` — treat as missing.
        XCTAssertEqual(try requireBool(["k": .null], key: "k", default: true), true)
        XCTAssertEqual(try requireBool(["k": .null], key: "k", default: false), false)
    }

    func testRequireBool_stringTrueIsRejected() {
        // Issue #35 anti-pattern: previously `arguments["save_as_draft"]?.boolValue ?? false`
        // silently coerced string "true" to false → user wanted draft, got send.
        XCTAssertThrowsError(try requireBool(["k": .string("true")], key: "k", default: false)) { err in
            guard case MailError.invalidParameter(let msg) = err else {
                XCTFail("expected MailError.invalidParameter, got \(err)")
                return
            }
            XCTAssertTrue(msg.contains("'k'"), "error must name the key: \(msg)")
            XCTAssertTrue(msg.contains("boolean"), "error must mention expected type: \(msg)")
            XCTAssertTrue(msg.contains("string"), "error must mention actual type: \(msg)")
        }
    }

    func testRequireBool_intRejected() {
        XCTAssertThrowsError(try requireBool(["k": .int(1)], key: "k", default: false))
    }

    func testOptionalStringArray_validReturnsArray() throws {
        let result = try optionalStringArray(["k": .array([.string("a"), .string("b")])], key: "k")
        XCTAssertEqual(result, ["a", "b"])
    }

    func testOptionalStringArray_missingKeyReturnsNil() throws {
        XCTAssertNil(try optionalStringArray([:], key: "k"))
    }

    func testOptionalStringArray_nullReturnsNil() throws {
        XCTAssertNil(try optionalStringArray(["k": .null], key: "k"))
    }

    func testOptionalStringArray_emptyArrayReturnsEmpty() throws {
        XCTAssertEqual(try optionalStringArray(["k": .array([])], key: "k"), [])
    }

    func testOptionalStringArray_stringInsteadOfArrayRejected() {
        // Anti-pattern: caller sent a single string instead of array.
        // Previously `?.arrayValue?.compactMap` returned nil silently → entry dropped.
        XCTAssertThrowsError(try optionalStringArray(["k": .string("a@b.com")], key: "k")) { err in
            guard case MailError.invalidParameter(let msg) = err else {
                XCTFail("expected MailError.invalidParameter, got \(err)")
                return
            }
            XCTAssertTrue(msg.contains("'k'"))
            XCTAssertTrue(msg.contains("array of strings"))
        }
    }

    func testOptionalStringArray_nonStringElementRejected() {
        // Mixed types in the array — reject (don't silently drop).
        XCTAssertThrowsError(try optionalStringArray(["k": .array([.string("a"), .int(42)])], key: "k")) { err in
            guard case MailError.invalidParameter(let msg) = err else {
                XCTFail("expected MailError.invalidParameter, got \(err)")
                return
            }
            XCTAssertTrue(msg.contains("'k[1]'"), "error must point to the offending index: \(msg)")
            XCTAssertTrue(msg.contains("integer"), "error must mention actual type")
        }
    }

    // MARK: - Schema property type-annotation assertions (#42)

    /// Helper for #42: assert a schema property exists AND has the expected type
    /// annotation. For arrays, optionally assert items.type. Catches accidental
    /// drop of `type` or `items.type` during schema refactors.
    private func assertSchemaProperty(_ properties: [String: Value],
                                      key: String,
                                      hasType: String,
                                      itemsType: String? = nil,
                                      file: StaticString = #filePath, line: UInt = #line) {
        guard let prop = properties[key] else {
            XCTFail("schema missing key '\(key)'", file: file, line: line)
            return
        }
        guard case .object(let propObj) = prop else {
            XCTFail("'\(key)' must be a schema object", file: file, line: line)
            return
        }
        guard case .string(let typeStr) = propObj["type"] ?? .null else {
            XCTFail("'\(key)' missing or wrong-typed 'type' annotation", file: file, line: line)
            return
        }
        XCTAssertEqual(typeStr, hasType, "'\(key)'.type must be '\(hasType)'", file: file, line: line)

        if let expectedItemsType = itemsType {
            guard case .object(let itemsObj) = propObj["items"] ?? .null,
                  case .string(let actualItemsType) = itemsObj["type"] ?? .null else {
                XCTFail("'\(key)'.items.type missing or wrong-typed", file: file, line: line)
                return
            }
            XCTAssertEqual(actualItemsType, expectedItemsType,
                           "'\(key)'.items.type must be '\(expectedItemsType)'",
                           file: file, line: line)
        }
    }

    func testReplyEmail_typeAnnotationsAreCorrect() throws {
        // Issue #42: schema tests must assert type annotations not just key presence.
        // Catches accidental drop of type or items.type during refactors.
        guard let tool = tool(named: "reply_email"),
              let props = propertiesObject(of: tool) else {
            XCTFail("reply_email schema missing")
            return
        }
        assertSchemaProperty(props, key: "id", hasType: "string")
        assertSchemaProperty(props, key: "mailbox", hasType: "string")
        assertSchemaProperty(props, key: "account_name", hasType: "string")
        assertSchemaProperty(props, key: "body", hasType: "string")
        assertSchemaProperty(props, key: "reply_all", hasType: "boolean")
        assertSchemaProperty(props, key: "save_as_draft", hasType: "boolean")
        assertSchemaProperty(props, key: "cc_additional", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "attachments", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "format", hasType: "string")
    }

    func testComposeEmail_typeAnnotationsAreCorrect() throws {
        guard let tool = tool(named: "compose_email"),
              let props = propertiesObject(of: tool) else {
            XCTFail("compose_email schema missing")
            return
        }
        assertSchemaProperty(props, key: "to", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "subject", hasType: "string")
        assertSchemaProperty(props, key: "body", hasType: "string")
        assertSchemaProperty(props, key: "cc", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "bcc", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "attachments", hasType: "array", itemsType: "string")
        assertSchemaProperty(props, key: "format", hasType: "string")
    }

    // MARK: - Scenario (#28): cross-validation filter (issue #24 follow-up)
    //
    // `crossValidateAttachments` is the helper extracted from the inline
    // filter closures at Server.swift list_attachments (single-message)
    // and list_attachments_batch (per-message). Both handlers must apply
    // identical filtering: keep only SQLite entries whose `name` field
    // appears in the .emlx-parsed `realNames` set; drop entries with no
    // name field. These tests pin the filter behavior directly — a bug
    // in the filter logic (inverted condition, missing as? String cast,
    // omitted call) would not be caught by per-helper tests on
    // `attachmentNames` / `listAttachments` alone.

    func testCrossValidateAttachments_keepsOnlyEntriesWithMatchingName() {
        let sqlite: [[String: Any]] = [
            ["name": "real.pdf", "size": 12345],
            ["name": "stale.pdf", "size": 67890]  // SQLite has this but .emlx doesn't
        ]
        let realNames: Set<String> = ["real.pdf"]
        let result = crossValidateAttachments(sqliteAttachments: sqlite, realNames: realNames)
        XCTAssertEqual(result.count, 1, "filter must drop stale.pdf which is absent from .emlx")
        XCTAssertEqual(result.first?["name"] as? String, "real.pdf")
    }

    func testCrossValidateAttachments_emptyRealNames_dropsEverything() {
        // Edge: .emlx had no attachments but SQLite has stale rows
        // (Mail.app stripped the binary on Sent / IMAP lazy-load).
        let sqlite: [[String: Any]] = [
            ["name": "ghost1.pdf"],
            ["name": "ghost2.pdf"]
        ]
        let result = crossValidateAttachments(sqliteAttachments: sqlite, realNames: [])
        XCTAssertTrue(result.isEmpty, "empty realNames must filter out all SQLite entries (#24 stale-cache scenario)")
    }

    func testCrossValidateAttachments_emptySQLite_stillEnumeratesFromTheEmlx() {
        // This test used to assert the OPPOSITE — that an empty SQLite input
        // yields an empty result — on the stated premise that "SQLite has no
        // rows but the .emlx parser found names" is "impossible in practice —
        // would mean Mail.app missed indexing".
        //
        // #365 measured that premise false. Apple Mail writes NO `attachments`
        // rows for messages it composed and sent itself, so this is the normal
        // case for outgoing mail, not an impossible edge: 3 of 4 messages in one
        // archive run, hiding 5 attachments (~427 KB), reported as `[]` with no
        // error. Confirmed against the live index — rowIds 290037 / 290102 /
        // 290338 all have 0 rows while their .emlx files carry 1 / 2 / 2
        // attachments.
        //
        // The assumption was load-bearing: it turned the .emlx from a source
        // into a filter, and this test then pinned the resulting defect in
        // place. Correcting the assumption is the fix.
        let result = crossValidateAttachments(sqliteAttachments: [], realNames: ["something.pdf"])
        XCTAssertEqual(result.compactMap { $0["name"] as? String }, ["something.pdf"],
                       "the .emlx is ground truth for what a message contains; an unindexed "
                       + "attachment is still an attachment (#365)")
    }

    func testCrossValidateAttachments_dropsEntriesWithoutNameField() {
        // Defensive: SQLite rows missing the `name` field must be dropped
        // (otherwise they pass through unvalidated).
        let sqlite: [[String: Any]] = [
            ["size": 100],  // no name field
            ["name": "real.pdf"]
        ]
        let result = crossValidateAttachments(sqliteAttachments: sqlite, realNames: ["real.pdf"])
        XCTAssertEqual(result.count, 1, "entries missing the 'name' field MUST be dropped")
        XCTAssertEqual(result.first?["name"] as? String, "real.pdf")
    }

    func testCrossValidateAttachments_dropsEntriesWithNonStringName() {
        // Defensive: if `name` is non-String (e.g. NSNull, Int), the
        // `as? String` cast fails — entry must be dropped, not crashed.
        let sqlite: [[String: Any]] = [
            ["name": 42],  // numeric, not String
            ["name": NSNull()],
            ["name": "real.pdf"]
        ]
        let result = crossValidateAttachments(sqliteAttachments: sqlite, realNames: ["real.pdf"])
        XCTAssertEqual(result.count, 1, "non-String 'name' values MUST be dropped, not coerced")
        XCTAssertEqual(result.first?["name"] as? String, "real.pdf")
    }

    func testCrossValidateAttachments_preservesAllFieldsOfMatchedEntries() {
        // The filter must not mutate the matched entries — full row
        // (name, size, mimeType, etc.) is passed through unchanged.
        let sqlite: [[String: Any]] = [
            ["name": "real.pdf", "size": 12345, "mimeType": "application/pdf", "rowId": 999]
        ]
        let result = crossValidateAttachments(sqliteAttachments: sqlite, realNames: ["real.pdf"])
        XCTAssertEqual(result.count, 1)
        let entry = result[0]
        XCTAssertEqual(entry["name"] as? String, "real.pdf")
        XCTAssertEqual(entry["size"] as? Int, 12345)
        XCTAssertEqual(entry["mimeType"] as? String, "application/pdf")
        XCTAssertEqual(entry["rowId"] as? Int, 999)
    }

    // MARK: - #180: read tools advertise optional account_id

    /// The 8 single-message read tools must advertise an optional `account_id`
    /// (so a caller can feed the `search_emails` UUID straight back into the
    /// read tool's AppleScript fallback). #180 — closes the read-tool half of
    /// the chokepoint sweep that #176 did for write tools.
    func testSingleReadTools_advertiseOptionalAccountId() {
        let readTools = [
            "list_emails", "get_email", "search_emails", "get_unread_count",
            "list_attachments", "get_email_headers", "get_email_source",
            "get_email_metadata",
        ]
        for name in readTools {
            guard let t = tool(named: name), let props = propertiesObject(of: t) else {
                XCTFail("\(name): schema/properties missing"); continue
            }
            XCTAssertNotNil(props["account_id"],
                            "\(name) must advertise an account_id property (#180)")
            XCTAssertFalse((requiredArray(of: t) ?? []).contains("account_id"),
                           "\(name): account_id must stay optional")
        }
    }

    /// The 2 batch read tools nest `account_id` inside their per-item schema
    /// (`emails[].account_id`), not at the top level. Dig into the array's
    /// item properties and assert presence + optionality there.
    func testBatchReadTools_advertisePerItemAccountId() throws {
        for name in ["get_emails_batch", "list_attachments_batch"] {
            guard let t = tool(named: name), let props = propertiesObject(of: t),
                  case .object(let emails)? = props["emails"],
                  case .object(let items)? = emails["items"],
                  case .object(let itemProps)? = items["properties"] else {
                XCTFail("\(name): emails[].items.properties missing"); continue
            }
            XCTAssertNotNil(itemProps["account_id"],
                            "\(name) must advertise a per-item account_id (#180)")
            // account_id must NOT be in the per-item required array.
            if case .array(let req)? = items["required"] {
                let names = req.compactMap { v -> String? in
                    if case .string(let s) = v { return s }; return nil
                }
                XCTAssertFalse(names.contains("account_id"),
                               "\(name): per-item account_id must stay optional")
            }
        }
    }

    /// Structural wiring lock (mirrors `testSaveAttachmentHandler_threadsResolvedAccountId`
    /// (#173) and the #139 discipline): every read-tool AppleScript fallback
    /// `mailController.<method>(...)` call must thread `accountId:`. A future
    /// edit that drops the threading — regressing read tools to the
    /// display_name-only `-1728` behavior on Gmail — fails here.
    func testReadHandlers_threadAccountIdIntoAppleScriptFallback() throws {
        let serverSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // CheAppleMailMCPTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        let source = try String(contentsOf: serverSource, encoding: .utf8)
        // call-substring → human label. getEmail/listAttachments each appear at
        // BOTH a single handler and a batch loop — every occurrence must thread.
        let fallbacks: [(String, String)] = [
            ("mailController.listEmails(", "list_emails"),
            ("mailController.getEmail(", "get_email / get_emails_batch"),
            ("mailController.searchEmails(", "search_emails"),
            ("mailController.getUnreadCount(", "get_unread_count"),
            ("mailController.listAttachments(", "list_attachments / list_attachments_batch"),
            ("mailController.getEmailHeaders(", "get_email_headers"),
            ("mailController.getEmailSource(", "get_email_source"),
            ("mailController.getEmailMetadata(", "get_email_metadata"),
        ]
        for (needle, label) in fallbacks {
            var searchRange = source.startIndex..<source.endIndex
            var found = 0
            while let r = source.range(of: needle, range: searchRange) {
                // #299: extract the WHOLE call (paren-balanced) rather than to
                // end-of-line — a wrapped multi-line call would otherwise yield
                // just `mailController.getEmail(` and fail spuriously.
                let (call, _) = Self.balancedCall(in: source, openParenAfter: r)
                // The invariant: the AppleScript fallback never drops the account
                // selector. Pre-#299 this was pinned as the literal
                // `accountId: accountId`. #299 introduced two more legitimate
                // spellings (the resolved selector), so the check became an
                // ALLOW-LIST rather than a substring relaxation — verify (Lens C)
                // showed that `contains("accountId:")` + not-nil would have let
                // `accountId: accountName` through, which is the #101/#180 bug
                // this guard exists to catch, verbatim. A novel spelling must
                // fail loudly and force a human decision.
                let permitted = [
                    "accountId: accountId",             // every pre-#299 call site
                    "accountId: addressing.accountId",  // #299 get_email primary
                    "accountId: retry.accountId",       // #299 get_email derived retry
                ]
                XCTAssertTrue(permitted.contains(where: { call.contains($0) }),
                              "\(label): mailController.\(needle) must thread a resolved accountId "
                              + "(one of \(permitted)). A new spelling needs review — do NOT relax "
                              + "this to a bare `accountId:` check; got:\n\(call)")
                found += 1
                // Advance minimally (verify Lens C): jumping past the whole call
                // could skip a subsequent site if `balancedCall` over-ran on a
                // paren inside a string literal or comment — silently shrinking
                // coverage while still satisfying a `> 0` floor. Re-examining a
                // self-nested same-needle call twice is harmless.
                searchRange = r.upperBound..<source.endIndex
            }
            XCTAssertGreaterThan(found, 0, "\(label): expected ≥1 \(needle) call site")
        }
    }

    /// Extract a paren-balanced call expression starting at the `(` that ends
    /// `range` (the matched `…foo(` needle). Returns the call text and the index
    /// just past its closing paren. Falls back to end-of-line if unbalanced.
    private static func balancedCall(in source: String,
                                     openParenAfter range: Range<String.Index>) -> (String, String.Index) {
        var depth = 0
        var i = source.index(before: range.upperBound)   // the '(' itself
        while i < source.endIndex {
            let c = source[i]
            if c == "(" { depth += 1 }
            if c == ")" {
                depth -= 1
                if depth == 0 {
                    let end = source.index(after: i)
                    return (String(source[range.lowerBound..<end]), end)
                }
            }
            i = source.index(after: i)
        }
        let lineEnd = source[range.upperBound...].firstIndex(of: "\n") ?? source.endIndex
        return (String(source[range.lowerBound..<lineEnd]), lineEnd)
    }

    /// Brace-balanced extraction of a Swift method body from source text,
    /// starting at `func <name>(`. Returns the substring from the func keyword
    /// through the matching closing brace.
    ///
    /// verify #192 LOW (round 2): the naive depth counter mis-counted braces
    /// that appear inside `"""…"""` heredocs (the methods under scan embed
    /// AppleScript snippets like `set results to {}` in heredocs). It happened
    /// to work because those snippets only contained self-balancing `{}`, but a
    /// future unbalanced brace inside a heredoc (e.g. `set x to "{"`) would
    /// latch `endIdx` onto the wrong `}` and silently mis-extract — risking a
    /// false-green on the invariant pin this helper feeds. We now skip the
    /// interior of `"""`-delimited heredocs entirely so embedded AppleScript
    /// braces can never perturb the count.
    private func methodBody(_ source: String, funcName: String) -> String? {
        guard let start = source.range(of: "func \(funcName)(") else { return nil }
        var depth = 0
        var seenOpen = false
        var inHeredoc = false
        var idx = start.lowerBound
        var endIdx = source.endIndex
        let triple = "\"\"\""
        while idx < source.endIndex {
            // Detect a `"""` delimiter (open or close of a heredoc) and skip past it.
            if source[idx...].hasPrefix(triple) {
                inHeredoc.toggle()
                idx = source.index(idx, offsetBy: triple.count)
                continue
            }
            if !inHeredoc {
                let ch = source[idx]
                if ch == "{" { depth += 1; seenOpen = true }
                else if ch == "}" {
                    depth -= 1
                    if seenOpen && depth == 0 {
                        endIdx = source.index(after: idx)
                        break
                    }
                }
            }
            idx = source.index(after: idx)
        }
        return String(source[start.lowerBound..<endIdx])
    }

    /// #180 (verify #192): the real invariant the prior handler-call-line grep
    /// did NOT lock — the devil's-advocate correctly noted that a green
    /// "handler threads accountId" test says nothing about whether the
    /// MailController method then USES accountId in ALL of its branches. The
    /// first round threaded accountId only into the both-`mailbox`+`account`
    /// branch of `getUnreadCount` / `searchEmails`; their account-only branches
    /// kept inline legacy `account "<display_name>"` selectors that silently
    /// dropped accountId. This pin asserts those two method bodies contain NO
    /// inline `account "` selector — i.e. every account/mailbox reference routes
    /// through the `resolveAccountRef` / `mailboxRef` chokepoint (which is where
    /// the UUID-vs-display_name decision lives). Would be RED on the round-1 diff.
    func testReadMethods_haveNoInlineLegacyAccountSelector() throws {
        let mcSource = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/AppleScript/MailController.swift"),
            encoding: .utf8)
        // Methods that take accountId and build account-addressing AppleScript —
        // every account selector inside MUST come from the chokepoint, never an
        // inline `account "…"` literal. (getAccountInfo / listMailboxes are
        // intentionally account-name-keyed and excluded.)
        for method in ["getUnreadCount", "searchEmails"] {
            guard let body = methodBody(mcSource, funcName: method) else {
                XCTFail("could not extract \(method) body from MailController.swift"); continue
            }
            // Strip `//` line comments before scanning — a comment that merely
            // *mentions* the legacy `account "…"` form (e.g. explaining the fix)
            // must not trip the pin; only real code selectors count.
            let code = body.split(separator: "\n", omittingEmptySubsequences: false)
                .map { line -> Substring in
                    if let r = line.range(of: "//") { return line[..<r.lowerBound] }
                    return line
                }
                .joined(separator: "\n")
            XCTAssertFalse(code.contains("account \""),
                           "\(method) must not build an inline legacy `account \"<display_name>\"` "
                           + "selector — route account addressing through resolveAccountRef / "
                           + "mailboxRef so accountId (UUID) disambiguation reaches every branch (#180)")
        }
    }

    // MARK: - #179: get_special_mailboxes per-account selectors

    /// `get_special_mailboxes` must advertise optional `account_id` + `account_name`
    /// (the per-account contract); neither may be required (omitted ⇒ unified names).
    func testGetSpecialMailboxes_advertisesOptionalAccountSelectors() {
        guard let t = tool(named: "get_special_mailboxes"), let props = propertiesObject(of: t) else {
            XCTFail("get_special_mailboxes schema/properties missing"); return
        }
        XCTAssertNotNil(props["account_id"], "must advertise account_id (#179)")
        XCTAssertNotNil(props["account_name"], "must advertise account_name (#179)")
        let required = requiredArray(of: t) ?? []
        XCTAssertFalse(required.contains("account_id"), "account_id must stay optional")
        XCTAssertFalse(required.contains("account_name"), "account_name must stay optional")
    }

    /// Structural wiring pin (mirrors #176/#180): the `get_special_mailboxes` handler
    /// must resolve the account selector through `resolveAccountIdForTool` (email→UUID
    /// chokepoint) and thread it into `getSpecialMailboxes(accountId:accountName:)`.
    func testGetSpecialMailboxesHandler_resolvesAndThreadsAccountSelector() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift"), encoding: .utf8)
        guard let start = source.range(of: "case \"get_special_mailboxes\":") else {
            XCTFail("get_special_mailboxes case not found"); return
        }
        let tail = source[start.upperBound...]
        let body = tail.range(of: "\n        case \"").map { String(tail[..<$0.lowerBound]) } ?? String(tail)
        XCTAssertTrue(body.contains("resolveAccountId("),
                      "handler must resolve the account selector via resolveAccountIdForTool (#179)")
        XCTAssertTrue(body.contains("getSpecialMailboxes(accountId:"),
                      "handler must thread the resolved selector into getSpecialMailboxes (#179)")
    }

    // spec-example: message-composition / the format description names the limit and the link schemes
    func testTheFormatDescriptionNamesTheLimitAndTheLinkSchemes() throws {
        let props = try XCTUnwrap(propertiesObject(of: try XCTUnwrap(tool(named: "create_draft"))))
        guard case .object(let format)? = props["format"], case .string(let text)? = format["description"] else {
            return XCTFail("create_draft format description missing")
        }
        XCTAssertTrue(text.contains("5000000"), text)
        XCTAssertTrue(text.contains("before Mail's document shell is added"), text)
        XCTAssertTrue(text.contains("http, https and mailto"), text)
    }

    // spec-example: message-composition / the format description of create_draft
    func testTheFormatDescriptionOfCreateDraft() throws {
        let props = try XCTUnwrap(propertiesObject(of: try XCTUnwrap(tool(named: "create_draft"))))
        guard case .object(let format)? = props["format"], case .string(let text)? = format["description"] else {
            return XCTFail("create_draft format description missing")
        }
        for part in ["transport=imap whatever CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT holds", "transport=mail (explicit or default)",
                     "With transport=mail and without that variable they are refused", "never takes the GUI path",
                     "NOT YET RUN AGAINST A REAL MAIL STORE", "#480"] {
            XCTAssertTrue(text.contains(part), "missing \(part): \(text)")
        }
    }
}
