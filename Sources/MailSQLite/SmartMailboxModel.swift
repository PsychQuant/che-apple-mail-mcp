import Foundation

// add-smart-mailboxes (#763): the smart mailbox criterion model, its validation, and
// the mapping from Mail's `SyncedSmartMailboxes.plist`.
//
// Every plist shape handled here was observed in the task 1.1 live calibration
// (macOS 27 / Mail V10, #763 comment 7098730378). Anything else is listed as a raw,
// read-only criterion rather than guessed: Mail itself silently falls back to
// "contains" for qualifiers it does not support, and a guessed mapping would make a
// listed or rewritten definition disagree with what Mail evaluates.

/// Errors raised by smart mailbox validation and storage. `code` is the stable
/// identifier surfaced to tool callers.
public enum SmartMailboxError: Error, Equatable, LocalizedError {
    /// A field, qualifier or unit outside the closed list.
    case unsupportedCriterion(String)
    /// Malformed input: missing or mistyped values, out-of-range amounts.
    case invalidDefinition(String)
    /// The plist store could not be read (Full Disk Access, missing file, bad format).
    case storeUnreadable(String)

    public var code: String {
        switch self {
        case .unsupportedCriterion: return "UNSUPPORTED_CRITERION"
        case .invalidDefinition: return "INVALID_DEFINITION"
        case .storeUnreadable: return "SMART_MAILBOX_STORE_UNREADABLE"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unsupportedCriterion(let detail),
             .invalidDefinition(let detail),
             .storeUnreadable(let detail):
            return "\(code): \(detail)"
        }
    }
}

/// The nine editable criterion fields. Closed: no field is added by similarity.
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

    var isText: Bool { [.from, .anyRecipient, .subject, .entireMessage].contains(self) }
    var isDate: Bool { [.dateReceived, .dateLastViewed].contains(self) }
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

/// One editable criterion.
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

/// A complete definition, as accepted by create/update and as read back for comparison.
public struct SmartMailboxDefinition: Equatable, Sendable {
    public var name: String
    public var match: SmartMailboxMatch
    public var includeSent: Bool
    public var includeTrash: Bool
    public var criteria: [SmartMailboxCriterion]

    public static let maxCriteria = 20

    public init(name: String, match: SmartMailboxMatch, includeSent: Bool, includeTrash: Bool,
                criteria: [SmartMailboxCriterion]) {
        self.name = name
        self.match = match
        self.includeSent = includeSent
        self.includeTrash = includeTrash
        self.criteria = criteria
    }
}

/// A criterion as listed from the plist: editable, or raw (shape outside the mapping).
public enum SmartMailboxListedCriterion: Equatable, Sendable {
    case editable(SmartMailboxCriterion)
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
    /// True only when the plist has the shape Mail writes and every criterion is editable.
    public var editable: Bool
    /// False when the outer structure of the plist entry is not the one Mail writes (a
    /// missing junk exclusion, an exclusion or wrapper with a field Mail does not write, a
    /// flag of the wrong type). Independent of whether each criterion is editable.
    public var standardShape: Bool = true

    /// The definition, when every criterion is editable; nil otherwise.
    public var definition: SmartMailboxDefinition? {
        var editableCriteria: [SmartMailboxCriterion] = []
        for listed in criteria {
            guard case .editable(let criterion) = listed else { return nil }
            editableCriteria.append(criterion)
        }
        return SmartMailboxDefinition(name: name, match: match, includeSent: includeSent,
                                      includeTrash: includeTrash, criteria: editableCriteria)
    }
}

// MARK: - Validation of caller input

