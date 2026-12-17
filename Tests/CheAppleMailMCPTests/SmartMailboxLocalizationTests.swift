import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes task 3.1 (#763): names are taken at run time from Mail's own
/// loctables (spec: Resolve criterion names from Mail's own localization table).
final class SmartMailboxLocalizationTests: XCTestCase {
    private var app: URL!

    override func setUpWithError() throws {
        app = FileManager.default.temporaryDirectory.appendingPathComponent("loc-\(UUID().uuidString)/Mail.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"),
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
    }

    private func writeTable(_ name: String, _ languages: [String: [String: String]]) throws {
        var root: [String: Any] = ["LocProvenance": ["x": 1]]  // not a language; must be skipped
        for (language, strings) in languages {
            var entries: [String: Any] = strings
            if name == "Localizable" { entries["%d messages"] = ["NSStringLocalizedFormatKey": "%#@n@"] }
            root[language] = entries
        }
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try data.write(to: app.appendingPathComponent("Contents/Resources/\(name).loctable"))
    }

    /// Writes all three tables for the given languages from one compact description.
    private func writeTables(_ languages: [String: (from: String, recipient: String, subject: String, entire: String,
                                                    contains: String, days: String, section: String)]) throws {
        var criterion: [String: [String: String]] = [:]
        var newBox: [String: [String: String]] = [:]
        var localizable: [String: [String: String]] = [:]
        for (lang, v) in languages {
            criterion[lang] = ["90.title": v.from, "94.title": v.recipient, "109.title": v.subject,
                               "599.title": v.entire, "44.title": v.contains,
                               "659.title": v.days, "670.title": v.days + "!", "913.title": v.days]
            newBox[lang] = ["18.title": "all-\(v.from)", "19.title": "any-\(v.from)"]
            // A plural-rule dictionary next to the strings, as in Mail's Localizable table.
            localizable[lang] = ["SmartMailboxesSectionTitlte": v.section]
        }
        try writeTable("SmartMailboxCriterionView", criterion)
        try writeTable("NewSmartMailbox", newBox)
        try writeTable("Localizable", localizable)
    }

    private let english = (from: "From", recipient: "Any recipient", subject: "Subject", entire: "Entire message",
                           contains: "contains", days: "days", section: "Smart Mailboxes")
    private let french = (from: "De", recipient: "Tout destinataire", subject: "Objet", entire: "Message entier",
                          contains: "contient", days: "jours", section: "Boîtes aux lettres intelligentes")

    private func code(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let error as SmartMailboxLocalizationError { return error.code } catch { return "\(error)" }
    }

    // spec-example: smart-mailboxes / interface language groups
    func testIdenticalLanguagesCollapseIntoOne() throws {
        try writeTables(["en": english, "en_GB": english, "fr": french])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        let language = try loc.detectLanguage(fieldMenuNames: ["Entire message", "From", "Any recipient", "Subject", "-"])
        XCTAssertTrue(["en", "en_GB"].contains(language))
        XCTAssertEqual(try loc.resolve(.fieldFrom, language: language, among: ["Entire message", "From"]), "From")
        XCTAssertEqual(try loc.string(.sectionTitle, language: language), "Smart Mailboxes")
    }

    // spec-example: smart-mailboxes / interface language groups
    func testNoLanguageMatches() throws {
        try writeTables(["en": english, "fr": french])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        XCTAssertEqual(code { _ = try loc.detectLanguage(fieldMenuNames: ["Von", "Betreff"]) }, "LOCALIZATION_UNRESOLVED")
    }

    func testLanguagesThatDifferOnAUsedItemAreAmbiguous() throws {
        var variant = english
        variant.contains = "includes"  // same field menu, different qualifier name
        try writeTables(["en": english, "en_XX": variant])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        XCTAssertEqual(code { _ = try loc.detectLanguage(fieldMenuNames: ["From", "Any recipient", "Subject", "Entire message"]) },
                       "LOCALIZATION_UNRESOLVED")
    }

    func testMissingKeyAndAmbiguousMenuEntry() throws {
        try writeTables(["en": english])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        // No key for "begins with" in this synthetic table.
        XCTAssertEqual(code { _ = try loc.names(.qualifierBeginsWith, language: "en") }, "LOCALIZATION_UNRESOLVED")
        // Unit days has candidate values "days" and "days!": two menu entries match one item.
        XCTAssertEqual(code { _ = try loc.resolve(.unitDays, language: "en", among: ["days", "days!", "weeks"]) },
                       "LOCALIZATION_UNRESOLVED")
        XCTAssertEqual(try loc.resolve(.unitDays, language: "en", among: ["days", "weeks"]), "days")
        // Nothing in the menu matches.
        XCTAssertEqual(code { _ = try loc.resolve(.qualifierContains, language: "en", among: ["is"]) }, "LOCALIZATION_UNRESOLVED")
    }

    func testMissingTablesAreUnresolved() {
        XCTAssertEqual(code { _ = try SmartMailboxLocalization(mailAppPath: app.path) }, "LOCALIZATION_UNRESOLVED")
    }

    func testAllSectionTitles() throws {
        try writeTables(["en": english, "en_GB": english, "fr": french])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        XCTAssertEqual(loc.allSectionTitles(), ["Smart Mailboxes", "Boîtes aux lettres intelligentes"])
    }

    // MARK: - editorLanguages (what the editor script is given)

    func testEditorLanguagesCollapseIdenticalLanguagesIntoOneEntry() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "en_GB": "E", "fr": "F"])
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        XCTAssertEqual(languages.count, 2, "en and en_GB name every item identically")
        XCTAssertEqual(Set(languages.map { $0.probes.first ?? [] }), [["E-fieldFrom"], ["F-fieldFrom"]])
    }

    /// A language that names the four probe items can be the one Mail runs in, so it is
    /// offered even when another item has no name, with the count of what it lacks.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testEditorLanguagesKeepAnIncompleteLanguageThatHasTheProbeNames() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "fr": "F", "de": "D"],
                                                omitting: ["fr": [.qualifierEndsWith], "de": [.sectionTitle]])
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        XCTAssertEqual(languages.map { $0.probes.first ?? [] }, [["D-fieldFrom"], ["E-fieldFrom"], ["F-fieldFrom"]])
        XCTAssertEqual(languages.map(\.missing), [1, 0, 1], "de lacks the section title, fr a qualifier")
        let ends = try XCTUnwrap(SmartMailboxUIString.editorItems.firstIndex(of: .qualifierEndsWith))
        XCTAssertEqual(languages[2].items[ends], [], "the item fr does not name has no names")
        XCTAssertEqual(languages[2].items.count, SmartMailboxUIString.editorItems.count)
    }

    /// Without a probe name a language can never be chosen, so it is not offered.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testEditorLanguagesLeaveOutALanguageWithoutAProbeName() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "fr": "F"],
                                                omitting: ["fr": [.fieldSubject]])
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        XCTAssertEqual(languages.map { $0.probes.first ?? [] }, [["E-fieldFrom"]])
    }

    /// A table entry that is present but blank names nothing.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testABlankTableEntryIsNotAName() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "fr": "F", "de": "D"],
                                                extraNames: ["fr": [.qualifierEndsWith: " "], "de": [.fieldSubject: ""]])
        let loc = try SmartMailboxLocalization(mailAppPath: app.path)
        XCTAssertThrowsError(try loc.names(.qualifierEndsWith, language: "fr"))
        let languages = loc.editorLanguages()
        XCTAssertEqual(languages.map { $0.probes.first ?? [] }, [["E-fieldFrom"], ["F-fieldFrom"]], "de has a blank probe name")
        XCTAssertEqual(languages.map(\.missing), [0, 1])
        XCTAssertFalse(languages.contains { $0.items.contains { $0.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } } })
    }

    /// A blank section title is not a title to look for in the sidebar.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testABlankSectionTitleIsNotOffered() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "fr": "F"], extraNames: ["fr": [.sectionTitle: " "]])
        XCTAssertEqual(try SmartMailboxLocalization(mailAppPath: app.path).allSectionTitles(), ["E-sectionTitle"])
    }

    /// Two languages that agree on every name one of them has are still two entries.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testAnIncompleteTwinOfACompleteLanguageIsItsOwnEntry() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "en_XX": "E"],
                                                omitting: ["en_XX": [.unitWeeks]])
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        XCTAssertEqual(languages.map(\.missing), [0, 1])
        XCTAssertEqual(languages[0].probes, languages[1].probes)
    }

    func testEditorLanguageItemsFollowEditorItemsOrder() throws {
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E"],
                                                extraNames: ["en": [.unitDays: "E-days-alt"]])
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        let language = try XCTUnwrap(languages.first)
        XCTAssertEqual(languages.count, 1)
        XCTAssertEqual(language.items.count, SmartMailboxUIString.editorItems.count)
        XCTAssertFalse(SmartMailboxUIString.editorItems.contains(.sectionTitle), "the section title is not a menu entry")
        for (offset, item) in SmartMailboxUIString.editorItems.enumerated() {
            let expected = item == .unitDays ? ["E-days-alt", "E-unitDays"] : ["E-\(item)"]
            XCTAssertEqual(language.items[offset], expected, "\(item)")
            XCTAssertEqual(item.editorIndex, offset + 1, "indices are 1-based positions in editorItems")
        }
        XCTAssertEqual(language.probes, SmartMailboxUIString.languageProbes.map { ["E-\($0)"] })
    }

    /// The installed Mail.app, with the field menu names read live on 2026-11-23 (macOS 27, zh_TW UI).
    func testInstalledMailTraditionalChinese() throws {
        guard FileManager.default.fileExists(atPath: SmartMailboxLocalization.defaultMailAppPath
                                             + "/Contents/Resources/SmartMailboxCriterionView.loctable") else {
            throw XCTSkip("Mail.app is not installed")
        }
        let loc = try SmartMailboxLocalization()
        let menu = ["整份郵件", "寄件人", "任一收件人", "標題", "-", "收件日期", "最近一次檢視的日期", "-", "帳號", "-",
                    "寄件人是以下群組成員", "寄件人為VIP", "-", "郵件已加上旗標", "郵件未加上旗標", "郵件已讀", "郵件未讀",
                    "低重要性", "普通重要性", "高重要性", "-", "郵件包含旗標", "-", "郵件已回覆", "郵件尚未回覆", "-",
                    "郵件存放於信箱", "郵件未存放於信箱", "-", "包含附件", "任何附件名稱", "附件類型"]
        let language = try loc.detectLanguage(fieldMenuNames: menu)
        XCTAssertEqual(try loc.resolve(.fieldFrom, language: language, among: menu), "寄件人")
        XCTAssertEqual(try loc.resolve(.fieldUnflagged, language: language, among: menu), "郵件未加上旗標")
        XCTAssertEqual(try loc.resolve(.fieldHasAttachment, language: language, among: menu), "包含附件")
        let dateQualifiers = ["是今天", "是昨天", "是本週", "是上週", "-", "正好是", "在過去", "不在過去", "介於", "-",
                              "等於", "晚於", "早於", "在日期範圍內"]
        XCTAssertEqual(try loc.resolve(.qualifierInLast, language: language, among: dateQualifiers), "在過去")
        XCTAssertEqual(try loc.resolve(.unitWeeks, language: language, among: ["天", "週", "個月", "年"]), "週")
        XCTAssertEqual(try loc.resolve(.matchAny, language: language, among: ["任一項", "全部"]), "任一項")
        XCTAssertEqual(try loc.string(.sectionTitle, language: language), "智慧型信箱")
        XCTAssertTrue(loc.allSectionTitles().contains("Smart Mailboxes"))
    }
}
