import Foundation
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// add-smart-mailboxes (#763): the pure pieces of `create_smart_mailbox` and
/// `update_smart_mailbox`: criteria → editor rows, the script deadline, and the strict
/// parser of what the editor script reports. Nothing here runs a script.
final class SmartMailboxEditorPlanAndResultTests: XCTestCase {

    // MARK: - Plan (pure)

    func testEveryCriterionKindMapsToItsEditorRow() {
        typealias Row = SmartMailboxScriptBuilder.EditorPlan.Row
        typealias S = SmartMailboxUIString
        let cases: [(SmartMailboxCriterion, Row)] = [
            (.text(.from, .contains, "a"), Row(fieldItem: S.fieldFrom.editorIndex, qualifierItem: S.qualifierContains.editorIndex, text: "a")),
            (.text(.anyRecipient, .doesNotContain, "b"),
             Row(fieldItem: S.fieldAnyRecipient.editorIndex, qualifierItem: S.qualifierDoesNotContain.editorIndex, text: "b")),
            (.text(.subject, .beginsWith, "c"),
             Row(fieldItem: S.fieldSubject.editorIndex, qualifierItem: S.qualifierBeginsWith.editorIndex, text: "c")),
            (.text(.entireMessage, .endsWith, "d"),
             Row(fieldItem: S.fieldEntireMessage.editorIndex, qualifierItem: S.qualifierEndsWith.editorIndex, text: "d")),
            (.text(.subject, .isEqualTo, "e"),
             Row(fieldItem: S.fieldSubject.editorIndex, qualifierItem: S.qualifierIsEqualTo.editorIndex, text: "e")),
            (.inLast(.dateReceived, amount: 7, unit: .days),
             Row(fieldItem: S.fieldDateReceived.editorIndex, qualifierItem: S.qualifierInLast.editorIndex, text: "7",
                 unitItem: S.unitDays.editorIndex)),
            (.inLast(.dateLastViewed, amount: 9999, unit: .weeks),
             Row(fieldItem: S.fieldDateLastViewed.editorIndex, qualifierItem: S.qualifierInLast.editorIndex, text: "9999",
                 unitItem: S.unitWeeks.editorIndex)),
            (.flagged(true), Row(fieldItem: S.fieldFlagged.editorIndex)),
            (.flagged(false), Row(fieldItem: S.fieldUnflagged.editorIndex)),
            (.readStatus(read: true), Row(fieldItem: S.fieldRead.editorIndex)),
            (.readStatus(read: false), Row(fieldItem: S.fieldUnread.editorIndex)),
            (.hasAttachment, Row(fieldItem: S.fieldHasAttachment.editorIndex)),
        ]
        for (criterion, expected) in cases {
            XCTAssertEqual(SmartMailboxEditor.row(for: criterion), expected, "\(criterion)")
            XCTAssertGreaterThan(expected.fieldItem, 0)
        }
        // Rows without a comparison, text or unit say so with 0 / nil.
        XCTAssertEqual(SmartMailboxEditor.row(for: .hasAttachment).qualifierItem, 0)
        XCTAssertNil(SmartMailboxEditor.row(for: .flagged(true)).text)
        XCTAssertEqual(SmartMailboxEditor.row(for: .text(.from, .contains, "a")).unitItem, 0)
    }

    func testThePlanCarriesTheDefinitionLanguagesAndTarget() {
        let languages = SmartMailboxFixtures.languages(["L"])
        let definition = SmartMailboxDefinition(name: "N", match: .any, includeSent: true, includeTrash: false,
                                                criteria: [.hasAttachment, .flagged(false)])
        let create = SmartMailboxEditor.plan(for: definition, languages: languages, target: nil)
        XCTAssertEqual(create.name, "N")
        XCTAssertEqual(create.matchItem, SmartMailboxUIString.matchAny.editorIndex)
        XCTAssertEqual(create.includeSentItem, SmartMailboxUIString.includeSent.editorIndex)
        XCTAssertEqual(create.includeTrashItem, SmartMailboxUIString.includeTrash.editorIndex)
        XCTAssertTrue(create.includeSent)
        XCTAssertFalse(create.includeTrash)
        XCTAssertEqual(create.rows.map(\.fieldItem), [SmartMailboxUIString.fieldHasAttachment.editorIndex,
                                                      SmartMailboxUIString.fieldUnflagged.editorIndex])
        XCTAssertEqual(create.languages, languages)
        XCTAssertNil(create.target)

        var all = definition
        all.match = .all
        let target = SmartMailboxScriptBuilder.EditorPlan.Target(name: "Old", sectionTitles: ["A", "B"])
        let update = SmartMailboxEditor.plan(for: all, languages: languages, target: target)
        XCTAssertEqual(update.matchItem, SmartMailboxUIString.matchAll.editorIndex)
        XCTAssertEqual(update.target, target)
    }

