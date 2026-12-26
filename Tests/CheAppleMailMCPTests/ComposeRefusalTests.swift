import XCTest
@testable import CheAppleMailMCP

/// #304 — a composing call that cannot use its non-injecting path FAILS, with a
/// named reason and an executable alternative, and leaves nothing behind.
///
/// This file replaces `RequireWrapperFreeTests`. That behavior used to be opt-in
/// through `require_wrapper_free: true`; the default was a silent fallback to a
/// builder that assigned the body via AppleScript, which Mail wraps in
/// `<blockquote type="cite">`. The flag is gone because the fallback is gone —
/// what it bought is now the only behavior there is.
final class ComposeRefusalTests: XCTestCase {

    override func tearDown() async throws {
        await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
        try await super.tearDown()
    }

    // MARK: the closed list — each names its reason AND an executable alternative
    // (rule rows 1–6 and 8; row 7, the named signature, is checked in Mail by
    // `signatureDefinitionPreflight` and is not a `ComposeRefusal` case)

    /// The enumeration is closed on purpose (`common-spec-prose-enumeration`):
    /// a new case must not be added by analogy, because every case here is
    /// decidable BEFORE any side effect and therefore carries the "nothing
    /// happened" guarantee. Mid-operation failures are a different contract
    /// (see `testRuntimeFailure_propagates_neverRetried`).
    private let allRefusals: [ComposeRefusal] = [
        .richTextFormat(.markdown),
        .emptySubject,
        .accessibilityNotGranted,
        .customSenderNotSimple,
        .nonASCIIAttachmentPath,
        .displayNameRecipient,
        // #388: both message branches (body over the budget; headers alone over it).
        .mailtoURLTooLong(encodedLength: 9100, bodyEncodedLength: 9000, limit: 8000),
        .mailtoURLTooLong(encodedLength: 9100, bodyEncodedLength: 100, limit: 8000),
        // #534: temporary reason 9, reply_email only, removed when #608 lands.
        .replyAttachmentsUnsupported,
    ]

    func testEveryRefusal_namesAReasonAndAnAlternative() {
        for refusal in allRefusals {
            let msg = refusal.message
            XCTAssertFalse(msg.isEmpty, "\(refusal) must carry a message")
            XCTAssertFalse(msg.contains("\n"), "single-line error message: \(msg)")
            // "what to do instead" — every message must offer at least one of
            // these verbs. A refusal with no recipe is worse than the silent
            // degradation it replaced.
            let hasRecipe = ["Use ", "use ", "Supply", "Pass ", "Grant ", "Create the draft"]
                .contains { msg.contains($0) }
            XCTAssertTrue(hasRecipe, "\(refusal) must state an alternative: \(msg)")
        }
    }

    func testRichTextFormat_namesRemovalAndReplacement() {
        for format in [BodyFormat.markdown, .html] {
            let msg = ComposeRefusal.richTextFormat(format).message
            XCTAssertTrue(msg.contains(format.rawValue), msg)
            XCTAssertTrue(msg.contains("no longer supported"), msg)
            XCTAssertTrue(msg.contains("'plain'"), "must direct the caller to plain: \(msg)")
            XCTAssertTrue(msg.contains("#308") && msg.contains("#309"),
                          "must point at the rich-text follow-ups: \(msg)")
            // #310: distinguish the recorded #306 experiment from product support.
            XCTAssertTrue(msg.contains("experiment reports"))
            XCTAssertTrue(msg.contains("not integrated"))
            XCTAssertTrue(msg.contains("other OS versions, CJK"))
            XCTAssertTrue(msg.contains("#306"))
            XCTAssertFalse(msg.contains("can only"),
                           "the 'only' framing is the #310 defect: \(msg)")
        }
    }

    func testAccessibility_namesTheZeroTCCAlternative() {
        let msg = ComposeRefusal.accessibilityNotGranted.message
        XCTAssertTrue(msg.contains("Accessibility"), msg)
        XCTAssertTrue(msg.contains("open_mailto"), "must name the zero-TCC path: \(msg)")
        XCTAssertTrue(msg.contains("cannot carry attachments"),
                      "must state open_mailto's limit rather than let the caller discover it: \(msg)")
    }

