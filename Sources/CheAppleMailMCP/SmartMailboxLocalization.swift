import Foundation

/// add-smart-mailboxes (#763): displayed names for the smart mailbox editor and the
/// sidebar, read at run time from Mail's own `.loctable` files.
///
/// The editor's menu items carry no identifiers, so selection is by displayed name.
/// Names are never compiled in: they come from the installed Mail.app, keyed by the
/// loctable keys recorded below (task 1.1 calibration, macOS 27 / Mail V10). A missing
/// key, an unknown interface language, or a menu entry that does not match exactly one
/// name stops the operation instead of selecting something else.
enum SmartMailboxUIString: Hashable, CaseIterable {
    case fieldFrom, fieldAnyRecipient, fieldSubject, fieldEntireMessage
    case fieldDateReceived, fieldDateLastViewed
    case fieldFlagged, fieldUnflagged, fieldRead, fieldUnread, fieldHasAttachment
    case qualifierContains, qualifierDoesNotContain, qualifierBeginsWith, qualifierEndsWith, qualifierIsEqualTo
    case qualifierInLast
    case unitDays, unitWeeks
    case matchAll, matchAny
    case includeSent, includeTrash
    case sectionTitle

    /// Table and candidate keys. Several keys can carry the same displayed string
    /// (Mail's nib has one view per row variant); any of them is accepted.
    var source: (table: String, keys: [String]) {
        let criterion = SmartMailboxLocalization.criterionTable
        switch self {
        case .fieldFrom: return (criterion, ["90.title"])
        case .fieldAnyRecipient: return (criterion, ["94.title"])
        case .fieldSubject: return (criterion, ["109.title"])
        case .fieldEntireMessage: return (criterion, ["599.title"])
        case .fieldDateReceived: return (criterion, ["596.title", "608.title", "612.title", "616.title", "620.title", "624.title"])
        case .fieldDateLastViewed: return (criterion, ["598.title", "609.title", "613.title", "617.title", "621.title", "625.title"])
        case .fieldFlagged: return (criterion, ["588.title"])
        case .fieldUnflagged: return (criterion, ["5Ng-qy-OJN.title"])
        case .fieldRead: return (criterion, ["589.title"])
        case .fieldUnread: return (criterion, ["N0R-nq-Iib.title"])
        case .fieldHasAttachment: return (criterion, ["592.title"])
        case .qualifierContains: return (criterion, ["44.title"])
        case .qualifierDoesNotContain: return (criterion, ["46.title"])
        case .qualifierBeginsWith: return (criterion, ["39.title"])
        case .qualifierEndsWith: return (criterion, ["32.title"])
        case .qualifierIsEqualTo: return (criterion, ["34.title"])
        case .qualifierInLast: return (criterion, ["640.title"])
        case .unitDays: return (criterion, ["659.title", "670.title", "913.title"])
        case .unitWeeks: return (criterion, ["660.title", "667.title", "914.title"])
        case .matchAll: return (SmartMailboxLocalization.newSmartMailboxTable, ["18.title"])
        case .matchAny: return (SmartMailboxLocalization.newSmartMailboxTable, ["19.title"])
        case .includeSent: return (SmartMailboxLocalization.newSmartMailboxTable, ["100430.title"])
        case .includeTrash: return (SmartMailboxLocalization.newSmartMailboxTable, ["100405.title"])
        case .sectionTitle: return (SmartMailboxLocalization.localizableTable, ["SmartMailboxesSectionTitlte"])
        }
    }

    /// The field-menu names used to recognise the interface language: each has one key
    /// and appears in the field menu of every criterion row.
    static let languageProbes: [SmartMailboxUIString] = [.fieldFrom, .fieldAnyRecipient, .fieldSubject, .fieldEntireMessage]
}

struct SmartMailboxLocalizationError: Error, LocalizedError, Equatable {
    let detail: String
    var code: String { "LOCALIZATION_UNRESOLVED" }
    var errorDescription: String? { "\(code): \(detail)" }
}

struct SmartMailboxLocalization {
    static let defaultMailAppPath = "/System/Applications/Mail.app"
    static let criterionTable = "SmartMailboxCriterionView"
    static let newSmartMailboxTable = "NewSmartMailbox"
    static let localizableTable = "Localizable"

    /// table → language → key → string
    private let tables: [String: [String: [String: String]]]

