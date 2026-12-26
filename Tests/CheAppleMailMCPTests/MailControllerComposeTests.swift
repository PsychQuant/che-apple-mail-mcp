import XCTest
@testable import CheAppleMailMCP

final class MailControllerComposeTests: XCTestCase {

    // MARK: - Test helpers

    /// Tightens lenient `script.contains` assertions (#20 finding C). Asserts
    /// `needle` appears AFTER `before` and BEFORE `after` — defends against
    /// regressions that move a property out of its expected AppleScript
    /// section (e.g. a `set html content to ...` line that ends up after
    /// `end tell` would previously have passed `script.contains` but
    /// crashes Mail.app at runtime).
    private func assertOrdered(
        _ script: String,
        _ needle: String,
        between before: String,
        and after: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let needleR = script.range(of: needle) else {
            XCTFail("script missing required token \(needle.debugDescription)", file: file, line: line)
            return
        }
        guard let beforeR = script.range(of: before) else {
            XCTFail("script missing context anchor \(before.debugDescription)", file: file, line: line)
            return
        }
        guard let afterR = script.range(of: after) else {
            XCTFail("script missing context anchor \(after.debugDescription)", file: file, line: line)
            return
        }
        XCTAssertLessThan(beforeR.lowerBound, needleR.lowerBound,
                          "expected \(needle.debugDescription) to come AFTER \(before.debugDescription)",
                          file: file, line: line)
        XCTAssertLessThan(needleR.lowerBound, afterR.lowerBound,
                          "expected \(needle.debugDescription) to come BEFORE \(after.debugDescription)",
                          file: file, line: line)
    }

    private static let osacompilePath = "/usr/bin/osacompile"

    /// The availability probe for `assertCompiles`. It has to NEED Mail's
    /// scripting dictionary to parse: osacompile resolves a dictionary only when
    /// the script body uses terms from it, so a bare `tell application "Mail"` /
    /// `return 1` compiles for ANY app name. That version said "available" on a
    /// host with no Mail dictionary, after which the script under test failed
    /// with -2741 — a false failure instead of the documented skip (#514 verify,
    /// round 1). `reply … with opening window` is a Mail-only command, so this
    /// parses only where Mail's dictionary is present. It is compiled, never run.
    private static let mailDictionaryProbe = """
        tell application "Mail"
        set probeMessage to first message of inbox
        return reply probeMessage with opening window
        end tell
        """

    private func makeScratchDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("osacompile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Runs `osacompile` on `source`: compile only, the script is never executed.
    /// Returns nil when it has not finished after `timeout` seconds (the process
    /// is terminated then) — osacompile might wait on a "Where is …?" dialog when
    /// an application named in the script cannot be located (not observed on this
    /// host), and a test run must not hang on that. stderr goes to a file, so nothing has to be drained while
    /// waiting.
    private func runOsacompile(
        _ source: String,
        name: String,
        in dir: URL,
        timeout: TimeInterval = 30
    ) throws -> (status: Int32, stderr: String)? {
        let src = dir.appendingPathComponent("\(name).applescript")
        try source.write(to: src, atomically: true, encoding: .utf8)
        let errURL = dir.appendingPathComponent("\(name).stderr")
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let errHandle = try FileHandle(forWritingTo: errURL)
        defer { try? errHandle.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.osacompilePath)
        process.arguments = ["-o", dir.appendingPathComponent("\(name).scpt").path, src.path]
        process.standardError = errHandle
        process.standardOutput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return nil
        }
        let stderr = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
        return (process.terminationStatus, stderr)
    }

