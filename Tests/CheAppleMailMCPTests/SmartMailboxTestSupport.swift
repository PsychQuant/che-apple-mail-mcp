import Foundation
import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763): fixtures shared by the smart mailbox editor tests.
enum SmartMailboxFixtures {
    /// A synthetic Mail.app whose three loctables give every `SmartMailboxUIString` a name in
    /// each language: `"<prefix>-<case name>"`, the same string under every key of the item.
    /// `omitting` leaves items out of a language; `extraNames` adds a second, different string
    /// under an item's last key (only for items with several keys).
    static func writeLoctables(app: URL, languages: [String: String],
                               omitting: [String: Set<SmartMailboxUIString>] = [:],
                               extraNames: [String: [SmartMailboxUIString: String]] = [:]) throws {
        let resources = app.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        var tables: [String: [String: [String: Any]]] = [:]
        for (language, prefix) in languages {
            for item in SmartMailboxUIString.allCases where !(omitting[language] ?? []).contains(item) {
                let (table, keys) = item.source
                for key in keys { tables[table, default: [:]][language, default: [:]][key] = "\(prefix)-\(item)" }
                if let extra = extraNames[language]?[item], let last = keys.last {
                    tables[table, default: [:]][language, default: [:]][last] = extra
                }
            }
        }
        for name in [SmartMailboxLocalization.criterionTable, SmartMailboxLocalization.newSmartMailboxTable,
                     SmartMailboxLocalization.localizableTable] {
            var root: [String: Any] = ["LocProvenance": ["x": 1]]
            for (language, entries) in tables[name] ?? [:] { root[language] = entries }
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
            try data.write(to: resources.appendingPathComponent("\(name).loctable"))
        }
    }

    /// A plan over synthetic languages, for the script structure tests.
    static func languages(_ prefixes: [String]) -> [SmartMailboxScriptBuilder.EditorPlan.Language] {
        prefixes.map { prefix in
            .init(probes: SmartMailboxUIString.languageProbes.map { ["\(prefix)-\($0)"] },
                  items: SmartMailboxUIString.editorItems.map { ["\(prefix)-\($0)"] })
        }
    }

    /// One entry of `SyncedSmartMailboxes.plist` in the shape Mail writes.
    static func plistEntry(id: String, name: String, all: Bool = true, includeSent: Bool = false,
                           includeTrash: Bool = false, criteria: [[String: Any]]) -> [String: Any] {
        var outer: [Any] = [["Header": "NotInJunkMailbox"]]
        if !includeTrash { outer.append(["Header": "NotInTrashMailbox"]) }
        if !includeSent { outer.append(["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3]) }
        outer.append(["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": all,
                      "Criteria": criteria] as [String: Any])
        return ["MailboxID": id, "MailboxName": name, "MailboxAllCriteriaMustBeSatisfied": true, "MailboxCriteria": outer]
    }

    static func writeStore(_ entries: [[String: Any]], directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
            .write(to: directory.appendingPathComponent("SyncedSmartMailboxes.plist"), options: .atomic)
    }
}
