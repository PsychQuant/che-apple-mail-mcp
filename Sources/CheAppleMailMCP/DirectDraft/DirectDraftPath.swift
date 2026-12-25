import Foundation
import MailSQLite

/// #472 — the trigger: Mail must first list the new draft (its model notices an
/// external insert within seconds, #463), then a read-status toggle false → true
/// creates a Mail-originated action, which wakes the sync engine; it processes
/// every action above its cursor, the injected upload included (#463 Round 2:
/// uploaded 1.8 s after toggling the draft's own read status).
///
/// #489 — with `timing` the script also logs `trigger_script_start`,
/// `trigger_listed`, `trigger_unread` and `trigger_read`. Between the two
/// toggles it adds only the `trigger_unread` mark: no delay, no control flow
/// (transaction-safety rule item 8). Without `timing` the script is the same,
/// character for character, as before #489.
func buildDirectDraftTriggerScript(rowId: Int64, timing: Bool = ComposeTiming.isEnabled) -> String {
    func mark(_ label: String) -> String {
        timing ? "\n        " + ComposeTiming.markStatement(label) : ""
    }
    return (timing ? ComposeTiming.prelude : "") + """
    tell application "Mail"\(mark("trigger_script_start"))
        set _m to missing value
        repeat 40 times
            try
                set _m to (first message of drafts mailbox whose id is \(rowId))
                exit repeat
            end try
            delay 0.25
        end repeat
        if _m is missing value then error "DIRECTDRAFT: Mail did not list the new draft within 10 s"\(mark("trigger_listed"))
        set read status of _m to false\(mark("trigger_unread"))
        delay 0.5
        set read status of _m to true\(mark("trigger_read"))
        return "toggled"
    end tell
    """
}

/// #472 live: with a 0.3 s gap between the two toggles, one of two drafts ended
/// unread locally while the server had it read. After the upload the path
/// re-asserts read status with this script when the row still says unread.
func buildDirectDraftMarkReadScript(rowId: Int64) -> String {
    """
    tell application "Mail"
        set _m to (first message of drafts mailbox whose id is \(rowId))
        set read status of _m to true
        return "read"
    end tell
    """
}

/// #484 — what the direct-write path asks of Mail. `MailController` is the real
/// one; tests give `DirectDraftPath` a stand-in, so every outcome after the write
/// can be exercised without Mail, against a real `DraftStoreWriter` on a test store.
protocol DirectDraftMailControl: Sendable {
    /// Opens Mail when it is not running; returns what it had to do (#887).
    func openMailIfNotRunning(mayLaunch: Bool) async throws -> MailLauncher.Start
    func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any]
    func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof
    func triggerDirectDraftUpload(rowId: Int64, timing: Bool) async throws -> String
    func markDirectDraftRead(rowId: Int64) async throws -> String
}

extension MailController: DirectDraftMailControl {
    /// Runs the trigger through the cancellable `osascript` transport (#406).
    func triggerDirectDraftUpload(rowId: Int64, timing: Bool) throws -> String {
        try runDraftScanScript(buildDirectDraftTriggerScript(rowId: rowId, timing: timing), timeout: 20)
    }

    func markDirectDraftRead(rowId: Int64) throws -> String {
        try runDraftScanScript(buildDirectDraftMarkReadScript(rowId: rowId), timeout: 10)
    }
}

/// #472 — EXPERIMENTAL: write a draft straight into Mail's store, then have Mail
/// upload it. Every step that could go wrong before the trigger falls back to the
/// GUI path; after the trigger there is no fallback (it would duplicate the draft).
struct DirectDraftPath {
    let controller: any DirectDraftMailControl
    let reader: EnvelopeIndexReader?
    var enabled: Bool = DirectDraft.isEnabled
    /// Shared with the GUI path of the same call (#887).
    var opening = MailOpening()
    var databasePath: String = EnvelopeIndexReader.defaultDatabasePath
    /// #479: refused for attachments on top of the shared list.
    var refusedAttachmentDirectories = DirectDraftAttachment.refusedDirectories
    /// Whether a directory or file is on a volume of this computer (#479); no test mounts another.
    var isOnLocalVolume: @Sendable (Int32) -> Bool = { IMAPMIMEDraftAttachment.isOnLocalVolume($0) }
    /// A test changes a file here, after the list was accepted (#479).
    var attachmentsAccepted: @Sendable () -> Void = {}
    /// A test cancels the call here: after the last octet of a file, and before the write (#479).
    var attachmentRead: @Sendable () -> Void = {}
    var beforeInsert: @Sendable () -> Void = {}
    /// A test makes the writer fail here (#478).
    var prepareWriter: @Sendable (DraftStoreWriter) -> Void = { _ in }
    /// A test changes the store here: the original of a reply was read, and nothing is written yet (#478).
    var originalChosen: @Sendable () -> Void = {}
    var mailInfoPlist: String = "/System/Applications/Mail.app/Contents/Info.plist"
    var uploadDeadline: TimeInterval = 10
    /// #484: the rest of what the gates read from the host, so a test store does
    /// not depend on this machine's OS version or its Mail accounts. The defaults
    /// are what the gates always read; a gate still runs on every call (rule item 4).
    var macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    var accountUUIDs: @Sendable (String) -> [String] = { AccountMapper.uuids(forEmail: $0) }
    /// #478: whether the attribution line of a quoted original is written in Traditional Chinese.
    var prefersTraditionalChinese: @Sendable () -> Bool = {
        Locale.preferredLanguages.first.map(DirectDraftReply.isTraditionalChinese) ?? false
    }
    var accountSignatureIDs: @Sendable (String) -> [String]? = { AccountMapper.localSignatureIDs(forAccount: $0) }