    func testNonASCIIAttachment_givesTheManualDragRecipe() {
        let msg = ComposeRefusal.nonASCIIAttachmentPath.message
        XCTAssertTrue(msg.contains("#220"), msg)
        XCTAssertTrue(msg.contains("drag"), "must give the manual recipe: \(msg)")
        XCTAssertTrue(msg.contains("do not rename"),
                      "renaming to ASCII changes what the recipient sees — must be ruled out: \(msg)")
    }

    // #220 reopened: exercise Unicode path strings through the production derivation
    // and dispatcher together, without substituting a preselected refusal.
    func testNonASCIIPaths_refuseDraftAndSendBeforeDispatch() throws {
        let pathSets = [
            ["/tmp/「議程」.pdf"],
            ["/tmp/中文目錄/report.pdf"],
            ["/tmp/résumé.pdf"],
            ["/tmp/cafe\u{301}.pdf"],
            ["/tmp/📎.pdf"],
            ["/tmp/first.pdf", "/tmp/附件.pdf"],
            ["/tmp/附件.pdf", "/tmp/last.pdf"],
        ]
        for draft in [true, false] {
            for paths in pathSets {
                let reason = composeCallRefusal(
                    format: .plain, accessibilityTrusted: true,
                    fromAddress: nil, subject: "Attachment regression",
                    attachments: paths, to: ["recipient@example.test"],
                    cc: [], bcc: [], draftMode: draft)
                XCTAssertEqual(reason, .nonASCIIAttachmentPath,
                               "draft=\(draft), paths=\(paths)")
                var dispatched = false
                XCTAssertThrowsError(try dispatchComposePath(
                    refusal: reason,
                    cleanPath: { dispatched = true; return "unexpected" })) { error in
                    guard case MailError.invalidParameter(let message) = error else {
                        return XCTFail("expected named parameter refusal: \(error)")
                    }
                    XCTAssertTrue(message.contains("non-ASCII"), message)
                    XCTAssertTrue(message.contains("WITHOUT the attachments"), message)
                    XCTAssertTrue(message.contains("drag"), message)
                }
                XCTAssertFalse(dispatched, "rejected attachments must never reach composition")
            }
        }
    }

    func testSafeAttachmentPaths_preserveDraftAndSendDispatch() throws {
        let pathSets: [[String]?] = [nil, [], ["/tmp/report.pdf"],
                                    ["/tmp/first report.pdf", "/tmp/second.pdf"]]
        for draft in [true, false] {
            for paths in pathSets {
                let reason = composeCallRefusal(
                    format: .plain, accessibilityTrusted: true,
                    fromAddress: nil, subject: "Attachment regression",
                    attachments: paths, to: ["recipient@example.test"],
                    cc: [], bcc: [], draftMode: draft)
                XCTAssertNil(reason)
                var dispatchCount = 0
                let result = try dispatchComposePath(refusal: reason, cleanPath: {
                    dispatchCount += 1
                    return "clean result"
                })
                XCTAssertEqual(result, "clean result")
                XCTAssertEqual(dispatchCount, 1)
            }
        }
    }

    // MARK: selection order

    func testRefusalOrder_followsTheEnumeration() {
        // A call that trips several conditions reports the first, so a caller
        // fixing them one at a time converges.
        XCTAssertEqual(
            composeRefusal(format: .markdown, accessibilityTrusted: false,
                           hasCustomSender: false, hasSubject: false),
            .richTextFormat(.markdown))
        XCTAssertEqual(
            composeRefusal(format: .plain, accessibilityTrusted: false,
                           hasCustomSender: false, hasSubject: false),
            .emptySubject)
        XCTAssertEqual(
            composeRefusal(format: .plain, accessibilityTrusted: false,
                           hasCustomSender: false, hasSubject: true),
            .accessibilityNotGranted)
        XCTAssertEqual(
            composeRefusal(format: .plain, accessibilityTrusted: true,
                           hasCustomSender: true, hasSubject: true,
                           customSenderIsSimple: false),
            .customSenderNotSimple)
        XCTAssertEqual(
            composeRefusal(format: .plain, accessibilityTrusted: true,
                           hasCustomSender: false, hasSubject: true,
                           attachmentsGuiSafe: false),
            .nonASCIIAttachmentPath)
        XCTAssertEqual(
            composeRefusal(format: .plain, accessibilityTrusted: true,
                           hasCustomSender: false, hasSubject: true,
                           recipientsAddrSpecOnly: false),
            .displayNameRecipient)
        XCTAssertNil(
            composeRefusal(format: .plain, accessibilityTrusted: true,
                           hasCustomSender: false, hasSubject: true))
    }