    /// Compile-only AppleScript syntax check (#510). Hands `script` to
    /// `/usr/bin/osacompile`, which parses it against Mail's scripting
    /// dictionary and writes a compiled file — it NEVER executes the script and
    /// never touches Mail or any mailbox. `script.contains` assertions cannot
    /// catch an invalid verb (the old `reply all originalMsg …` form was pinned
    /// by exactly such a test while failing to compile with -2741).
    ///
    /// Skips (with the reason) when `osacompile` is missing, gives no answer while
    /// probing, or when the probe cannot parse a Mail-only command (no Mail
    /// dictionary), so a bare CI host reports "skipped", not a false pass or a
    /// false failure. A script under test that does not finish in time FAILS.
    private func assertCompiles(
        _ script: String,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.osacompilePath),
                          "osacompile not available — AppleScript compile check skipped")
        let dir = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        guard let probe = try runOsacompile(Self.mailDictionaryProbe, name: "probe", in: dir) else {
            throw XCTSkip("osacompile gave no answer within 30 s while probing Mail's dictionary — compile check skipped")
        }
        try XCTSkipUnless(probe.status == 0,
                          "Mail scripting dictionary not available — compile check skipped (\(probe.stderr))")

        guard let result = try runOsacompile(script, name: "subject", in: dir) else {
            XCTFail("\(label): osacompile did not finish within 30 s", file: file, line: line)
            return
        }
        XCTAssertEqual(result.status, 0,
                       "\(label) does not compile as AppleScript: \(result.stderr)",
                       file: file, line: line)
    }

    /// The probe is only worth anything if it can tell "this host has no Mail
    /// dictionary" from "Mail is fine". Aim it at an application that does not
    /// exist: it must NOT compile. (The original probe compiled for any name.)
    func testMailDictionaryProbe_doesNotCompileForAnApplicationWithoutADictionary() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: Self.osacompilePath),
                          "osacompile not available — probe check skipped")
        let dir = try makeScratchDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fake = Self.mailDictionaryProbe.replacingOccurrences(
            of: "application \"Mail\"",
            with: "application \"NoSuchApp-\(UUID().uuidString)\"")
        XCTAssertNotEqual(fake, Self.mailDictionaryProbe, "the test must really swap the application name")

        guard let result = try runOsacompile(fake, name: "fake", in: dir) else {
            throw XCTSkip("osacompile gave no answer within 30 s — probe check skipped")
        }
        XCTAssertNotEqual(result.status, 0,
                          "the probe compiled against an application with no dictionary, so it cannot detect a missing Mail dictionary")
    }

    // MARK: - appleScriptEscape

    func testAppleScriptEscape_handlesQuotesAndNewlines() {
        XCTAssertEqual(appleScriptEscape("hello"), "hello")
        XCTAssertEqual(appleScriptEscape("say \"hi\""), "say \\\"hi\\\"")
        XCTAssertEqual(
            appleScriptEscape("line1\nline2"),
            "line1\" & return & \"line2"
        )
    }

    // MARK: - buildComposeEmailScript

    // MARK: - buildCreateDraftScript

    // MARK: - composeReplyHTML (reply/forward HTML composition)

    // MARK: - composeReplyPlainText (issue #43 fix)

    // MARK: - buildReplyEmailScript

    // MARK: - buildReplyEmailScript: cc_additional / attachments / save_as_draft (issue #33)

    // MARK: - buildReplyEmailScript: window-popup behavior (issue #33 verify finding A)

    // MARK: - buildForwardEmailScript

    // MARK: - account_id messageRef propagation (#104 PR-C)
    //
    // reply_email / forward_email keep the `buildReplyEmailScript` /
    // `buildForwardEmailScript` signature unchanged (opaque `messageRef: String`).
    // The #104 account_id disambiguation happens upstream in
    // `MailController.{reply,forward}Email`, which swaps `msgRef` →
    // `resolveMsgRef`.
    //
    // SCOPE OF THESE TESTS (honest): they pin only *builder transparency* —
    // that the builder embeds whatever `messageRef` string it is handed
    // verbatim into `set originalMsg to ...`, without re-deriving or mangling
    // it. They do NOT lock the actual `msgRef → resolveMsgRef` call-site swap
    // inside `MailController` — that swap is the real #104 disambiguation
    // point but `MailController` is an `actor` whose methods shell out to
    // `osascript`, so it is not unit-testable without a live Mail.app.
    // A regression that reverted `resolveMsgRef` → `msgRef` in the controller
    // would NOT fail these tests. That coverage gap is tracked as a follow-up.

    private let prcUUID = "C38E0583-47F8-4468-BE70-43155C15549D"

    // MARK: - sanitize_links wiring contract (#85, sister of #19)
    //
    // These tests pin the END-TO-END forwarding of the `sanitizeLinks` parameter
    // from the script-builder layer down through `renderBody` to the emitted
    // AppleScript. Each test exercises both arms (default-off passthrough +
    // sanitize_links=true block) so a future regression that drops
    // `sanitizeLinks: sanitizeLinks` forwarding in any of the 5 sites
    // (compose/draft/reply/forward MailController methods + composeReplyHTML)
    // will fail at least one assertion. The unit-level
    // `MarkdownRenderingTests` already cover the algorithm; these tests cover
    // the WIRING. Verify with fault injection: set any `sanitizeLinks: ...`
    // call site to hardcoded `false` and re-run — corresponding test must fail.

    // MARK: - parseFetchedOriginalContent

    // MARK: - #131: sender account selection (compose_email / create_draft)

    /// #131: `composeEmail` MUST validate `fromAddress` at the boundary
    /// (mirrors #41 recipient validation). Control characters in sender
    /// would create a header-injection vector at the AppleScript layer.
    func testComposeEmail_rejectsControlCharsInFromAddress() async {
        do {
            _ = try await MailController.shared.composeEmail(
                to: ["x@example.com"],
                subject: "Hi",
                body: "Body",
                fromAddress: "ok@x.com\nBcc: leak@evil.com"
            )
            XCTFail("expected invalidParameter for control-char from_address")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("control characters"))
            XCTAssertTrue(msg.contains("from_address"),
                          "msg must name the from_address field: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testCreateDraft_rejectsMissingAtInFromAddress() async {
        do {
            _ = try await MailController.shared.createDraft(
                to: ["x@example.com"],
                subject: "Hi",
                body: "Body",
                fromAddress: "not-an-email"
            )
            XCTFail("expected invalidParameter for malformed from_address")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("exactly one '@'"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - #134: resolveMsgRef wiring lock for reply/forward overloads

    // MARK: - #218 buildReplyEmailPasteScript (wrapper-free clean reply)
    //
    // The clean path drives Mail's NATIVE `reply` verb (Mail quotes the original
    // itself, correctly, in a `blockquote type="cite"`) and pastes ONLY the new
    // body at the cursor via System Events — NEVER `set content` / `set html
    // content` for the new body (that path is what wraps the user's text in the
    // URLShare/cite wrapper). Window identity = id-delta in the Mail model + a
    // front-window-id guard (reply compose windows have an EMPTY title, so the AX
    // layer is gated on "our window is the frontmost Mail window", never on title).

    func testBuildReplyPasteScript_usesNativeReplyVerb_pastesBody_neverInjectsContent() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "Clean reply text",
            replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("reply originalMsg with opening window"),
                      "must drive Mail's native reply verb (so Mail quotes the original)")
        // THE #218 PROPERTY: the new body must NOT be injected (would re-wrap).
        XCTAssertFalse(s.contains("set content to"),
                       "paste path MUST NOT `set content` for the new body (#218 wrapper)")
        XCTAssertFalse(s.contains("set html content to"),
                       "paste path MUST NOT `set html content` for the new body (#218 wrapper)")
        // new body lands via clipboard paste at the cursor (above the native quote)
        XCTAssertTrue(s.contains("set the clipboard to \"Clean reply text\""))
        XCTAssertTrue(s.contains("keystroke \"v\" using command down"))
    }

    func testBuildReplyPasteScript_send_usesSendShortcut_andLabel() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("keystroke \"d\" using {command down, shift down}"))
        XCTAssertFalse(s.contains("keystroke \"s\" using command down"))
        XCTAssertTrue(s.contains("Reply sent successfully (paste path)"))
    }

    func testBuildReplyPasteScript_draft_usesSaveShortcut_andLabel() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: true)
        XCTAssertTrue(s.contains("keystroke \"s\" using command down"))
        XCTAssertFalse(s.contains("keystroke \"d\" using {command down, shift down}"))
        XCTAssertTrue(s.contains("Reply saved as draft (paste path)"))
    }

    // #510 / #458: Mail has no `reply all` verb. The only valid spelling is the
    // `reply` verb plus its `reply to all` option. The old assertion here pinned
    // `reply all originalMsg with opening window`, which fails to compile
    // (-2741 "Expected end of line, etc. but found identifier"), so every
    // `reply_all: true` call died before Mail was touched.
    func testBuildReplyPasteScript_replyAll_usesReplyVerbWithReplyToAllOption() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: true, saveAsDraft: false)
        XCTAssertTrue(s.contains("reply originalMsg with opening window and reply to all"),
                      "reply-all must be the `reply` verb with the `reply to all` option")
        XCTAssertFalse(s.contains("reply all originalMsg"),
                       "`reply all <msg>` is not valid AppleScript (-2741)")
    }

    func testBuildReplyPasteScript_replyOnly_hasNoReplyToAllOption() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("set replyMsg to reply originalMsg with opening window\n"),
                      "plain reply must stay exactly the verb it was before #510")
        XCTAssertFalse(s.contains("reply to all"),
                       "plain reply must not turn on reply-to-all")
    }

    // Compile-level lock (#510): the generated scripts must be valid AppleScript.
    func testBuildReplyPasteScript_replyAll_compiles() throws {
        try assertCompiles(
            buildReplyEmailPasteScript(messageRef: "msgRef", newBody: "B",
                                       replyAll: true, saveAsDraft: true),
            "reply-all (save as draft) paste script")
        try assertCompiles(
            buildReplyEmailPasteScript(messageRef: "msgRef", newBody: "B",
                                       replyAll: true, saveAsDraft: false),
            "reply-all (send) paste script")
    }

    func testBuildReplyPasteScript_replyOnly_compiles() throws {
        try assertCompiles(
            buildReplyEmailPasteScript(messageRef: "msgRef", newBody: "B",
                                       replyAll: false, saveAsDraft: true),
            "reply (save as draft) paste script")
    }

    func testBuildForwardPasteScript_compiles() throws {
        try assertCompiles(
            buildForwardEmailPasteScript(messageRef: "msgRef", to: ["a@example.org"], newBody: "B"),
            "forward paste script")
    }

    func testBuildReplyPasteScript_windowIdDeltaGuard_frontWindowNotTitle() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        // identify the window by id-delta in the Mail model and gate keystrokes on
        // "OUR window is the frontmost Mail window" (its id is in the delta set).
        // Reply compose windows have an EMPTY title (live-verified), so we must NOT
        // depend on a window title or a localized Re:/Fwd: prefix.
        XCTAssertTrue(s.contains("set _beforeIds to (id of every window)"),
                      "must snapshot window ids before the reply verb")
        XCTAssertTrue(s.contains("if _beforeIds does not contain _thisId then set end of _newIds"),
                      "must compute the new-window id delta")
        XCTAssertTrue(s.contains("if (id of front window) is not in _newIds then error"),
                      "must gate keystrokes on OUR window being the frontmost Mail window (id-based, not title)")
        XCTAssertTrue(s.contains("set frontmost to true"),
                      "must bring Mail frontmost before keystrokes")
        XCTAssertTrue(s.contains("count of sheets of window 1"),
                      "must refuse dispatch while a sheet/panel is open on the frontmost window")
        // MUST NOT depend on the window title (empty for reply windows)
        XCTAssertFalse(s.contains("name of _w"), "must NOT read the window title (empty for reply windows)")
        XCTAssertFalse(s.contains("title of _cand"), "must NOT match the AX window by title")
        XCTAssertFalse(s.contains("Re:"), "must NOT hardcode a localized reply-prefix title")
        XCTAssertFalse(s.contains("Fwd:"), "must NOT hardcode a localized forward-prefix title")
    }

    // #218 verify follow-up: the clean-path saveAsDraft must CLOSE its reply
    // window after ⌘S (the send path's ⇧⌘D closes the window itself). Otherwise
    // every quiet draft leaves a lingering compose window, and an open compose
    // window also holds the draft (blocking deletion). The close must live OUTSIDE
    // the `try` — a close failure must NOT propagate into the legacy fallback
    // (that would produce a second draft, the bug the dispatch-is-last-statement
    // ordering deliberately avoids). It closes by id (`item 1 of _newIds`) with
    // `saving yes` (harmless re-save), distinct from the on-error `saving no`.
    func testBuildReplyPasteScript_saveAsDraft_closesWindowAfterSave() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: true)
        // close by ITERATION + id membership (the reliable form; the `whose id is`
        // filter silently fails on compose windows). `saving yes` re-saves the
        // already-saved draft harmlessly.
        XCTAssertTrue(s.contains("if (id of _cw) is in _newIds then close _cw saving yes"),
                      "saveAsDraft must close the saved draft window by id-iteration (quiet draft)")
        // must be AFTER the try block (so a close failure can't trigger fallback)
        assertOrdered(s, "saving yes", between: "end try", and: "return")
    }

    func testBuildReplyPasteScript_send_noExplicitWindowClose() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        // send path: ⇧⌘D sends + closes the compose window itself — no `saving yes` close.
        XCTAssertFalse(s.contains("saving yes"),
                       "send path must not add an explicit draft-window close (⇧⌘D closes it)")
    }

    func testBuildForwardPasteScript_send_noExplicitWindowClose() {
        // a sending forward → no explicit close (matches reply send path); the #599 draft mode closes with saving yes.
        let s = buildForwardEmailPasteScript(
            messageRef: "msgRef", to: ["x@y.z"], newBody: "B")
        XCTAssertFalse(s.contains("saving yes"))
    }

    func testBuildReplyPasteScript_onError_closesOnlyNewWindows_noDataLoss() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("on error _mErr"))
        // cleanup closes ONLY windows we created (id membership), never a
        // pre-existing user window — and must NOT batch-close by title (data-loss
        // bug, #175 r2). `saving no` discards the abandoned compose.
        XCTAssertTrue(s.contains("if (id of _cw) is in _newIds then close _cw saving no"))
        XCTAssertFalse(s.contains("close (every window whose name"))
    }

    func testBuildReplyPasteScript_cc_setNativelyAfterPaste() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false,
            ccAdditional: ["x@y.z"], saveAsDraft: false)
        // Extra cc is set on the reply message object natively (unchanged from
        // #34), inside `tell replyMsg`, AFTER the body paste so the body-top
        // cursor is undisturbed.
        assertOrdered(s, "make new cc recipient", between: "tell replyMsg", and: "on error _mErr")
        XCTAssertTrue(s.contains("address:\"x@y.z\""))
        // paste must come before the native object mutations (cursor safety)
        assertOrdered(s, "keystroke \"v\" using command down",
                      between: "reply originalMsg with opening window", and: "make new cc recipient")
        // #534: the reply script never attaches through the object model — that
        // insertion wrote the reply's content and wiped the pasted body and quote.
        XCTAssertFalse(s.contains("make new attachment"))
    }

    func testBuildReplyPasteScript_noCc_omitsTellReplyMsgBlock() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "B", replyAll: false, saveAsDraft: false)
        XCTAssertFalse(s.contains("make new cc recipient"))
        XCTAssertFalse(s.contains("tell replyMsg"),
                       "with nothing to set on the reply object, no `tell replyMsg` block is emitted")
        XCTAssertFalse(s.contains("make new attachment"))
    }

    func testBuildReplyPasteScript_escapesBodyQuotes() {
        let s = buildReplyEmailPasteScript(
            messageRef: "msgRef", newBody: "say \"hi\"", replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("set the clipboard to \"say \\\"hi\\\"\""))
    }

    func testBuildReplyPasteScript_embedsMessageRefVerbatim() {
        let uuidRef = resolveMsgRef(id: "42", mailbox: "INBOX",
                                    accountId: "C38E0583-47F8-4468-BE70-43155C15549D",
                                    accountName: "alice@example.com")
        let s = buildReplyEmailPasteScript(
            messageRef: uuidRef, newBody: "B", replyAll: false, saveAsDraft: false)
        XCTAssertTrue(s.contains("(account id \"C38E0583-47F8-4468-BE70-43155C15549D\")"),
                      "messageRef must be embedded verbatim into `set originalMsg to`")
        XCTAssertTrue(s.contains("set originalMsg to (first message"))
    }

    // MARK: - #218 buildForwardEmailPasteScript (wrapper-free clean forward)

    func testBuildForwardPasteScript_usesNativeForwardVerb_pastesBody_neverInjectsContent() {
        let s = buildForwardEmailPasteScript(
            messageRef: "msgRef", to: ["x@y.z"], newBody: "Clean forward note")
        XCTAssertTrue(s.contains("forward originalMsg with opening window"))
        XCTAssertFalse(s.contains("set content to"),
                       "paste path MUST NOT `set content` for the new body (#218 wrapper)")
        XCTAssertFalse(s.contains("set html content to"))
        XCTAssertTrue(s.contains("set the clipboard to \"Clean forward note\""))
        XCTAssertTrue(s.contains("keystroke \"v\" using command down"))
    }

    func testBuildForwardPasteScript_send_usesSendShortcut_andLabel() {
        let s = buildForwardEmailPasteScript(
            messageRef: "msgRef", to: ["x@y.z"], newBody: "B")
        XCTAssertTrue(s.contains("keystroke \"d\" using {command down, shift down}"))
        XCTAssertTrue(s.contains("Email forwarded successfully (paste path)"))
    }

    func testBuildForwardPasteScript_toRecipientsSetNatively() {
        let s = buildForwardEmailPasteScript(
            messageRef: "msgRef", to: ["a@b.c", "d@e.f"], newBody: "B")
        assertOrdered(s, "make new to recipient", between: "tell fwdMsg", and: "on error _mErr")
        XCTAssertTrue(s.contains("address:\"a@b.c\""))
        XCTAssertTrue(s.contains("address:\"d@e.f\""))
    }

    func testBuildForwardPasteScript_windowIdDeltaGuard_frontWindowNotTitle() {
        let s = buildForwardEmailPasteScript(
            messageRef: "msgRef", to: ["x@y.z"], newBody: "B")
        XCTAssertTrue(s.contains("set _beforeIds to (id of every window)"))
        XCTAssertTrue(s.contains("if (id of front window) is not in _newIds then error"))
        XCTAssertTrue(s.contains("on error _mErr"))
        XCTAssertFalse(s.contains("name of _w"))
        XCTAssertFalse(s.contains("Fwd:"))
    }

    // MARK: - validateEmailAddresses (#41)

    func testValidateEmailAddresses_acceptsValid() async throws {
        try await MailController.shared.validateEmailAddresses(
            ["a@b.com", "user.name+tag@example.co.uk", "用戶@xn--wgv71a.com"],
            field: "to"
        )
    }

    func testValidateEmailAddresses_emptyArrayIsNoop() async throws {
        try await MailController.shared.validateEmailAddresses([], field: "cc")
    }

    func testValidateEmailAddresses_rejectsControlChars() async {
        // Header injection attempt: \n in address could try to inject Bcc: header.
        do {
            try await MailController.shared.validateEmailAddresses(
                ["ok@x.com\nBcc: leak@evil.com"],
                field: "cc_additional"
            )
            XCTFail("expected control-char rejection")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("control characters"), "msg must mention control chars: \(msg)")
            XCTAssertTrue(msg.contains("cc_additional"), "msg must include field name: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testValidateEmailAddresses_rejectsMissingAt() async {
        do {
            try await MailController.shared.validateEmailAddresses(["not-an-email"], field: "to")
            XCTFail("expected reject")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("exactly one '@'"), "msg must explain: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - validateAttachmentPaths (#38)

    /// Helper to assert validation throws MailError.invalidParameter with a recognizable fragment.
    private func assertAttachmentRejected(_ paths: [String],
                                          containing fragment: String,
                                          envAllowList: String? = nil,
                                          file: StaticString = #filePath, line: UInt = #line) async {
        if let env = envAllowList {
            setenv("MAIL_MCP_ATTACHMENT_ROOTS", env, 1)
            addTeardownBlock { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") }
        }
        do {
            try await MailController.shared.validateAttachmentPaths(paths)
            XCTFail("expected validation to throw, paths=\(paths)", file: file, line: line)
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected MailError.invalidParameter, got \(error)", file: file, line: line)
                return
            }
            XCTAssertTrue(msg.contains(fragment),
                          "error '\(msg)' must contain '\(fragment)'",
                          file: file, line: line)
        } catch {
            XCTFail("unexpected error: \(error)", file: file, line: line)
        }
    }

    private func assertAttachmentAccepted(_ paths: [String],
                                          envAllowList: String? = nil,
                                          file: StaticString = #filePath, line: UInt = #line) async {
        if let env = envAllowList {
            setenv("MAIL_MCP_ATTACHMENT_ROOTS", env, 1)
            addTeardownBlock { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") }
        }
        do {
            try await MailController.shared.validateAttachmentPaths(paths)
        } catch {
            XCTFail("expected validation to accept paths=\(paths), got error: \(error)",
                    file: file, line: line)
        }
    }

    func testValidateAttachmentPaths_emptyArrayIsNoop() async throws {
        // Defensive: empty array short-circuits, no env var lookup, no FileManager hit.
        try await MailController.shared.validateAttachmentPaths([])
    }

    func testValidateAttachmentPaths_acceptsRegularTempFile() async throws {
        let tmp = "/tmp/che-apple-mail-test-\(UUID().uuidString).txt"
        FileManager.default.createFile(atPath: tmp, contents: Data("ok".utf8))
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        await assertAttachmentAccepted([tmp])
    }

    func testValidateAttachmentPaths_rejectsNonexistent() async {
        let bogus = "/tmp/does-not-exist-\(UUID().uuidString).pdf"
        await assertAttachmentRejected([bogus], containing: "not found")
    }

    func testValidateAttachmentPaths_rejectsSshDirectory() async throws {
        // We can't rely on actual ~/.ssh/id_ed25519 existing in test env. Create a
        // probe file in HOME/.ssh and assert deny-list catches it. If HOME/.ssh
        // doesn't exist or isn't writable, fall back to asserting that any path
        // _under_ ~/.ssh would be rejected (helper compares prefix, file existence
        // is checked first so we need a real file).
        let home = NSHomeDirectory()
        let sshProbe = "\(home)/.ssh/che-apple-mail-test-probe-\(UUID().uuidString).txt"
        // Try to create — if can't, skip
        let parent = "\(home)/.ssh"
        guard FileManager.default.isWritableFile(atPath: parent) ||
              ((try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)) != nil),
              FileManager.default.createFile(atPath: sshProbe, contents: Data("probe".utf8)) else {
            throw XCTSkip("Cannot create probe file under ~/.ssh in test env")
        }
        addTeardownBlock { try? FileManager.default.removeItem(atPath: sshProbe) }
        await assertAttachmentRejected([sshProbe], containing: ".ssh")
    }

    func testValidateAttachmentPaths_rejectsSystemPath() async {
        // /etc/hosts always exists on macOS; under deny-list "/etc".
        await assertAttachmentRejected(["/etc/hosts"], containing: "/etc")
    }

    func testValidateAttachmentPaths_resolvesSymlinkBeforeCheck() async throws {
        // Create symlink in /tmp pointing to /etc/hosts (deny-listed).
        // Without symlink resolution, the path "/tmp/symlink" looks safe (under /tmp)
        // and bypasses deny-list. With resolution, the resolved path is /etc/hosts
        // and gets rejected.
        let symlink = "/tmp/che-apple-mail-test-symlink-\(UUID().uuidString)"
        try FileManager.default.createSymbolicLink(atPath: symlink, withDestinationPath: "/etc/hosts")
        addTeardownBlock { try? FileManager.default.removeItem(atPath: symlink) }
        await assertAttachmentRejected([symlink], containing: "/etc")
    }

    func testValidateAttachmentPaths_envAllowList_acceptsAllowed() async throws {
        let tmp = "/tmp/che-apple-mail-allow-\(UUID().uuidString).txt"
        FileManager.default.createFile(atPath: tmp, contents: Data("ok".utf8))
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        await assertAttachmentAccepted([tmp], envAllowList: "/tmp")
    }

    func testValidateAttachmentPaths_envAllowList_rejectsOutsideAllowed() async throws {
        // /tmp is not in env allow-list "/var/folders" — should reject even though
        // /tmp itself isn't deny-listed.
        let tmp = "/tmp/che-apple-mail-deny-\(UUID().uuidString).txt"
        FileManager.default.createFile(atPath: tmp, contents: Data("ok".utf8))
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        await assertAttachmentRejected([tmp], containing: "MAIL_MCP_ATTACHMENT_ROOTS",
                                        envAllowList: "/Users/nonexistent-allow-root")
    }

    func testValidateAttachmentPaths_multiplePaths_collectsAllFailures() async {
        // /etc/hosts (system deny) + bogus nonexistent. Both should be in error msg.
        let bogus = "/tmp/missing-\(UUID().uuidString).pdf"
        do {
            try await MailController.shared.validateAttachmentPaths(["/etc/hosts", bogus])
            XCTFail("expected validation to throw")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected MailError.invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("/etc"), "msg must mention /etc rejection: \(msg)")
            XCTAssertTrue(msg.contains("not found"), "msg must mention bogus path not found: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - validateAttachmentPaths: regular files only (#543)

    /// A fresh temporary directory for one test, removed afterwards.
    private func makeScratchDir() throws -> String {
        let dir = "/tmp/che-apple-mail-543-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: dir) }
        return dir
    }

    func testValidateAttachmentPaths_acceptsOnlyRegularFiles_exampleTable() async throws {
        // spec-example: message-composition / attachment path kinds
        let dir = try makeScratchDir()
        let file = "\(dir)/report.txt"
        XCTAssertTrue(FileManager.default.createFile(atPath: file, contents: Data("ok".utf8)))
        let fileLink = "\(dir)/link-to-file"
        try FileManager.default.createSymbolicLink(atPath: fileLink, withDestinationPath: file)
        let subdir = "\(dir)/folder"
        try FileManager.default.createDirectory(atPath: subdir, withIntermediateDirectories: false)
        let dirLink = "\(dir)/link-to-folder"
        try FileManager.default.createSymbolicLink(atPath: dirLink, withDestinationPath: subdir)
        let package = "\(dir)/Note.rtfd"
        try FileManager.default.createDirectory(atPath: package, withIntermediateDirectories: false)
        XCTAssertTrue(FileManager.default.createFile(atPath: "\(package)/TXT.rtf", contents: Data("{\\rtf1}".utf8)))
        let fifo = "\(dir)/pipe"
        XCTAssertEqual(mkfifo(fifo, 0o600), 0, "mkfifo failed: errno \(errno)")

        await assertAttachmentAccepted([file])
        await assertAttachmentAccepted([fileLink])
        await assertAttachmentRejected([subdir], containing: "'\(subdir)' rejected: not a regular file (directory)")
        await assertAttachmentRejected([dirLink], containing: "'\(dirLink)' rejected: not a regular file (directory)")
        await assertAttachmentRejected([package], containing: "'\(package)' rejected: not a regular file (directory)")
        await assertFifoRejectedWithoutOpening(fifo, path: fifo, containing: "'\(fifo)' rejected: not a regular file (FIFO)")
        await assertAttachmentRejected(["/dev/null"], containing: "'/dev/null' rejected: not a regular file (character device)")
    }

    /// Scenario: a FIFO with no writer is rejected without being opened (opening it for reading would block).
    /// Bounded (verify round 1, row 3): a writer thread keeps trying a non-blocking open for writing, which succeeds
    /// only while some reader has the FIFO open. If validation ever opened the FIFO, the writer's open would succeed —
    /// that also unblocks the reader, so a regression FAILS here instead of hanging the suite.
    func testValidateAttachmentPaths_rejectsAFifoWithoutOpeningIt() async throws {
        let dir = try makeScratchDir()
        let fifo = "\(dir)/pipe"
        XCTAssertEqual(mkfifo(fifo, 0o600), 0)
        await assertFifoRejectedWithoutOpening(fifo, path: fifo, containing: "'\(fifo)' rejected: not a regular file (FIFO)")
    }

    /// Every validation of a FIFO runs under a `FifoReaderProbe`, so a regression that opens it fails instead of
    /// hanging the run (a test without the probe blocked the whole suite in the mutation check).
    private func assertFifoRejectedWithoutOpening(_ fifo: String, path: String, containing fragment: String,
                                                  file: StaticString = #filePath, line: UInt = #line) async {
        let probe = FifoReaderProbe(path: fifo)
        probe.start()
        await assertAttachmentRejected([path], containing: fragment, file: file, line: line)
        XCTAssertFalse(probe.stop(), "validation opened the FIFO for reading", file: file, line: line)
    }

    // MARK: - #543 fix round 1: `..` after a symlink, update_draft, remaining kinds

    func testValidateAttachmentPaths_dotDotAfterALinkCountsFromTheLinkTarget() async throws {
        // spec-example: message-composition / attachment path kinds
        let dir = try makeScratchDir()
        let fm = FileManager.default
        try fm.createDirectory(atPath: "\(dir)/real/sub", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: "\(dir)/a", withIntermediateDirectories: false)
        try fm.createSymbolicLink(atPath: "\(dir)/a/L", withDestinationPath: "\(dir)/real/sub")
        // kernel: a/L/../X is real/X
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/real/target.txt", contents: Data("ok".utf8)))
        XCTAssertEqual(mkfifo("\(dir)/real/pipe", 0o600), 0)
        // a regular decoy where the old string-only `..` collapse looked (a/pipe)
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/a/pipe", contents: Data("decoy".utf8)))

        // Fix round 2: a `.` or `..` component is refused before anything else, so the textual and the physical
        // reading of an accepted path always name the same file, whatever the open panel's Go-to field does with `..`.
        let component = "rejected: contains a '.' or '..' path component"
        await assertAttachmentRejected(["\(dir)/a/L/../target.txt"], containing: "'\(dir)/a/L/../target.txt' \(component)")
        await assertFifoRejectedWithoutOpening("\(dir)/real/pipe", path: "\(dir)/a/L/../pipe", containing: component)
        // the same file named without `..` is accepted
        await assertAttachmentAccepted(["\(dir)/real/target.txt"])

        // relative input, resolved against the working directory
        let saved = fm.currentDirectoryPath
        XCTAssertTrue(fm.changeCurrentDirectoryPath(dir))
        defer { fm.changeCurrentDirectoryPath(saved) }
        await assertAttachmentRejected(["a/L/../target.txt"], containing: component)
        await assertAttachmentRejected(["./real/target.txt"], containing: component)
        await assertAttachmentAccepted(["real/target.txt"])
    }

    func testValidateAttachmentPaths_allowListJudgesTheKernelTarget() async throws {
        // spec-example: message-composition / attachment path kinds
        let dir = try makeScratchDir()
        let fm = FileManager.default
        try fm.createDirectory(atPath: "\(dir)/allowed", withIntermediateDirectories: false)
        try fm.createDirectory(atPath: "\(dir)/outside/inner", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: "\(dir)/allowed/L", withDestinationPath: "\(dir)/outside/inner")
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/outside/secret.txt", contents: Data("s".utf8)))
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/allowed/secret.txt", contents: Data("decoy".utf8)))
        await assertAttachmentRejected(["\(dir)/allowed/L/../secret.txt"], containing: "rejected: contains a '.' or '..' path component",
                                       envAllowList: "\(dir)/allowed")
        // through the link without `..`: the allow-list judges the link's target, outside the allowed root
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/outside/inner/secret.txt", contents: Data("s".utf8)))
        await assertAttachmentRejected(["\(dir)/allowed/L/secret.txt"], containing: "outside MAIL_MCP_ATTACHMENT_ROOTS",
                                       envAllowList: "\(dir)/allowed")
        await assertAttachmentAccepted(["\(dir)/allowed/secret.txt"], envAllowList: "\(dir)/allowed")
    }

    /// Fix round 2: only a component that IS `.` or `..` is refused; names that merely contain dots are fine. The
    /// existence check runs on the caller's path, so a trailing slash after a file is "not found" (ENOTDIR).
    func testValidateAttachmentPaths_dotNamesAndTrailingSlash() async throws {
        // spec-example: message-composition / attachment path kinds
        let dir = try makeScratchDir()
        let fm = FileManager.default
        for name in [".hidden.txt", "a..b.txt", "...txt"] {
            XCTAssertTrue(fm.createFile(atPath: "\(dir)/\(name)", contents: Data("x".utf8)))
            await assertAttachmentAccepted(["\(dir)/\(name)"])
        }
        XCTAssertTrue(fm.createFile(atPath: "\(dir)/report.txt", contents: Data("x".utf8)))
        await assertAttachmentRejected(["\(dir)/report.txt/"], containing: "'\(dir)/report.txt/' not found")
        await assertAttachmentRejected(["\(dir)/./report.txt"], containing: "path component")
    }

    /// Path segments are compared as the filesystem sees them: bytes between slashes, not Characters. A slash
    /// followed by a combining mark is one Character, but still a separator for the kernel.
    func testValidateAttachmentPaths_segmentsAreComparedAsTheFilesystemSeesThem() async throws {
        let dir = try makeScratchDir()
        let mark = "\u{301}"
        await assertAttachmentRejected(["\(dir)/a/../\(mark)b"], containing: "path component")
        await assertAttachmentRejected(["\(dir)/a/./\(mark)b"], containing: "path component")
        await assertAttachmentRejected(["\(dir)/a/..\(mark)/../b"], containing: "path component")
        // a name that merely starts with a combining mark, or has one after dots, is still an ordinary name
        let fm = FileManager.default
        for name in ["\(mark)b.txt", "..\(mark)x.txt"] {
            XCTAssertTrue(fm.createFile(atPath: "\(dir)/\(name)", contents: Data("x".utf8)))
            await assertAttachmentAccepted(["\(dir)/\(name)"])
        }
    }

    /// The filesystem reads a path up to its first NUL byte, so a segment check on the whole text would judge a
    /// different path from the one the system opens. A path with a NUL is refused by name.
    func testValidateAttachmentPaths_aNulByteIsRefused() async throws {
        let dir = try makeScratchDir()
        await assertAttachmentRejected(["\(dir)/..\u{0}suffix"], containing: "NUL")
        await assertAttachmentRejected(["\(dir)/a/..\u{0}"], containing: "NUL")
        await assertAttachmentRejected(["\(dir)/x\u{0}.txt"], containing: "NUL")
    }

    func testNonRegularFileKind_namesEveryKind() throws {
        // spec-example: message-composition / attachment type names
        let dir = try makeScratchDir()
        let fm = FileManager.default
        // socket
        let sockPath = "\(dir)/s"
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutableBytes(of: &addr.sun_path) { raw in sockPath.utf8CString.withUnsafeBytes { raw.copyMemory(from: $0) } }
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(bound, 0, "bind failed: errno \(errno)")
        XCTAssertEqual(MailController.nonRegularFileKind(atResolvedPath: sockPath), "socket")
        // a final symbolic link is reported, not followed
        let file = "\(dir)/f.txt"
        XCTAssertTrue(fm.createFile(atPath: file, contents: Data("x".utf8)))
        try fm.createSymbolicLink(atPath: "\(dir)/link", withDestinationPath: file)
        XCTAssertEqual(MailController.nonRegularFileKind(atResolvedPath: "\(dir)/link"), "symbolic link")
        XCTAssertNil(MailController.nonRegularFileKind(atResolvedPath: file))
        XCTAssertEqual(MailController.nonRegularFileKind(atResolvedPath: "/dev/null"), "character device")
        XCTAssertEqual(MailController.nonRegularFileKind(atResolvedPath: "/dev/disk0"), "block device")
        // a type that cannot be read is refused, never accepted
        XCTAssertEqual(MailController.nonRegularFileKind(atResolvedPath: "\(dir)/missing"), "type could not be read")
    }

    /// Verify round 1, row 2: `update_draft` validates its attachments before its draft scans.
    func testUpdateDraft_rejectsANonRegularAttachmentBeforeAnyMailScript() async throws {
        let dir = try makeScratchDir()
        await MailController.shared.setTestSeams(scriptRunner: { script in
            XCTFail("no Mail script may run before attachment validation; got: \(script.prefix(80))")
            return ""
        }, refusal: nil)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        do {
            _ = try await MailController.shared.updateDraft(
                draftId: "123", subjectMatch: nil, accountName: nil, accountId: nil,
                to: ["someone@example.invalid"], subject: "s", body: "b", attachments: [dir])
            XCTFail("expected validation to throw")
        } catch MailError.invalidParameter(let msg) {
            XCTAssertTrue(msg.contains("not a regular file (directory)"), msg)
        }
    }

    /// Scenario: the new failure joins the existing aggregated error.
    func testValidateAttachmentPaths_directoryAndMissingPathAreReportedTogether() async throws {
        let dir = try makeScratchDir()
        let missing = "\(dir)/missing.pdf"
        do {
            try await MailController.shared.validateAttachmentPaths([dir, missing])
            XCTFail("expected validation to throw")
        } catch MailError.invalidParameter(let msg) {
            XCTAssertTrue(msg.contains("'\(dir)' rejected: not a regular file (directory)"), msg)
            XCTAssertTrue(msg.contains("'\(missing)' not found"), msg)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - validateAttachmentPaths: the deny-list judges which directory, not the spelling (#671)

    /// `root/denied/secret.txt` and `root/allowed/ok.txt` in a fresh temporary directory; `denied` stands in for a
    /// deny-listed root, so no real sensitive directory is touched. `physical` is the directory's physical path.
    private func makeDenyFixture() throws -> (root: String, denied: String, secret: String, ok: String, physical: String) {
        let root = try makeScratchDir()
        let denied = "\(root)/denied", allowed = "\(root)/allowed"
        try FileManager.default.createDirectory(atPath: denied, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(atPath: allowed, withIntermediateDirectories: false)
        let secret = "\(denied)/secret.txt", ok = "\(allowed)/ok.txt"
        FileManager.default.createFile(atPath: secret, contents: Data("s".utf8))
        FileManager.default.createFile(atPath: ok, contents: Data("o".utf8))
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(root, &buffer) != nil else { throw XCTSkip("realpath failed for the scratch directory") }
        return (root, denied, secret, ok, String(cString: buffer))
    }

    /// The spellings of `physical + suffix` that resolution keeps. Only those the kernel opens are returned, so a
    /// platform without them skips the test with a reason instead of passing it.
    private func specialSpellings(of physicalPath: String) throws -> [String] {
        let spelled = ["/.nofollow" + physicalPath, "/.resolve/0" + physicalPath, "/.resolve/1" + physicalPath]
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard !spelled.isEmpty else {
            throw XCTSkip("this platform accepts neither /.nofollow nor /.resolve/<n> as a path prefix")
        }
        return spelled
    }

    func testValidateAttachmentPaths_denyRootsParameterReplacesTheDefaultList() async throws {
        let f = try makeDenyFixture()
        // The plain path under the replacement root is rejected and names it.
        await assertDenied([f.secret], roots: [f.denied], containing: f.denied)
        // The default list is replaced: a path the default list denies is accepted when it is not in `roots`.
        try await MailController.shared.validateAttachmentPaths(["/etc/hosts"], denyRoots: [f.denied])
    }

    func testValidateAttachmentPaths_rootLevelPrefixSpellingsOfADeniedFileAreRejected() async throws {
        let f = try makeDenyFixture()
        for spelled in try specialSpellings(of: f.physical + "/denied/secret.txt") {
            await assertDenied([spelled], roots: [f.denied], containing: f.denied)
        }
    }

    func testValidateAttachmentPaths_rootLevelPrefixSpellingsOfAnAllowedFileAreAccepted() async throws {
        let f = try makeDenyFixture()
        try await MailController.shared.validateAttachmentPaths([f.ok], denyRoots: [f.denied])
        for spelled in try specialSpellings(of: f.physical + "/allowed/ok.txt") {
            do { try await MailController.shared.validateAttachmentPaths([spelled], denyRoots: [f.denied]) }
            catch { XCTFail("an ordinary file spelled \(spelled) must be accepted, got \(error)") }
        }
    }

    func testValidateAttachmentPaths_aLinkIntoTheDeniedDirectoryIsStillRejected() async throws {
        let f = try makeDenyFixture()
        let link = "\(f.root)/allowed/link.txt"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: f.secret)
        await assertDenied([link], roots: [f.denied], containing: f.denied)
    }

    func testValidateAttachmentPaths_lettercaseVariantsOfADeniedDirectoryAreRejected() async throws {
        let f = try makeDenyFixture()
        let variant = "\(f.root)/DENIED/secret.txt"
        guard FileManager.default.fileExists(atPath: variant) else {
            throw XCTSkip("the temporary volume is case-sensitive: DENIED does not name denied")
        }
        await assertDenied([variant], roots: [f.denied], containing: f.denied)
        // Case spelling and a root-level prefix together.
        for spelled in try specialSpellings(of: f.physical + "/DENIED/secret.txt") {
            await assertDenied([spelled], roots: [f.denied], containing: f.denied)
        }
        // The variant of the allowed directory is still accepted.
        try await MailController.shared.validateAttachmentPaths(["\(f.root)/ALLOWED/ok.txt"], denyRoots: [f.denied])
    }

    func testValidateAttachmentPaths_aSlashBeforeACombiningMarkStillSeparatesTheDeniedDirectory() async throws {
        // A file whose name starts with a combining mark: Swift reads "/\u{301}" as one Character, the kernel as a
        // slash and a name. The identity walk must still stat the deny-listed directory.
        let f = try makeDenyFixture()
        let odd = "\u{301}odd.txt"
        let file = "\(f.denied)/\(odd)"
        guard FileManager.default.createFile(atPath: file, contents: Data("s".utf8)) else {
            throw XCTSkip("the temporary volume does not accept a file name that starts with a combining mark")
        }
        XCTAssertEqual(MailController.denyRootVerdict(forResolvedPath: file,
                                                      identities: MailController.denyRootIdentities([f.denied])),
                       .under(f.denied))
        for spelled in try specialSpellings(of: f.physical + "/denied/" + odd) {
            await assertDenied([spelled], roots: [f.denied], containing: f.denied)
        }
    }

    func testValidateAttachmentPaths_aDenyRootThatDoesNotExistIsSkipped() async throws {
        let f = try makeDenyFixture()
        let missing = "\(f.root)/no-such-root"
        try await MailController.shared.validateAttachmentPaths([f.ok], denyRoots: [missing])
        await assertDenied([f.secret], roots: [missing, f.denied], containing: f.denied)
    }

    func testValidateAttachmentPaths_aDenyRootThatCannotBeExaminedSaysSoAndRejectsEveryAttachment() async throws {
        let f = try makeDenyFixture()
        guard getuid() != 0 else { throw XCTSkip("root can examine a directory with no permissions") }
        let locked = "\(f.root)/locked"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: false)
        let unreadableRoot = "\(locked)/inner"
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        do {
            try await MailController.shared.validateAttachmentPaths([f.ok], denyRoots: [unreadableRoot])
            XCTFail("an unexaminable deny root must reject the attachment")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else { return XCTFail("unexpected error \(error)") }
            XCTAssertTrue(msg.contains("the deny-list check could not be completed"), msg)
            XCTAssertTrue(msg.contains(unreadableRoot), msg)
            XCTAssertTrue(msg.contains("Permission denied"), "the errno description must be in the message: \(msg)")
        }
    }

    func testValidateAttachmentPaths_theDefaultPrivateRootIsReachedBySpellingsThatKeepThePrefix() async throws {
        // #710: resolution strips a leading /private, so an ordinary path never matches that default root as
        // text. A spelling that keeps the prefix does reach its directory, and the identity comparison refuses it.
        let f = try makeDenyFixture()
        for spelled in try specialSpellings(of: f.physical + "/allowed/ok.txt") {
            do {
                try await MailController.shared.validateAttachmentPaths([spelled])
                XCTFail("\(spelled) is under the default /private root and must be refused")
            } catch let error as MailError {
                guard case .invalidParameter(let msg) = error else { return XCTFail("unexpected \(error)") }
                XCTAssertTrue(msg.contains("resolves under sensitive directory '/private'"), msg)
            }
        }
        // The same file by its ordinary spelling is accepted (the existing /tmp behaviour).
        try await MailController.shared.validateAttachmentPaths([f.ok])
    }

    func testValidateAttachmentPaths_aTempFileIsAcceptedUnderTheDefaultList() async throws {
        let tmp = "/tmp/che-apple-mail-671-\(UUID().uuidString).txt"
        FileManager.default.createFile(atPath: tmp, contents: Data("ok".utf8))
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        try await MailController.shared.validateAttachmentPaths([tmp])
    }

    func testDenyRootVerdict_anErrorNeverMeansAllowed() throws {
        let f = try makeDenyFixture()
        let roots = MailController.denyRootIdentities([f.denied])
        XCTAssertEqual(roots.count, 1)
        // A deny root that exists but cannot be examined (identity nil) rejects every path.
        let blind: [MailController.DenyRootIdentity] = [("/some/root", nil, "Operation not permitted")]
        guard case .unverifiable = MailController.denyRootVerdict(forResolvedPath: f.ok, identities: blind) else {
            return XCTFail("an unreadable deny root must make the verdict unverifiable")
        }
        // A prefix that cannot be examined (it does not exist) rejects the path.
        guard case .unverifiable(let prefix, _) = MailController.denyRootVerdict(
            forResolvedPath: "\(f.root)/missing-dir/file.txt", identities: roots) else {
            return XCTFail("a prefix that cannot be examined must make the verdict unverifiable")
        }
        XCTAssertEqual(prefix, "\(f.root)/missing-dir")
        // A bare /.resolve/<n> is EINVAL; as the final component it still rejects (the exemption is for non-final).
        if FileManager.default.fileExists(atPath: "/.resolve/0" + f.physical) {
            guard case .unverifiable = MailController.denyRootVerdict(forResolvedPath: "/.resolve/0", identities: roots) else {
                return XCTFail("a final EINVAL prefix must make the verdict unverifiable")
            }
        }
        // The ordinary case is clear, and the denied one names the root.
        XCTAssertEqual(MailController.denyRootVerdict(forResolvedPath: f.ok, identities: roots), .clear)
        XCTAssertEqual(MailController.denyRootVerdict(forResolvedPath: f.secret, identities: roots), .under(f.denied))
        // No roots at all: nothing to compare.
        XCTAssertEqual(MailController.denyRootVerdict(forResolvedPath: f.secret, identities: []), .clear)
    }

    private func assertDenied(_ paths: [String], roots: [String], containing fragment: String,
                              file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await MailController.shared.validateAttachmentPaths(paths, denyRoots: roots)
            XCTFail("expected rejection, paths=\(paths)", file: file, line: line)
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                return XCTFail("expected invalidParameter, got \(error)", file: file, line: line)
            }
            XCTAssertTrue(msg.contains("resolves under sensitive directory") && msg.contains(fragment),
                          "'\(msg)' must name the sensitive directory '\(fragment)'", file: file, line: line)
        } catch {
            XCTFail("unexpected error: \(error)", file: file, line: line)
        }
    }

    // MARK: - validateEmailAddresses (#41) — continued

    func testValidateEmailAddresses_rejectsMultipleAt() async {
        do {
            try await MailController.shared.validateEmailAddresses(["a@b@c.com"], field: "to")
            XCTFail("expected reject")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else { return XCTFail() }
            XCTAssertTrue(msg.contains("exactly one '@'"))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testValidateEmailAddresses_rejectsAtAtBoundaries() async {
        for bogus in ["@nodomain.com", "noprefix@", "@", ""] {
            do {
                try await MailController.shared.validateEmailAddresses([bogus], field: "to")
                XCTFail("expected reject for '\(bogus)'")
            } catch is MailError {
                // expected
            } catch {
                XCTFail("unexpected error type for '\(bogus)': \(error)")
            }
        }
    }

    func testValidateEmailAddresses_collectsAllFailures() async {
        do {
            try await MailController.shared.validateEmailAddresses(
                ["a@b@c.com", "valid@x.com", "bad"],
                field: "to"
            )
            XCTFail("expected reject")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else { return XCTFail() }
            // Both invalid addresses should appear in error message; valid one should not.
            XCTAssertTrue(msg.contains("a@b@c.com"), "msg must list a@b@c.com: \(msg)")
            XCTAssertTrue(msg.contains("'bad'"), "msg must list 'bad': \(msg)")
            XCTAssertFalse(msg.contains("'valid@x.com'"), "msg must NOT list valid address: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - redirectEmail boundary validation (#133)

    /// #133: redirect_email must run the same #41 boundary validation as
    /// compose/reply/forward. Pre-fix it skipped the check, letting malformed
    /// addresses reach Mail.app and surface as opaque AppleScript errors
    /// instead of a clean MailError.invalidParameter. The test passes an
    /// invalid recipient — validation MUST throw before any AppleScript
    /// dispatch attempt (we do not run on a CI worker that talks to Mail.app).
    func testRedirectEmail_rejectsControlCharsInRecipient() async {
        do {
            _ = try await MailController.shared.redirectEmail(
                id: "1", mailbox: "INBOX", accountName: "alice@example.com",
                to: ["ok@x.com\nBcc: leak@evil.com"], accountId: nil
            )
            XCTFail("expected invalidParameter for control-char recipient")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("control characters"),
                          "msg must mention control chars: \(msg)")
            XCTAssertTrue(msg.contains("to"),
                          "msg must include field name 'to': \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testRedirectEmail_rejectsMissingAt() async {
        do {
            _ = try await MailController.shared.redirectEmail(
                id: "1", mailbox: "INBOX", accountName: "alice@example.com",
                to: ["not-an-email"], accountId: nil
            )
            XCTFail("expected invalidParameter for malformed recipient")
        } catch let error as MailError {
            guard case .invalidParameter(let msg) = error else {
                XCTFail("expected invalidParameter, got \(error)")
                return
            }
            XCTAssertTrue(msg.contains("exactly one '@'"),
                          "msg must explain '@' rule: \(msg)")
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    // MARK: - dedupAddresses (#34)

    func testDedupAddresses_removesCaseInsensitiveDuplicates() async {
        let result = await MailController.shared.dedupAddresses(
            ["a@b.com", "A@B.COM", "c@d.com", "a@b.com"]
        )
        XCTAssertEqual(result, ["a@b.com", "c@d.com"], "first-seen wins; case-insensitive dedup")
    }

    func testDedupAddresses_emptyArray() async {
        let result = await MailController.shared.dedupAddresses([])
        XCTAssertEqual(result, [])
    }

    func testDedupAddresses_singleAddress() async {
        let result = await MailController.shared.dedupAddresses(["a@b.com"])
        XCTAssertEqual(result, ["a@b.com"])
    }

    func testDedupAddresses_preservesFirstSeenOrder() async {
        // Order matters for downstream recipientFragment generation.
        let result = await MailController.shared.dedupAddresses(
            ["c@d.com", "a@b.com", "C@D.com", "b@e.com"]
        )
        XCTAssertEqual(result, ["c@d.com", "a@b.com", "b@e.com"])
    }

    // MARK: - Large originalPlain script size (#49)

    // MARK: - #61 indent parity (helper-owns-indent contract)

    // MARK: - #63 attachment count cap

    func testValidateAttachmentPaths_rejectsCountAboveCap() async throws {
        let paths = (1...51).map { "/tmp/file\($0).txt" }
        do {
            try await MailController.shared.validateAttachmentPaths(paths)
            XCTFail("expected throw on count > 50")
        } catch MailError.invalidParameter(let msg) {
            XCTAssertTrue(msg.contains("exceeds cap"), "error message should mention 'exceeds cap'")
            XCTAssertTrue(msg.contains("51"), "error message should mention actual count")
        } catch {
            XCTFail("expected MailError.invalidParameter, got \(error)")
        }
    }

    func testValidateAttachmentPaths_acceptsCountAtCap() async {
        // 50 paths is at the boundary — must NOT throw on count alone.
        // (existence check will throw because /tmp/file<n>.txt don't exist,
        // but that's a different code path; we just want to verify count
        // gate doesn't reject 50.)
        let paths = (1...50).map { "/tmp/file\($0).txt" }
        do {
            try await MailController.shared.validateAttachmentPaths(paths)
            XCTFail("validateAttachmentPaths should fail on missing files (existence layer), not count")
        } catch MailError.invalidParameter(let msg) {
            XCTAssertFalse(msg.contains("exceeds cap"), "count cap should not fire at exactly 50 paths; got: \(msg)")
            // Existence-layer failure is the expected path here.
            XCTAssertTrue(msg.contains("not found"), "expected existence failure, got: \(msg)")
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
    }
}

/// #543: detects whether anything opened a FIFO for reading. A non-blocking open for writing succeeds only while a
/// reader has the FIFO open (otherwise ENXIO); succeeding also releases a reader blocked in open. What it catches: a
/// BLOCKING open for reading, or a reader that stays open while it polls (every 2 ms). It can miss a brief
/// non-blocking open and close between two polls, and it does not release an open for read-write followed by a read.
final class FifoReaderProbe: @unchecked Sendable {
    private let path: String
    private let lock = NSLock()
    private var stopped = false
    private var sawReader = false
    private let done = DispatchSemaphore(value: 0)

    init(path: String) { self.path = path }

    func start() {
        Thread.detachNewThread { [self] in
            while true {
                lock.lock(); let stop = stopped; lock.unlock()
                if stop { break }
                let fd = open(path, O_WRONLY | O_NONBLOCK)
                if fd >= 0 {
                    close(fd)
                    lock.lock(); sawReader = true; lock.unlock()
                    break
                }
                usleep(2_000)
            }
            done.signal()
        }
    }

    /// Stops the probe and reports whether a reader was seen.
    func stop() -> Bool {
        lock.lock(); stopped = true; lock.unlock()
        _ = done.wait(timeout: .now() + 2)
        lock.lock(); defer { lock.unlock() }
        return sawReader
    }
}

