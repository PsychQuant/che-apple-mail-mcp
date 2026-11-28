import Foundation
import MCP
import MailSQLite

// add-smart-mailboxes (#763) task 2.3: `list_smart_mailbox_messages`.
//
// The Envelope Index is the only evaluation path. Smart mailbox membership is not stored in
// the index, so the definition is translated to SQL; a smart mailbox that cannot be translated,
// or whose exclusion mailboxes cannot be established, fails with a named error and returns no
// messages. Nothing is opened or selected in Mail: on macOS 27 `visible messages of message
// viewer` answers error -10000 even for an ordinary mailbox, so Mail's window cannot be read.

/// Named failures of the smart mailbox tools. `errorDescription` starts with the code.
struct SmartMailboxToolError: Error, LocalizedError, Equatable {
    static let notFound = "SMART_MAILBOX_NOT_FOUND"
    static let notEvaluable = "SMART_MAILBOX_NOT_EVALUABLE"
    static let envelopeIndexUnavailable = "ENVELOPE_INDEX_UNAVAILABLE"
    static let exclusionsUnresolved = "SMART_MAILBOX_EXCLUSIONS_UNRESOLVED"
    static let nameAmbiguous = "SMART_MAILBOX_NAME_AMBIGUOUS"
    static let notEditable = "SMART_MAILBOX_NOT_EDITABLE"
    static let accessibilityRequired = "ACCESSIBILITY_REQUIRED"
    static let mailNotFrontmost = "MAIL_NOT_FRONTMOST"
    static let mailBusy = "MAIL_BUSY"
    static let uiNotFound = "UI_NOT_FOUND"
    static let uiMismatch = "UI_MISMATCH"

    let code: String
    let detail: String
    var errorDescription: String? { "\(code): \(detail)" }
}

/// What the smart mailbox tools ask of Mail. `MailController` is the real one. Listing
/// messages uses only the three read-only questions; the Accessibility check and the GUI
/// script are for the tools that change a smart mailbox.
protocol SmartMailboxMailControl: Sendable {
    func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any]
    func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof
    func smartMailboxAccessibilityTrusted() async -> Bool
    /// Runs one GUI script with a deadline of `timeout` seconds. Never retried by callers.
    func runSmartMailboxGuiScript(_ script: String, timeout: TimeInterval) async throws -> String
    /// Mail's account list (`list_accounts`); each entry's `id` is the account uuid.
    func listAccounts() async throws -> [[String: Any]]
}

extension MailController: SmartMailboxMailControl {
    /// The GUI transport: cancellable osascript with the caller's deadline.
    /// A timeout is rephrased: the generic subprocess text talks about saving or sending a
    /// message, and here the script was stopped before its cancel and restore blocks could
    /// run, possibly after it pressed the editor's default button.
    func runSmartMailboxGuiScript(_ script: String, timeout: TimeInterval) throws -> String {
        do {
            return try runGuiScript(script, timeout: timeout)
        } catch MailError.scriptTimedOut(let seconds, _, _) {
            throw MailError.operationFailed(
                "The smart mailbox GUI script did not return within \(seconds)s and was stopped. "
                + "It was stopped before it could cancel the editor or restore Mail's window: Mail's smart mailbox "
                + "editor may be left open with partly filled criteria, and should be cancelled by hand in Mail; "
                + "the sidebar selection, an expanded Smart Mailboxes section or a viewer window it opened "
                + "may be left as they are. Whether the smart mailbox was created or changed is unknown: "
                + "check list_smart_mailboxes. Not retrying.")
        }
    }
}

struct SmartMailboxMessages {
    let store: SmartMailboxStore
    let reader: EnvelopeIndexReader?
    let control: any SmartMailboxMailControl
    var now: @Sendable () -> Date = { Date() }
    var calendar: Calendar = .current

    static let defaultLimit = 50
    static let maxLimit = 500

    /// `limit`: absent → 50; otherwise an integer in 1...500. A whole-number double (some
    /// clients send 50.0) is accepted; anything else is refused, never clamped.
    static func limit(from value: Value?) throws -> Int {
        guard let value else { return defaultLimit }
        let number: Int
        switch value {
        case .int(let n): number = n
        case .double(let d) where d == d.rounded() && abs(d) <= 1e9: number = Int(d)
        default:
            throw MailError.invalidParameter("limit must be an integer from 1 to \(maxLimit)")
        }
        guard (1...maxLimit).contains(number) else {
            throw MailError.invalidParameter("limit must be an integer from 1 to \(maxLimit) (got \(number))")
        }
        return number
    }