    func testReplyForwardRefusal_onlyTwoConditionsApply() {
        XCTAssertEqual(replyForwardRefusal(format: .html, accessibilityTrusted: true),
                       .richTextFormat(.html))
        XCTAssertEqual(replyForwardRefusal(format: .plain, accessibilityTrusted: false),
                       .accessibilityNotGranted)
        XCTAssertNil(replyForwardRefusal(format: .plain, accessibilityTrusted: true))
    }

    // MARK: #534 — temporary reason 9: reply_email with attachments

    /// The reply script's object-model attach wiped the pasted body and Mail's
    /// quote while reporting success (#534). Until #608 attaches through Mail's
    /// editor, the call is refused, and the message must say why, what to do
    /// instead, and where the real fix is tracked.
    func testReplyAttachments_namesReasonRecipeAndFollowUp() {
        let msg = ComposeRefusal.replyAttachmentsUnsupported.message
        XCTAssertFalse(msg.contains("\n"), "single-line error message: \(msg)")
        for needle in ["#534", "#608", "save_as_draft", "WITHOUT the attachments", "drag"] {
            XCTAssertTrue(msg.contains(needle), "must contain '\(needle)': \(msg)")
        }
    }

    /// Reason 9 is decided by the arguments alone and is checked first, so its
    /// outcome does not depend on the format or on this machine's grant.
    ///
    /// This pins the pure `replyForwardRefusal` only. At the `reply_email` tool
    /// boundary the handler parses `format` first, so markdown or html with
    /// attachments reports reason 1 there; that order is pinned by
    /// `ReplyEmailToolBoundaryTests.testReplyEmailTool_markdownWithAttachments_reportsFormatFirst`.
    func testReplyForwardRefusal_attachmentsRefuseFirst_whateverElseHolds() {
        for format in [BodyFormat.plain, .markdown, .html] {
            for trusted in [true, false] {
                XCTAssertEqual(
                    replyForwardRefusal(format: format, accessibilityTrusted: trusted,
                                        hasAttachments: true),
                    .replyAttachmentsUnsupported,
                    "format=\(format), trusted=\(trusted)")
            }
        }
    }

    func testReplyForwardRefusal_withoutAttachments_keepsTheTwoOldReasons() {
        XCTAssertEqual(replyForwardRefusal(format: .html, accessibilityTrusted: true,
                                           hasAttachments: false),
                       .richTextFormat(.html))
        XCTAssertEqual(replyForwardRefusal(format: .plain, accessibilityTrusted: false,
                                           hasAttachments: false),
                       .accessibilityNotGranted)
        XCTAssertNil(replyForwardRefusal(format: .plain, accessibilityTrusted: true,
                                         hasAttachments: false))
    }

    // MARK: zero side effects at the production sites

