import XCTest
@testable import CheAppleMailMCP
import MailSQLite

/// #472 — the orchestration seams of the experimental direct-draft path that
/// need no store and no Mail: the trigger script and the early exits.
final class DirectDraftPathTests: XCTestCase {

    func testTriggerScriptWaitsForTheDraftThenTogglesItsReadStatus() {
        let s = buildDirectDraftTriggerScript(rowId: 305619)
        XCTAssertTrue(s.contains("first message of drafts mailbox whose id is 305619"))
        XCTAssertTrue(s.contains("repeat 40 times"), "wait up to 10 s for Mail to list the new draft")
        XCTAssertTrue(s.contains("DIRECTDRAFT: Mail did not list the new draft"))
        let off = try! XCTUnwrap(s.range(of: "set read status of _m to false"))
        let on = try! XCTUnwrap(s.range(of: "set read status of _m to true"))
        XCTAssertTrue(off.upperBound < on.lowerBound, "false, then true: a net no-op that wakes the sync engine")
        XCTAssertFalse(s.contains("whose content contains"), "#221: never a full-content scan")
        XCTAssertTrue(s.contains("delay 0.5"), "the gap #472 records as validated in #463 (#472 saw 0.3 s leave one draft unread)")
    }

    func testReadRepairScriptMarksTheDraftRead() {
        // #472 live: with a 0.3 s gap one of two drafts ended unread locally
        // (server read=1). After the upload the path re-asserts read status.
        let s = buildDirectDraftMarkReadScript(rowId: 305742)
        XCTAssertTrue(s.contains("first message of drafts mailbox whose id is 305742"))
        XCTAssertTrue(s.contains("set read status of _m to true"))
        XCTAssertFalse(s.contains("to false"))
    }

