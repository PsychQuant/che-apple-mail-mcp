import Foundation
import MCP
import MailSQLite

// add-smart-mailboxes (#763) tasks 3.2, 3.4, 3.5, 3.6: `create_smart_mailbox` and
// `update_smart_mailbox`.
//
// Mail owns the smart mailbox plist and syncs it through iCloud, so these tools never write
// it. They fill Mail's own editor with one System Events script
// (`SmartMailboxScriptBuilder.editorScript`), then read the plist back and report whether it
// holds what was asked for. That one script is the only script either tool ever runs:
// nothing is retried, deleted or reverted in any branch.

/// Tool arguments → the plain values `SmartMailboxDefinition.parse` validates.
enum SmartMailboxEditorArguments {
    static let definitionKeys: Set<String> = ["name", "match", "include_sent", "include_trash", "criteria"]
    static let criterionKeys: Set<String> = ["field", "qualifier", "value"]
    static let dateValueKeys: Set<String> = ["amount", "unit"]

    /// Native Swift values, so the model's casts stay strict (a JSON `1` is not a boolean and
    /// `true` is not an amount). An explicit `null` member of an object is the same as leaving
    /// it out. A whole-number double becomes an integer (some clients send `7.0`).
    static func native(_ value: Value) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let flag): return flag
        case .int(let number): return number
        case .double(let number):
            return number == number.rounded() && abs(number) <= 1e9 ? Int(number) as Any : number as Any
        case .string(let text): return text
        case .data(_, let data): return data
        case .array(let elements): return elements.map(native)
        case .object(let members): return object(members)
        }
    }

    static func object(_ members: [String: Value]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in members where value != .null { result[key] = native(value) }
        return result
    }

    /// The definition in `arguments`, validated. `id` is the caller's business, not part of
    /// the definition; every other key outside the documented ones is refused rather than
    /// ignored, because an ignored misspelling (`include_trashed`) would build a smart
    /// mailbox the caller did not ask for and then report it as verified.
    static func definition(from arguments: [String: Value]) throws -> SmartMailboxDefinition {
        var members = object(arguments)
        members["id"] = nil
        if let unknown = Set(members.keys).subtracting(definitionKeys).sorted().first {
            throw SmartMailboxError.invalidDefinition(
                "unknown argument \"\(unknown)\"; the definition is name, match, include_sent, include_trash, criteria")
        }
        for (index, element) in ((members["criteria"] as? [Any]) ?? []).enumerated() {
            guard let criterion = element as? [String: Any] else { continue }  // the model refuses it
            if let unknown = Set(criterion.keys).subtracting(criterionKeys).sorted().first {
                throw SmartMailboxError.invalidDefinition(
                    "criteria[\(index)]: unknown key \"\(unknown)\"; a criterion is field, qualifier, value")
            }
            if let value = criterion["value"] as? [String: Any],
               let unknown = Set(value.keys).subtracting(dateValueKeys).sorted().first {
                throw SmartMailboxError.invalidDefinition(
                    "criteria[\(index)]: unknown key \"\(unknown)\" in value; a date value is amount, unit")
            }
        }
        return try SmartMailboxDefinition.parse(members)
    }
}

struct SmartMailboxEditor {
    let store: SmartMailboxStore
    let control: any SmartMailboxMailControl
    var mailAppPath: String = SmartMailboxLocalization.defaultMailAppPath
    var now: @Sendable () -> Date = { Date() }
    var sleep: @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    /// The script's deadline grows with the number of criterion rows: each row is several
    /// menu round-trips with deliberate delays.
    static func timeout(rows: Int) -> TimeInterval {
        min(240, 60 + 8 * TimeInterval(rows))
    }

    // MARK: - Plan (pure)

    /// The editor row for one criterion: which menu entries to pick (as indices into
    /// `SmartMailboxUIString.editorItems`) and what to type.
    static func row(for criterion: SmartMailboxCriterion) -> SmartMailboxScriptBuilder.EditorPlan.Row {
        typealias Row = SmartMailboxScriptBuilder.EditorPlan.Row
        switch criterion {
        case .text(let field, let qualifier, let value):
            return Row(fieldItem: item(for: field).editorIndex, qualifierItem: item(for: qualifier).editorIndex, text: value)
        case .inLast(let field, let amount, let unit):
            return Row(fieldItem: item(for: field).editorIndex,
                       qualifierItem: SmartMailboxUIString.qualifierInLast.editorIndex,
                       text: String(amount),
                       unitItem: (unit == .days ? SmartMailboxUIString.unitDays : .unitWeeks).editorIndex)
        case .flagged(let flagged):
            return Row(fieldItem: (flagged ? SmartMailboxUIString.fieldFlagged : .fieldUnflagged).editorIndex)
        case .readStatus(let read):
            return Row(fieldItem: (read ? SmartMailboxUIString.fieldRead : .fieldUnread).editorIndex)
        case .hasAttachment:
            return Row(fieldItem: SmartMailboxUIString.fieldHasAttachment.editorIndex)
        }
    }