    func testComposeRefused_throwsNamedReason_neverRunsAnyScript() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in XCTFail("no script may run — no draft, no send"); return "" },
            refusal: { .accessibilityNotGranted })
        do {
            _ = try await MailController.shared.composeEmail(
                to: ["a@b.c"], subject: "s", body: "b")
            XCTFail("a refused compose must throw")
        } catch {
            XCTAssertTrue("\(error)".contains("Accessibility"),
                          "error must carry the named reason: \(error)")
            XCTAssertTrue("\(error)".contains("open_mailto"),
                          "error must carry the alternative: \(error)")
        }
    }

    func testCreateDraftRefused_throws_andCreatesNothing() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in XCTFail("no script may run"); return "" },
            refusal: { .nonASCIIAttachmentPath })
        await XCTAssertThrowsErrorAsync(
            try await MailController.shared.createDraft(
                to: ["a@b.c"], subject: "s", body: "b"))
    }

    func testUpdateDraftRefused_deletesNothing() async throws {
        // #276's upsert is create-then-delete. A refusal must land BEFORE the
        // create, so the existing draft is never the casualty of a rejected
        // replacement.
        // The locate step is a READ and may run; what must not happen is the
        // create or the delete.
        nonisolated(unsafe) var mutations: [String] = []
        await MailController.shared.setTestSeams(
            scriptRunner: { script in
                if script.contains("delete") || script.contains("outgoing message") {
                    mutations.append(String(script.prefix(60)))
                }
                return "101\u{1F}old subject"
            },
            refusal: { .accessibilityNotGranted })
        await XCTAssertThrowsErrorAsync(
            try await MailController.shared.updateDraft(
                draftId: "101", subjectMatch: nil, accountName: "Google", accountId: nil,
                to: ["a@b.c"], subject: "s", body: "b", cc: nil, bcc: nil,
                attachments: nil, format: .plain, fromAddress: nil))
        XCTAssertTrue(mutations.isEmpty,
                      "a refused replacement must neither create nor delete: \(mutations)")
    }

    func testReplyRefused_throws_neverRunsAnyScript() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in XCTFail("no script may run — nothing sent, nothing saved"); return "" },
            refusal: { .accessibilityNotGranted })
        await XCTAssertThrowsErrorAsync(
            try await MailController.shared.replyEmail(
                id: "1", mailbox: "INBOX", accountName: "a@b.c", body: "b",
                attachments: nil))
    }

    /// #534: the production site refuses reply attachments before it resolves
    /// anything in Mail or runs a script — draft and send alike. No `refusal`
    /// seam is set: the real derivation runs, and reason 9 does not depend on
    /// this machine's Accessibility grant because it is checked first.
    func testReplyWithAttachments_refusedBeforeAnyScript_draftAndSend() async throws {
        nonisolated(unsafe) var calls = 0
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in calls += 1; return "Reply saved as draft (paste path)" },
            refusal: nil)
        for saveAsDraft in [true, false] {
            do {
                _ = try await MailController.shared.replyEmail(
                    id: "1", mailbox: "INBOX", accountName: "a@b.c", body: "b",
                    attachments: ["/tmp/che-mail-534-does-not-exist.pdf"],
                    saveAsDraft: saveAsDraft)
                XCTFail("a reply with attachments must be refused (save_as_draft=\(saveAsDraft))")
            } catch MailError.invalidParameter(let message) {
                XCTAssertTrue(message.contains("#608"), message)
            } catch {
                XCTFail("expected a named invalidParameter refusal, got \(error)")
            }
        }
        XCTAssertEqual(calls, 0, "no script may run — nothing saved, nothing sent")
    }

    /// #534: an empty or omitted `attachments` is not reason 9. The production
    /// site maps `attachments` to `hasAttachments` (`[]` and `nil` both mean
    /// none); a caller that serializes an empty list must not be refused. The
    /// real derivation runs, so the call may still be refused for this
    /// machine's Accessibility grant, or reach the fake script runner; either
    /// outcome is fine as long as it is not reason 9.
    func testReplyWithoutAttachments_isNotReasonNine() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in "Reply saved as draft (paste path)" },
            refusal: nil)
        for attachments in [[String](), nil] as [[String]?] {
            do {
                _ = try await MailController.shared.replyEmail(
                    id: "1", mailbox: "INBOX", accountName: "a@b.c", body: "b",
                    attachments: attachments, saveAsDraft: true)
            } catch {
                XCTAssertFalse("\(error)".contains("#608"),
                               "attachments=\(String(describing: attachments)) must not be refused as reason 9: \(error)")
            }
        }
    }

    /// #534 moved the `cc_additional` check into the clean path, after the
    /// pre-flight refusal. It must still run there: an invalid address fails by
    /// name and no script runs.
    func testReplyInvalidCc_failsByName_afterThePreflight_noScript() async throws {
        nonisolated(unsafe) var calls = 0
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in calls += 1; return "Reply saved as draft (paste path)" },
            refusal: { nil })
        do {
            _ = try await MailController.shared.replyEmail(
                id: "1", mailbox: "INBOX", accountName: "a@b.c", body: "b",
                ccAdditional: ["not an address"], attachments: nil, saveAsDraft: true)
            XCTFail("an invalid cc_additional must be refused")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("cc_additional"), message)
        } catch {
            XCTFail("expected invalidParameter naming cc_additional, got \(error)")
        }
        XCTAssertEqual(calls, 0, "no script may run")
    }

    func testForwardWithBodyRefused_throws_neverRunsAnyScript() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in XCTFail("no script may run"); return "" },
            refusal: { .accessibilityNotGranted })
        await XCTAssertThrowsErrorAsync(
            try await MailController.shared.forwardEmail(
                id: "1", mailbox: "INBOX", accountName: "a@b.c", to: ["x@y.z"], body: "note"))
    }

    // MARK: the clean path still works, and runtime failures are NOT refusals

    func testEligible_cleanPathSucceeds_resultIsVerbatim() async throws {
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in "Email sent successfully (mailto path)" },
            refusal: { nil })
        let result = try await MailController.shared.composeEmail(
            to: ["a@b.c"], subject: "s", body: "b")
        XCTAssertEqual(result, "Email sent successfully (mailto path)",
                       "no disclosure suffix — there is no other path to disclose")
    }

    func testRuntimeFailure_propagates_neverRetried() async throws {
        enum Boom: Error, LocalizedError { case gui
            var errorDescription: String? { "GUI step failed" } }
        nonisolated(unsafe) var calls = 0
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in calls += 1; throw Boom.gui },
            refusal: { nil })
        do {
            _ = try await MailController.shared.composeEmail(
                to: ["a@b.c"], subject: "s", body: "b")
            XCTFail("a mid-operation failure must propagate")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("GUI step failed"),
                          error.localizedDescription)
        }
        XCTAssertEqual(calls, 1, "exactly the clean attempt — nothing may retry it")
    }

    func testPostDispatchFailure_mapsToUnknownSendState() async throws {
        // #242: once the send keystroke has been dispatched the state is
        // UNKNOWN. A raw POSTDISPATCH token invites an auto-retrying caller to
        // re-send, so the message must say what to check instead.
        nonisolated(unsafe) var calls = 0
        await MailController.shared.setTestSeams(
            scriptRunner: { _ in
                calls += 1
                throw MailError.scriptFailed(message: "POSTDISPATCH: window gone", code: -1)
            },
            refusal: { nil })
        do {
            _ = try await MailController.shared.composeEmail(
                to: ["a@b.c"], subject: "s", body: "b")
            XCTFail("must throw")
        } catch {
            let msg = error.localizedDescription
            XCTAssertTrue(msg.contains("Sent"), "must direct to Sent/Outbox: \(msg)")
            XCTAssertFalse(msg.lowercased().contains("nothing was sent"),
                           "a post-dispatch failure must NOT claim it was a no-op: \(msg)")
        }
        XCTAssertEqual(calls, 1)
    }

    // MARK: schema surface

    func testSchema_composingToolsDropTheRemovedParameters() throws {
        for name in ["compose_email", "create_draft", "reply_email", "forward_email", "update_draft"] {
            let tool = CheAppleMailMCPServer.defineTools().first { $0.name == name }
            let t = try XCTUnwrap(tool, "\(name) must exist")
            guard case .object(let schema) = t.inputSchema,
                  case .object(let props)? = schema["properties"] else {
                return XCTFail("\(name) inputSchema must have properties")
            }
            XCTAssertNil(props["require_wrapper_free"],
                         "\(name) must NOT advertise require_wrapper_free (#304)")
            XCTAssertNil(props["sanitize_links"],
                         "\(name) must NOT advertise sanitize_links (#304)")
        }
    }

    func testSchemaOnlyExplicitIMAPDraftsAdvertiseRichFormats() throws {
        for name in ["compose_email", "create_draft", "reply_email", "forward_email", "update_draft"] {
            let tool = CheAppleMailMCPServer.defineTools().first { $0.name == name }
            let t = try XCTUnwrap(tool, "\(name) must exist")
            guard case .object(let schema) = t.inputSchema,
                  case .object(let props)? = schema["properties"],
                  case .object(let format)? = props["format"],
                  case .array(let values)? = format["enum"] else {
                return XCTFail("\(name) must expose format with an enum")
            }
            let expected = name == "create_draft" ? ["plain", "html", "markdown"] : ["plain"]
            XCTAssertEqual(values.compactMap { $0.stringValue }, expected, name)
        }
    }

    // MARK: the boundary rejects markdown / html by name

    /// Assert on the associated value, not on `"\(error)"` — the latter
    /// re-escapes the quotes inside the message and turns a substring check
    /// into a test of Swift's string-literal rendering.
    private func invalidParameterMessage(_ error: Error) -> String {
        guard case MailError.invalidParameter(let msg) = error else {
            XCTFail("expected MailError.invalidParameter, got \(error)")
            return ""
        }
        return msg
    }

    func testParseBodyFormat_rejectsRichTextByName() throws {
        for raw in ["markdown", "html"] {
            XCTAssertThrowsError(try parseBodyFormat(raw)) { error in
                let msg = self.invalidParameterMessage(error)
                XCTAssertTrue(msg.contains(raw), msg)
                XCTAssertTrue(msg.contains("no longer supported"),
                              "must name the removal, not report an unknown value: \(msg)")
                XCTAssertTrue(msg.contains("'plain'"), msg)
            }
        }
    }

    func testParseBodyFormat_unknownValueNamesThePermittedOne() throws {
        XCTAssertThrowsError(try parseBodyFormat("rtf")) { error in
            let msg = self.invalidParameterMessage(error)
            XCTAssertTrue(msg.contains("\"plain\""), msg)
            XCTAssertTrue(msg.contains("rtf"), "must echo the offending value: \(msg)")
        }
    }

    // spec-example: message-composition / markdown is accepted with the direct write and refused without it
    func testMarkdownIsAcceptedWithTheDirectWriteAndRefusedWithoutIt() throws {
        XCTAssertEqual(try parseCreateDraftBodyFormat(.string("markdown"), directEnabled: true), .markdown)
        XCTAssertEqual(try parseCreateDraftBodyFormat(.string("html"), directEnabled: true), .html)
        XCTAssertEqual(try parseCreateDraftBodyFormat(nil, directEnabled: true), .plain)
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.string("markdown"), directEnabled: false)) { error in
            guard case MailError.invalidParameter(let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, ComposeRefusal.richTextFormat(.markdown).message)
        }
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.string("html"), directEnabled: false)) { error in
            guard case MailError.invalidParameter(let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, ComposeRefusal.richTextFormat(.html).message)
        }
        XCTAssertEqual(try parseCreateDraftBodyFormat(.null, directEnabled: true), .plain)
        XCTAssertEqual(try parseCreateDraftBodyFormat(.string("plain"), directEnabled: false), .plain)
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.string("rtf"), directEnabled: true))
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.int(1), directEnabled: true))
    }

    // spec-example: message-composition / an unknown format with the direct write names all three values
    func testAnUnknownFormatWithTheDirectWriteNamesAllThreeValues() {
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.string("rtf"), directEnabled: true)) { error in
            guard case MailError.invalidParameter(let message) = error else { return XCTFail("\(error)") }
            for value in ["\"plain\"", "\"markdown\"", "\"html\""] {
                XCTAssertTrue(message.contains(value), message)
            }
        }
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.string("rtf"), directEnabled: false)) { error in
            guard case MailError.invalidParameter(let message) = error else { return XCTFail("\(error)") }
            XCTAssertFalse(message.contains("\"markdown\""), "the disabled path keeps its message: \(message)")
        }
    }

    // spec-example: message-composition / an empty format is plain and a number names all three values
    func testAnEmptyFormatIsPlainAndANumberNamesAllThreeValues() throws {
        XCTAssertEqual(try parseCreateDraftBodyFormat(.string(""), directEnabled: true), .plain)
        XCTAssertThrowsError(try parseCreateDraftBodyFormat(.int(1), directEnabled: true)) { error in
            guard case MailError.invalidParameter(let message) = error else { return XCTFail("\(error)") }
            for value in ["\"plain\"", "\"markdown\"", "\"html\""] {
                XCTAssertTrue(message.contains(value), message)
            }
        }
    }

    func testParseBodyFormat_plainAndOmittedStillWork() throws {
        XCTAssertEqual(try parseBodyFormat("plain"), .plain)
        XCTAssertEqual(try parseBodyFormat(nil), .plain)
        XCTAssertEqual(try parseBodyFormat(""), .plain)
    }
}

/// Async variant of XCTAssertThrowsError (XCTest lacks one).
func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    file: StaticString = #filePath, line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("expected error", file: file, line: line)
    } catch {}

}