    func testTheTimeoutGrowsWithTheRowCount() {
        XCTAssertEqual(SmartMailboxEditor.timeout(rows: 1), 68)
        XCTAssertEqual(SmartMailboxEditor.timeout(rows: 3), 84)
        XCTAssertEqual(SmartMailboxEditor.timeout(rows: 20), 220)
        XCTAssertEqual(SmartMailboxEditor.timeout(rows: 40), 240, "capped")
    }

    // MARK: - Script result (pure)

    func testAConfirmedResultParses() throws {
        let ok = try SmartMailboxEditorScriptResult.parse(SmartMailboxEditorToolTests.scriptReply() + "\n")
        XCTAssertEqual(ok, SmartMailboxEditorScriptResult(failed: false, message: "", errorNumber: 0, stage: "confirm",
                                                          confirmed: true, panelLeftOpen: false, selectionRestored: true,
                                                          uiRestored: true))
        let late = try SmartMailboxEditorScriptResult.parse(
            SmartMailboxEditorToolTests.scriptReply(status: "error", message: "x", number: -1728, confirmed: true, uiRestored: false))
        XCTAssertTrue(late.failed)
        XCTAssertTrue(late.confirmed)
        XCTAssertFalse(late.uiRestored)
        XCTAssertEqual(try SmartMailboxEditorScriptResult.parse(SmartMailboxEditorToolTests.scriptReply(panelRetries: 2)).panelRetries, 2)
    }