    /// How often the wait after the upload request re-reads the store (#497).
    /// An upload is noticed up to one interval late, about half an interval on
    /// average, so 100 ms instead of 250 ms reports it ~75 ms sooner. The
    /// 10-second limit and the read repair are unchanged (rule item 7).
    static let uploadPollNanoseconds: UInt64 = 100_000_000

    /// Why an attempt stopped before writing. `reason` is the human text of the
    /// GUI-path note (unchanged since #472); `code` is the fixed timing-CSV code
    /// (#475) — a closed list, kept free of commas because the CSV is unquoted.
    enum Gate: Equatable {
        case ineligible(DirectDraft.Ineligible)
        /// Condition 1 with the renderer's own reason (#477): the same timing code as `.ineligible(.format)`.
        case unrenderable(String)
        /// Condition 2 with its reason (#479): a file that cannot be written directly, or no place for it.
        case unusableAttachment(String)
        /// A file that `AttachmentHomeRule` refuses (#479). No other path is tried: the GUI path would attach it.
        case protectedAttachment(String)
        /// A checked file changed before it was read (#479). The path may name another file by now, so the
        /// GUI path, which would open the path again, is not taken.
        case attachmentChanged(String)
        /// The call was cancelled while its files were read (#479).
        case cancelled
        /// mail_default for an account Mail has a signature for (#322 verify, #587).
        case accountSignature
        case version
        /// The account or its number changed while Mail started (#887).
        case accountChanged
        case account(count: Int)
        case index
        /// Mail was not running and did not start (#887). No other path is tried: each of them needs Mail.
        case mailNotOpened(String)
        case draftsUnidentified(String)
        case draftsUnmatched
        case writerOpen(String)
        case schemaDrift([String])
        case mailbox
        case sender
        /// #478: the original of a reply was not found or cannot be used.
        case replyOriginal(String)
        /// `reversed` false: the failed write left its file or its transaction behind (#478).
        case insert(String, reversed: Bool = true)

        var code: String {
            switch self {
            case .ineligible(let i): return String(describing: i)
            case .unrenderable: return String(describing: DirectDraft.Ineligible.format)
            case .unusableAttachment, .protectedAttachment, .attachmentChanged, .cancelled: return String(describing: DirectDraft.Ineligible.attachments)
            case .version: return "version"
            case .account, .accountChanged: return "account"
            case .accountSignature: return "account_signature"
            case .index: return "index"
            case .mailNotOpened: return "mail_not_opened"
            case .draftsUnidentified: return "drafts_unidentified"
            case .draftsUnmatched: return "drafts_unmatched"
            case .writerOpen: return "writer_open"
            case .schemaDrift: return "schema_drift"
            case .mailbox: return "mailbox"
            case .sender: return "sender"
            case .replyOriginal: return "reply_original"
            case .insert: return "insert"
            }
        }

        var reason: String {
            switch self {
            case .ineligible(let i): return i.reason
            case .unrenderable(let why): return "the body cannot be rendered in its format: \(why)"
            case .cancelled: return "the call was cancelled before the draft was written"
            case .unusableAttachment(let why), .protectedAttachment(let why), .attachmentChanged(let why): return "the attachments cannot be written directly: \(why)"
            case .version: return "Mail/macOS version outside the verified range (Mail 16, macOS 27)"
            case .accountChanged: return "the account of from_address changed while Mail started"
            case .account(let n): return "from_address maps to \(n) accounts, not exactly one"
            case .accountSignature: return "Mail lists a signature for this account, or the list could not be read, and the direct write does not insert signatures yet (#587)"
            case .index: return "the Envelope Index is not readable"
            case .mailNotOpened(let why): return why
            case .draftsUnidentified(let why): return "could not identify the Drafts mailbox: \(why)"
            case .draftsUnmatched: return "Mail did not confirm a Drafts mailbox path in the index"
            case .writerOpen(let why): return "the store could not be opened for writing: \(why)"
            case .schemaDrift(let drift): return "store schema differs from the verified one (\(drift.joined(separator: "; ")))"
            case .mailbox: return "the Drafts mailbox is not a single IMAP mailbox row"
            case .sender: return "no existing sender row for from_address in this account"
            case .replyOriginal(let why): return why
            case .insert(let why, let reversed):
                return "the direct write failed and \(reversed ? "was rolled back" : "could not be fully reversed"): \(why)"
            }
        }
    }