    init(mailAppPath: String = SmartMailboxLocalization.defaultMailAppPath) throws {
        var tables: [String: [String: [String: String]]] = [:]
        for name in [Self.criterionTable, Self.newSmartMailboxTable, Self.localizableTable] {
            let path = "\(mailAppPath)/Contents/Resources/\(name).loctable"
            guard let data = FileManager.default.contents(atPath: path),
                  let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw SmartMailboxLocalizationError(detail: "cannot read \(name).loctable in \(mailAppPath)")
            }
            var languages: [String: [String: String]] = [:]
            for (language, value) in root {
                // Entries such as LocProvenance are metadata, not a language. A language
                // can also hold non-string values (plural rules are dictionaries in
                // Localizable), so keep its string values instead of dropping it whole.
                guard let entries = value as? [String: Any] else { continue }
                let strings = entries.compactMapValues { $0 as? String }
                guard !strings.isEmpty else { continue }
                languages[language] = strings
            }
            tables[name] = languages
        }
        self.tables = tables
    }

    /// The language codes of the criterion table.
    var languageCodes: [String] { tables[Self.criterionTable].map { Array($0.keys) } ?? [] }

    /// Every displayed string the item can have in `language`.
    func names(_ item: SmartMailboxUIString, language: String) throws -> Set<String> {
        let (table, keys) = item.source
        let strings = tables[table]?[language] ?? [:]
        // A blank entry names nothing; it would also match a menu entry whose title is empty.
        let found = Set(keys.compactMap { strings[$0] }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        guard !found.isEmpty else {
            throw SmartMailboxLocalizationError(detail: "no \(table) string for \(item) in language \(language)")
        }
        return found
    }

    /// The single string for items with one displayed form (titles, not menu entries).
    func string(_ item: SmartMailboxUIString, language: String) throws -> String {
        let found = try names(item, language: language)
        guard found.count == 1, let only = found.first else {
            throw SmartMailboxLocalizationError(detail: "\(item) has \(found.count) forms in language \(language)")
        }
        return only
    }

    /// The menu entry that is this item: exactly one entry of `menu` must match.
    func resolve(_ item: SmartMailboxUIString, language: String, among menu: [String]) throws -> String {
        let accepted = try names(item, language: language)
        let matches = Set(menu.filter { accepted.contains($0) })
        guard matches.count == 1, let only = matches.first else {
            throw SmartMailboxLocalizationError(
                detail: "\(matches.count) menu entries match \(item) in language \(language)")
        }
        return only
    }

    /// The interface language, recognised from the names a field menu lists.
    ///
    /// Languages whose strings for every item are identical (en and en_GB, for example)
    /// are interchangeable; the choice is ambiguous only when the matching languages
    /// differ on an item this capability uses.
    func detectLanguage(fieldMenuNames: [String]) throws -> String {
        let menu = Set(fieldMenuNames)
        let languages = tables[Self.criterionTable].map { Array($0.keys) } ?? []
        let candidates = languages.filter { language in
            SmartMailboxUIString.languageProbes.allSatisfy { item in
                guard let found = try? names(item, language: language) else { return false }
                return !found.isDisjoint(with: menu)
            }
        }.sorted()
        guard let first = candidates.first else {
            throw SmartMailboxLocalizationError(detail: "the field menu matches no language in Mail's tables")
        }
        let reference = signature(first)
        for other in candidates.dropFirst() where signature(other) != reference {
            throw SmartMailboxLocalizationError(
                detail: "the field menu matches languages that name the editor differently (\(candidates.joined(separator: ", ")))")
        }
        return first
    }

    /// Every distinct section title across languages, for finding the sidebar section
    /// before the language is known.
    func allSectionTitles() -> Set<String> {
        let (table, keys) = SmartMailboxUIString.sectionTitle.source
        var titles = Set<String>()
        for strings in (tables[table] ?? [:]).values {
            for key in keys {
                if let title = strings[key], !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { titles.insert(title) }
            }
        }
        return titles
    }

    /// The strings a language gives every item; nil entries for missing items.
    private func signature(_ language: String) -> [SmartMailboxUIString: Set<String>] {
        var result: [SmartMailboxUIString: Set<String>] = [:]
        for item in SmartMailboxUIString.allCases {
            result[item] = (try? names(item, language: language)) ?? []
        }
        return result
    }
}

extension SmartMailboxUIString {
    /// The items the editor driver can pick, in the order `EditorPlan` indices refer to.
    static let editorItems: [SmartMailboxUIString] = allCases.filter { $0 != .sectionTitle }

    /// 1-based position in `editorItems` (0 stands for "none" in a plan row).
    var editorIndex: Int { (Self.editorItems.firstIndex(of: self) ?? -1) + 1 }
}

extension SmartMailboxLocalization {
    /// The interface languages the editor driver can recognise: one entry per distinct way
    /// of naming the editor. Languages that name every item identically collapse into one
    /// entry. A language that names the four probe items but lacks another item is offered
    /// with `missing` set, so that the driver sees it when the field menu matches it and
    /// stops; a language without a probe name can never match and is left out.
    func editorLanguages() -> [SmartMailboxEditorPlan.Language] {
        var seen: Set<[[String]]> = []
        var result: [SmartMailboxEditorPlan.Language] = []
        for language in languageCodes.sorted() {
            func sorted(_ item: SmartMailboxUIString) -> [String] {
                ((try? names(item, language: language)) ?? []).sorted()
            }
            let all = SmartMailboxUIString.allCases.map(sorted)
            let probes = SmartMailboxUIString.languageProbes.map(sorted)
            guard !probes.contains(where: \.isEmpty), seen.insert(all).inserted else { continue }
            result.append(.init(probes: probes, items: SmartMailboxUIString.editorItems.map(sorted),
                                missing: all.filter(\.isEmpty).count))
        }
        return result
    }
}