    func testMalformedOutputIsAnUnknownOutcome() {
        let good = SmartMailboxEditorToolTests.scriptReply()
        let malformed: [(String, String)] = [
            ("empty", ""),
            ("not JSON", "missing value"),
            ("an array", "[\(good)]"),
            ("a missing key", good.replacingOccurrences(of: "\"stage\":\"confirm\",", with: "")),
            ("an extra key", good.replacingOccurrences(of: "{", with: "{\"title\":\"x\",")),
            ("a duplicated key", good.replacingOccurrences(of: "{", with: "{\"confirmed\":false,")),
            ("version 2", good.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")),
            ("a boolean as a number", good.replacingOccurrences(of: "\"confirmed\":true", with: "\"confirmed\":1")),
            ("a number as a boolean", good.replacingOccurrences(of: "\"error_number\":0", with: "\"error_number\":false")),
            ("a number as a string", good.replacingOccurrences(of: "\"error_number\":0", with: "\"error_number\":\"0\"")),
            ("an unknown status", good.replacingOccurrences(of: "\"status\":\"ok\"", with: "\"status\":\"done\"")),
            ("ok without confirmed", SmartMailboxEditorToolTests.scriptReply(confirmed: false)),
        ]
        for (label, raw) in malformed {
            XCTAssertThrowsError(try SmartMailboxEditorScriptResult.parse(raw), label) { error in
                let text = error.localizedDescription
                XCTAssertTrue(text.hasPrefix("The smart mailbox editor script returned malformed output ("), "\(label): \(text)")
                XCTAssertTrue(text.contains("Whether the smart mailbox was created or changed is unknown: check list_smart_mailboxes"),
                              "\(label): \(text)")
                XCTAssertTrue(text.contains("Not retrying"), "\(label): \(text)")
            }
        }
    }

    private func failure(message: String, number: Int = -2700, stage: String = "fill criterion 2", panelLeftOpen: Bool = false,
                         selectionRestored: Bool = true, uiRestored: Bool = true) throws -> Error {
        try SmartMailboxEditorScriptResult.parse(SmartMailboxEditorToolTests.scriptReply(
            status: "error", message: message, number: number, stage: stage, confirmed: false,
            panelLeftOpen: panelLeftOpen, selectionRestored: selectionRestored, uiRestored: uiRestored)).failure
    }

    func testScriptErrorsMapToTheirCodes() throws {
        for code in ["UI_NOT_FOUND", "UI_MISMATCH", "MAIL_NOT_FRONTMOST", "MAIL_BUSY"] {
            let error = try failure(message: "\(code): what the script saw")
            XCTAssertEqual((error as? SmartMailboxToolError)?.code, code)
            XCTAssertEqual(error.localizedDescription,
                           "\(code): what the script saw (stage: fill criterion 2). No smart mailbox was created or changed.")
        }
        let localization = try failure(message: "LOCALIZATION_UNRESOLVED: the field menu matches 0 of the 2 interface languages")
        XCTAssertTrue(localization is SmartMailboxLocalizationError)
        XCTAssertTrue(localization.localizedDescription.hasPrefix(
            "LOCALIZATION_UNRESOLVED: the field menu matches 0 of the 2 interface languages (stage: fill criterion 2)."))

        // A code must lead the message; one mentioned later is not a code.
        let mention = try failure(message: "something about UI_MISMATCH: later")
        XCTAssertNil(mention as? SmartMailboxToolError)
    }

    func testAccessibilityAndAutomationDenials() throws {
        let accessibility = try failure(message: "System Events got an error: osascript is not allowed assistive access.",
                                        number: -25211, stage: "bring Mail to the front")
        XCTAssertEqual((accessibility as? SmartMailboxToolError)?.code, "ACCESSIBILITY_REQUIRED")
        XCTAssertTrue(accessibility.localizedDescription.contains("check_accessibility"))
        XCTAssertTrue(accessibility.localizedDescription.contains("-25211"))

        // -1719 is AppleScript's invalid index, raised for any missing element: not a denial.
        let invalidIndex = try failure(message: "Can’t get window 3.", number: -1719)
        XCTAssertNil(invalidIndex as? SmartMailboxToolError)

        let automation = try failure(message: "Not authorized to send Apple events to System Events.", number: -1743,
                                     stage: "bring Mail to the front")
        guard case MailError.scriptFailed(_, let code)? = automation as? MailError else {
            return XCTFail("expected scriptFailed, got \(automation)")
        }
        XCTAssertEqual(code, -1743)
        XCTAssertTrue(automation.localizedDescription.contains("smart mailbox editor script failed"))
        XCTAssertTrue(automation.localizedDescription.contains(AutomationHelp.guidance), "the -1743 guidance is kept")
    }

    func testWhatTheScriptLeftBehindIsStatedPlainly() throws {
        let open = try failure(message: "UI_MISMATCH: x", panelLeftOpen: true).localizedDescription
        XCTAssertTrue(open.contains("Mail's smart mailbox editor is still open; cancel it in Mail."), open)
        XCTAssertFalse(open.contains("No smart mailbox was created or changed"), "not claimed while the editor is open: \(open)")

        let afterPress = try failure(message: "UI_MISMATCH: the editor stayed open after its default button was pressed",
                                     stage: SmartMailboxEditorScriptResult.confirmStage).localizedDescription
        XCTAssertTrue(afterPress.contains("default button may have been pressed"), afterPress)
        XCTAssertTrue(afterPress.contains("list_smart_mailboxes"), afterPress)
        XCTAssertFalse(afterPress.contains("No smart mailbox was created or changed"), afterPress)

        let restore = try failure(message: "UI_NOT_FOUND: the smart mailbox row", stage: "select the smart mailbox in the sidebar",
                                  selectionRestored: false, uiRestored: false).localizedDescription
        XCTAssertTrue(restore.contains("selection_restored: false"), restore)
        XCTAssertTrue(restore.contains("ui_restored: false"), restore)
        XCTAssertTrue(restore.contains("No smart mailbox was created or changed."), restore)

        let clean = try failure(message: "UI_NOT_FOUND: x").localizedDescription
        for absent in ["selection_restored", "ui_restored", "still open", "default button"] {
            XCTAssertFalse(clean.contains(absent), "\(absent): \(clean)")
        }
    }
}
