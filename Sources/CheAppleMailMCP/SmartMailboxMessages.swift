import Foundation
import MCP
import MailSQLite

// add-smart-mailboxes (#763) task 2.3: `list_smart_mailbox_messages`.
//
// design.md, "Evaluate smart mailbox messages in SQLite first and fall back to Mail": the
// SQLite path runs when every criterion is translatable and the special mailboxes the
// exclusions need are confirmed by Mail; anything else asks Mail to evaluate by selecting
// the smart mailbox in a viewer window and reading `visible messages`. Smart mailbox
// membership is not in the Envelope Index, so the Mail path is a fallback by design, not a
// silent one: the result always says which path ran (`evaluation`) and why (`evaluation_reason`).

/// Named failures of the smart mailbox tools. `errorDescription` starts with the code.
struct SmartMailboxToolError: Error, LocalizedError, Equatable {
    static let notFound = "SMART_MAILBOX_NOT_FOUND"
    static let nameAmbiguous = "SMART_MAILBOX_NAME_AMBIGUOUS"
    static let accessibilityRequired = "ACCESSIBILITY_REQUIRED"
    static let mailNotFrontmost = "MAIL_NOT_FRONTMOST"
    static let uiNotFound = "UI_NOT_FOUND"
    static let uiMismatch = "UI_MISMATCH"

    let code: String
    let detail: String
    var errorDescription: String? { "\(code): \(detail)" }
}

/// What the smart mailbox message listing asks of Mail. `MailController` is the real one.
protocol SmartMailboxMailControl: Sendable {
    func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any]
    func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof
    func smartMailboxAccessibilityTrusted() async -> Bool
    func runSmartMailboxGuiScript(_ script: String) async throws -> String
    /// Mail's account list (`list_accounts`); each entry's `id` is the account uuid.
    func listAccounts() async throws -> [[String: Any]]
}

extension MailController: SmartMailboxMailControl {
    /// The GUI transport: cancellable osascript with the 90 s GUI deadline.
    /// A timeout is rephrased: the generic subprocess text talks about saving or sending,
    /// and here the script was killed before its restore block could run.
    func runSmartMailboxGuiScript(_ script: String) throws -> String {
        do {
            return try runGuiScript(script)
        } catch MailError.scriptTimedOut(let seconds, _, _) {
            throw MailError.operationFailed(
                "The smart mailbox evaluation in Mail did not return within \(seconds)s and was stopped; "
                + "no messages were returned. It was stopped before it could restore Mail's window, so the "
                + "viewer's mailbox selection, an expanded Smart Mailboxes section or a viewer window it opened "
                + "may be left as they are. Nothing was changed in any mailbox.")
        }
    }
}

/// What the Mail evaluation script returned, checked. See
/// `SmartMailboxScriptBuilder.messagesScript` for the wire shape.
struct SmartMailboxMailEvaluation {
    let title: String
    let visibleCount: Int
    let rows: [[String: Any]]
    let selectionRestored: Bool
    let uiRestored: Bool

    static func malformed(_ why: String) -> MailError {
        .operationFailed("The smart mailbox evaluation in Mail returned malformed output (\(why)); no messages were returned.")
    }

