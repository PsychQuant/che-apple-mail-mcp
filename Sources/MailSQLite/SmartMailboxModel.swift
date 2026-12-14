import CoreFoundation
import Foundation

// add-smart-mailboxes (#763): the smart mailbox criterion model and
// the mapping from Mail's `SyncedSmartMailboxes.plist`.
//
// Every plist shape handled here was observed in the task 1.1 live calibration
// (macOS 27 / Mail V10, #763 comment 7098730378). Anything else is listed as a raw,
// read-only criterion rather than guessed: Mail itself silently falls back to
// "contains" for qualifiers it does not support, and a guessed mapping would make a
// listed definition disagree with what Mail evaluates.

public struct SmartMailboxError: Error, Equatable, LocalizedError {
    public let code = "SMART_MAILBOX_STORE_UNREADABLE"
    let detail: String
    public var errorDescription: String? { "\(code): \(detail)" }
    static func storeUnreadable(_ detail: String) -> Self { .init(detail: detail) }
}

/// The nine mapped criterion fields. Closed: no field is added by similarity.
public enum SmartMailboxField: String, CaseIterable, Sendable {
    case from
    case anyRecipient = "any_recipient"
    case subject
    case entireMessage = "entire_message"
    case dateReceived = "date_received"
    case dateLastViewed = "date_last_viewed"
    case flagged
    case readStatus = "read_status"
    case hasAttachment = "has_attachment"
}

public enum SmartMailboxTextQualifier: String, CaseIterable, Sendable {
    case contains
    case doesNotContain = "does_not_contain"
    case beginsWith = "begins_with"
    case endsWith = "ends_with"
    case isEqualTo = "is_equal_to"
}

public enum SmartMailboxDateUnit: String, CaseIterable, Sendable {
    case days
    case weeks
}

public enum SmartMailboxMatch: String, Sendable {
    case all
    case any
}

/// One mapped criterion.
public enum SmartMailboxCriterion: Equatable, Sendable {
    case text(SmartMailboxField, SmartMailboxTextQualifier, String)
    case inLast(SmartMailboxField, amount: Int, unit: SmartMailboxDateUnit)
    case flagged(Bool)
    case readStatus(read: Bool)
    case hasAttachment

    public static let amountRange = 1...9999

    public var field: SmartMailboxField {
        switch self {
        case .text(let field, _, _), .inLast(let field, _, _): return field
        case .flagged: return .flagged
        case .readStatus: return .readStatus
        case .hasAttachment: return .hasAttachment
        }
    }
}

/// A criterion as listed from the plist: mapped, or raw (shape outside the mapping).
public enum SmartMailboxListedCriterion: Equatable, Sendable {
    case mapped(SmartMailboxCriterion)
    case raw(header: String?, qualifier: String?, expression: String?)
}

/// A smart mailbox as listed from the plist.
public struct SmartMailbox: Equatable, Sendable {
    public var id: String
    public var name: String
    public var match: SmartMailboxMatch
    public var includeSent: Bool
    public var includeTrash: Bool
    public var criteria: [SmartMailboxListedCriterion]
    /// True only when the plist has the shape Mail writes and every criterion is mapped.
    public var mapped: Bool
}

// MARK: - plist → model

// Bridged NSNumber can accept 0/1 as Bool and YES as Int. A mistyped flag
// must never turn a conjunction into a disjunction, or alter an exclusion.
private func plistBool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
    return number.boolValue
}

func smartMailboxInteger(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
    return number as? Int
}

extension SmartMailboxCriterion {
    private static let textHeaders: [String: SmartMailboxField] = [
        "from": .from, "AnyRecipient": .anyRecipient, "subject": .subject, "Body": .entireMessage,
    ]
    private static let textQualifiers: [String: SmartMailboxTextQualifier] = [
        "DoesNotContain": .doesNotContain, "BeginsWith": .beginsWith,
        "EndsWith": .endsWith, "IsEqualTo": .isEqualTo,
    ]
    private static let dateHeaders: [String: SmartMailboxField] = [
        "DateReceived": .dateReceived, "DateLastViewed": .dateLastViewed,
    ]
    private static let dateUnits: [Int: SmartMailboxDateUnit] = [1: .days, 2: .weeks]