    /// Lists the smart mailbox's messages from the Envelope Index, or fails without a partial
    /// result. The checks run in this order, and the first that fails is the error:
    ///
    /// 1. `SMART_MAILBOX_NOT_FOUND`: no smart mailbox has this id.
    /// 2. `SMART_MAILBOX_NOT_EVALUABLE`: a criterion is not translatable, or the mailbox does
    ///    not have the standard shape. Nothing is asked of Mail.
    /// 3. `ENVELOPE_INDEX_UNAVAILABLE`: there is no Envelope Index reader. Nothing is asked of Mail.
    /// 4. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`: the junk / trash / sent mailboxes could not
    ///    be established.
    /// 5. The SQLite query itself failed.
    func run(id: String, limit: Int) async throws -> [String: Any] {
        guard let mailbox = try store.list().map(\.mailbox).first(where: { $0.id == id }) else {
            throw SmartMailboxToolError(code: SmartMailboxToolError.notFound,
                                        detail: "no smart mailbox has id \(id); list_smart_mailboxes lists the ids")
        }
        // Placeholder exclusions: this asks only whether the definition is translatable.
        let placeholder = SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [])
        if case .notEvaluable(let reasons) = SmartMailboxQuery.plan(for: mailbox, exclusions: placeholder) {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.notEvaluable,
                detail: "smart mailbox \(id) cannot be evaluated against the Envelope Index: "
                    + reasons.joined(separator: "; ")
                    + ". The messages of this smart mailbox cannot be listed by this version; Mail shows them in its window.")
        }
        guard let reader else {
            Diagnostics.emit("list_smart_mailbox_messages: the Envelope Index is not available for smart mailbox \(id); "
                + "no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.envelopeIndexUnavailable,
                detail: "the Envelope Index could not be opened, so smart mailbox \(id) was not evaluated and no messages "
                    + "were returned. Reading it needs Full Disk Access; check_fda reports the grant and retries opening the index.")
        }
        let exclusions: SmartMailboxExclusionMailboxes
        switch await resolveExclusions(for: mailbox, reader: reader) {
        case .unresolved(let why):
            Diagnostics.emit("list_smart_mailbox_messages: special mailboxes for smart mailbox \(id) unresolved "
                + "(\(why)); no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.exclusionsUnresolved,
                detail: "\(why). Listing without the exclusion could include junk, trash or sent messages "
                    + "Mail does not show in this smart mailbox, so nothing was returned.")
        case .resolved(let resolved):
            exclusions = resolved
        }
        do {
            let page = try reader.smartMailboxMessages(mailbox, exclusions: exclusions, limit: limit,
                                                       now: now(), calendar: calendar)
            return ["messages": page.results, "truncated": page.truncated, "evaluation": "sqlite"]
        } catch {
            Diagnostics.emit("SQLite list_smart_mailbox_messages failed for smart mailbox \(id): "
                + "\(error.localizedDescription); no messages were returned\n")
            throw MailError.operationFailed(
                "SQLite evaluation of smart mailbox \(id) failed: \(error.localizedDescription); no messages were returned.")
        }
    }

    // MARK: - Exclusions

    enum ExclusionResolution {
        case resolved(SmartMailboxExclusionMailboxes)
        case unresolved(String)
    }

    /// The special-mailbox roles a smart mailbox's exclusions need: junk always, trash
    /// when trash is not included, sent when sent is not included. In
    /// `perAccountSpecialMailboxes` order.
    static func neededRoles(for mailbox: SmartMailbox) -> [String] {
        var roles: Set<String> = ["junk"]
        if !mailbox.includeTrash { roles.insert("trash") }
        if !mailbox.includeSent { roles.insert("sent") }
        return perAccountSpecialMailboxes.map(\.key).filter(roles.contains)
    }

    /// The exclusion rows for SQLite evaluation, from the accounts with mailboxes in the
    /// Envelope Index. Each index account uuid is one of three kinds:
    ///
    /// - The On My Mac store: every row is a `local://` URL. It is not an account in Mail's
    ///   AppleScript list and has no junk / trash / sent role, and Mail shows its mailboxes,
    ///   so it is neither excluded nor resolved (live, 2026-11-23: its uuid made
    ///   `get_special_mailboxes` fail with "No account matched account_id").
    /// - An account Mail no longer lists: its rows outlive it in the index, but Mail does not
    ///   show those messages anywhere, so all its mailboxes go to `unavailable`.
    /// - An account Mail lists: each needed role is resolved by `resolveAccount`.
    ///
    /// Any read that fails (the index, Mail's account list, an account's special mailbox
    /// names, the native proof) or a candidate Mail does not confirm makes the whole set
    /// unresolved: evaluating with an exclusion we could not establish might list messages
    /// Mail does not show.
    func resolveExclusions(for mailbox: SmartMailbox, reader: EnvelopeIndexReader) async -> ExclusionResolution {
        let roles = Self.neededRoles(for: mailbox)
        let schemes: [String: Set<String>]
        do { schemes = try reader.mailboxAccountSchemes() }
        catch { return .unresolved("the Envelope Index mailbox list could not be read: \(error.localizedDescription)") }
        let accounts = schemes.filter { $0.value != ["local"] }.keys.sorted()
        guard !accounts.isEmpty else { return .resolved(SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [])) }

        let mailAccounts: Set<String>
        do { mailAccounts = Set(try await control.listAccounts().compactMap { $0["id"] as? String }.filter { !$0.isEmpty }) }
        catch { return .unresolved("Mail's account list could not be read: \(error.localizedDescription)") }
        // The account-list parser skips records it cannot read. An empty list would turn every
        // account into one Mail no longer has and exclude every message, so it is not trusted.
        guard !mailAccounts.isEmpty else { return .unresolved("Mail's account list is empty") }

        var resolved: [String: Set<Int>] = [:]
        var unavailable: Set<Int> = []
        for account in accounts {
            guard mailAccounts.contains(account) else {
                do { unavailable.formUnion(try reader.mailboxRowIds(accountId: account)) }
                catch { return .unresolved("the Envelope Index mailbox rows could not be read: \(error.localizedDescription)") }
                continue
            }
            switch await resolveAccount(account, roles: roles, reader: reader) {
            case .failure(let why): return .unresolved("account \(account): \(why.text)")
            case .success(let rowIds):
                for (role, ids) in rowIds { resolved[role, default: []].formUnion(ids) }
            }
        }
        return .resolved(SmartMailboxExclusionMailboxes(junk: resolved["junk"] ?? [], trash: resolved["trash"] ?? [],
                                                        sent: resolved["sent"] ?? [], unavailable: unavailable))
    }

    struct Unresolved: Error { let text: String }

    /// The `mailboxes.ROWID`s of each needed role on one account Mail lists. Two cases are
    /// "nothing to exclude for this role", not failures:
    ///
    /// (a) Mail names no mailbox for the role: the account has no such mailbox, so no message
    ///     sits in one.
    /// (b) Mail names one, but no Envelope Index mailbox of the account matches the name: the
    ///     index then holds no message in it (a message row needs its mailbox row).
    ///
    /// Still failures: the name read, the index read or the proof failing, and a candidate
    /// existing that Mail does not confirm (we then do not know which mailbox holds the role,
    /// and an index mailbox may hold its messages).
    private func resolveAccount(_ account: String, roles: [String],
                                reader: EnvelopeIndexReader) async -> Result<[String: Set<Int>], Unresolved> {
        let names: [String: Any]
        do { names = try await control.getSpecialMailboxes(accountId: account, accountName: nil) }
        catch { return .failure(Unresolved(text: "special mailbox names unavailable: \(error.localizedDescription)")) }
        // (a): a role Mail names no mailbox for contributes no leaf.
        let leaves: [(key: String, leaf: String)] = roles.compactMap { role in
            guard let leaf = names[role] as? String, !leaf.isEmpty else { return nil }
            return (role, leaf)
        }
        guard !leaves.isEmpty else { return .success([:]) }
        let entries: [(path: String, components: [String])]
        do {
            entries = try reader.listMailboxes(accountId: account).compactMap { row in
                guard let path = row["name"] as? String else { return nil }
                return (path, (row["path_components"] as? [String]) ?? [path])
            }
        } catch {
            return .failure(Unresolved(text: "the Envelope Index mailbox list could not be read: \(error.localizedDescription)"))
        }
        let candidates = specialMailboxPathCandidates(leaves: leaves, mailboxes: entries)
        // (b): only roles with an index candidate need Mail's confirmation.
        let provable = roles.filter { role in candidates.contains { $0.key == role } }
        guard !provable.isEmpty else { return .success([:]) }
        let proof: SpecialMailboxPathProof
        do { proof = try await control.confirmSpecialMailboxPaths(accountId: account, candidates: candidates) }
        catch { return .failure(Unresolved(text: "Mail could not confirm the special mailbox paths: \(error.localizedDescription)")) }
        switch Self.confirmedRowComponents(roles: provable, candidates: candidates, proof: proof) {
        case .failure(let why): return .failure(why)
        case .success(let components):
            var rowIds: [String: Set<Int>] = [:]
            for (role, path) in components {
                let ids: Set<Int>
                do { ids = try reader.mailboxRowIds(accountId: account, pathComponents: path) }
                catch { return .failure(Unresolved(text: "the Envelope Index mailbox rows could not be read: \(error.localizedDescription)")) }
                guard !ids.isEmpty else { return .failure(Unresolved(text: "the confirmed \(role) mailbox has no Envelope Index row")) }
                rowIds[role] = ids
            }
            return .success(rowIds)
        }
    }

    /// Pure: each role's components, taken from the one candidate the proof confirmed (by
    /// the proof's index, never by looking a path string up again: two mailboxes can share
    /// a path string, #376). A proof that does not pass `confirmedSpecialMailboxPaths`'s
    /// consistency checks, or a role with zero or several confirmed candidates, fails.
    static func confirmedRowComponents(roles: [String], candidates: [SpecialMailboxPathCandidate],
                                       proof: SpecialMailboxPathProof) -> Result<[String: [String]], Unresolved> {
        let confirmedPaths = confirmedSpecialMailboxPaths(candidates: candidates, proof: proof)
        var result: [String: [String]] = [:]
        for role in roles {
            let confirmed = proof.results
                .filter { $0.available && $0.matches && candidates.indices.contains($0.index) }
                .map { candidates[$0.index] }
                .filter { $0.key == role }
            guard confirmedPaths[role] != nil, confirmed.count == 1, let only = confirmed.first else {
                return .failure(Unresolved(text: "Mail did not confirm exactly one \(role) mailbox path"))
            }
            result[role] = only.components
        }
        return .success(result)
    }
}