    func testDisabledFlagIsNotAttemptedAndAddsNoNote() async {
        let outcome = await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: false)
            .attempt(to: ["a@example.org"], subject: "S", body: "B", cc: nil, bcc: nil,
                     attachments: nil, format: .plain, fromAddress: "me@example.org")
        XCTAssertEqual(outcome, .notAttempted(nil), "with the flag off the GUI path runs exactly as before")
        XCTAssertNil(outcome.timingCode, "flag off: no direct rows at all")
    }

    func testIneligibleCallNamesTheReasonBeforeTouchingAnything() async {
        let outcome = await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: true)
            .attempt(to: ["a@example.org"], subject: "S", body: "B", cc: nil, bcc: ["c@example.org"],
                     attachments: nil, format: .plain, fromAddress: "me@example.org")
        XCTAssertEqual(outcome, .notAttempted(.ineligible(.bcc)))
        XCTAssertEqual(outcome.timingCode, "not_attempted:bcc")
    }

    func testANamedSignatureTakesTheGuiPathBeforeTouchingAnything() async {
        // #322 × #472: the direct write cannot apply a named signature (#587),
        // so it must not be silently dropped on that path.
        let named = await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: true)
            .attempt(to: ["a@example.org"], subject: "S", body: "B", cc: nil, bcc: nil,
                     attachments: nil, format: .plain, fromAddress: "me@example.org",
                     signature: ComposeSignatureSelection(mode: .named, name: "Work"))
        XCTAssertEqual(named, .notAttempted(.ineligible(.signature)))
        XCTAssertEqual(named.timingCode, "not_attempted:signature")
        // none is what the direct write produces: it passes eligibility (checked
        // without reaching any gate that reads the host's Mail, #322 verify).
        XCTAssertNil(DirectDraft.eligibility(enabled: true, format: .plain, to: ["a@example.org"], cc: [], bcc: [],
                                             attachments: [], subject: "S", fromAddress: "me@example.org",
                                             signature: ComposeSignatureSelection(mode: .none)))
    }

    /// mail_default is written directly only when Mail lists no signature for
    /// the account; an unreadable list is not "no signature" (#322 verify).
    func testMailDefaultNeedsAnAccountWithoutSignatures() {
        let mailDefault = ComposeSignatureSelection.mailDefault
        XCTAssertTrue(DirectDraft.signatureAllowsDirectWrite(mailDefault, accountSignatureIDs: []))
        XCTAssertFalse(DirectDraft.signatureAllowsDirectWrite(mailDefault, accountSignatureIDs: ["SIG-1"]))
        XCTAssertFalse(DirectDraft.signatureAllowsDirectWrite(mailDefault, accountSignatureIDs: nil))
        XCTAssertTrue(DirectDraft.signatureAllowsDirectWrite(.init(mode: .none), accountSignatureIDs: ["SIG-1"]))
        XCTAssertFalse(DirectDraft.signatureAllowsDirectWrite(.init(mode: .named, name: "Work"), accountSignatureIDs: []))
        XCTAssertEqual(ComposeSignatureReceipt.directWriteDisclosure(mailDefault),
                       " [signature_mode: mail_default; signature_selection: \"\"; selection_verified: true; "
                       + "body_insertion_verified: true; direct write inserted no signature and did not use Mail's signature menu]")
    }

    func testAccountSignatureListsAreReadFromAccountsMap() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("accountsmap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("AccountsMap.plist").path
        let plist: [String: Any] = [
            "A": ["AccountURL": "imap://a%40example.invalid/", "Signatures": [String]()],
            "B": ["AccountURL": "imap://b%40example.invalid/", "Signatures": ["SIG-1", "SIG-2"]],
            "C": ["AccountURL": "imap://c%40example.invalid/"],
            "D": ["AccountURL": "imap://d%40example.invalid/", "Signatures": "not a list"],
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: URL(fileURLWithPath: path))
        XCTAssertEqual(AccountMapper.signatureIDs(forAccount: "A", path: path), [])
        XCTAssertEqual(AccountMapper.signatureIDs(forAccount: "B", path: path), ["SIG-1", "SIG-2"])
        XCTAssertNil(AccountMapper.signatureIDs(forAccount: "C", path: path))
        XCTAssertNil(AccountMapper.signatureIDs(forAccount: "D", path: path))
        XCTAssertNil(AccountMapper.signatureIDs(forAccount: "E", path: path))
        XCTAssertNil(AccountMapper.signatureIDs(forAccount: "A", path: root.appendingPathComponent("missing.plist").path))
    }

    // MARK: - #475 outcome codes (closed list in specs/compose-timing)

    func testIneligibleCodesMatchTheSpecList() {
        let cases: [(DirectDraft.Ineligible, String)] = [
            (.format, "format"), (.attachments, "attachments"), (.bcc, "bcc"),
            (.noRecipient, "noRecipient"), (.displayNameControlCharacter, "displayNameControlCharacter"),
            (.unsupportedAddress, "unsupportedAddress"), (.emptySubject, "emptySubject"),
            (.missingFromAddress, "missingFromAddress"), (.fromNotBare, "fromNotBare"),
            (.signature, "signature"),
        ]
        XCTAssertTrue(DirectDraft.Ineligible.unsupportedAddress.reason.contains("empty quoted name"),
                      "condition 6 names the empty quoted name (#476)")
        for (ineligible, code) in cases {
            let gate = DirectDraftPath.Gate.ineligible(ineligible)
            XCTAssertEqual(gate.code, code)
            XCTAssertEqual(gate.reason, ineligible.reason, "the human reason is unchanged")
        }
    }

    func testGateCodesMatchTheSpecListAndCarryNoComma() {
        let gates: [(DirectDraftPath.Gate, String)] = [
            (.version, "version"), (.account(count: 2), "account"), (.accountSignature, "account_signature"), (.index, "index"),
            (.draftsUnidentified("x, y"), "drafts_unidentified"), (.draftsUnmatched, "drafts_unmatched"),
            (.writerOpen("a, b"), "writer_open"), (.schemaDrift(["p", "q"]), "schema_drift"),
            (.mailbox, "mailbox"), (.sender, "sender"), (.insert("e, f"), "insert"),
        ]
        for (gate, code) in gates {
            XCTAssertEqual(gate.code, code)
            XCTAssertFalse(DirectDraftPath.Outcome.notAttempted(gate).timingCode!.contains(","))
        }
        // Reasons stay word-for-word what the GUI-path note has always said.
        XCTAssertEqual(DirectDraftPath.Gate.version.reason,
                       "Mail/macOS version outside the verified range (Mail 16, macOS 27)")
        XCTAssertEqual(DirectDraftPath.Gate.account(count: 2).reason,
                       "from_address maps to 2 accounts, not exactly one")
        XCTAssertEqual(DirectDraftPath.Gate.schemaDrift(["p", "q"]).reason,
                       "store schema differs from the verified one (p; q)")
    }

    func testCreatedAndFellBackCodes() {
        XCTAssertEqual(DirectDraftPath.Outcome.created("t", pending: false).timingCode, "created")
        XCTAssertEqual(DirectDraftPath.Outcome.created("t", pending: true).timingCode, "created:upload_pending")
        XCTAssertEqual(DirectDraftPath.Outcome.fellBack("r").timingCode, "fell_back:trigger")
    }

    // MARK: - #475 Direct-write path marks

    private func directSegments(enabled: Bool, cc: [String]?, bcc: [String]? = nil, from: String? = "me@example.org")
        async -> [ComposeTiming.Segment] {
        let run = ComposeTiming.Run()
        _ = await ComposeTiming.$currentRun.withValue(run) {
            await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: enabled)
                .attempt(to: ["a@example.org"], subject: "S", body: "B", cc: cc, bcc: bcc,
                         attachments: nil, format: .plain, fromAddress: from)
        }
        return run.collected
    }

    func testFlagOffRecordsNoDirectRows() async {
        let segments = await directSegments(enabled: false, cc: nil)
        XCTAssertTrue(segments.isEmpty, "with the flag off the direct path leaves no trace in the CSV")
    }

    func testIneligibleCallRecordsExactlyEnterAndReturned() async {
        // spec-example: compose-timing / a bcc call records enter and returned with the bcc code
        // The writer is created only after the `eligibility` mark; rows that stop at `enter` and
        // `returned` therefore show the store was never opened for writing.
        let segments = await directSegments(enabled: true, cc: nil, bcc: ["c@example.org"])
        XCTAssertEqual(segments.count, 1)
        guard let segment = segments.first else { return XCTFail("no direct segment recorded") }
        XCTAssertEqual(segment.path, "direct")
        XCTAssertEqual(segment.outcome, "not_attempted:bcc")
        XCTAssertEqual(segment.marks.map(\.label), ["enter", "returned"])
        XCTAssertTrue(segment.marks.allSatisfy { $0.source == "swift" })
        XCTAssertEqual(segment.config["from_address_set"], "true")
        XCTAssertNil(segment.config["window_delay"])
    }

    func testMissingFromAddressIsRecordedAsNotSet() async {
        let segments = await directSegments(enabled: true, cc: nil, from: nil)
        XCTAssertEqual(segments.first?.outcome, "not_attempted:missingFromAddress")
        XCTAssertEqual(segments.first?.config["from_address_set"], "false")
    }

    func testNoRunMeansNoTimingWork() async {
        // Timing off: no run context; the attempt must still behave exactly as before.
        XCTAssertNil(ComposeTiming.currentRun)
        let outcome = await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: true)
            .attempt(to: ["a@example.org"], subject: "S", body: "B", cc: nil, bcc: ["c@example.org"],
                     attachments: nil, format: .plain, fromAddress: "me@example.org")
        XCTAssertEqual(outcome, .notAttempted(.ineligible(.bcc)))
    }

    // spec-example: message-composition / a control character in a Cc name outranks a bad To address
    func testAControlCharacterInACcNameOutranksABadToAddress() async {
        let outcome = await DirectDraftPath(controller: MailController.shared, reader: nil, enabled: true)
            .attempt(to: ["Ann <not-an-address>"], subject: "S", body: "B", cc: ["Bob\u{7F} <bob@example.invalid>"], bcc: nil,
                     attachments: nil, format: .plain, fromAddress: "me@example.org")
        XCTAssertEqual(outcome, .notAttempted(.ineligible(.displayNameControlCharacter)))
        XCTAssertEqual(outcome.timingCode, "not_attempted:displayNameControlCharacter")
    }

    // spec-example: message-composition / a Bcc call with an attachment names the attachment reason
    func testABccCallWithAnAttachmentNamesTheAttachmentReason() {
        XCTAssertEqual(DirectDraft.eligibility(enabled: true, format: .plain, to: ["a@example.invalid"], cc: [],
                                               bcc: ["b@example.invalid"], attachments: ["/tmp/x.pdf"], subject: "S",
                                               fromAddress: "me@example.org"), .attachments)
    }

    // spec-example: message-composition / a folded bare angle address takes the GUI path
    func testAFoldedBareAngleAddressTakesTheGuiPath() {
        XCTAssertEqual(DirectDraft.eligibility(enabled: true, format: .plain, to: ["<\r\n ann@example.invalid>"], cc: [],
                                               bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"),
                       .unsupportedAddress)
    }

    // spec-example: message-composition / a named address with a line break inside the brackets
    func testANamedAddressWithALineBreakInsideTheBrackets() {
        func check(to: [String], cc: [String]) -> DirectDraft.Ineligible? {
            DirectDraft.eligibility(enabled: true, format: .plain, to: to, cc: cc, bcc: [], attachments: [],
                                    subject: "S", fromAddress: "me@example.org")
        }
        XCTAssertEqual(check(to: ["a@example.invalid"], cc: ["Ann <\r\nann@example.invalid>"]), .unsupportedAddress)
        XCTAssertEqual(check(to: ["Ann <ann@example.invalid\r\n>"], cc: []), .unsupportedAddress)
    }

    // spec-example: message-composition / a padded bare angle address is eligible and written trimmed
    func testAPaddedBareAngleAddressIsEligibleAndWrittenTrimmed() {
        XCTAssertNil(DirectDraft.eligibility(enabled: true, format: .plain, to: ["< ann@example.invalid >"], cc: [], bcc: [],
                                             attachments: [], subject: "S", fromAddress: "me@example.org"))
        XCTAssertEqual(DirectDraftPath.storeRecipients(to: ["< ann@example.invalid >"], cc: []),
                       [DraftStoreWriter.Recipient(address: "ann@example.invalid", displayName: "", kind: .to)])
        let m = DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: ["< ann@example.invalid >"],
                                         subject: "S", body: "B", date: Date(), documentUUID: UUID(),
                                         messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (1)")
        XCTAssertTrue(String(decoding: m.mime, as: UTF8.self).contains("\nTo: ann@example.invalid\n"))
    }

    // spec-example: message-composition / a padded bare To is stored without its spaces
    func testAPaddedBareToIsStoredWithoutItsSpaces() {
        XCTAssertEqual(DirectDraftPath.storeRecipients(to: ["  ann@example.invalid  "], cc: []),
                       [DraftStoreWriter.Recipient(address: "ann@example.invalid", displayName: "", kind: .to)])
        let m = DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: ["  ann@example.invalid  "],
                                         subject: "S", body: "B", date: Date(), documentUUID: UUID(),
                                         messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (1)")
        XCTAssertTrue(String(decoding: m.mime, as: UTF8.self).contains("\nTo: ann@example.invalid\n"))
    }

    // spec-example: message-composition / a quoted name with quoted-pairs is stored decoded
    func testAQuotedNameWithQuotedPairsIsStoredDecoded() {
        let entry = "\"He said \\\"hi\\\"\" <he@example.invalid>"
        XCTAssertEqual(DirectDraftPath.storeRecipients(to: [entry], cc: []),
                       [DraftStoreWriter.Recipient(address: "he@example.invalid", displayName: "He said \"hi\"", kind: .to)])
        let m = DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: [entry],
                                         subject: "S", body: "B", date: Date(), documentUUID: UUID(),
                                         messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (1)")
        XCTAssertTrue(String(decoding: m.mime, as: UTF8.self).contains("\nTo: \"He said \\\"hi\\\"\" <he@example.invalid>\n"))
    }

    // spec-example: message-composition / the create_draft description carries the #480 caveat
    func testTheCreateDraftDescriptionCarriesThe480Caveat() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "create_draft" })
        let text = try XCTUnwrap(tool.description)
        XCTAssertTrue(text.contains("NOT YET RUN AGAINST A REAL MAIL STORE"), text)
        XCTAssertTrue(text.contains("#480"), text)
        XCTAssertFalse(text.contains("as unverified — never from an AppleScript body assignment"),
                       "the caveat is its own sentence, not inside the body-source sentence")
    }

    // MARK: - #475 One run per create_draft call

    private func fakeGui(_ csvPath: String) -> () async throws -> String {
        {
            let t0 = Date().timeIntervalSinceReferenceDate
            ComposeTiming.record(ComposeTiming.Segment(
                path: "gui-mailto", outcome: "ok", config: [:],
                marks: [ComposeTiming.Mark(source: "swift", label: "enter", time: t0),
                        ComposeTiming.Mark(source: "swift", label: "returned", time: t0 + 0.25)]),
                csvPath: csvPath)
            return "GUI draft created"
        }
    }

    func testAFallbackIsOneRunWithTheDirectSegmentFirst() async throws {
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("create-draft-run-\(UUID().uuidString).csv").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        var direct = DirectDraftPath(controller: MailController.shared, reader: nil, enabled: true)
        direct.mailInfoPlist = "/nonexistent/Info.plist"   // version gate fails before anything is written
        let result = try await DirectDraftPath.createDraft(
            csvPath: path, directEnabled: true,
            direct: { await direct.attempt(to: ["a@example.org"], subject: "S", body: "B", cc: nil, bcc: nil,
                                           attachments: nil, format: .plain, fromAddress: "me@example.org") },
            gui: fakeGui(path))
        XCTAssertEqual(result, "GUI draft created"
            + " [experimental direct-write not used: Mail/macOS version outside the verified range (Mail 16, macOS 27) — GUI path]")

        let rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").dropFirst()
            .map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(Set(rows.map { $0[0] }).count, 1, "one run_id for the whole call")
        XCTAssertEqual(rows.map { "\($0[10]):\($0[2])" },
                       ["direct:enter", "direct:eligibility", "direct:returned", "gui-mailto:enter", "gui-mailto:returned"])
        XCTAssertEqual(rows.first?[4], "0", "measured from the direct enter mark")
        XCTAssertTrue(rows.prefix(3).allSatisfy { $0[6] == "not_attempted:version" })
        XCTAssertTrue(rows.suffix(2).allSatisfy { $0[6] == "ok" })
        // ms_since_start keeps counting across the segment boundary: the GUI enter
        // row's offset is at least the direct returned row's.
        XCTAssertGreaterThanOrEqual(Int(rows[3][4])!, Int(rows[2][4])!)
    }

    func testACreatedDirectDraftSkipsTheGuiPath() async throws {
        var guiRan = false
        let result = try await DirectDraftPath.createDraft(
            csvPath: nil, directEnabled: true,
            direct: { .created("direct text", pending: false) },
            gui: { guiRan = true; return "gui" })
        XCTAssertEqual(result, "direct text")
        XCTAssertFalse(guiRan)
    }

    func testFlagOffRunsOnlyTheGuiPathWithNoNote() async throws {
        var directRan = false
        let result = try await DirectDraftPath.createDraft(
            csvPath: nil, directEnabled: false,
            direct: { directRan = true; return .created("x", pending: false) },
            gui: { "gui" })
        XCTAssertEqual(result, "gui")
        XCTAssertFalse(directRan)
    }

    // MARK: - #475 verify R2/R3: read status is reported from what was observed

    func testReadOutcomeFollowsWhatWasObserved() {
        XCTAssertEqual(DirectDraftPath.readOutcome([true]), .confirmed)
        XCTAssertEqual(DirectDraftPath.readOutcome([nil, true]), .confirmed, "a transient unreadable look is retried")
        XCTAssertEqual(DirectDraftPath.readOutcome([false, false]), .stillUnread)
        XCTAssertEqual(DirectDraftPath.readOutcome([false, nil, nil]), .stillUnread, "an unread look is a real observation")
        XCTAssertEqual(DirectDraftPath.readOutcome([nil, nil, nil, nil]), .unknown)
        XCTAssertEqual(DirectDraftPath.readOutcome([]), .unknown)
        // R3 (Codex): after a repair, eight unreadable looks are NOT "still unread".
        XCTAssertEqual(DirectDraftPath.readOutcome(Array(repeating: nil, count: 8)), .unknown)
    }

    func testReadOutcomeNotes() {
        XCTAssertEqual(DirectDraftPath.ReadOutcome.confirmed.note, "")
        XCTAssertEqual(DirectDraftPath.ReadOutcome.stillUnread.note,
                       " [note: the draft is uploaded but still shows as unread locally]")
        XCTAssertEqual(DirectDraftPath.ReadOutcome.unknown.note,
                       " [note: the draft is uploaded but its local read status could not be read]")
    }

    // MARK: - #475 verify R3: a failed upload request is only "created" when Mail has the draft

    func testFailedTriggerWithSuccessfulRollbackFallsBack() {
        let outcome = DirectDraftPath.outcomeAfterFailedTrigger(rollbackError: nil, triggerError: "timeout")
        XCTAssertEqual(outcome.timingCode, "fell_back:trigger")
        guard case .fellBack(let reason) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(reason.contains("timeout"))
    }

    func testFailedTriggerWithAnUploadedDraftIsCreated() {
        let outcome = DirectDraftPath.outcomeAfterFailedTrigger(
            rollbackError: DraftStoreWriter.WriteError.alreadyUploaded, triggerError: "timeout")
        XCTAssertEqual(outcome.timingCode, "created")
    }

    func testFailedTriggerWithAFailedRollbackIsPendingNotUploaded() {
        let outcome = DirectDraftPath.outcomeAfterFailedTrigger(
            rollbackError: DraftStoreWriter.WriteError.sql("database is locked"), triggerError: "timeout")
        XCTAssertEqual(outcome.timingCode, "created:upload_pending")
        guard case .created(let text, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertFalse(text.contains("uploaded "), "must not claim an upload nobody confirmed: \(text)")
        XCTAssertTrue(text.contains("could not be reversed"), text)
    }

    func testFallbackNoteFormat() {
        XCTAssertEqual(DirectDraftPath.fallbackNote("cc/bcc are not written directly"),
                       " [experimental direct-write not used: cc/bcc are not written directly — GUI path]")
    }

    /// #497: the upload-confirmation poll interval. Below 50 ms the 10-second
    /// wait would re-read the store hundreds of times; above 250 ms (the value
    /// before #497) gives the gain back. Moving it outside this range needs a
    /// new measurement first, not an edit to this test.
    func testUploadPollIntervalStaysBetween50And250Milliseconds() {
        XCTAssertGreaterThanOrEqual(DirectDraftPath.uploadPollNanoseconds, 50_000_000)
        XCTAssertLessThanOrEqual(DirectDraftPath.uploadPollNanoseconds, 250_000_000)
    }

    /// The account-signature gate runs right after the account gate, and a
    /// direct result carries the no-signature disclosure (#322 verify). The
    /// path needs a real account to reach either, so this checks the source.
    func testAccountSignatureGateAndDisclosureAreWiredIn() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift"), encoding: .utf8)
        let account = try XCTUnwrap(source.range(of: "return .notAttempted(.account(count: uuids.count))"))
        let gate = try XCTUnwrap(source.range(of: "guard DirectDraft.signatureAllowsDirectWrite(signature, accountSignatureIDs: accountSignatureIDs(account)) else {\n            return .notAttempted(.accountSignature)"))
        // #484: the gates read through a seam; each default must still be what the gate always read.
        XCTAssertTrue(source.contains("var accountSignatureIDs: @Sendable (String) -> [String]? = { AccountMapper.localSignatureIDs(forAccount: $0) }"))
        XCTAssertTrue(source.contains("var accountUUIDs: @Sendable (String) -> [String] = { AccountMapper.uuids(forEmail: $0) }"))
        XCTAssertTrue(source.contains("var macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion"))
        let reader = try XCTUnwrap(source.range(of: "guard let reader else { return .notAttempted(.index) }"))
        XCTAssertLessThan(account.upperBound, gate.lowerBound)
        XCTAssertLessThan(gate.upperBound, reader.lowerBound)
        let attempt = try XCTUnwrap(source.range(of: "func attempt(to:"))
        let attemptBody = source[attempt.lowerBound...].prefix(1200)
        XCTAssertTrue(attemptBody.contains("return .created(Self.withSignatureDisclosure(text, signature), pending: pending)"))
    }

    /// The result must still end with the read-status note (#322 verify).
    func testTheSignatureDisclosureGoesBeforeTheReadNote() {
        let base = "Draft created successfully (experimental direct-write path)"
        let disclosure = ComposeSignatureReceipt.directWriteDisclosure(.init(mode: .none))
        XCTAssertEqual(DirectDraftPath.withSignatureDisclosure(base, .init(mode: .none)), base + disclosure)
        for note in [DirectDraftPath.ReadOutcome.stillUnread.note, DirectDraftPath.ReadOutcome.unknown.note] {
            let result = DirectDraftPath.withSignatureDisclosure(base + note, .init(mode: .none))
            XCTAssertTrue(result.hasSuffix(note), result)
            XCTAssertEqual(result, base + disclosure + note)
        }
    }

    // spec-example: message-composition / an empty local list becomes unreadable once iCloud signatures appear
    /// With iCloud-synced signatures present, the local list may be stale, so
    /// the account's signatures are unknown (#322 verify).
    func testICloudSignaturesMakeTheLocalListUnknown() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ubiq-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("AccountsMap.plist").path
        try PropertyListSerialization.data(fromPropertyList: ["A": ["AccountURL": "imap://a%40example.invalid/", "Signatures": [String]()]],
                                           format: .xml, options: 0).write(to: URL(fileURLWithPath: path))
        let ubiquitous = root.appendingPathComponent("Signatures").path
        XCTAssertEqual(AccountMapper.localSignatureIDs(forAccount: "A", path: path, ubiquitousPath: ubiquitous), [])
        try FileManager.default.createDirectory(atPath: ubiquitous, withIntermediateDirectories: true)
        XCTAssertNil(AccountMapper.localSignatureIDs(forAccount: "A", path: path, ubiquitousPath: ubiquitous))
    }

    /// create_draft's direct write has no mailto length limit: a body far over
    /// the GUI path's 8000 encoded characters is eligible and written whole
    /// (#388 verify).
    func testAnOverLimitBodyIsEligibleAndWrittenWhole() throws {
        let body = String(repeating: "中", count: 1000)
        XCTAssertGreaterThan(composeLengthPreflight(to: ["a@example.org"], subject: "S", body: body, cc: nil, bcc: nil).bodyEncodedLength, 8000)
        XCTAssertNil(DirectDraft.eligibility(enabled: true, format: .plain, to: ["a@example.org"], cc: [], bcc: [],
                                             attachments: [], subject: "S", fromAddress: "me@example.org"))
        let message = DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: ["a@example.org"],
                                               subject: "S", body: body, date: Date(), documentUUID: UUID(),
                                               messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (0)")
        XCTAssertGreaterThan(message.mime.count, body.utf8.count)
    }

    /// A refusal from the GUI path keeps the reason the direct write was not
    /// used; other errors are passed on unchanged (#388 verify).
    func testARefusalCarriesWhyTheDirectWriteWasNotUsed() async throws {
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true,
                direct: { .notAttempted(.ineligible(.missingFromAddress)) },
                gui: { throw MailError.invalidParameter("MAILTO_URL_TOO_LONG: x") })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.hasPrefix("MAILTO_URL_TOO_LONG: x"))
            XCTAssertTrue(message.contains("experimental direct-write not used: from_address is required"), message)
        }
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true,
                direct: { .notAttempted(.version) },
                gui: { throw MailError.operationFailed("other") })
            XCTFail("expected the error")
        } catch MailError.operationFailed(let message) {
            XCTAssertEqual(message, "other")
        }
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: false,
                direct: { XCTFail("flag off"); return .notAttempted(nil) },
                gui: { throw MailError.invalidParameter("MAILTO_URL_TOO_LONG: y") })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            XCTAssertEqual(message, "MAILTO_URL_TOO_LONG: y")
        }
    }

    /// The length check must not move into the create_draft case ahead of the
    /// direct write, which would refuse long bodies the direct write can take.
    func testCreateDraftRunsTheDirectWriteBeforeAnyLengthCheck() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift"), encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "case \"create_draft\":"))
        let gui = try XCTUnwrap(source.range(of: "gui: {", range: start.upperBound..<source.endIndex))
        let throughDirect = source[start.upperBound..<gui.lowerBound]
        let lengthTokens = ["composeLengthPreflight", "ComposeLength", "measureMailtoURL", "maxMailtoURLLength", "mailtoURLTooLong"]
        for token in lengthTokens {
            XCTAssertFalse(throughDirect.contains(token), "create_draft must not check the length before or inside the direct write: \(token)")
        }
        // Nor may the direct write itself apply the GUI path's limit.
        for file in ["DirectDraft.swift", "DirectDraftPath.swift"] {
            let text = try String(contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/CheAppleMailMCP/DirectDraft/" + file), encoding: .utf8)
            for token in lengthTokens { XCTAssertFalse(text.contains(token), "\(file) must not reference \(token)") }
        }
    }

    // MARK: - Rich bodies (#477)

    // spec-example: message-composition / an image-only HTML body is ineligible
    func testAnImageOnlyHTMLBodyIsIneligible() {
        XCTAssertEqual(DirectDraft.eligibility(enabled: true, format: .html, body: "<img src=\"x\">", to: ["a@example.org"],
                                               cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"),
                       .format)
        XCTAssertNil(DirectDraft.eligibility(enabled: true, format: .html, body: "<p>hi</p>", to: ["a@example.org"],
                                             cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"))
        XCTAssertNil(DirectDraft.eligibility(enabled: true, format: .markdown, body: "**hi**", to: ["a@example.org"],
                                             cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"))
    }

    // spec-example: message-composition / a rich call with Bcc fails naming the Bcc reason
    func testARichCallWithBccFailsNamingTheBccReason() async throws {
        var guiCalls = 0
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .markdown,
                direct: { .notAttempted(.ineligible(.bcc)) },
                gui: { guiCalls += 1; return "gui" })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            for part in ["markdown", "bcc is not written directly", "format: \"plain\"", "transport: \"imap\""] {
                XCTAssertTrue(message.contains(part), "missing \(part): \(message)")
            }
            XCTAssertFalse(message.contains(" — GUI path]"), message)
            XCTAssertTrue(message.contains("did not create this draft"), message)
            XCTAssertTrue(message.contains("Nothing was written"), message)
        }
        XCTAssertEqual(guiCalls, 0)
    }

    // spec-example: message-composition / Markdown whose rendered HTML exceeds the limit is ineligible
    func testMarkdownWhoseRenderedHTMLExceedsTheLimitIsIneligible() {
        let body = String(repeating: "&", count: AppendDraftTool.maxBodyOctets / 4 + 1)
        XCTAssertLessThan(body.utf8.count, AppendDraftTool.maxBodyOctets)
        XCTAssertEqual(DirectDraft.eligibility(enabled: true, format: .markdown, body: body, to: ["a@example.org"],
                                               cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"),
                       .format)
    }

    // spec-example: message-composition / a body the renderer refuses is not sent to IMAP as a remedy
    func testABodyTheRendererRefusesIsNotSentToIMAPAsARemedy() async throws {
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .html,
                direct: { .notAttempted(.ineligible(.format)) }, gui: { XCTFail("no GUI"); return "gui" })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("transport: \"imap\" uses the same renderer"), message)
            XCTAssertTrue(message.contains("corrected"), message)
        }
    }

    // spec-example: message-composition / a disabled direct write does not render the body
    func testADisabledDirectWriteDoesNotRenderTheBody() {
        func check(enabled: Bool, rendered: () -> Void) -> DirectDraft.Ineligible? {
            DirectDraft.eligibility(enabled: enabled, format: .html, body: "<img src=\"x\">", to: ["a@example.org"],
                                    cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org",
                                    renderer: { body, format in rendered(); return try DirectDraft.renderBody(body, format: format) })
        }
        XCTAssertEqual(check(enabled: false, rendered: { XCTFail("not rendered while disabled") }), .disabled)
        var calls = 0
        XCTAssertEqual(check(enabled: true, rendered: { calls += 1 }), .format)
        XCTAssertEqual(calls, 1)
    }

    // spec-example: message-composition / a Markdown body over the limit is ineligible
    func testAMarkdownBodyOverTheLimitIsIneligible() {
        let body = String(repeating: "a", count: AppendDraftTool.maxBodyOctets + 1)
        XCTAssertEqual(DirectDraft.eligibility(enabled: true, format: .markdown, body: body, to: ["a@example.org"],
                                               cc: [], bcc: [], attachments: [], subject: "S", fromAddress: "me@example.org"),
                       .format)
    }

    // spec-example: message-composition / a rich call whose upload request failed fails after the rollback
    func testARichCallWhoseUploadRequestFailedFailsAfterTheRollback() async throws {
        var guiCalls = 0
        do {
            _ = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .html,
                direct: { .fellBack("Mail could not be asked to upload it (x); the write was rolled back") },
                gui: { guiCalls += 1; return "gui" })
            XCTFail("expected the refusal")
        } catch MailError.invalidParameter(let message) {
            XCTAssertTrue(message.contains("html"), message)
            XCTAssertTrue(message.contains("the write was rolled back"), message)
            XCTAssertTrue(message.contains("local write was reversed"), message)
            XCTAssertTrue(message.contains("not ruled out"), message)
            XCTAssertTrue(message.contains("check the Drafts mailbox"), message)
            for claim in ["did not create", "Nothing was created", "Nothing was written"] {
                XCTAssertFalse(message.contains(claim), "an upload may have begun: \(message)")
            }
        }
        XCTAssertEqual(guiCalls, 0)
    }

    func testACreatedRichDraftIsReturnedAndAPlainCallStillFallsBack() async throws {
        let created = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .markdown,
            direct: { .created("made", pending: false) }, gui: { XCTFail("no GUI"); return "gui" })
        XCTAssertEqual(created, "made")
        let plain = try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: .plain,
            direct: { .notAttempted(.ineligible(.bcc)) }, gui: { "gui" })
        XCTAssertTrue(plain.hasPrefix("gui") && plain.hasSuffix(" — GUI path]"), plain)
    }
}