    /// Maps one plist criterion to the model; nil when its shape is not a calibrated one.
    public static func fromPlist(_ dict: [String: Any]) -> SmartMailboxCriterion? {
        guard let header = dict["Header"] as? String, dict["Criteria"] == nil,
              dict["Qualifier"] == nil || dict["Qualifier"] is String,
              dict["Expression"] == nil || dict["Expression"] is String else { return nil }
        let qualifier = dict["Qualifier"] as? String
        let expression = dict["Expression"] as? String

        if let field = textHeaders[header] {
            guard let expression, !expression.isEmpty, !expression.contains("\0") else { return nil }
            guard let qualifier else { return .text(field, .contains, expression) }
            guard let textQualifier = textQualifiers[qualifier] else { return nil }
            return .text(field, textQualifier, expression)
        }
        if let field = dateHeaders[header] {
            guard qualifier == "IsLessThan",
                  plistBool(dict["DateIsRelative"]) == true,
                  let unitType = smartMailboxInteger(dict["DateUnitType"]), let unit = dateUnits[unitType],
                  let expression, let amount = Int(expression), amountRange.contains(amount) else { return nil }
            return .inLast(field, amount: amount, unit: unit)
        }
        if header == "Flag" {
            let positive: Bool
            switch qualifier {
            case "IsEqualTo": positive = true
            case "IsNotEqualTo": positive = false
            default: return nil
            }
            switch expression {
            case "MessageIsFlagged": return .flagged(positive)
            case "MessageIsRead": return .readStatus(read: positive)
            default: return nil
            }
        }
        if header == "ContainsAttachments" {
            guard qualifier == nil, expression == nil else { return nil }
            return .hasAttachment
        }
        return nil
    }
}

extension SmartMailbox {
    static let userCriteriaName = "user criteria"
    static let sentSpecialMailboxType = 3

    /// Maps one entry of `SyncedSmartMailboxes.plist`; nil when it has no id or name.
    public static func fromPlist(_ dict: [String: Any]) -> SmartMailbox? {
        guard let id = dict["MailboxID"] as? String, !id.isEmpty,
              let name = dict["MailboxName"] as? String, !name.isEmpty else { return nil }
        let outerAll = plistBool(dict["MailboxAllCriteriaMustBeSatisfied"])
        // Keep the position of malformed items so no condition quietly disappears.
        let outer = (dict["MailboxCriteria"] as? [Any])?.map { $0 as? [String: Any] ?? [:] } ?? []

        var includeTrash = true
        var includeSent = true
        var wrappers: [[String: Any]] = []
        var others: [[String: Any]] = []
        var sawJunkExclusion = false
        for item in outer {
            switch item["Header"] as? String {
            case "NotInJunkMailbox":
                sawJunkExclusion = true
            case "NotInTrashMailbox":
                includeTrash = false
            case "NotInASpecialMailbox" where smartMailboxInteger(item["SpecialMailboxType"]) == sentSpecialMailboxType:
                includeSent = false
            case "Compound" where item["Name"] as? String == userCriteriaName:
                wrappers.append(item)
            default:
                others.append(item)
            }
        }

        let match: SmartMailboxMatch
        let userItems: [[String: Any]]
        let standardShape: Bool
        if wrappers.count == 1, let wrapper = wrappers.first {
            let all = plistBool(wrapper["AllCriteriaMustBeSatisfied"])
            match = all == false ? .any : .all
            userItems = (wrapper["Criteria"] as? [Any])?.map { $0 as? [String: Any] ?? [:] } ?? []
            standardShape = outerAll == true && others.isEmpty && sawJunkExclusion && all != nil
        } else {
            // Not the shape Mail writes: list what is there, read-only.
            match = (outerAll == false) ? .any : .all
            userItems = wrappers.flatMap { ($0["Criteria"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? [] } + others
            standardShape = false
        }

        let criteria: [SmartMailboxListedCriterion] = userItems.map { item in
            if let criterion = SmartMailboxCriterion.fromPlist(item) { return .mapped(criterion) }
            let header = item["Header"] as? String
            // A nested compound is identified by its name.
            let expression = header == "Compound" ? item["Name"] as? String : item["Expression"] as? String
            return .raw(header: header, qualifier: item["Qualifier"] as? String, expression: expression)
        }
        let allMapped = criteria.allSatisfy { if case .mapped = $0 { return true } else { return false } }
        return SmartMailbox(id: id, name: name, match: match, includeSent: includeSent, includeTrash: includeTrash,
                            criteria: criteria, mapped: standardShape && allMapped && !criteria.isEmpty)
    }
}
