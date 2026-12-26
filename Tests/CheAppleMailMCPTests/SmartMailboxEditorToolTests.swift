import Foundation
import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// add-smart-mailboxes (#763) tasks 3.2, 3.4, 3.5, 3.6: `create_smart_mailbox` and
/// `update_smart_mailbox`, with Mail replaced by a stand-in.
///
/// Nothing here may reach Mail. Every test uses a synthetic `MailData` store, a synthetic
/// Mail.app (loctables only) and a stand-in for `SmartMailboxMailControl` that counts the
/// scripts it is handed. As a backstop, `MailController`'s script seams are replaced by
/// throwing ones for the whole class, and every test asserts that none of them was called.
final class SmartMailboxEditorToolTests: XCTestCase {

    // MARK: - Stand-ins

    private final class Backstop: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func add(_ script: String) { lock.lock(); seen.append(script); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return seen }
    }

    private final class Control: SmartMailboxMailControl, @unchecked Sendable {
        private let lock = NSLock()
        private var _runs: [(plan: SmartMailboxEditorPlan, timeout: TimeInterval)] = []
        private var _beforeConfirm: (@Sendable () -> String?)?
        /// The check the driver runs immediately before the default button, from the last run.
        var beforeConfirm: (@Sendable () -> String?)? { lock.lock(); defer { lock.unlock() }; return _beforeConfirm }
        private var _other = 0
        var trusted = true
        /// What filling the editor answers; it may rewrite the synthetic store first.
        var reply: (SmartMailboxEditorPlan) throws -> SmartMailboxEditorReport = { _ in
            SmartMailboxEditorToolTests.report(.init(code: "UI_NOT_FOUND", detail: "stand-in"), stage: "open the editor", confirmed: false)
        }

        var runs: [(plan: SmartMailboxEditorPlan, timeout: TimeInterval)] { lock.lock(); defer { lock.unlock() }; return _runs }
        var other: Int { lock.lock(); defer { lock.unlock() }; return _other }

        func smartMailboxAccessibilityTrusted() async -> Bool { trusted }
        func fillSmartMailboxEditor(_ plan: SmartMailboxEditorPlan, timeout: TimeInterval,
                                    beforeConfirm: @escaping @Sendable () -> String?) async throws -> SmartMailboxEditorReport {
            lock.withLock { _runs.append((plan, timeout)); _beforeConfirm = beforeConfirm }
            return try reply(plan)
        }
        private func unexpected() -> Error {
            lock.lock(); _other += 1; lock.unlock()
            return MailError.operationFailed("the editor tools ask Mail nothing but to fill the editor")
        }
        func getSpecialMailboxes(accountId: String?, accountName: String?) async throws -> [String: Any] { throw unexpected() }
        func confirmSpecialMailboxPaths(accountId: String, candidates: [SpecialMailboxPathCandidate]) async throws -> SpecialMailboxPathProof {
            throw unexpected()
        }
        func listAccountIdsComplete() async throws -> [String] { throw unexpected() }
    }

    /// A clock that moves only when the read-back sleeps.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = Date(timeIntervalSince1970: 1_800_000_000)
        private var _sleeps: [TimeInterval] = []
        var onSleep: ((Int) -> Void)?
        var sleeps: [TimeInterval] { lock.lock(); defer { lock.unlock() }; return _sleeps }
        func now() -> Date { lock.lock(); defer { lock.unlock() }; return time }
        func sleep(_ interval: TimeInterval) {
            lock.lock(); _sleeps.append(interval); time.addTimeInterval(interval); let count = _sleeps.count; lock.unlock()
            onSleep?(count)
        }
    }

    static func report(_ error: SmartMailboxToolError? = nil, stage: String = "confirm", confirmed: Bool = true,
                       defaultPressed: Bool? = nil, selectionRestored: Bool = true, uiRestored: Bool = true) -> SmartMailboxEditorReport {
        SmartMailboxEditorReport(error: error, stage: stage, confirmed: confirmed, selectionRestored: selectionRestored,
                                 uiRestored: uiRestored, defaultPressed: defaultPressed ?? confirmed)
    }

    // MARK: - Fixtures

    private var root: URL!
    private var mailData: URL!
    private var app: URL!
    private var backstop: Backstop!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("smart763edit-\(UUID().uuidString)")
        mailData = root.appendingPathComponent("MailData", isDirectory: true)
        app = root.appendingPathComponent("Mail.app", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try SmartMailboxFixtures.writeLoctables(app: app, languages: ["en": "E", "en_GB": "E", "fr": "F"])
        let backstop = Backstop()
        self.backstop = backstop
        await MailController.shared.setTestSeams(scriptRunner: { script in
            backstop.add(script)
            throw MailError.operationFailed("SmartMailboxEditorToolTests: no script may reach Mail")
        }, refusal: nil, scriptListRunner: { script in
            backstop.add(script)
            throw MailError.operationFailed("SmartMailboxEditorToolTests: no script may reach Mail")
        }, automationGranted: false)
    }

    override func tearDown() async throws {
        XCTAssertEqual(backstop.all.count, 0, "a script went to MailController instead of the stand-in")
        await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
        try? FileManager.default.removeItem(at: root)
    }

    private func editor(_ control: Control, clock: Clock = Clock(), appPath: String? = nil,
                        gate: SmartMailboxWriteGate = SmartMailboxWriteGate()) -> SmartMailboxEditor {
        SmartMailboxEditor(store: SmartMailboxStore(directory: mailData.path), control: control,
                           mailAppPath: appPath ?? app.path, now: { clock.now() }, sleep: { clock.sleep($0) }, gate: gate)
    }

    private func makeServer(_ control: Control) async throws -> CheAppleMailMCPServer {
        let index = root.appendingPathComponent("Envelope Index").path
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(index, &db) == SQLITE_OK,
              sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS messages (ROWID INTEGER PRIMARY KEY)", nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SmartMailboxEditorToolTests", code: 1)
        }
        return try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: [:], smartMailboxDirectory: mailData.path,
            smartMailboxMailAppPath: app.path, smartMailboxControl: control)
    }

    // Tool input.
    private func text(_ field: String, _ qualifier: String, _ value: String) -> Value {
        .object(["field": .string(field), "qualifier": .string(qualifier), "value": .string(value)])
    }
    private func inLast(_ field: String, _ amount: Value, _ unit: String, qualifier: String = "in_last") -> Value {
        .object(["field": .string(field), "qualifier": .string(qualifier),
                 "value": .object(["amount": amount, "unit": .string(unit)])])
    }
    private let attachment: Value = .object(["field": .string("has_attachment")])
    private func arguments(name: String = "測試-763-a", match: String = "all", criteria: [Value],
                           extra: [String: Value] = [:]) -> [String: Value] {
        var result: [String: Value] = ["name": .string(name), "match": .string(match), "criteria": .array(criteria)]
        for (key, value) in extra { result[key] = value }
        return result
    }

    /// The request used by the read-back tests, as tool input and as the plist Mail would write.
    private var threeCriteria: [Value] {
        [text("from", "contains", "example.test"), inLast("date_received", .int(7), "days"),
         .object(["field": .string("flagged"), "value": .bool(true)])]
    }
    private let threePlistCriteria: [[String: Any]] = [
        ["Header": "from", "Expression": "example.test"],
        ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "7", "DateIsRelative": true, "DateUnitType": 1],
        ["Header": "Flag", "Qualifier": "IsEqualTo", "Expression": "MessageIsFlagged"],
    ]
    private let existing = SmartMailboxFixtures.plistEntry(
        id: "OLD-1", name: "Existing", criteria: [["Header": "subject", "Expression": "old"]])

    private func writeStore(_ entries: [[String: Any]]) throws {
        try SmartMailboxFixtures.writeStore(entries, directory: mailData)
    }

    private func storedIds() throws -> [String] {
        try SmartMailboxStore(directory: mailData.path).list().map(\.mailbox.id)
    }

    private func message(_ body: () async throws -> Any) async -> String {
        do { return "returned: \(try await body())" } catch { return error.localizedDescription }
    }

    private func canonical(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }

    // MARK: - Refused before any script (task 3.2)

    // spec-example: smart-mailboxes / field and qualifier validation
    func testFieldAndQualifierValidationTableThroughTheTool() async throws {
        try writeStore([existing])
        let rows: [(Value, String)] = [
            (text("from", "contains", "example.test"), "accepted"),
            (text("subject", "ends_with", "report"), "accepted"),
            (text("from", "is_greater_than", "x"), "UNSUPPORTED_CRITERION"),
            (text("subject", "contains", ""), "INVALID_DEFINITION"),
            (text("account", "is_equal_to", "iCloud"), "UNSUPPORTED_CRITERION"),
            (inLast("date_received", .int(7), "days"), "accepted"),
            (inLast("date_received", .int(3), "months"), "UNSUPPORTED_CRITERION"),
            (inLast("date_last_viewed", .int(2), "weeks", qualifier: "not_in_last"), "UNSUPPORTED_CRITERION"),
            (inLast("date_received", .int(0), "days"), "INVALID_DEFINITION"),
            (.object(["field": .string("flagged"), "value": .bool(true)]), "accepted"),
            (.object(["field": .string("read_status"), "value": .string("seen")]), "INVALID_DEFINITION"),
            (attachment, "accepted"),
        ]
        for tool in ["create_smart_mailbox", "update_smart_mailbox"] {
            for (criterion, expected) in rows {
                let control = Control()
                let server = try await makeServer(control)
                var input = arguments(criteria: [criterion])
                if tool == "update_smart_mailbox" { input["id"] = .string("OLD-1") }
                let outcome = await message { try await server.executeToolCall(name: tool, arguments: input) }
                if expected == "accepted" {
                    // Past validation: the stand-in's script ran once and answered UI_NOT_FOUND.
                    XCTAssertTrue(outcome.hasPrefix("UI_NOT_FOUND: "), "\(tool) \(criterion): \(outcome)")
                    XCTAssertEqual(control.runs.count, 1, "\(tool) \(criterion)")
                } else {
                    XCTAssertTrue(outcome.hasPrefix(expected + ": criteria[0]: "), "\(tool) \(criterion): \(outcome)")
                    XCTAssertEqual(control.runs.count, 0, "\(tool) \(criterion): Mail was reached")
                }
                XCTAssertEqual(control.other, 0)
            }
        }
        XCTAssertEqual(try storedIds(), ["OLD-1"])
    }

    // spec-example: smart-mailboxes / Unsupported field refused
    // spec-example: smart-mailboxes / Too many criteria
    // spec-example: smart-mailboxes / Control character in a value
    // spec-example: smart-mailboxes / refused definitions
    func testInvalidDefinitionsNeverReachMail() async throws {
        try writeStore([existing])
        let cases: [(String, [String: Value], String, String)] = [
            ("unsupported field", arguments(criteria: [text("account", "is_equal_to", "iCloud")]),
             "UNSUPPORTED_CRITERION: ", "account"),
            ("21 criteria", arguments(criteria: Array(repeating: attachment, count: 21)), "INVALID_DEFINITION: ", "1 to 20"),
            ("no criteria", arguments(criteria: []), "INVALID_DEFINITION: ", "1 to 20"),
            ("newline in a value", arguments(criteria: [attachment, text("subject", "contains", "a\nb")]),
             "INVALID_DEFINITION: criteria[1]: ", "subject"),
            ("tab in the name", arguments(name: "a\tb", criteria: [attachment]), "INVALID_DEFINITION: ", "name"),
            ("blank name", arguments(name: "  ", criteria: [attachment]), "INVALID_DEFINITION: ", "name"),
            ("match", arguments(match: "some", criteria: [attachment]), "INVALID_DEFINITION: ", "match"),
            ("include_sent type", arguments(criteria: [attachment], extra: ["include_sent": .string("yes")]),
             "INVALID_DEFINITION: ", "include_sent"),
            ("unknown argument", arguments(criteria: [attachment], extra: ["include_trashed": .bool(true)]),
             "INVALID_DEFINITION: ", "include_trashed"),
            ("unknown criterion key", arguments(criteria: [.object(["field": .string("has_attachment"), "unit": .string("days")])]),
             "INVALID_DEFINITION: criteria[0]: ", "unit"),
            ("unknown date value key", arguments(criteria: [.object([
                "field": .string("date_received"), "qualifier": .string("in_last"),
                "value": .object(["amount": .int(1), "unit": .string("days"), "relative": .bool(true)])])]),
             "INVALID_DEFINITION: criteria[0]: ", "relative"),
            // JSON numbers and booleans are not interchangeable.
            ("flagged: 1", arguments(criteria: [.object(["field": .string("flagged"), "value": .int(1)])]),
             "INVALID_DEFINITION: criteria[0]: ", "boolean"),
            ("amount: true", arguments(criteria: [inLast("date_received", .bool(true), "days")]),
             "INVALID_DEFINITION: criteria[0]: ", "amount"),
            ("amount: 1.5", arguments(criteria: [inLast("date_received", .double(1.5), "days")]),
             "INVALID_DEFINITION: criteria[0]: ", "amount"),
            ("a criterion that is not an object", arguments(criteria: [attachment, .string("oops")]),
             "INVALID_DEFINITION: ", "criteria[1]"),
            ("create with an id", arguments(criteria: [attachment], extra: ["id": .string("OLD-1")]),
             "INVALID_DEFINITION: ", "update_smart_mailbox"),
        ]
        for (label, input, prefix, needle) in cases {
            let control = Control()
            let outcome = await message { try await self.editor(control).run(update: false, arguments: input) }
            XCTAssertTrue(outcome.hasPrefix(prefix), "\(label): \(outcome)")
            XCTAssertTrue(outcome.contains(needle), "\(label): \(outcome)")
            XCTAssertEqual(control.runs.count, 0, "\(label): Mail was reached")
        }
        XCTAssertEqual(try storedIds(), ["OLD-1"])
    }

    func testLenientInputThatIsAccepted() async throws {
        try writeStore([existing])
        let inputs: [(String, [String: Value])] = [
            ("a whole-number double amount", arguments(criteria: [inLast("date_received", .double(7.0), "days")])),
        ]
        for (label, input) in inputs {
            let control = Control()
            let outcome = await message { try await self.editor(control).run(update: false, arguments: input) }
            XCTAssertTrue(outcome.hasPrefix("UI_NOT_FOUND: "), "\(label): \(outcome)")
            XCTAssertEqual(control.runs.count, 1, label)
        }
    }

    func testAnUnreadableStoreFailsBeforeMail() async throws {
        try FileManager.default.createDirectory(at: mailData, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: mailData.appendingPathComponent("SyncedSmartMailboxes.plist"))
        for update in [false, true] {
            let control = Control()
            var input = arguments(criteria: [attachment])
            if update { input["id"] = .string("OLD-1") }
            let outcome = await message { try await self.editor(control).run(update: update, arguments: input) }
            XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_STORE_UNREADABLE: "), outcome)
            XCTAssertEqual(control.runs.count, 0)
        }
    }

    func testAMissingPlistIsUnreadableForAnUpdateOnly() async throws {
        // No MailData at all. An update has no target; a create starts from an empty store.
        let control = Control()
        var input = arguments(criteria: [attachment])
        input["id"] = .string("OLD-1")
        let update = await message { try await self.editor(control).run(update: true, arguments: input) }
        XCTAssertTrue(update.hasPrefix("SMART_MAILBOX_STORE_UNREADABLE: "), update)
        XCTAssertEqual(control.runs.count, 0)
    }

    func testUpdateTargetChecks() async throws {
        let duplicateA = SmartMailboxFixtures.plistEntry(id: "DUP-A", name: "Twins", criteria: [["Header": "subject", "Expression": "a"]])
        let duplicateB = SmartMailboxFixtures.plistEntry(id: "DUP-B", name: "Twins", criteria: [["Header": "subject", "Expression": "b"]])
        let readOnly = SmartMailboxFixtures.plistEntry(id: "RAW-1", name: "Raw", criteria: [
            ["Header": "from", "Expression": "a"], ["Header": "Priority", "Qualifier": "IsGreaterThan", "Expression": "3"]])
        let nested = SmartMailboxFixtures.plistEntry(id: "NESTED-1", name: "Nested", criteria: [["Header": "subject", "Expression": "n"]])
        // A same-named smart mailbox inside a folder makes its top-level namesake ambiguous: the
        // sidebar check goes by name, and the nested row could stay selected.
        let nestedNamesake = SmartMailboxFixtures.plistEntry(id: "NESTED-2", name: "Twins", criteria: [["Header": "subject", "Expression": "m"]])
        try writeStore([existing, ["MailboxID": "FOLDER", "MailboxName": "Folder", "MailboxChildren": [nested, nestedNamesake]],
                        duplicateA, duplicateB, readOnly])

        func attempt(_ extra: [String: Value]) async -> (String, Int) {
            let control = Control()
            let input = arguments(criteria: [attachment], extra: extra)
            let outcome = await message { try await self.editor(control).run(update: true, arguments: input) }
            return (outcome, control.runs.count)
        }
        var (outcome, runs) = await attempt([:])
        XCTAssertTrue(outcome.hasPrefix("Invalid parameter: id is required"), outcome)
        XCTAssertEqual(runs, 0)
        (outcome, runs) = await attempt(["id": .int(7)])
        XCTAssertTrue(outcome.hasPrefix("Invalid parameter: id is required"), outcome)
        XCTAssertEqual(runs, 0)

        (outcome, runs) = await attempt(["id": .string("NOPE")])
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NOT_FOUND: no smart mailbox has id NOPE"), outcome)
        XCTAssertEqual(runs, 0)

        // spec-example: smart-mailboxes / Duplicate names
        (outcome, runs) = await attempt(["id": .string("DUP-B")])
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NAME_AMBIGUOUS: 3 smart mailboxes are named \"Twins\""), outcome)
        XCTAssertTrue(outcome.contains("Nothing was opened or changed"), outcome)
        XCTAssertEqual(runs, 0)

        // spec-example: smart-mailboxes / Target inside a smart mailbox folder
        (outcome, runs) = await attempt(["id": .string("NESTED-1")])
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NOT_EDITABLE: smart mailbox NESTED-1 is inside a smart mailbox folder"), outcome)
        XCTAssertTrue(outcome.contains("nothing was opened or changed"), outcome)
        XCTAssertEqual(runs, 0)

        // spec-example: smart-mailboxes / Target holds an unsupported criterion
        (outcome, runs) = await attempt(["id": .string("RAW-1")])
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NOT_EDITABLE: smart mailbox RAW-1"), outcome)
        XCTAssertTrue(outcome.contains("editable: false"), outcome)
        XCTAssertEqual(runs, 0)

        // The folder is not a smart mailbox.
        (outcome, runs) = await attempt(["id": .string("FOLDER")])
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NOT_FOUND: "), outcome)
        XCTAssertEqual(runs, 0)

        // The definition is validated before the target is looked up.
        let control = Control()
        let bad = arguments(criteria: [], extra: ["id": .string("NOPE")])
        let first = await message { try await self.editor(control).run(update: true, arguments: bad) }
        XCTAssertTrue(first.hasPrefix("INVALID_DEFINITION: "), first)
    }

    func testAccessibilityIsRequiredBeforeAnythingOpens() async throws {
        try writeStore([existing])
        for update in [false, true] {
            let control = Control()
            control.trusted = false
            var input = arguments(criteria: [attachment])
            if update { input["id"] = .string("OLD-1") }
            // The loctables are missing too: Accessibility is checked first.
            let outcome = await message {
                try await self.editor(control, appPath: self.root.appendingPathComponent("NoMail.app").path)
                    .run(update: update, arguments: input)
            }
            XCTAssertTrue(outcome.hasPrefix("ACCESSIBILITY_REQUIRED: "), outcome)
            XCTAssertTrue(outcome.contains("nothing was opened"), outcome)
            XCTAssertTrue(outcome.contains("check_accessibility"), outcome)
            XCTAssertEqual(control.runs.count, 0)
        }
        // The target checks come before Accessibility.
        let control = Control()
        control.trusted = false
        let input = arguments(criteria: [attachment], extra: ["id": .string("NOPE")])
        let outcome = await message { try await self.editor(control).run(update: true, arguments: input) }
        XCTAssertTrue(outcome.hasPrefix("SMART_MAILBOX_NOT_FOUND: "), outcome)
    }

    func testUnresolvedLocalizationFailsBeforeAnythingOpens() async throws {
        try writeStore([existing])
        let missing = root.appendingPathComponent("NoMail.app")
        let incomplete = root.appendingPathComponent("Incomplete.app")
        try SmartMailboxFixtures.writeLoctables(app: incomplete, languages: ["en": "E"], omitting: ["en": [.qualifierEndsWith]])
        let noSection = root.appendingPathComponent("NoSection.app")
        try SmartMailboxFixtures.writeLoctables(app: noSection, languages: ["en": "E"], omitting: ["en": [.sectionTitle]])
        for (label, path) in [("no tables", missing.path), ("an item is missing", incomplete.path),
                              ("no section title", noSection.path)] {
            for update in [false, true] {
                let control = Control()
                var input = arguments(criteria: [attachment])
                if update { input["id"] = .string("OLD-1") }
                let outcome = await message { try await self.editor(control, appPath: path).run(update: update, arguments: input) }
                XCTAssertTrue(outcome.hasPrefix("LOCALIZATION_UNRESOLVED: "), "\(label): \(outcome)")
                XCTAssertEqual(control.runs.count, 0, label)
            }
        }
    }

    // MARK: - Create: one script, then the read-back (tasks 3.4, 3.6)

    private var createdEntry: [String: Any] {
        SmartMailboxFixtures.plistEntry(id: "NEW-1", name: "測試-763-a", criteria: threePlistCriteria)
    }

    // spec-example: smart-mailboxes / Create with three criteria
    func testCreateVerified() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, self.createdEntry])
            return Self.report()
        }
        let clock = Clock()
        let result = try await editor(control, clock: clock).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(try canonical(result), try canonical(["id": "NEW-1", "name": "測試-763-a", "verified": true]))
        XCTAssertEqual(control.runs.count, 1, "the editor is filled once")
        XCTAssertEqual(control.runs.first?.timeout, 84, "60 + 8 × 3 rows")
        XCTAssertEqual(control.other, 0)
        XCTAssertEqual(clock.sleeps, [], "found on the first read")

        // en and en_GB collapse: two language groups, E and F.
        let languages = try SmartMailboxLocalization(mailAppPath: app.path).editorLanguages()
        XCTAssertEqual(languages.count, 2)
        XCTAssertEqual(control.runs.first?.plan, SmartMailboxEditor.plan(
            for: SmartMailboxDefinition(name: "測試-763-a", match: .all, includeSent: false, includeTrash: false,
                                        criteria: [.text(.from, .contains, "example.test"),
                                                   .inLast(.dateReceived, amount: 7, unit: .days), .flagged(true)]),
            languages: languages, target: nil), "include_sent and include_trash default to false")
    }

    func testCreateWorksWhenMailHasNoPlistYet() async throws {
        // No MailData directory: Mail writes the plist with the first smart mailbox.
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.createdEntry])
            return Self.report()
        }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(try canonical(result), try canonical(["id": "NEW-1", "name": "測試-763-a", "verified": true]))
        XCTAssertEqual(control.runs.count, 1)

        // Still no file after confirming: "not yet written", and in the end pending.
        try FileManager.default.removeItem(at: mailData)
        let silent = Control()
        silent.reply = { _ in Self.report() }
        let pending = try await editor(silent).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(pending["verified"] as? String, "pending")
        XCTAssertEqual(silent.runs.count, 1)
    }

    func testCreateMismatchKeepsTheSmartMailboxAndNamesTheDifference() async throws {
        try writeStore([existing])
        var stored = threePlistCriteria
        stored[1] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "7", "DateIsRelative": true, "DateUnitType": 2]
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, SmartMailboxFixtures.plistEntry(id: "NEW-1", name: "測試-763-a", criteria: stored)])
            return Self.report()
        }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(try canonical(result), try canonical([
            "id": "NEW-1", "name": "測試-763-a", "verified": false,
            "diff": ["criteria[1]: requested date_received in_last 7 days, stored date_received in_last 7 weeks"],
        ] as [String: Any]))
        XCTAssertEqual(control.runs.count, 1, "not filled again: nothing is deleted or reverted")
        XCTAssertEqual(try storedIds(), ["OLD-1", "NEW-1"], "the smart mailbox is kept")
    }

    /// The scenario's own case: the second criterion is stored with another qualifier.
    // spec-example: smart-mailboxes / Stored definition differs
    func testCreateMismatchNamesAStoredQualifierThatDiffers() async throws {
        try writeStore([existing])
        let requested: [Value] = [attachment, .object(["field": .string("subject"), "qualifier": .string("contains"), "value": .string("x")])]
        let stored: [[String: Any]] = [["Header": "ContainsAttachments"], ["Header": "subject", "Qualifier": "BeginsWith", "Expression": "x"]]
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, SmartMailboxFixtures.plistEntry(id: "NEW-1", name: "測試-763-a", criteria: stored)])
            return Self.report()
        }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: requested))
        XCTAssertEqual(result["verified"] as? Bool, false)
        XCTAssertEqual(result["diff"] as? [String], ["criteria[1]: requested subject contains \"x\", stored subject begins_with \"x\""])
        XCTAssertEqual(try storedIds(), ["OLD-1", "NEW-1"], "the smart mailbox is kept")
    }

    // spec-example: smart-mailboxes / Plist not updated within the limit
    func testCreatePendingWhenThePlistDoesNotChange() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in Self.report() }
        let clock = Clock()
        let result = try await editor(control, clock: clock).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(result["verified"] as? String, "pending")
        XCTAssertTrue(result["id"] is NSNull, "id is null while pending")
        XCTAssertEqual(result["name"] as? String, "測試-763-a")
        XCTAssertEqual(Set(result.keys), ["id", "name", "verified", "message"])
        let note = try XCTUnwrap(result["message"] as? String)
        for needle in ["within 5 seconds", "may already exist", "list_smart_mailboxes", "Nothing was deleted or reverted"] {
            XCTAssertTrue(note.contains(needle), "\(needle): \(note)")
        }
        XCTAssertEqual(clock.sleeps, Array(repeating: 0.25, count: 20), "every 0.25 s for 5 s")
        XCTAssertEqual(control.runs.count, 1, "never retried")
        XCTAssertEqual(try storedIds(), ["OLD-1"])
    }

    func testCreateIsFoundWhenMailWritesThePlistLate() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in Self.report() }
        let clock = Clock()
        clock.onSleep = { count in
            if count == 3 { try? self.writeStore([self.existing, self.createdEntry]) }
        }
        let result = try await editor(control, clock: clock).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(result["verified"] as? Bool, true)
        XCTAssertEqual(result["id"] as? String, "NEW-1")
        XCTAssertEqual(clock.sleeps.count, 3)
    }

    func testAnExistingSmartMailboxOfTheSameNameIsNotTakenForTheNewOne() async throws {
        let namesake = SmartMailboxFixtures.plistEntry(id: "OLD-2", name: "測試-763-a", criteria: threePlistCriteria)
        try writeStore([namesake])
        let control = Control()
        control.reply = { _ in Self.report() }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(result["verified"] as? String, "pending", "the id that existed before the write is not the new one")
    }

    func testAnEditorConfirmedBeforeALateErrorIsStillReadBack() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, self.createdEntry])
            return Self.report(.init(code: "UI_MISMATCH", detail: "late"), uiRestored: false)
        }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(try canonical(result),
                       try canonical(["id": "NEW-1", "name": "測試-763-a", "verified": true, "ui_restored": false] as [String: Any]))
        XCTAssertEqual(control.runs.count, 1)
    }

    func testAFailureIsReportedOnceAndNothingIsRetried() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in
            Self.report(.init(code: "UI_MISMATCH", detail: "popup 2 of criterion 1 reads \"x\""), stage: "fill criterion 1", confirmed: false)
        }
        let clock = Clock()
        let outcome = await message {
            try await self.editor(control, clock: clock).run(update: false, arguments: self.arguments(criteria: self.threeCriteria))
        }
        XCTAssertEqual(outcome, "UI_MISMATCH: popup 2 of criterion 1 reads \"x\" (stage: fill criterion 1). "
            + "No smart mailbox was created or changed.")
        XCTAssertEqual(control.runs.count, 1)
        XCTAssertEqual(clock.sleeps, [], "no read-back after an unconfirmed editor")
        XCTAssertEqual(try storedIds(), ["OLD-1"])
    }

    /// The default button was pressed but the editor was not seen to close: the plist decides
    /// (live, 2026-12-17: under heavy load Mail had saved although the editor closed late).
    // spec-example: smart-mailboxes / Editor closes late
    func testAnUnconfirmedPressIsDecidedByThePlist() async throws {
        try writeStore([existing])
        let late = SmartMailboxToolError(code: "UI_MISMATCH", detail: "the editor stayed open after its default button was pressed")
        let saved = Control()
        saved.reply = { _ in
            try self.writeStore([self.existing, self.createdEntry])
            return Self.report(late, confirmed: false, defaultPressed: true)
        }
        let result = try await editor(saved).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(result["verified"] as? Bool, true)

        try writeStore([existing])
        let unsaved = Control()
        unsaved.reply = { _ in Self.report(late, confirmed: false, defaultPressed: true) }
        let outcome = await message {
            try await self.editor(unsaved).run(update: false, arguments: self.arguments(criteria: self.threeCriteria))
        }
        XCTAssertTrue(outcome.hasPrefix("UI_MISMATCH: the editor stayed open"), outcome)
        XCTAssertTrue(outcome.contains("check list_smart_mailboxes before trying again"), outcome)
        XCTAssertEqual(unsaved.runs.count, 1, "never retried")

        // Saved, but not as requested: an error that names the difference, not a normal result.
        try writeStore([existing])
        let differs = Control()
        differs.reply = { _ in
            try self.writeStore([self.existing, SmartMailboxFixtures.plistEntry(
                id: "NEW-1", name: "測試-763-a", criteria: Array(self.threePlistCriteria.prefix(2)))])
            return Self.report(late, confirmed: false, defaultPressed: true)
        }
        let differed = await message {
            try await self.editor(differs).run(update: false, arguments: self.arguments(criteria: self.threeCriteria))
        }
        XCTAssertTrue(differed.hasPrefix("UI_MISMATCH: the editor stayed open"), differed)
        XCTAssertTrue(differed.contains("smart mailbox NEW-1 holds a definition that differs from the request"), differed)
        XCTAssertTrue(differed.contains("criteria count: requested 3, stored 2"), differed)
        XCTAssertTrue(differed.contains("Nothing was deleted or reverted"), differed)
    }

    /// A create that ended without its entry showing blocks the next create of that name, so
    /// the late entry is not taken for the next call's.
    // spec-example: smart-mailboxes / create after an unconfirmed create
    func testACreateAfterAnUnconfirmedCreateOfTheSameNameIsRefused() async throws {
        try writeStore([existing])
        let gate = SmartMailboxWriteGate()
        let input = arguments(criteria: threeCriteria)

        let first = Control()
        first.reply = { _ in Self.report() }                       // confirmed, but Mail has not written yet
        let pending = try await editor(first, gate: gate).run(update: false, arguments: input)
        XCTAssertEqual(pending["verified"] as? String, "pending")

        // The first call's entry lands only while the second call is in the editor.
        let second = Control()
        second.reply = { _ in try self.writeStore([self.existing, self.createdEntry]); return Self.report() }
        let refused = await message { try await self.editor(second, gate: gate).run(update: false, arguments: input) }
        XCTAssertTrue(refused.hasPrefix("SMART_MAILBOX_WRITE_UNCONFIRMED: "), refused)
        XCTAssertTrue(refused.contains("list_smart_mailboxes"), refused)
        XCTAssertEqual(second.runs.count, 0, "the editor is not opened")

        // Another name is not held up.
        let other = Control()
        other.reply = { _ in Self.report(.init(code: "UI_NOT_FOUND", detail: "stand-in"), confirmed: false) }
        var otherInput = input; otherInput["name"] = .string("another")
        _ = await message { try await self.editor(other, gate: gate).run(update: false, arguments: otherInput) }
        XCTAssertEqual(other.runs.count, 1)

        // Once the store shows the earlier call's entry, the name is free again.
        try writeStore([existing, createdEntry])
        let third = Control()
        third.reply = { _ in Self.report(.init(code: "UI_NOT_FOUND", detail: "stand-in"), confirmed: false) }
        _ = await message { try await self.editor(third, gate: gate).run(update: false, arguments: input) }
        XCTAssertEqual(third.runs.count, 1)
    }

    /// The error for an unconfirmed save that differs still says what was left behind.
    // spec-example: smart-mailboxes / unconfirmed save that differs
    func testAnUnconfirmedDifferingSaveStillReportsWhatWasLeftBehind() async throws {
        try writeStore([existing])
        let late = SmartMailboxToolError(code: "UI_MISMATCH", detail: "the editor stayed open after its default button was pressed")
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, SmartMailboxFixtures.plistEntry(
                id: "NEW-1", name: "測試-763-a", criteria: Array(self.threePlistCriteria.prefix(2)))])
            var report = Self.report(late, confirmed: false, defaultPressed: true, selectionRestored: false, uiRestored: false)
            report.panelLeftOpen = true
            return report
        }
        let outcome = await message {
            try await self.editor(control).run(update: false, arguments: self.arguments(criteria: self.threeCriteria))
        }
        XCTAssertTrue(outcome.contains("smart mailbox NEW-1 holds a definition that differs from the request"), outcome)
        XCTAssertTrue(outcome.contains("Mail's smart mailbox editor is still open; cancel it in Mail."), outcome)
        XCTAssertTrue(outcome.contains("selection_restored: false"), outcome)
        XCTAssertTrue(outcome.contains("ui_restored: false"), outcome)
    }

    /// A verified save with the editor left open says so.
    // spec-example: smart-mailboxes / editor left open
    func testAVerifiedSaveReportsAnEditorLeftOpen() async throws {
        try writeStore([existing])
        let late = SmartMailboxToolError(code: "UI_MISMATCH", detail: "the editor stayed open after its default button was pressed")
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.existing, self.createdEntry])
            var report = Self.report(late, confirmed: false, defaultPressed: true)
            report.panelLeftOpen = true
            return report
        }
        let result = try await editor(control).run(update: false, arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(result["verified"] as? Bool, true)
        XCTAssertEqual(result["panel_left_open"] as? Bool, true)
    }

    // MARK: - Refused arguments: explicit null (#763 verify round 1)

    // spec-example: smart-mailboxes / explicit null
    func testAnExplicitNullIsRefusedNotTakenForOmitted() async throws {
        try writeStore([existing])
        let cases: [([String: Value], String)] = [
            (arguments(criteria: [attachment], extra: ["include_trash": .null]), "INVALID_DEFINITION: include_trash"),
            (arguments(criteria: [attachment], extra: ["include_trashed": .null]), "INVALID_DEFINITION: unknown argument \"include_trashed\""),
            (arguments(criteria: [attachment], extra: ["id": .null]), "INVALID_DEFINITION: create_smart_mailbox takes no id"),
            (arguments(criteria: [.object(["field": .string("flagged"), "qualifier": .null, "value": .bool(true)])]),
             "INVALID_DEFINITION: criteria[0]: flagged takes no qualifier"),
            (arguments(criteria: [.object(["field": .string("has_attachment"), "value": .null])]),
             "INVALID_DEFINITION: criteria[0]: has_attachment takes no value"),
        ]
        for (input, expected) in cases {
            let control = Control()
            let outcome = await message { try await self.editor(control).run(update: false, arguments: input) }
            XCTAssertTrue(outcome.hasPrefix(expected), "\(expected): \(outcome)")
            XCTAssertEqual(control.runs.count, 0)
        }
    }

    // MARK: - The target is checked again before the default button (#763 verify round 1)

    func testTheTargetIsCheckedAgainImmediatelyBeforeConfirming() async throws {
        try writeStore([existing])
        let control = Control()
        var verdicts: [String?] = []
        control.reply = { _ in
            let check = try XCTUnwrap(control.beforeConfirm)
            verdicts.append(check())                                    // unchanged
            try self.writeStore([SmartMailboxFixtures.plistEntry(id: "OLD-1", name: "Renamed", criteria: [["Header": "subject", "Expression": "old"]])])
            verdicts.append(check())                                    // renamed by a sync
            try self.writeStore([SmartMailboxFixtures.plistEntry(id: "OLD-1", name: "Existing", criteria: [
                ["Header": "subject", "Expression": "old"], ["Header": "Priority", "Qualifier": "IsGreaterThan", "Expression": "3"]])])
            verdicts.append(check())                                    // gained an unsupported criterion
            try self.writeStore([self.existing, SmartMailboxFixtures.plistEntry(id: "OTHER", name: "Existing", criteria: [])])
            verdicts.append(check())                                    // another one took the name
            try self.writeStore([])
            verdicts.append(check())                                    // gone
            return Self.report(.init(code: "UI_MISMATCH", detail: "stand-in"), stage: "confirm", confirmed: false)
        }
        _ = await message { try await self.editor(control).run(update: true, arguments: self.updateArguments()) }
        XCTAssertEqual(verdicts.count, 5)
        XCTAssertNil(verdicts[0])
        for verdict in verdicts.dropFirst() {
            XCTAssertTrue(verdict?.hasPrefix("smart mailbox OLD-1 ") == true, "\(String(describing: verdict))")
        }
    }

    // MARK: - Concurrent writes (#763 verify round 1)

    /// Two creates with the same name run one after the other, snapshot to read-back, so each
    /// finds its own new smart mailbox.
    // spec-example: smart-mailboxes / concurrent writes
    func testConcurrentCreatesWithTheSameNameAreEachVerified() async throws {
        try writeStore([existing])
        final class Shared: @unchecked Sendable {
            let lock = NSLock(); var entered = 0; var stored: [[String: Any]] = []
        }
        let shared = Shared()
        shared.stored = [existing]
        let control = Control()
        control.reply = { _ in
            shared.lock.lock(); shared.entered += 1; let mine = shared.entered; shared.lock.unlock()
            // Give a second call the chance to start while this one is "in the editor".
            let end = Date().addingTimeInterval(0.5)
            while Date() < end {
                shared.lock.lock(); let both = shared.entered > 1; shared.lock.unlock()
                if both { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            shared.lock.lock()
            shared.stored.append(SmartMailboxFixtures.plistEntry(id: "NEW-\(mine)", name: "測試-763-a", criteria: self.threePlistCriteria))
            let entries = shared.stored
            shared.lock.unlock()
            try self.writeStore(entries)
            return Self.report()
        }
        let gate = SmartMailboxWriteGate()
        // `unsafe`: each of the two calls below uses its own editor.
        nonisolated(unsafe) let first = editor(control, gate: gate), second = editor(control, gate: gate)
        let input = arguments(criteria: threeCriteria)
        async let a = first.run(update: false, arguments: input)
        async let b = second.run(update: false, arguments: input)
        let results = try await [a, b]
        XCTAssertEqual(results.compactMap { $0["verified"] as? Bool }, [true, true], "\(results)")
        XCTAssertEqual(Set(results.compactMap { $0["id"] as? String }), ["NEW-1", "NEW-2"])
    }


    // MARK: - Update (tasks 3.5, 3.6)

    private var updatedEntry: [String: Any] {
        SmartMailboxFixtures.plistEntry(id: "OLD-1", name: "測試-763-a", criteria: threePlistCriteria)
    }

    private func updateArguments() -> [String: Value] {
        arguments(criteria: threeCriteria, extra: ["id": .string("OLD-1")])
    }

    func testUpdateVerifiedAndThePlanSelectsTheCurrentName() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in
            try self.writeStore([self.updatedEntry])
            return Self.report()
        }
        let result = try await editor(control).run(update: true, arguments: updateArguments())
        XCTAssertEqual(try canonical(result), try canonical(["id": "OLD-1", "name": "測試-763-a", "verified": true]))
        XCTAssertEqual(control.runs.count, 1)
        XCTAssertEqual(control.runs.first?.timeout, 84)
        let plan = try XCTUnwrap(control.runs.first?.plan)
        XCTAssertEqual(plan.target?.name, "Existing", "the sidebar row carries the current name")
        XCTAssertEqual(plan.name, "測試-763-a", "the name field gets the new name")
        XCTAssertEqual(plan.target?.sectionTitles, ["E-sectionTitle", "F-sectionTitle"], "every language's section title, sorted")
    }

    // spec-example: smart-mailboxes / Update read before Mail has written
    func testUpdateWaitsOutAPlistMailHasNotWrittenYet() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in Self.report() }
        let clock = Clock()
        clock.onSleep = { count in
            if count == 2 { try? self.writeStore([self.updatedEntry]) }
        }
        let result = try await editor(control, clock: clock).run(update: true, arguments: updateArguments())
        XCTAssertEqual(try canonical(result), try canonical(["id": "OLD-1", "name": "測試-763-a", "verified": true]),
                       "not a diff against the definition stored before the write")
        XCTAssertEqual(clock.sleeps.count, 2)
    }

    func testUpdatePendingWhenTheStoredDefinitionNeverChanges() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in Self.report(selectionRestored: false) }
        let clock = Clock()
        let result = try await editor(control, clock: clock).run(update: true, arguments: updateArguments())
        XCTAssertEqual(result["verified"] as? String, "pending")
        XCTAssertEqual(result["id"] as? String, "OLD-1", "an update knows its target's id even when pending")
        XCTAssertEqual(result["selection_restored"] as? Bool, false)
        XCTAssertEqual(Set(result.keys), ["id", "name", "verified", "message", "selection_restored"])
        let note = try XCTUnwrap(result["message"] as? String)
        for needle in ["the stored definition did not change within 5 seconds", "may already be changed",
                       "list_smart_mailboxes", "Nothing was deleted or reverted"] {
            XCTAssertTrue(note.contains(needle), "\(needle): \(note)")
        }
        XCTAssertEqual(clock.sleeps.count, 20)
        XCTAssertEqual(control.runs.count, 1)
    }

    func testUpdateToTheStoredDefinitionIsVerifiedAtOnce() async throws {
        try writeStore([updatedEntry])
        let control = Control()
        control.reply = { _ in Self.report() }
        let clock = Clock()
        let result = try await editor(control, clock: clock).run(update: true, arguments: updateArguments())
        XCTAssertEqual(result["verified"] as? Bool, true)
        XCTAssertEqual(clock.sleeps, [])
    }

    func testUpdateMismatchReportsTheStoredDefinition() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in
            // Mail stored something that is neither the old definition nor the request.
            try self.writeStore([SmartMailboxFixtures.plistEntry(id: "OLD-1", name: "測試-763-a", all: false,
                                                                 includeTrash: true, criteria: Array(self.threePlistCriteria.prefix(2)))])
            return Self.report(selectionRestored: false, uiRestored: false)
        }
        let result = try await editor(control).run(update: true, arguments: updateArguments())
        XCTAssertEqual(try canonical(result), try canonical([
            "id": "OLD-1", "name": "測試-763-a", "verified": false,
            "diff": ["match: requested all, stored any", "include_trash: requested false, stored true",
                     "criteria count: requested 3, stored 2", "criteria[2]: requested flagged true, stored (none)"],
            "selection_restored": false, "ui_restored": false,
        ] as [String: Any]))
        XCTAssertEqual(control.runs.count, 1)
        XCTAssertEqual(try storedIds(), ["OLD-1"], "nothing is reverted")
    }

    func testLocateUpdated() throws {
        let store = SmartMailboxStore(directory: mailData.path)
        try writeStore([existing])
        let before = try XCTUnwrap(store.list().first?.mailbox)
        let same = try XCTUnwrap(before.definition)
        var other = same
        other.name = "Renamed"
        XCTAssertNil(SmartMailboxEditor.locateUpdated(before: before, requested: other, in: try store.list()),
                     "unchanged and not what was asked for: not yet")
        XCTAssertEqual(SmartMailboxEditor.locateUpdated(before: before, requested: same, in: try store.list())?.mailbox.id, "OLD-1",
                       "unchanged and already what was asked for")
        XCTAssertNil(SmartMailboxEditor.locateUpdated(before: before, requested: other, in: []), "the id is gone")
        try writeStore([SmartMailboxFixtures.plistEntry(id: "OLD-1", name: "Else", criteria: [["Header": "subject", "Expression": "old"]])])
        XCTAssertEqual(SmartMailboxEditor.locateUpdated(before: before, requested: other, in: try store.list())?.mailbox.name, "Else",
                       "changed: compared with the request, whatever it now holds")
    }

    // MARK: - Through the server

    func testTheToolsAreDispatchedAndReturnTheDocumentedJSON() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { plan in
            if plan.target != nil {
                try self.writeStore([self.updatedEntry])
            } else {
                try self.writeStore([self.existing, self.createdEntry])
            }
            return Self.report()
        }
        let server = try await makeServer(control)
        let created = try await server.executeToolCall(name: "create_smart_mailbox", arguments: arguments(criteria: threeCriteria))
        XCTAssertEqual(try canonical(try JSONSerialization.jsonObject(with: Data(created.utf8))),
                       try canonical(["id": "NEW-1", "name": "測試-763-a", "verified": true]))
        let updated = try await server.executeToolCall(name: "update_smart_mailbox", arguments: updateArguments())
        XCTAssertEqual(try canonical(try JSONSerialization.jsonObject(with: Data(updated.utf8))),
                       try canonical(["id": "OLD-1", "name": "測試-763-a", "verified": true]))
        XCTAssertEqual(control.runs.count, 2, "the editor is filled once per call")
        XCTAssertEqual(control.other, 0)
    }

    func testPendingSerializesIdAsNull() async throws {
        try writeStore([existing])
        let control = Control()
        control.reply = { _ in Self.report() }
        let result = SmartMailboxEditor.result(
            .pending, definition: SmartMailboxDefinition(name: "N", match: .all, includeSent: false, includeTrash: false, criteria: [.hasAttachment]),
            report: Self.report(), update: false)
        let json = try canonical(result)
        XCTAssertTrue(json.contains("\"id\":null"), json)
        XCTAssertTrue(json.contains("\"verified\":\"pending\""), json)
    }

    // spec-example: smart-mailboxes / Tier lookup
    // spec-example: smart-mailboxes / tiers
    func testRegistrationTiersAndDescriptions() throws {
        let tools = CheAppleMailMCPServer.defineTools()
        for name in ["create_smart_mailbox", "update_smart_mailbox"] {
            let tool = try XCTUnwrap(tools.first { $0.name == name }, name)
            XCTAssertEqual(ToolAccess.of(name), .change, name)
            XCTAssertEqual(tool.annotations.readOnlyHint, false, name)
            XCTAssertEqual(tool.annotations.destructiveHint, true, name)
            let description = tool.description ?? ""
            for needle in ["through Accessibility", "stays in the background", "about 4 to 17 seconds",
                           "check_accessibility", "never written directly",
                           "closed list of nine", "from, any_recipient, subject, entire_message",
                           "contains | does_not_contain | begins_with | ends_with | is_equal_to",
                           "date_received, date_last_viewed", "in_last", "amount: 1-9999", "flagged", "read_status",
                           "has_attachment", "UNSUPPORTED_CRITERION", "INVALID_DEFINITION", "UI_MISMATCH", "UI_NOT_FOUND",
                           "LOCALIZATION_UNRESOLVED", "MAIL_BUSY", "ACCESSIBILITY_REQUIRED",
                           "verified true", "verified false", "verified \"pending\"", "list_smart_mailboxes",
                           "nothing is deleted or reverted", "iCloud", "macOS 27 / Mail V10 only", "There is no delete tool"] {
                XCTAssertTrue(description.contains(needle), "\(name) lacks \(needle): \(description)")
            }
            guard case .object(let schema) = tool.inputSchema, case .object(let properties)? = schema["properties"],
                  case .object(let criteria)? = properties["criteria"] else {
                XCTFail("\(name): the input schema is not an object with properties")
                continue
            }
            let expected: Set<String> = name == "update_smart_mailbox"
                ? ["id", "name", "match", "include_sent", "include_trash", "criteria"]
                : ["name", "match", "include_sent", "include_trash", "criteria"]
            XCTAssertEqual(Set(properties.keys), expected, name)
            XCTAssertEqual(criteria["maxItems"], .int(20), name)
            XCTAssertEqual(criteria["minItems"], .int(1), name)
        }
        let update = try XCTUnwrap(tools.first { $0.name == "update_smart_mailbox" }?.description)
        for needle in ["whole definition is replaced", "SMART_MAILBOX_NOT_FOUND", "SMART_MAILBOX_NAME_AMBIGUOUS",
                       "SMART_MAILBOX_NOT_EDITABLE", "selection_restored:false", "ui_restored:false"] {
            XCTAssertTrue(update.contains(needle), "update lacks \(needle)")
        }
        XCTAssertEqual(ToolAccess.of("list_smart_mailboxes"), .readLocal)
        XCTAssertEqual(ToolAccess.of("list_smart_mailbox_messages"), .readMail)
    }

    /// A criterion as `list_smart_mailboxes` returns it is accepted by the write tools unchanged.
    // spec-example: smart-mailboxes / listed criterion passed back
    func testAListedCriterionIsAcceptedUnchanged() throws {
        func value(_ any: Any) -> Value {
            switch any {
            case let flag as Bool: return .bool(flag)
            case let number as Int: return .int(number)
            case let text as String: return .string(text)
            case let object as [String: Any]: return .object(object.mapValues(value))
            case let list as [Any]: return .array(list.map(value))
            default: return .null
            }
        }
        let inputs: [[String: Any]] = [
            ["field": "from", "qualifier": "contains", "value": "alice"],
            ["field": "date_received", "qualifier": "in_last", "value": ["amount": 2, "unit": "weeks"]],
            ["field": "flagged", "value": true],
            ["field": "read_status", "value": "unread"],
            ["field": "has_attachment"],
        ]
        let criteria = try inputs.map { try SmartMailboxCriterion.parse($0) }
        let listed = criteria.map { SmartMailboxJSON.criterion(.editable($0)) }
        XCTAssertEqual(listed.map { $0["editable"] as? Bool }, Array(repeating: true, count: 5))
        XCTAssertEqual(listed.map { Set($0.keys) }, [["field", "qualifier", "value", "editable"], ["field", "qualifier", "value", "editable"],
                                                      ["field", "value", "editable"], ["field", "value", "editable"], ["field", "editable"]])
        let definition = try SmartMailboxEditorArguments.definition(from: [
            "name": .string("n"), "match": .string("all"), "criteria": .array(listed.map(value))])
        XCTAssertEqual(definition.criteria, criteria)

        // A criterion the listing marked as not editable is refused, by that key.
        XCTAssertThrowsError(try SmartMailboxEditorArguments.definition(from: [
            "name": .string("n"), "match": .string("all"),
            "criteria": .array([.object(["field": .string("from"), "qualifier": .string("contains"), "value": .string("a"), "editable": .bool(false)])])])) {
            XCTAssertTrue($0.localizedDescription.contains("\"editable\" can only be true"), $0.localizedDescription)
        }
    }
}
