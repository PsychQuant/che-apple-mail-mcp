import AppKit
import Foundation
import CheMCPKit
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
    static let mailBusy = "MAIL_BUSY"
    static let uiNotFound = "UI_NOT_FOUND"
    static let uiMismatch = "UI_MISMATCH"
    static let writeUnconfirmed = "SMART_MAILBOX_WRITE_UNCONFIRMED"

    let code: String
    let detail: String
    var errorDescription: String? { "\(code): \(detail)" }
}

/// What the smart mailbox tools ask of Mail. `MailController` is the real one. Listing
/// messages uses only the three read-only questions; the Accessibility check and the editor
/// are for the tools that change a smart mailbox.
protocol SmartMailboxMailControl: Sendable {
    func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any]
    func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof
    func smartMailboxAccessibilityTrusted() async -> Bool
    /// Fills Mail's smart mailbox editor once (`SmartMailboxEditorDriver`). Never retried by callers.
    /// `beforeConfirm` runs immediately before the default button; a reason it returns cancels.
    func fillSmartMailboxEditor(_ plan: SmartMailboxEditorPlan, timeout: TimeInterval,
                                beforeConfirm: @escaping @Sendable () -> String?) async throws -> SmartMailboxEditorReport
    /// The uuid of every account Mail lists; throws when any record of the list cannot be read.
    func listAccountIdsComplete() async throws -> [String]
}

extension MailController: SmartMailboxMailControl {
    /// Runs on this actor, so it never overlaps another tool that drives Mail's interface.
    func fillSmartMailboxEditor(_ plan: SmartMailboxEditorPlan, timeout: TimeInterval,
                                beforeConfirm: @escaping @Sendable () -> String?) throws -> SmartMailboxEditorReport {
        guard let mail = NSRunningApplication.runningApplications(withBundleIdentifier: AXNode.mailBundleIdentifier).first else {
            throw SmartMailboxToolError(code: SmartMailboxToolError.uiNotFound, detail: "Mail is not running; nothing was opened or changed")
        }
        return SmartMailboxEditorDriver(app: AXNode.application(pid: mail.processIdentifier), plan: plan, timeout: timeout,
                                        beforeConfirm: beforeConfirm).run()
    }
}

struct SmartMailboxMessages {
    let store: SmartMailboxStore
    let reader: EnvelopeIndexReader?
    let control: any SmartMailboxMailControl
    /// The roles `mailbox-roles.json` gives each account (#777), by account id then role, as
    /// path components. They come first; Mail is asked only for the roles they leave open.
    var configuredRoles: (@Sendable () throws -> [String: [String: [String]]])? = nil
    /// `never` forbids asking Mail (#777): a role the configuration leaves open is then unresolved.
    var appAccess: MailAccessPolicy = .auto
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
    /// An id as it is written to the diagnostics log: the id comes from a plist and is only
    /// known to be a non-empty string, so control characters are dropped and it is cut at 64.
    static func forLog(_ id: String) -> String {
        String(String.UnicodeScalarView(id.unicodeScalars.filter { $0.properties.generalCategory != .control }).prefix(64))
    }