    private static func isBool(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func isInteger(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, !isBool(number) else { return false }
        return number.doubleValue == number.doubleValue.rounded() && abs(number.doubleValue) < 1e15
    }

    private static let rowKeys: Set<String> = ["id", "subject", "sender", "date_received", "mailbox", "account"]
    private static let payloadKeys: Set<String> = [
        "version", "status", "message", "error_number", "title", "visible_count", "messages",
        "selection_restored", "ui_restored",
    ]

    /// Parses the script output for a call that asked for `limit` messages. A script-reported
    /// failure throws its code (with the restore flags when a restore failed); output that is
    /// not exactly the expected shape throws a malformed-output error.
    static func parse(_ raw: String, limit: Int) throws -> SmartMailboxMailEvaluation {
        guard let object = decodeUniqueMemberJSON(Data(raw.utf8)) as? [String: Any] else {
            throw malformed("not a JSON object")
        }
        guard Set(object.keys) == payloadKeys else { throw malformed("unexpected keys") }
        guard isInteger(object["version"]), (object["version"] as? Int) == 1,
              let status = object["status"] as? String,
              let message = object["message"] as? String,
              isInteger(object["error_number"]), let number = object["error_number"] as? Int,
              let title = object["title"] as? String,
              isInteger(object["visible_count"]), let visibleCount = object["visible_count"] as? Int,
              let rows = object["messages"] as? [[String: Any]],
              isBool(object["selection_restored"]), let selectionRestored = object["selection_restored"] as? Bool,
              isBool(object["ui_restored"]), let uiRestored = object["ui_restored"] as? Bool else {
            throw malformed("a value has the wrong type")
        }
        let restoreNote = restoreNote(selectionRestored: selectionRestored, uiRestored: uiRestored)
        switch status {
        case "error":
            throw scriptFailure(message: message, number: number, restoreNote: restoreNote)
        case "ok":
            break
        default:
            throw malformed("unknown status \(status)")
        }
        guard visibleCount >= 0, rows.count == min(visibleCount, limit + 1) else {
            throw malformed("\(rows.count) message rows for \(visibleCount) visible messages")
        }
        for row in rows {
            guard Set(row.keys) == rowKeys, let id = row["id"] as? String, !id.isEmpty,
                  row["subject"] is String, row["sender"] is String, row["mailbox"] is String, row["account"] is String,
                  row["date_received"] is NSNull || (row["date_received"] is NSNumber && !isBool(row["date_received"])) else {
                throw malformed("a message row is not the expected shape")
            }
        }
        return SmartMailboxMailEvaluation(title: title, visibleCount: visibleCount, rows: rows,
                                          selectionRestored: selectionRestored, uiRestored: uiRestored)
    }

    /// " (selection_restored: false, ui_restored: false)" for the restore steps that failed.
    static func restoreNote(selectionRestored: Bool, uiRestored: Bool) -> String {
        var failed: [String] = []
        if !selectionRestored { failed.append("selection_restored: false") }
        if !uiRestored { failed.append("ui_restored: false") }
        return failed.isEmpty ? "" : " (\(failed.joined(separator: ", ")))"
    }

    /// System Events' assistive-access denial. (-1719 is AppleScript's generic invalid
    /// index, raised for any missing element, so it is not one.)
    static let accessibilityErrorNumbers: Set<Int> = [-25211]

    private static func scriptFailure(message: String, number: Int, restoreNote: String) -> Error {
        for code in [SmartMailboxToolError.uiNotFound, SmartMailboxToolError.uiMismatch,
                     SmartMailboxToolError.mailNotFrontmost] where message.hasPrefix(code + ": ") {
            return SmartMailboxToolError(code: code, detail: String(message.dropFirst(code.count + 2)) + restoreNote)
        }
        if accessibilityErrorNumbers.contains(number) {
            return SmartMailboxToolError(code: SmartMailboxToolError.accessibilityRequired,
                                         detail: "System Events refused GUI scripting (\(number): \(message))" + restoreNote)
        }
        // scriptFailed renders the Automation guidance for -1743.
        return MailError.scriptFailed(message: "smart mailbox evaluation in Mail failed: \(message)" + restoreNote, code: number)
    }

    /// The message count in a viewer title of the form "<name> – N <word>", read only from
    /// the text after the name (names can contain digits and dashes). The first run of
    /// decimal digits counts, with grouping separators between digits skipped. nil when the
    /// title does not start with the name or has no digits after it.
    static func titleCount(_ title: String, _ name: String) -> Int? {
        guard title.hasPrefix(name) else { return nil }
        let rest = Array(title.dropFirst(name.count))
        let separators: Set<Character> = [",", ".", "'", " ", "\u{00A0}", "\u{202F}", "\u{066C}", "\u{2019}"]
        func digit(_ character: Character) -> Int? {
            guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
                  scalar.properties.numericType == .decimal else { return nil }
            return character.wholeNumberValue
        }
        guard let start = rest.firstIndex(where: { digit($0) != nil }) else { return nil }
        var value = 0
        var index = start
        while index < rest.count {
            if let d = digit(rest[index]) {
                guard value < Int.max / 10 - 10 else { return nil }
                value = value * 10 + d
            } else if separators.contains(rest[index]), index + 1 < rest.count, digit(rest[index + 1]) != nil {
                // a grouping separator between digits
            } else {
                break
            }
            index += 1
        }
        return value
    }
}

struct SmartMailboxMessages {
    let store: SmartMailboxStore
    let reader: EnvelopeIndexReader?
    let control: any SmartMailboxMailControl
    /// Every localized title of the sidebar's smart mailbox section (Mail's loctable).
    let sectionTitles: @Sendable () throws -> Set<String>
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