    enum Outcome: Equatable {
        /// Not tried; `nil` = the flag is off (no note, no timing rows).
        case notAttempted(Gate?)
        /// Draft written and handed to Mail. The text is the tool result;
        /// `pending` = the upload was requested but not confirmed in time.
        case created(String, pending: Bool)
        /// Written, and the local write was reversed after the upload request failed. An upload that had begun is
        /// not ruled out. The GUI path runs for a plain call that is not a reply.
        case fellBack(String)
        /// The attempt ended as the first value says, and the GUI path, which would open the paths again, is
        /// not taken because an attachment is no longer the file that was checked (#479).
        indirect case stopped(Outcome, changed: String)

        /// For a plain call that is not a reply.
        var leadsToTheGUIPath: Bool {
            switch self {
            case .notAttempted(nil), .fellBack: return true
            case .notAttempted(let gate?): return DirectOnlyRefusal(gate).mayTakeTheGUIPath
            case .created, .stopped: return false
            }
        }

        /// The `outcome` column of this attempt's `direct` timing rows (#475);
        /// nil when the attempt did not run at all.
        var timingCode: String? {
            switch self {
            case .notAttempted(nil): return nil
            case .notAttempted(.insert(_, reversed: false)?): return "write_not_reversed"
            case .notAttempted(let gate?): return "not_attempted:\(gate.code)"
            case .created(_, let pending): return pending ? "created:upload_pending" : "created"
            case .fellBack: return "fell_back:trigger"
            case .stopped(let ended, _): return ended.timingCode
            }
        }
    }

    /// #475 — the whole `create_draft` call as one timing run: the direct-write
    /// attempt (when enabled) and, unless it created the draft, left part of a write behind or saw an attachment change, the GUI
    /// path for a plain call that is not a reply (a markdown or html call, #477, and a reply, #478, fail instead),
    /// whose result then carries the fallback note. `csvPath` nil = timing off.
    static func createDraft(csvPath: String?, directEnabled: Bool, format: BodyFormat = .plain, isReply: Bool = false,
                            direct: () async -> Outcome,
                            gui: () async throws -> String) async throws -> String {
        try await ComposeTiming.withRun(csvPath: csvPath) {
            var note = ""
            var refusal = DirectOnlyRefusal.notWritten(.ineligible(.disabled))
            if directEnabled {
                var outcome = await direct(), changed: String?
                if case .stopped(let ended, let what) = outcome { (outcome, changed) = (ended, what) }
                switch outcome {
                case .created(let text, _): return text
                case .notAttempted(let gate):
                    if let gate { refusal = DirectOnlyRefusal(gate) }
                    note = gate.map { fallbackNote($0.reason) } ?? ""
                case .fellBack(let why):
                    refusal = .reversedAfterUploadRequest(why)
                    note = fallbackNote(why)
                case .stopped: break   // never nested
                }
                if let changed { throw MailError.invalidParameter(refusal.message(stoppedBecause: changed)) }
            }
            // #477/#478: Markdown, HTML and replies are written only directly; the GUI path writes plain
            // text only and cannot thread a draft.
            // A write that was not fully reversed may not be followed by another path either.
            guard format == .plain, !isReply, refusal.mayTakeTheGUIPath else {
                let message = refusal.message(format, isReply: isReply)
                if case .notWritten(.mailNotOpened) = refusal { throw MailError.operationFailed(message) }   // no parameter is wrong
                throw MailError.invalidParameter(message)
            }
            // After an upload request, an error of the GUI path alone would read as "no draft" (#479).
            var after = ""
            if case .reversedAfterUploadRequest = refusal {
                after = " The local write was reversed; an upload Mail may already have begun is not ruled out (#475), "
                    + "so check the Drafts mailbox before retrying in any way."
            }
            do { return try await gui() + note }
            catch MailError.invalidParameter(let message) where !note.isEmpty {
                // A refusal before any Mail work: keep why the direct write was
                // not used, which is often what to change instead (#388 verify).
                throw MailError.invalidParameter(message + note + after)
            } catch where !after.isEmpty {
                let why = error is CancellationError ? "the GUI path was cancelled" : error.localizedDescription
                throw MailError.operationFailed(why + note + after)
            }
        }
    }

    /// #476 — the To and Cc entries as the store records them, To first: the
    /// address and the decoded display name ('' for none) of each entry.
    static func storeRecipients(to: [String], cc: [String]) -> [DraftStoreWriter.Recipient] {
        func rows(_ entries: [String], _ kind: DraftStoreWriter.Recipient.Kind) -> [DraftStoreWriter.Recipient] {
            entries.map { raw in
                let parsed = parseRecipient(raw)
                return DraftStoreWriter.Recipient(address: parsed.address, displayName: parsed.name ?? "", kind: kind)
            }
        }
        return rows(to, .to) + rows(cc, .cc)
    }

    /// How far a call that is only written directly got before it failed: a Markdown or HTML body
    /// (#477) or a reply (#478). The error names what it was, the reason and the alternatives, and says
    /// only what was observed at that stage: a write reversed after the upload request does not rule out
    /// an upload Mail had already begun (#475 verify R3), so that stage never says that no draft was
    /// created.
    enum DirectOnlyRefusal: Equatable {
        case notWritten(Gate)
        case rolledBackBeforeUploadRequest(Gate)
        case notFullyReversed(Gate)
        case reversedAfterUploadRequest(String)