    func run(id: String, limit: Int) async throws -> [String: Any] {
        guard let mailbox = try store.list().map(\.mailbox).first(where: { $0.id == id }) else {
            throw SmartMailboxToolError(code: SmartMailboxToolError.notFound,
                                        detail: "no smart mailbox has id \(id); list_smart_mailboxes lists the ids")
        }
        // Placeholder exclusions: this asks only whether the definition is translatable.
        let placeholder = SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [], classified: [])
        if case .notEvaluable(let reasons) = SmartMailboxQuery.plan(for: mailbox, exclusions: placeholder) {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.notEvaluable,
                detail: "smart mailbox \(id) cannot be evaluated against the Envelope Index: "
                    + reasons.joined(separator: "; ")
                    + ". The messages of this smart mailbox cannot be listed by this version; Mail shows them in its window.")
        }
        guard let reader else {
            Diagnostics.emit("list_smart_mailbox_messages: the Envelope Index is not available for smart mailbox \(Self.forLog(id)); "
                + "no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.envelopeIndexUnavailable,
                detail: "the Envelope Index could not be opened, so smart mailbox \(id) was not evaluated and no messages "
                    + "were returned. Reading it needs Full Disk Access; check_fda reports the grant and retries opening the index.")
        }
        // The listing reads on a connection of its own. It is opened here, before the
        // exclusions, and that same connection is the one the messages are read on: an index
        // that cannot be opened comes first in the order of failures.
        let listing: SmartMailboxListingConnection
        do { listing = try reader.openListing() } catch {
            Diagnostics.emit("list_smart_mailbox_messages: the Envelope Index could not be opened for smart mailbox "
                + "\(Self.forLog(id)); no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.envelopeIndexUnavailable,
                detail: "\(error.localizedDescription), so smart mailbox \(id) was not evaluated and no messages "
                    + "were returned. Reading it needs Full Disk Access; check_fda reports the grant and retries opening the index.")
        }
        let exclusions: SmartMailboxExclusionMailboxes
        let established = await resolveExclusionsAndSource(for: mailbox, reader: reader)
        switch established.resolution {
        case .unresolved(let why):
            // The reason can name an account, a mailbox or Mail's own error text; it goes to the
            // caller in the tool error and is not copied into the log.
            Diagnostics.emit("list_smart_mailbox_messages: special mailboxes for smart mailbox \(Self.forLog(id)) unresolved; "
                + "no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.exclusionsUnresolved,
                detail: "\(why). Listing without the exclusion could include junk, trash or sent messages "
                    + "Mail does not show in this smart mailbox, so nothing was returned.")
        case .resolved(let resolved):
            exclusions = resolved
        }
        do {
            let page = try reader.smartMailboxMessages(mailbox, exclusions: exclusions, limit: limit,
                                                       now: now(), calendar: calendar, listing: listing)
            return ["messages": page.results, "truncated": page.truncated, "evaluation": "sqlite",
                    "exclusion_source": established.source]
        } catch let unavailable as SmartMailboxIndexUnavailableError {
            Diagnostics.emit("list_smart_mailbox_messages: the Envelope Index could not be opened for smart mailbox "
                + "\(Self.forLog(id)); no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.envelopeIndexUnavailable,
                detail: "\(unavailable.localizedDescription), so smart mailbox \(id) was not evaluated and no messages "
                    + "were returned. Reading it needs Full Disk Access; check_fda reports the grant and retries opening the index.")
                } catch let error where error is SmartMailboxUnclassifiedMatchError || error is SmartMailboxMailboxesChangedError {
            let why = error.localizedDescription
            // The reason can name an account, a mailbox or Mail's own error text; it goes to the
            // caller in the tool error and is not copied into the log.
            Diagnostics.emit("list_smart_mailbox_messages: special mailboxes for smart mailbox \(Self.forLog(id)) unresolved; "
                + "no messages were returned\n")
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.exclusionsUnresolved,
                detail: "\(why). Listing without the exclusion could include junk, trash or sent messages "
                    + "Mail does not show in this smart mailbox, so nothing was returned.")
        } catch {
            Diagnostics.emit("SQLite list_smart_mailbox_messages failed for smart mailbox \(Self.forLog(id)): "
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
        await resolveExclusionsAndSource(for: mailbox, reader: reader).resolution
    }

    /// The exclusions and where they came from: `local` (no account's role applies),
    /// `configured` (mailbox-roles.json), `mail` (Mail confirmed them) or `mixed`.
    func resolveExclusionsAndSource(for mailbox: SmartMailbox,
                                    reader: EnvelopeIndexReader) async -> (resolution: ExclusionResolution, source: String) {
        var sources = Set<String>()
        let resolution = await resolveExclusions(for: mailbox, reader: reader, sources: &sources)
        return (resolution, sources.count > 1 ? "mixed" : sources.first ?? "local")
    }

    private func resolveExclusions(for mailbox: SmartMailbox, reader: EnvelopeIndexReader,
                                   sources: inout Set<String>) async -> ExclusionResolution {
        let roles = Self.neededRoles(for: mailbox)
        // Everything below works on this one read of the index: the accounts, the candidates for
        // each role and the rows a confirmed path stands for. A later read could pair a role
        // with a row whose URL is not the one that gets checked again at query time.
        let snapshot: SmartMailboxIndexSnapshot
        do { snapshot = try reader.mailboxAccountSnapshot() }
        catch { return .unresolved("the Envelope Index mailbox list could not be read: \(error.localizedDescription)") }
        let schemes = snapshot.schemes, classified = snapshot.rowIds, urls = snapshot.urls
        let accounts = schemes.filter { $0.value != ["local"] }.keys.sorted()
        // Only On My Mac mailboxes: there is no account whose roles could apply, so Mail is not
        // asked anything (the listing then needs no Automation).
        guard !accounts.isEmpty else {
            return .resolved(SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [], classified: classified,
                                                            mailboxURLs: urls))
        }

        // Configured roles first (#777), matched on this same reading of the index: a configured
        // path has to be exactly one mailbox of the account, never a `local` row with its id.
        let configured: [String: [String: [String]]]
        do { configured = try configuredRoles?() ?? [:] }
        catch { return .unresolved("mailbox-roles.json could not be used: \(error.localizedDescription)") }
        var resolved: [String: Set<Int>] = [:]
        var open: [String: [String]] = [:]
        for account in accounts {
            let mine = snapshot.mailboxes.filter { $0.account == account && $0.scheme != "local" }
            for role in roles {
                guard let path = configured[account]?[role] else { open[account, default: []].append(role); continue }
                // As written: `==` on strings would take another Unicode spelling of the name
                // for the configured mailbox.
                let rows = mine.filter { Self.sameComponents($0.components, path) }
                guard rows.count == 1 else {
                    return .unresolved("account \(account): the \(role) mailbox configured in mailbox-roles.json "
                        + "matches \(rows.count) Envelope Index mailboxes of the account, not exactly one")
                }
                resolved[role, default: []].insert(rows[0].rowId)
                sources.insert("configured")
            }
        }
        // Every role of every account is configured: Mail is not asked anything.
        guard !open.isEmpty else {
            if let clash = Self.sharedRole(resolved) { return .unresolved(clash) }
            return .resolved(SmartMailboxExclusionMailboxes(junk: resolved["junk"] ?? [], trash: resolved["trash"] ?? [],
                                                            sent: resolved["sent"] ?? [], classified: classified,
                                                            mailboxURLs: urls))
        }
        // The rest needs Mail, which the access policy can forbid.
        guard appAccess != .never else {
            let missing = open.keys.sorted().map { "\($0) (\(open[$0]!.joined(separator: ", ")))" }.joined(separator: "; ")
            return .unresolved("CHE_MAIL_APP_ACCESS=never does not ask Mail, and mailbox-roles.json gives no mailbox for: "
                + "\(missing). Configure these roles for each indexed account")
        }

        let mailAccounts: Set<String>
        do { mailAccounts = Set(try await control.listAccountIdsComplete().filter { !$0.isEmpty }) }
        catch { return .unresolved("Mail's account list could not be read: \(error.localizedDescription)") }
        // An empty list would turn every account into one Mail no longer has and exclude every
        // message, so it is not trusted; a record that cannot be read fails the read above.
        guard !mailAccounts.isEmpty else { return .unresolved("Mail's account list is empty") }

        var unavailable: Set<Int> = []
        for account in accounts {
            // The list was read, so it is used for every account, also one whose roles are all
            // configured: Mail does not show the messages of an account it no longer has.
            guard mailAccounts.contains(account) else {
                // Its `local` rows are On My Mac mailboxes that happen to carry the same id: kept.
                unavailable.formUnion(snapshot.mailboxes.filter { $0.account == account && $0.scheme != "local" }.map(\.rowId))
                // These mailboxes are left out on Mail's word.
                sources.insert("mail")
                continue
            }
            guard let roles = open[account] else { continue }
            switch await resolveAccount(account, roles: roles, snapshot: snapshot) {
            case .failure(let why): return .unresolved("account \(account): \(why.text)")
            case .success(let rowIds):
                for (role, ids) in rowIds { resolved[role, default: []].formUnion(ids) }
                sources.insert("mail")
            }
        }
        if let clash = Self.sharedRole(resolved) { return .unresolved(clash) }
        return .resolved(SmartMailboxExclusionMailboxes(junk: resolved["junk"] ?? [], trash: resolved["trash"] ?? [],
                                                        sent: resolved["sent"] ?? [], unavailable: unavailable,
                                                        classified: classified, mailboxURLs: urls))
    }

    /// Path components compared as written, code unit by code unit.
    static func sameComponents(_ a: [String], _ b: [String]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
    }

    /// One mailbox cannot be two roles. The configuration and Mail each answer for their own
    /// roles, so the same row can come back for two of them; that is a conflict, not a result.
    static func sharedRole(_ resolved: [String: Set<Int>]) -> String? {
        let roles = resolved.keys.sorted()
        for (index, first) in roles.enumerated() {
            for second in roles[(index + 1)...] where !resolved[first]!.isDisjoint(with: resolved[second]!) {
                return "one Envelope Index mailbox was established for two roles (\(first) and \(second)); "
                    + "check mailbox-roles.json against what Mail names for the account"
            }
        }
        return nil
    }

    struct Unresolved: Error { let text: String }

    /// The `mailboxes.ROWID`s of each needed role on one account Mail lists. Every needed
    /// role must end in exactly one confirmed Envelope Index mailbox; anything short of that
    /// fails, because evaluating without the exclusion could list messages Mail does not show:
    ///
    /// - Mail names no mailbox for the role. The names script returns an empty name both when
    ///   the account has no such mailbox and when reading it failed (its `try` swallows the
    ///   error, for example an Apple Event timeout while Mail is busy), so absence is not proof
    ///   that there is nothing to exclude.
    /// - Mail names one, but no Envelope Index mailbox of the account is a candidate for it.
    ///   The candidate filter skips mailboxes whose path cannot be written into the proof (a
    ///   slash or control character in a component), so the role's mailbox may be one of them.
    /// - The name read, the index read or the proof fails, or Mail does not confirm exactly one
    ///   candidate.
    ///
    /// Live check on 2026-12-17: Mail confirmed a path for junk, trash and sent on all eight
    /// configured accounts, so none of them is refused by this.
    private func resolveAccount(_ account: String, roles: [String],
                                snapshot: SmartMailboxIndexSnapshot) async -> Result<[String: Set<Int>], Unresolved> {
        let names: [String: Any]
        do { names = try await control.getSpecialMailboxes(accountId: account, accountName: nil) }
        catch { return .failure(Unresolved(text: "special mailbox names unavailable: \(error.localizedDescription)")) }
        var leaves: [(key: String, leaf: String)] = []
        for role in roles {
            guard let leaf = names[role] as? String, !leaf.isEmpty else {
                return .failure(Unresolved(text: "Mail named no \(role) mailbox for the account"))
            }
            leaves.append((role, leaf))
        }
        // The roles of an account are among its own mailboxes. A `local` row that carries the
        // same id is an On My Mac mailbox: Mail's answer for the account says nothing about it,
        // so it is neither offered as a candidate nor taken for a confirmed path.
        let mine = snapshot.mailboxes.filter { $0.account == account && $0.scheme != "local" }
        let entries: [(path: String, components: [String])] = mine.map { ($0.path, $0.components) }
        let candidates = specialMailboxPathCandidates(leaves: leaves, mailboxes: entries)
        for (role, leaf) in leaves where !candidates.contains(where: { $0.key == role }) {
            return .failure(Unresolved(text: "no Envelope Index mailbox of the account is a candidate for the \(role) mailbox \"\(leaf)\""))
        }
        let proof: SpecialMailboxPathProof
        do { proof = try await control.confirmSpecialMailboxPaths(accountId: account, candidates: candidates) }
        catch { return .failure(Unresolved(text: "Mail could not confirm the special mailbox paths: \(error.localizedDescription)")) }
        switch Self.confirmedRowComponents(roles: roles, candidates: candidates, proof: proof) {
        case .failure(let why): return .failure(why)
        case .success(let components):
            var rowIds: [String: Set<Int>] = [:]
            for (role, path) in components {
                let ids = Set(mine.filter { Self.sameComponents($0.components, path) }.map(\.rowId))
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