extension SmartMailboxCriterion {
    /// Parses one criterion object from tool input.
    public static func parse(_ dict: [String: Any]) throws -> SmartMailboxCriterion {
        guard let rawField = dict["field"] as? String else {
            throw SmartMailboxError.invalidDefinition("each criterion needs a string field")
        }
        guard let field = SmartMailboxField(rawValue: rawField) else {
            throw SmartMailboxError.unsupportedCriterion("field \"\(rawField)\" is not supported")
        }
        let qualifier = dict["qualifier"]
        let value = dict["value"]

        if field.isText {
            guard let rawQualifier = qualifier as? String else {
                throw SmartMailboxError.invalidDefinition("\(rawField) needs a qualifier")
            }
            guard let textQualifier = SmartMailboxTextQualifier(rawValue: rawQualifier) else {
                throw SmartMailboxError.unsupportedCriterion("qualifier \"\(rawQualifier)\" is not supported for \(rawField)")
            }
            guard let text = value as? String, !SmartMailboxDefinition.isBlank(text) else {
                throw SmartMailboxError.invalidDefinition("\(rawField) needs a non-empty string value")
            }
            guard !SmartMailboxDefinition.containsControlCharacter(text) else {
                throw SmartMailboxError.invalidDefinition(
                    "the \(rawField) value must not contain a control character (newline and tab included)")
            }
            return .text(field, textQualifier, text)
        }

        if field.isDate {
            guard let rawQualifier = qualifier as? String else {
                throw SmartMailboxError.invalidDefinition("\(rawField) needs the qualifier in_last")
            }
            guard rawQualifier == "in_last" else {
                throw SmartMailboxError.unsupportedCriterion("qualifier \"\(rawQualifier)\" is not supported for \(rawField)")
            }
            guard let object = value as? [String: Any] else {
                throw SmartMailboxError.invalidDefinition("\(rawField) needs a value {amount, unit}")
            }
            guard let rawUnit = object["unit"] as? String else {
                throw SmartMailboxError.invalidDefinition("\(rawField) needs a string unit")
            }
            guard let unit = SmartMailboxDateUnit(rawValue: rawUnit) else {
                throw SmartMailboxError.unsupportedCriterion("unit \"\(rawUnit)\" is not supported")
            }
            guard let amount = object["amount"] as? Int, amountRange.contains(amount) else {
                throw SmartMailboxError.invalidDefinition(
                    "\(rawField) needs an integer amount from \(amountRange.lowerBound) to \(amountRange.upperBound)")
            }
            return .inLast(field, amount: amount, unit: unit)
        }

        // flagged / read_status / has_attachment take no qualifier.
        guard qualifier == nil else {
            throw SmartMailboxError.invalidDefinition("\(rawField) takes no qualifier")
        }
        switch field {
        case .flagged:
            guard let flag = value as? Bool else {
                throw SmartMailboxError.invalidDefinition("flagged needs a boolean value")
            }
            return .flagged(flag)
        case .readStatus:
            switch value as? String {
            case "read": return .readStatus(read: true)
            case "unread": return .readStatus(read: false)
            default: throw SmartMailboxError.invalidDefinition("read_status needs \"read\" or \"unread\"")
            }
        case .hasAttachment:
            guard value == nil else {
                throw SmartMailboxError.invalidDefinition("has_attachment takes no value")
            }
            return .hasAttachment
        default:
            throw SmartMailboxError.unsupportedCriterion("field \"\(rawField)\" is not supported")
        }
    }
}

extension SmartMailboxDefinition {
    /// Parses and validates a whole definition from tool input, before any GUI action.
    public static func parse(_ dict: [String: Any]) throws -> SmartMailboxDefinition {
        guard let rawName = dict["name"] as? String else {
            throw SmartMailboxError.invalidDefinition("name is required")
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SmartMailboxError.invalidDefinition("name must not be empty")
        }
        // Checked on the name as given, before trimming: a trailing newline is refused, not dropped.
        guard !containsControlCharacter(rawName) else {
            throw SmartMailboxError.invalidDefinition("name must not contain a control character (newline and tab included)")
        }
        guard let rawMatch = dict["match"] as? String, let match = SmartMailboxMatch(rawValue: rawMatch) else {
            throw SmartMailboxError.invalidDefinition("match must be \"all\" or \"any\"")
        }
        let includeSent = try optionalBool(dict["include_sent"], "include_sent")
        let includeTrash = try optionalBool(dict["include_trash"], "include_trash")
        guard let rawCriteria = dict["criteria"] as? [Any] else {
            throw SmartMailboxError.invalidDefinition("criteria must be an array")
        }
        guard (1...maxCriteria).contains(rawCriteria.count) else {
            throw SmartMailboxError.invalidDefinition("criteria must hold 1 to \(maxCriteria) entries")
        }
        var criteria: [SmartMailboxCriterion] = []
        for (index, element) in rawCriteria.enumerated() {
            guard let object = element as? [String: Any] else {
                throw SmartMailboxError.invalidDefinition("criteria[\(index)] is not an object")
            }
            do {
                criteria.append(try SmartMailboxCriterion.parse(object))
            } catch SmartMailboxError.invalidDefinition(let detail) {
                throw SmartMailboxError.invalidDefinition("criteria[\(index)]: \(detail)")
            } catch SmartMailboxError.unsupportedCriterion(let detail) {
                throw SmartMailboxError.unsupportedCriterion("criteria[\(index)]: \(detail)")
            }
        }
        return SmartMailboxDefinition(name: name, match: match, includeSent: includeSent,
                                      includeTrash: includeTrash, criteria: criteria)
    }