        init(_ gate: Gate) {
            guard case .insert(_, let reversed) = gate else { self = .notWritten(gate); return }
            self = reversed ? .rolledBackBeforeUploadRequest(gate) : .notFullyReversed(gate)
        }

        var mayTakeTheGUIPath: Bool {
            switch self {
            case .notFullyReversed, .notWritten(.protectedAttachment), .notWritten(.attachmentChanged), .notWritten(.cancelled),
                 .notWritten(.mailNotOpened): return false
            default: return true
            }
        }

        /// For a plain call that is not a reply and does not go on: how far it got, then the attachment.
        func message(stoppedBecause changed: String) -> String {
            let stage: String
            var next = " Check the file and call again."
            switch self {
            case .notWritten(let gate): stage = "did not create this draft: \(gate.reason). Nothing was written."
            case .rolledBackBeforeUploadRequest(let gate), .notFullyReversed(let gate):
                stage = "did not create this draft: \(gate.reason). No upload was requested."
            case .reversedAfterUploadRequest(let why):
                stage = "failed after the draft was written: \(why). The local write was reversed; an upload Mail may already have begun "
                    + "is not ruled out (#475), so check the Drafts mailbox before retrying in any way."
                next = ""   // absence from Drafts does not show that the upload stopped
            }
            return "create_draft \(stage) \(changed), so no other path was tried: the path may name another file by now.\(next)"
        }

        func message(_ format: BodyFormat, isReply: Bool) -> String {
            let rich = format == .plain ? nil : "format \"\(format.rawValue)\""
            let what = isReply ? "a reply (\(DirectDraftReply.idKey))" + (rich.map { " with \($0)" } ?? "") : rich ?? "this call"
            let path = "\(what) is written only by the experimental direct write (\(DirectDraft.envKey)=1)"
            let limits = [rich == nil ? nil : "writes plain text only", isReply ? "cannot thread a reply" : nil].compactMap { $0 }
            let noGUI = " The GUI path was not tried because it \(limits.joined(separator: " and ")). "
            let alternatives = isReply
                ? "use transport: \"imap\" (threaded, but without the quoted original), use reply_email with save_as_draft: true, "
                    + "or leave \(DirectDraftReply.idKey) and \(DirectDraftReply.includeKey) out for a draft outside the thread."
                : "use format: \"plain\", or use transport: \"imap\"."
            switch self {
            case .notWritten(.cancelled):
                return "create_draft did not create this draft: \(DirectDraftPath.Gate.cancelled.reason). Nothing was written, and no other path was tried."
            case .notWritten(.protectedAttachment(let why)):
                return "create_draft did not create this draft: \(why). Nothing was written, and no other path was tried."
            case .notWritten(.mailNotOpened(let why)):
                let without = rich == nil && !isReply ? "" : " Without Mail, transport: \"imap\" can write \(what) for an account set up for it"
                    + (isReply ? " (threaded, but without the quoted original)." : ".")
                return MailOpening.nothingWritten(why) + without
            case .notWritten(.attachmentChanged(let why)):
                return "create_draft did not create this draft: \(why). Nothing was written, and no other path was tried, because the "
                    + "path may name another file by now. Check the file and call again."
            case .notWritten(let gate):
                let stage = "\(path), which did not create this draft: \(gate.reason). Nothing was written.\(noGUI)"
                switch gate {
                case .unrenderable, .ineligible(.format):
                    return stage + "transport: \"imap\" uses the same renderer, so the body must be corrected to keep its format; "
                        + "or use format: \"plain\"."
                default:
                    return stage + "Remove that reason, \(alternatives)"
                }
            case .rolledBackBeforeUploadRequest(let gate):
                return "\(path), which did not create this draft: \(gate.reason). The write was rolled back and "
                    + "no upload was requested.\(noGUI)Remove that reason, \(alternatives)"
            case .notFullyReversed(let gate):
                return "\(isReply || rich != nil ? path : "create_draft tried the experimental direct write (\(DirectDraft.envKey)=1)"): "
                    + "\(gate.reason). No other path was tried and no upload was requested; check the Drafts mailbox before retrying."
            case .reversedAfterUploadRequest(let why):
                return "\(path), and this call failed after the draft was written: \(why). The local write was reversed; "
                    + "an upload Mail may already have begun is not ruled out (#475), so check the Drafts mailbox before "
                    + "retrying in any way.\(noGUI)To retry, \(alternatives)"
            }
        }
    }

    static func fallbackNote(_ reason: String) -> String {
        " [experimental direct-write not used: \(reason) — GUI path]"
    }