    /// The field-menu entry of a text or date field. Flag, read status and attachment
    /// criteria pick their entry from the value, in `row(for:)`.
    private static func item(for field: SmartMailboxField) -> SmartMailboxUIString {
        switch field {
        case .from: return .fieldFrom
        case .anyRecipient: return .fieldAnyRecipient
        case .subject: return .fieldSubject
        case .entireMessage: return .fieldEntireMessage
        case .dateReceived: return .fieldDateReceived
        case .dateLastViewed: return .fieldDateLastViewed
        case .flagged: return .fieldFlagged
        case .readStatus: return .fieldRead
        case .hasAttachment: return .fieldHasAttachment
        }
    }

    private static func item(for qualifier: SmartMailboxTextQualifier) -> SmartMailboxUIString {
        switch qualifier {
        case .contains: return .qualifierContains
        case .doesNotContain: return .qualifierDoesNotContain
        case .beginsWith: return .qualifierBeginsWith
        case .endsWith: return .qualifierEndsWith
        case .isEqualTo: return .qualifierIsEqualTo
        }
    }

    static func plan(for definition: SmartMailboxDefinition,
                     languages: [SmartMailboxScriptBuilder.EditorPlan.Language],
                     target: SmartMailboxScriptBuilder.EditorPlan.Target?) -> SmartMailboxScriptBuilder.EditorPlan {
        .init(name: definition.name,
              matchItem: (definition.match == .all ? SmartMailboxUIString.matchAll : .matchAny).editorIndex,
              includeSentItem: SmartMailboxUIString.includeSent.editorIndex,
              includeTrashItem: SmartMailboxUIString.includeTrash.editorIndex,
              includeSent: definition.includeSent,
              includeTrash: definition.includeTrash,
              rows: definition.criteria.map(row),
              languages: languages,
              target: target)
    }

    // MARK: - Run

    /// Validates, fills Mail's editor once, and reads the plist back. Every check below runs
    /// before any script and before Mail is activated, in this order:
    ///
    /// 1. The arguments (`INVALID_DEFINITION`, `UNSUPPORTED_CRITERION`; update: a missing `id`).
    /// 2. The store (`SMART_MAILBOX_STORE_UNREADABLE`).
    /// 3. Update only: `SMART_MAILBOX_NOT_FOUND`, `SMART_MAILBOX_NAME_AMBIGUOUS`,
    ///    `SMART_MAILBOX_NOT_EDITABLE`.
    /// 4. Accessibility (`ACCESSIBILITY_REQUIRED`).
    /// 5. Mail's localization tables (`LOCALIZATION_UNRESOLVED`).
    func run(update: Bool, arguments: [String: Value]) async throws -> [String: Any] {
        let targetId: String?
        if update {
            guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
                throw MailError.invalidParameter("id is required (a smart mailbox id from list_smart_mailboxes)")
            }
            targetId = id
        } else {
            guard arguments["id"] == nil || arguments["id"] == .null else {
                throw SmartMailboxError.invalidDefinition(
                    "create_smart_mailbox takes no id; update_smart_mailbox changes an existing smart mailbox")
            }
            targetId = nil
        }
        let definition = try SmartMailboxEditorArguments.definition(from: arguments)
        // Mail writes the plist with the first smart mailbox: before a create, no file is no
        // smart mailboxes. An update needs its target, so a missing file fails as unreadable.
        let listed = update ? try store.list() : try store.listOrEmptyIfAbsent()

        var before: SmartMailbox?
        if let targetId {
            guard let entry = listed.first(where: { $0.mailbox.id == targetId }) else {
                throw SmartMailboxToolError(code: SmartMailboxToolError.notFound,
                                            detail: "no smart mailbox has id \(targetId); list_smart_mailboxes lists the ids")
            }
            let current = entry.mailbox
            // The sidebar search looks only at the rows directly under the section.
            guard !entry.inFolder else {
                throw SmartMailboxToolError(
                    code: SmartMailboxToolError.notEditable,
                    detail: "smart mailbox \(targetId) is inside a smart mailbox folder (list_smart_mailboxes shows it with "
                        + "in_folder: true). This version finds only the smart mailboxes directly under the sidebar section, "
                        + "so nothing was opened or changed. Edit this smart mailbox in Mail.")
            }
            let sameName = listed.filter { !$0.inFolder && $0.mailbox.name == current.name }.count
            guard sameName == 1 else {
                throw SmartMailboxToolError(
                    code: SmartMailboxToolError.nameAmbiguous,
                    detail: "\(sameName) smart mailboxes are named \"\(current.name)\"; the sidebar row to edit is found by name, "
                        + "so the target cannot be told apart. Rename one of them in Mail first. Nothing was opened or changed.")
            }
            guard current.editable else {
                throw SmartMailboxToolError(
                    code: SmartMailboxToolError.notEditable,
                    detail: "smart mailbox \(targetId) holds a criterion this version cannot write (list_smart_mailboxes shows it "
                        + "with editable: false). An update replaces the whole definition and would drop it, so nothing was "
                        + "opened or changed. Edit this smart mailbox in Mail.")
            }
            before = current
        }