    /// Mail's editor text fields cannot hold a control character (Unicode general category
    /// Cc, which includes newline and tab), so a name or text value with one is refused.
    /// Empty, or whitespace only. A text value like that is refused on input and is not an
    /// editable criterion when stored: what Mail's editor does with it was never observed.
    static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func containsControlCharacter(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    private static func optionalBool(_ value: Any?, _ key: String) throws -> Bool {
        guard let value else { return false }
        guard let flag = value as? Bool else {
            throw SmartMailboxError.invalidDefinition("\(key) must be a boolean")
        }
        return flag
    }
}

// MARK: - plist → model

/// Reads plist scalars by their plist type. Numbers and booleans both arrive as `NSNumber`,
/// and `as? Int` / `as? Bool` each accept the other, so a boolean would pass for the number 1.
enum SmartMailboxPlistScalar {
    static func isBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// The value when it is a plist boolean; nil for a number and anything else.
    static func bool(_ value: Any?) -> Bool? {
        guard isBoolean(value), let number = value as? NSNumber else { return nil }
        return number.boolValue
    }

    /// The value when it is a plist integer; nil for a boolean, a real and anything else.
    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !isBoolean(value), !CFNumberIsFloatType(number) else { return nil }
        return number.intValue
    }

    /// True when every key of `item` is in `strings` and holds a string, or is in `others`.
    static func hasOnly(_ item: [String: Any], strings: Set<String>, others: Set<String> = []) -> Bool {
        item.allSatisfy { key, value in strings.contains(key) ? value is String : others.contains(key) }
    }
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
    ///
    /// A `Qualifier` or `Expression` that is present but not a string is not a calibrated
    /// shape: reading it as absent would turn, for example, an unknown qualifier into
    /// `contains` and widen the definition.
    public static func fromPlist(_ dict: [String: Any]) -> SmartMailboxCriterion? {
        guard let header = dict["Header"] as? String else { return nil }
        // Only the fields Mail writes for the criterion kind, each of its plist type: a
        // field outside that set is something this capability has not calibrated.
        let dateFields: Set<String> = dateHeaders[header] == nil ? [] : ["DateIsRelative", "DateUnitType"]
        guard SmartMailboxPlistScalar.hasOnly(dict, strings: ["Header", "Qualifier", "Expression", "CriterionUniqueId", "Name"],
                                              others: dateFields) else { return nil }
        let qualifier = dict["Qualifier"] as? String
        let expression = dict["Expression"] as? String

        if let field = textHeaders[header] {
            // A control character (NUL included) is a value Mail's editor cannot hold, and a
            // NUL would also cut the SQLite binding short.
            guard let expression, !SmartMailboxDefinition.isBlank(expression),
                  !SmartMailboxDefinition.containsControlCharacter(expression) else { return nil }
            guard let qualifier else { return .text(field, .contains, expression) }
            guard let textQualifier = textQualifiers[qualifier] else { return nil }
            return .text(field, textQualifier, expression)
        }
        if let field = dateHeaders[header] {
            guard qualifier == "IsLessThan",
                  SmartMailboxPlistScalar.bool(dict["DateIsRelative"]) == true,
                  let unitType = SmartMailboxPlistScalar.int(dict["DateUnitType"]), let unit = dateUnits[unitType],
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
        let outerAll = SmartMailboxPlistScalar.bool(dict["MailboxAllCriteriaMustBeSatisfied"])
        // The fields Mail writes on an exclusion and on the wrapper. An entry with any other
        // field, or one of another type, is not consumed as an exclusion: it is listed.
        let labels: Set<String> = ["Header", "CriterionUniqueId", "Name"]
        func plain(_ item: [String: Any], _ others: Set<String> = []) -> Bool {
            SmartMailboxPlistScalar.hasOnly(item, strings: labels, others: others)
        }
        // Criteria that are not a list are one entry that cannot be read, not no criteria.
        let outerAny = dict["MailboxCriteria"] as? [Any] ?? [NSNull()]
        // An entry that is not a dictionary is kept (listed raw) rather than dropped: dropping
        // it would make the remaining definition look complete.
        let outer = outerAny.compactMap { $0 as? [String: Any] }
        let malformedOuter = outerAny.count - outer.count

        var includeTrash = true
        var includeSent = true
        var wrappers: [[String: Any]] = []
        var others: [[String: Any]] = []
        var sawJunkExclusion = false
        // Every entry that presents itself as the user-criteria wrapper, well-formed or not.
        let namedWrappers = outer.filter { $0["Header"] as? String == "Compound" && $0["Name"] as? String == userCriteriaName }.count
        for item in outer {
            switch item["Header"] as? String {
            // Each exclusion counts once: a second one is not part of the shape Mail writes.
            case "NotInJunkMailbox" where plain(item) && !sawJunkExclusion:
                sawJunkExclusion = true
            case "NotInTrashMailbox" where plain(item) && includeTrash:
                includeTrash = false
            case "NotInASpecialMailbox" where plain(item, ["SpecialMailboxType"]) && includeSent
                && SmartMailboxPlistScalar.int(item["SpecialMailboxType"]) == sentSpecialMailboxType:
                includeSent = false
            // The wrapper is opened only when its flag is a boolean and its criteria a list;
            // otherwise it is listed raw as a whole and nothing is read out of it.
            case "Compound" where item["Name"] as? String == userCriteriaName
                && plain(item, ["AllCriteriaMustBeSatisfied", "Criteria"]) && item["Criteria"] is [Any]
                && SmartMailboxPlistScalar.isBoolean(item["AllCriteriaMustBeSatisfied"]):
                wrappers.append(item)
            default:
                others.append(item)
            }
        }

        let match: SmartMailboxMatch
        let userItems: [Any]
        let standardShape: Bool
        let malformed: [Any] = Array(repeating: NSNull(), count: malformedOuter)
        if wrappers.count == 1, namedWrappers == 1, let wrapper = wrappers.first {
            match = (SmartMailboxPlistScalar.bool(wrapper["AllCriteriaMustBeSatisfied"]) == false) ? .any : .all
            // Outer entries that are neither an exclusion nor the wrapper are listed after the
            // user criteria, so the listing shows everything that limits membership.
            userItems = (wrapper["Criteria"] as? [Any] ?? []) + others + malformed
            standardShape = outerAll == true && others.isEmpty && malformedOuter == 0 && sawJunkExclusion
                && SmartMailboxPlistScalar.isBoolean(wrapper["AllCriteriaMustBeSatisfied"])
        } else {
            // Not the shape Mail writes: list what is there, read-only.
            // None, or more than one: each wrapper is listed raw as a whole. Opening several
            // would merge lists that each carry their own all/any into one.
            match = (outerAll == false) ? .any : .all
            userItems = wrappers + others + malformed
            standardShape = false
        }

        let criteria: [SmartMailboxListedCriterion] = userItems.map { element in
            guard let item = element as? [String: Any] else { return .raw(header: nil, qualifier: nil, expression: nil) }
            if let criterion = SmartMailboxCriterion.fromPlist(item) { return .editable(criterion) }
            let header = item["Header"] as? String
            // A nested compound is identified by its name.
            let expression = header == "Compound" ? item["Name"] as? String : item["Expression"] as? String
            return .raw(header: header, qualifier: item["Qualifier"] as? String, expression: expression)
        }
        let allEditable = criteria.allSatisfy { if case .editable = $0 { return true } else { return false } }
        return SmartMailbox(id: id, name: name, match: match, includeSent: includeSent, includeTrash: includeTrash,
                            criteria: criteria, editable: standardShape && allEditable && !criteria.isEmpty,
                            standardShape: standardShape)
    }
}