    func attempt(to: [String], subject: String, body: String, cc: [String]?, bcc: [String]?,
                 attachments: [String]?, format: BodyFormat, fromAddress: String?,
                 signature: ComposeSignatureSelection = .mailDefault,
                 reply: DirectDraftReply.Request? = nil) async -> Outcome {
        let timer = DirectDraftTimer(fromAddressSet: !(fromAddress ?? "").isEmpty)
        timer.mark("enter")
        var original: DirectDraftReply.Original?
        var written = (files: 0, octets: 0)
        var accepted: [IMAPMIMEDraftAttachment] = []
        let outcome = await attemptSteps(to: to, subject: subject, body: body, cc: cc, bcc: bcc,
                                         attachments: attachments, format: format, fromAddress: fromAddress,
                                         signature: signature, reply: reply, original: &original, written: &written, accepted: &accepted, timer: timer)
        timer.finish(outcome)
        // #887: a later step of this call may not say that nothing was written.
        switch outcome {
        case .fellBack: opening.recordReversedWrite(uploadRequested: true)
        case .notAttempted(.insert(_, reversed: true)?): opening.recordReversedWrite(uploadRequested: false)
        default: break
        }
        // #479: one more look before a call goes on to the GUI path, which opens the paths again.
        if enabled, format == .plain, reply == nil, outcome.leadsToTheGUIPath {
            // A list that was refused for another reason was not accepted, and may lead into the closed part by now.
            if let paths = attachments, let why = AttachmentHomeRule.refusal(paths, allowed: MailController.attachmentAllowRoots) {
                if case .notAttempted(.unusableAttachment?) = outcome { return .notAttempted(.protectedAttachment(why)) }   // its reason names the file
                return .stopped(outcome, changed: why)
            }
            if let file = accepted.first(where: { !$0.isUnchanged }) {
                return .stopped(outcome, changed: "'\(file.filename)' changed after it was checked")
            }
        }
        // The direct write inserted no signature; say so, as the GUI path's
        // receipt does (#322 verify).
        if case .created(let result, let pending) = outcome {
            var text = original.map { Self.withDisclosure(result, DirectDraftReply.disclosure($0)) } ?? result
            if written.files > 0 {
                text = Self.withDisclosure(text, " [\(written.files) attachment\(written.files == 1 ? "" : "s") written into the draft, \(written.octets) octets]")
            }
            text = Self.withDisclosure(text, opening.disclosure)
            return .created(Self.withSignatureDisclosure(text, signature), pending: pending)
        }
        return outcome
    }