    func run(id: String, limit: Int) async throws -> [String: Any] {
        let listed = try store.list().map(\.mailbox)
        guard let mailbox = listed.first(where: { $0.id == id }) else {
            throw SmartMailboxToolError(code: SmartMailboxToolError.notFound,
                                        detail: "no smart mailbox has id \(id); list_smart_mailboxes lists the ids")
        }
        let reason: String
        switch SmartMailboxQuery.plan(for: mailbox, exclusions: SmartMailboxExclusionMailboxes(junk: [], trash: [], sent: [])) {
        case .mail(let why):
            // Untranslatable criteria: resolving exclusions would only cost Apple Events.
            reason = why
        case .sqlite:
            if let reader {
                switch await resolveExclusions(for: mailbox, reader: reader) {
                case .unresolved(let why):
                    Diagnostics.emit("list_smart_mailbox_messages: special mailboxes for smart mailbox \(id) unresolved "
                        + "(\(why)); falling through to Mail evaluation\n")
                    reason = "special mailboxes unresolved: \(why)"
                case .resolved(let exclusions):
                    do {
                        let page = try reader.smartMailboxMessages(mailbox, exclusions: exclusions, limit: limit,
                                                                   now: now(), calendar: calendar)
                        return ["messages": page.results, "truncated": page.truncated, "evaluation": "sqlite"]
                    } catch {
                        Diagnostics.emit("SQLite list_smart_mailbox_messages failed for smart mailbox \(id): "
                            + "\(error.localizedDescription); falling through to Mail evaluation\n")
                        reason = "SQLite evaluation failed: \(error.localizedDescription)"
                    }
                }
            } else {
                Diagnostics.emit("list_smart_mailbox_messages: the Envelope Index is not available; "
                    + "falling through to Mail evaluation for smart mailbox \(id)\n")
                reason = "special mailboxes unresolved: the Envelope Index is not available (Full Disk Access)"
            }
        }
        return try await evaluateInMail(mailbox, among: listed, limit: limit, reason: reason)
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

    // MARK: - Mail evaluation

    private func evaluateInMail(_ mailbox: SmartMailbox, among listed: [SmartMailbox], limit: Int,
                                reason: String) async throws -> [String: Any] {
        let sameName = listed.filter { $0.name == mailbox.name }.count
        guard sameName == 1 else {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.nameAmbiguous,
                detail: "\(sameName) smart mailboxes are named \"\(mailbox.name)\"; Mail evaluation selects the smart mailbox by name in the sidebar (needed because: \(reason))")
        }
        guard await control.smartMailboxAccessibilityTrusted() else {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.accessibilityRequired,
                detail: "Mail evaluation (needed because: \(reason)) selects the smart mailbox in Mail's window, which needs Accessibility; nothing was opened. See check_accessibility.")
        }
        let titles = try sectionTitles().sorted()
        guard !titles.isEmpty else {
            throw SmartMailboxLocalizationError(detail: "Mail's Localizable.loctable has no smart mailbox section title")
        }
        let script = SmartMailboxScriptBuilder.messagesScript(targetName: mailbox.name, sectionTitles: titles, limit: limit)
        let evaluation = try SmartMailboxMailEvaluation.parse(try await control.runSmartMailboxGuiScript(script), limit: limit)
        let restoreNote = SmartMailboxMailEvaluation.restoreNote(selectionRestored: evaluation.selectionRestored,
                                                                 uiRestored: evaluation.uiRestored)
        let crossCheck: String
        if let count = SmartMailboxMailEvaluation.titleCount(evaluation.title, mailbox.name) {
            guard count == evaluation.visibleCount else {
                throw SmartMailboxToolError(
                    code: SmartMailboxToolError.uiMismatch,
                    detail: "the viewer title says \(count) messages but \(evaluation.visibleCount) are visible (title: \(evaluation.title))" + restoreNote)
            }
            crossCheck = "passed"
        } else {
            crossCheck = "unavailable"
        }

        let formatter = ISO8601DateFormatter()
        let messages: [[String: Any]] = evaluation.rows.prefix(limit).map { row in
            let date: Any = (row["date_received"] as? NSNumber).map {
                formatter.string(from: Date(timeIntervalSince1970: $0.doubleValue.rounded(.down)))
            } ?? NSNull()
            return [
                "id": row["id"] as Any, "subject": row["subject"] as Any, "sender": row["sender"] as Any,
                "date_received": date, "mailbox": row["mailbox"] as Any, "account_name": row["account"] as Any,
            ]
        }
        var result: [String: Any] = [
            "messages": messages,
            "truncated": evaluation.visibleCount > limit,
            "evaluation": "mail",
            "evaluation_reason": reason,
            "count_crosscheck": crossCheck,
        ]
        if !evaluation.selectionRestored { result["selection_restored"] = false }
        if !evaluation.uiRestored { result["ui_restored"] = false }
        return result
    }
}