        guard await control.smartMailboxAccessibilityTrusted() else {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.accessibilityRequired,
                detail: "filling Mail's smart mailbox editor needs Accessibility for this server; nothing was opened. "
                    + "See check_accessibility.")
        }

        let localization = try SmartMailboxLocalization(mailAppPath: mailAppPath)
        let languages = localization.editorLanguages()
        guard !languages.isEmpty else {
            throw SmartMailboxLocalizationError(
                detail: "no interface language in Mail's tables names every item of the smart mailbox editor; nothing was opened")
        }
        var target: SmartMailboxScriptBuilder.EditorPlan.Target?
        if let before {
            let titles = localization.allSectionTitles().sorted()
            guard !titles.isEmpty else {
                throw SmartMailboxLocalizationError(
                    detail: "Mail's tables give no title for the Smart Mailboxes section of the sidebar; nothing was opened")
            }
            target = .init(name: before.name, sectionTitles: titles)
        }

        let plan = Self.plan(for: definition, languages: languages, target: target)
        let idsBefore = Set(listed.map(\.mailbox.id))
        let output = try await control.runSmartMailboxGuiScript(SmartMailboxScriptBuilder.editorScript(plan),
                                                                timeout: Self.timeout(rows: plan.rows.count))
        let script = try SmartMailboxEditorScriptResult.parse(output)
        if script.panelRetries > 0 {
            Diagnostics.emit("\(update ? "update" : "create")_smart_mailbox: \(script.panelRetries) editor step(s) were done again "
                + "because a reference into the smart mailbox editor did not resolve\n")
        }
        guard script.confirmed else { throw script.failure }
        if script.failed {
            // The editor closed on its default button, so the write is checked like any other.
            Diagnostics.emit("\(update ? "update" : "create")_smart_mailbox: the editor was confirmed, then the script reported "
                + "an error (\(script.errorNumber)): \(script.message); reading the store back\n")
        }

        let outcome = SmartMailboxReadback.poll(
            requested: definition,
            read: { try store.list() },
            locate: { fresh in
                guard let before else {
                    return SmartMailboxReadback.locateCreated(before: idsBefore, name: definition.name, in: fresh)
                }
                return Self.locateUpdated(before: before, requested: definition, in: fresh)
            },
            now: now, sleep: sleep)
        return Self.result(outcome, definition: definition, script: script, update: update, knownId: before?.id)
    }

    /// The updated entry, once it can be told from the entry as it was before the edit.
    ///
    /// The id exists before the write, and Mail can write the plist a moment after the editor
    /// closes. Comparing on the first read would then report the old definition as a mismatch.
    /// So while the entry is still exactly what it was, and that is not what was asked for,
    /// this answers nil ("not yet"); an entry that never changes ends as `pending`.
    static func locateUpdated(before: SmartMailbox, requested: SmartMailboxDefinition,
                              in listed: [SmartMailboxStore.Listed]) -> SmartMailboxStore.Listed? {
        guard let found = listed.first(where: { $0.mailbox.id == before.id }) else { return nil }
        if found.mailbox == before, !SmartMailboxReadback.diff(requested: requested, stored: found.mailbox).isEmpty {
            return nil
        }
        return found
    }

    /// `verified` is `true`, `false` (with `diff`) or `"pending"` (with `message`; `id` is
    /// then null for a create and the target's id, `knownId`, for an update). `selection_restored` and `ui_restored` appear only when false.
    static func result(_ outcome: SmartMailboxReadback.Outcome, definition: SmartMailboxDefinition,
                       script: SmartMailboxEditorScriptResult, update: Bool, knownId: String? = nil) -> [String: Any] {
        var result: [String: Any] = ["name": definition.name]
        switch outcome {
        case .verified(let id):
            result["id"] = id
            result["verified"] = true
        case .mismatch(let id, let diff):
            result["id"] = id
            result["verified"] = false
            result["diff"] = diff
        case .pending:
            result["id"] = knownId ?? NSNull()
            result["verified"] = "pending"
            result["message"] = "Mail's editor was confirmed, but "
                + (update ? "the stored definition did not change" : "the new smart mailbox did not appear in Mail's store")
                + " within \(Int(SmartMailboxReadback.timeout)) seconds. The smart mailbox may already "
                + (update ? "be changed" : "exist")
                + ": confirm with list_smart_mailboxes before trying again. Nothing was deleted or reverted."
        }
        if !script.selectionRestored { result["selection_restored"] = false }
        if !script.uiRestored { result["ui_restored"] = false }
        return result
    }
}