    private func attemptSteps(to: [String], subject: String, body: String, cc: [String]?, bcc: [String]?,
                              attachments: [String]?, format: BodyFormat, fromAddress: String?,
                              signature: ComposeSignatureSelection, reply: DirectDraftReply.Request?,
                              original: inout DirectDraftReply.Original?, written: inout (files: Int, octets: Int),
                              accepted: inout [IMAPMIMEDraftAttachment], timer: DirectDraftTimer) async -> Outcome {
        // #477: a rich body is rendered once, here; condition 1 is whether it rendered.
        var richRendering: DirectDraft.RenderedBody?
        var renderFailure: String?
        if enabled, format != .plain {
            do { richRendering = try DirectDraft.renderBody(body, format: format) }
            catch MailError.invalidParameter(let why) { renderFailure = why }
            catch { renderFailure = error.localizedDescription }
        }
        // #479: before anything else that could send the call to the GUI path.
        if enabled, let paths = attachments, let why = AttachmentHomeRule.refusal(paths, allowed: MailController.attachmentAllowRoots) {
            return .notAttempted(.protectedAttachment(why))
        }
        // #479: the files are checked here, before any gate, and read after the gates.
        var files: [IMAPMIMEDraftAttachment] = []
        var attachmentFailure: String?
        if enabled, let paths = attachments, !paths.isEmpty, renderFailure == nil {
            do { files = try await IMAPMIMEDraftAttachment.validate(paths, alsoRefusing: refusedAttachmentDirectories, localVolumesOnly: true, isLocal: isOnLocalVolume); accepted = files; attachmentsAccepted() }
            catch let refusal as AttachmentHomeRule.Refusal { return .notAttempted(.protectedAttachment(refusal.reason)) }
            catch MailError.invalidParameter(let why) { attachmentFailure = why }
            catch { attachmentFailure = error.localizedDescription }
            if attachmentFailure == nil, let richRendering {
                do { _ = try DirectDraftAttachment.addReferences(to: richRendering, files: [DirectDraftAttachment(name: "x", bytes: Data())], quote: nil, format: format) }
                catch { attachmentFailure = (error as? DirectDraftReply.Unusable)?.reason ?? error.localizedDescription }
            }
        }
        if let no = DirectDraft.eligibility(enabled: enabled, format: format,
                                            bodyRenders: format == .plain || richRendering != nil,
                                            to: to, cc: cc ?? [], bcc: bcc ?? [],
                                            attachmentsAreUsable: attachmentFailure == nil, subject: subject, fromAddress: fromAddress,
                                            signature: signature) {
            // Condition 1 keeps the renderer's reason (#477); the timing code is the same.
            if no == .format, let renderFailure { return .notAttempted(.unrenderable(renderFailure)) }
            if no == .attachments, let attachmentFailure { return .notAttempted(.unusableAttachment(attachmentFailure)) }
            return .notAttempted(no == .disabled ? nil : .ineligible(no))
        }
        timer.mark("eligibility")
        let from = fromAddress!
        guard let version = mailVersion(), version.short.hasPrefix("16."), macOSMajorVersion == 27 else {
            return .notAttempted(.version)
        }
        timer.mark("version_gate")
        let uuids = accountUUIDs(from)
        guard uuids.count == 1, let account = uuids.first else {
            return .notAttempted(.account(count: uuids.count))
        }
        guard DirectDraft.signatureAllowsDirectWrite(signature, accountSignatureIDs: accountSignatureIDs(account)) else {
            return .notAttempted(.accountSignature)
        }
        guard let reader else { return .notAttempted(.index) }

        // #887: the first step that needs Mail. Everything above is judged without it, so a call that is
        // refused there does not make Mail appear.
        let start: MailLauncher.Start
        do { start = try await controller.openMailIfNotRunning(mayLaunch: opening.mayLaunch) }
        catch { return .notAttempted(.mailNotOpened(error.localizedDescription)) }
        opening.record(start)
        // Gates 2 and 3 read files that Mail may rewrite while it starts, so they are judged again.
        if start != .alreadyReady {
            guard accountUUIDs(from) == uuids else { return .notAttempted(.accountChanged) }
            guard DirectDraft.signatureAllowsDirectWrite(signature, accountSignatureIDs: accountSignatureIDs(account)) else {
                return .notAttempted(.accountSignature)
            }
        }

        // Drafts mailbox: the sanctioned identification (r-must-direct-db #186),
        // then a native-confirmed path (#376), then exactly one row.
        let special: [String: Any]
        do { special = try await controller.getSpecialMailboxes(accountId: account, accountName: nil) }
        catch { return .notAttempted(.draftsUnidentified(error.localizedDescription)) }
        // #549: a read that fails is a reason not to attempt the direct write,
        // named as such; it used to read as "no mailboxes" and surface as an
        // unmatched Drafts path.
        let mailboxRows: [[String: Any]]
        do { mailboxRows = try reader.listMailboxes(accountId: account) }
        catch { return .notAttempted(.draftsUnidentified("the Envelope Index mailbox list could not be read: \(error.localizedDescription)")) }
        let entries: [(path: String, components: [String])] = mailboxRows
            .compactMap { row in
                guard let name = row["name"] as? String else { return nil }
                return (name, (row["path_components"] as? [String]) ?? [name])
            }
        let leaves = perAccountSpecialMailboxes.compactMap { s in (special[s.key] as? String).map { (key: s.key, leaf: $0) } }
        // #376: a path counts only when Mail's own mailbox and container objects
        // confirm it (the same proof get_special_mailboxes uses), never from a
        // leaf-name join. The proof runs before any write; if it cannot run,
        // the call takes the GUI path.
        // Only the Drafts role is proved: the write needs nothing else (#376 verify).
        let candidates = specialMailboxPathCandidates(leaves: leaves.filter { $0.key == "drafts" }, mailboxes: entries)
        let proof: Result<SpecialMailboxPathProof, Error>
        if candidates.isEmpty {
            proof = .success(SpecialMailboxPathProof(version: 1, count: 0, results: []))
        } else {
            do { proof = .success(try await controller.confirmSpecialMailboxPaths(accountId: account, candidates: candidates)) }
            catch { proof = .failure(error) }
        }
        let components: [String]
        switch directDraftsTarget(candidates: candidates, proof: proof) {
        case .components(let confirmed): components = confirmed
        case .unidentified(let why): return .notAttempted(.draftsUnidentified(why))
        case .unmatched: return .notAttempted(.draftsUnmatched)
        }
        timer.mark("drafts_resolved")

        let writer: DraftStoreWriter
        do { writer = try DraftStoreWriter(databasePath: databasePath) }
        catch { return .notAttempted(.writerOpen("\(error)")) }
        prepareWriter(writer)
        let drift = writer.schemaDrift(forReply: reply != nil)
        guard drift.isEmpty else { return .notAttempted(.schemaDrift(drift)) }
        timer.mark("writer_opened")
        guard let mailbox = writer.mailboxRow(accountUUID: account, pathComponents: components),
              mailbox.url.hasPrefix("imap://") else {
            return .notAttempted(.mailbox)
        }
        guard let sender = writer.senderRow(address: from, accountUUID: account) else {
            return .notAttempted(.sender)
        }
        // #478: a reply needs its original, read from the index and its message files only. Mail is asked which
        // mailboxes are Junk and Trash, because a message there is not used.
        var chosenFrom: [EnvelopeIndexReader.MessageLocation] = []
        if let reply {
            do {
                // Mail first: what arrives while it answers is then among the rows.
                let excluded = try await DirectDraftReply.junkAndTrash(names: special, mailboxes: entries, accountUUID: account, controller: controller)
                let rows = try DirectDraftReply.rows(reply, reader: reader, accountUUID: account)
                original = try DirectDraftReply.original(reply, rows: rows.own, excluding: excluded,
                                                         traditionalChinese: prefersTraditionalChinese())
                chosenFrom = rows.all
                originalChosen()
            } catch {
                return .notAttempted(.replyOriginal((error as? DirectDraftReply.Unusable)?.reason ?? error.localizedDescription))
            }
        }

        let now = Date()
        // A rich body was rendered before eligibility (#477); a plain one renders here.
        guard let ownBody = format == .plain ? DirectDraft.plainRendering(body) : richRendering else {
            return .notAttempted(.ineligible(.format))
        }
        // #479: read here, so that nothing is left to fail on a file once the write begins.
        let parts: [DirectDraftAttachment]
        do { parts = try files.map { DirectDraftAttachment(name: $0.filename, bytes: try $0.read(isLocal: isOnLocalVolume, afterReading: attachmentRead)) } }
        catch is CancellationError { return .notAttempted(.cancelled) }
        catch MailError.invalidParameter(let why) { return .notAttempted(.attachmentChanged(why)) }
        catch { return .notAttempted(.attachmentChanged(error.localizedDescription)) }
        written = (parts.count, parts.reduce(0) { $0 + $1.bytes.count })
        let flags = DirectDraft.draftFlags | (parts.isEmpty ? 0 : DirectDraftAttachment.flag)
        let rendered: DirectDraft.RenderedBody
        do { rendered = try DirectDraftAttachment.addReferences(to: ownBody, files: parts, quote: original?.quote, format: format) }
        catch { return .notAttempted(.replyOriginal((error as? DirectDraftReply.Unusable)?.reason ?? error.localizedDescription)) }
        let message = DirectDraft.buildMessage(
            fromName: sender.displayName.isEmpty ? nil : sender.displayName, fromAddress: from, to: to, cc: cc ?? [],
            subject: subject, rendered: rendered, replyChain: original?.chain ?? [], attachments: parts, date: now, documentUUID: UUID(), messageIdLocalPart: UUID(),
            boundary: UUID(), mailVersion: "\(version.short) (\(version.build))")
        var draft = DraftStoreWriter.Draft(
            mailboxRowId: mailbox.rowId, mailboxURL: mailbox.url, senderAddressRowId: sender.rowId,
            recipients: Self.storeRecipients(to: to, cc: cc ?? []),
            references: (original?.chain ?? []).map(DirectDraft.messageIdHash), subject: subject, messageIdHash: DirectDraft.messageIdHash(message.messageIdNoBrackets),
            messageIdHeader: "<\(message.messageIdNoBrackets)>", documentUUID: UUID(), size: message.size,
            flags: flags, date: now)
        if let reply, let original {
            draft.original = .init(messageIdHash: DirectDraft.messageIdHash(reply.parentID), rows: chosenFrom, files: original.files)
        }
        // Put together before the last look at a cancellation, so that nothing but the write follows it.
        let emlx = DirectDraft.emlx(mime: message.mime, flags: flags, date: now)
        beforeInsert()
        if !parts.isEmpty, Task.isCancelled { return .notAttempted(.cancelled) }
        let inserted: DraftStoreWriter.Inserted
        do { inserted = try writer.insert(draft, emlx: emlx) }
        catch DraftStoreWriter.WriteError.notBegun(let why) { return .notAttempted(.writerOpen(why)) }
        catch DraftStoreWriter.WriteError.notReversed(let why) { return .notAttempted(.insert(why, reversed: false)) }
        catch DraftStoreWriter.WriteError.originalChanged {
            return .notAttempted(.replyOriginal("the messages with this Message-ID changed while the reply was prepared; call again"))
        }
        catch { return .notAttempted(.insert("\(error)")) }
        timer.mark("inserted")

        let triggered = Date()
        timer.mark("trigger_spawn")
        do {
            _ = try await controller.triggerDirectDraftUpload(rowId: inserted.messageRowId, timing: timer.isRecording)
            timer.absorbScriptMarks()
            timer.mark("trigger_sent")
        } catch {
            timer.absorbScriptMarks()
            let triggerError = error.localizedDescription
            do {
                try writer.rollback(inserted)
                return Self.outcomeAfterFailedTrigger(rollbackError: nil, triggerError: triggerError)
            } catch {
                return Self.outcomeAfterFailedTrigger(rollbackError: error, triggerError: triggerError)
            }
        }
        while Date().timeIntervalSince(triggered) < uploadDeadline {
            let state = writer.uploadState(inserted)
            if state.remoteId != nil && !state.actionQueued {
                let seconds = Date().timeIntervalSince(triggered)
                timer.mark("uploaded")
                let read = await ensureRead(writer, inserted)
                if read == .confirmed { timer.mark("read_ensured") }
                return .created(Self.createdText(seconds: seconds, uploaded: true) + read.note, pending: false)
            }
            try? await Task.sleep(nanoseconds: Self.uploadPollNanoseconds)
        }
        return .created(Self.createdText(seconds: uploadDeadline, uploaded: false), pending: true)
    }

    /// The outcome of an upload request that failed after the write committed
    /// (#475 verify R3). Reversed → fall back to the GUI path. Not reversed
    /// because Mail already uploaded it → created. Not reversed for any other
    /// reason (e.g. Mail holding the database lock) → the draft is local and its
    /// upload is NOT confirmed, so it is reported as pending, never as uploaded.
    static func outcomeAfterFailedTrigger(rollbackError: Error?, triggerError: String) -> Outcome {
        guard let rollbackError else {
            return .fellBack("Mail could not be asked to upload it (\(triggerError)); the write was rolled back")
        }
        if case DraftStoreWriter.WriteError.alreadyUploaded? = rollbackError as? DraftStoreWriter.WriteError {
            return .created("Draft created successfully (experimental direct-write path, #472; the upload request "
                            + "reported an error (\(triggerError)) but Mail had already uploaded the draft)", pending: false)
        }
        return .created("Draft created (experimental direct-write path, #472) — the upload request failed "
                        + "(\(triggerError)) and the write could not be reversed (\(rollbackError)); the draft is in "
                        + "Mail's Drafts and its upload is not confirmed", pending: true)
    }

    /// What the looks at the uploaded draft's local read flag establish
    /// (#475 verify R2/R3). Only an observed `read = 1` confirms; an observed
    /// `read = 0` is "still unread"; looks that could not read the row
    /// establish nothing.
    enum ReadOutcome: Equatable {
        case confirmed, stillUnread, unknown

        var note: String {
            switch self {
            case .confirmed: return ""
            case .stillUnread: return " [note: the draft is uploaded but still shows as unread locally]"
            case .unknown: return " [note: the draft is uploaded but its local read status could not be read]"
            }
        }
    }

    /// The direct-write disclosure goes before a trailing read-status note,
    /// which the spec requires to end the result (#322 verify).
    static func withSignatureDisclosure(_ text: String, _ signature: ComposeSignatureSelection) -> String {
        withDisclosure(text, ComposeSignatureReceipt.directWriteDisclosure(signature))
    }

    /// `text` with `disclosure` before the read-status note, which stays last.
    static func withDisclosure(_ text: String, _ disclosure: String) -> String {
        for note in [ReadOutcome.stillUnread.note, ReadOutcome.unknown.note] where text.hasSuffix(note) {
            return String(text.dropLast(note.count)) + disclosure + note
        }
        return text + disclosure
    }

    static func readOutcome(_ looks: [Bool?]) -> ReadOutcome {
        if looks.contains(true) { return .confirmed }
        if looks.contains(false) { return .stillUnread }
        return .unknown
    }

    /// Up to four looks until the row can be read; re-assert read status only
    /// after an observed `read = 0`, then judge by what the looks after the
    /// repair show (see `buildDirectDraftMarkReadScript`).
    private func ensureRead(_ writer: DraftStoreWriter, _ inserted: DraftStoreWriter.Inserted) async -> ReadOutcome {
        var looks: [Bool?] = []
        for attempt in 0..<4 {
            let flag = writer.readFlag(inserted)
            looks.append(flag)
            if flag != nil { break }
            if attempt < 3 { try? await Task.sleep(nanoseconds: 250_000_000) }
        }
        let first = Self.readOutcome(looks)
        guard first == .stillUnread else { return first }
        _ = try? await controller.markDirectDraftRead(rowId: inserted.messageRowId)
        var after: [Bool?] = []
        for _ in 0..<8 {
            let flag = writer.readFlag(inserted)
            after.append(flag)
            if flag == true { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return Self.readOutcome(after)
    }

    static func createdText(seconds: TimeInterval, uploaded: Bool) -> String {
        uploaded
            ? String(format: "Draft created successfully (experimental direct-write path, #472; uploaded %.1fs after the trigger)", seconds)
            : String(format: "Draft created (experimental direct-write path, #472) — upload pending after %.0fs: the upload request was sent and the draft is in Mail's Drafts, but the upload is not confirmed yet", seconds)
    }

    private func mailVersion() -> (short: String, build: String)? {
        guard let info = NSDictionary(contentsOfFile: mailInfoPlist),
              let short = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return nil }
        return (short, build)
    }
}

/// #475 — the `direct` segment of a `create_draft` timing run. Inert (no clock
/// reads, nothing recorded) unless a run is active, i.e. unless
/// `CHE_MAIL_COMPOSE_TIMING_CSV` is set; a mark is taken when a step COMPLETES.
final class DirectDraftTimer: @unchecked Sendable {
    private let run = ComposeTiming.currentRun
    private let fromAddressSet: Bool
    private let lock = NSLock()
    private var marks: [ComposeTiming.Mark] = []

    init(fromAddressSet: Bool) { self.fromAddressSet = fromAddressSet }

    func mark(_ label: String) {
        guard run != nil else { return }
        let mark = ComposeTiming.Mark(source: "swift", label: label, time: Date().timeIntervalSinceReferenceDate)
        lock.lock(); marks.append(mark); lock.unlock()
    }

    /// True when the marks have a run to go to.
    var isRecording: Bool { run != nil }

    /// #489 — moves the upload trigger's script marks (`trigger_*`) out of this
    /// run's capture buffer into this segment, leaving any other marks there.
    /// Without a run nothing is taken.
    func absorbScriptMarks() {
        guard run != nil else { return }
        let taken = ComposeTiming.takeCapturedMarks(where: { $0.source == "script" && $0.label.hasPrefix("trigger_") })
        lock.lock(); marks.append(contentsOf: taken); lock.unlock()
    }

    /// Adds the segment to the run; nothing when the attempt did not run at all
    /// (flag off) or no run is active.
    func finish(_ outcome: DirectDraftPath.Outcome) {
        guard let run, let code = outcome.timingCode else { return }
        mark("returned")
        lock.lock(); let collected = marks; lock.unlock()
        run.add(ComposeTiming.Segment(path: ComposeTiming.directPath, outcome: code,
                                      config: ["from_address_set": fromAddressSet ? "true" : "false"],
                                      marks: collected))
    }
}
