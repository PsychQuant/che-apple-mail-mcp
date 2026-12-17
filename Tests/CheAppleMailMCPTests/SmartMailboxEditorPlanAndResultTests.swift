import Foundation
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// add-smart-mailboxes (#763): the pure pieces of `create_smart_mailbox` and
/// `update_smart_mailbox`: criteria → editor rows, the deadline, and how a failed run
/// is reported. Nothing here reaches Mail.
final class SmartMailboxEditorPlanAndResultTests: XCTestCase {

    // MARK: - Plan (pure)

    func testEveryCriterionKindMapsToItsEditorRow() {
        typealias Row = SmartMailboxEditorPlan.Row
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
        let target = SmartMailboxEditorPlan.Target(name: "Old", sectionTitles: ["A", "B"])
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

    // MARK: - Report (pure)

    private func failure(_ error: Error, stage: String = "fill criterion 2", defaultPressed: Bool = false, panelLeftOpen: Bool = false,
                         selectionRestored: Bool = true, uiRestored: Bool = true) -> Error {
        SmartMailboxEditorReport(error: error, stage: stage, panelLeftOpen: panelLeftOpen, selectionRestored: selectionRestored,
                                 uiRestored: uiRestored, defaultPressed: defaultPressed).failure
    }

    func testAFailureKeepsItsCodeAndNamesTheStage() {
        let error = failure(SmartMailboxToolError(code: "UI_NOT_FOUND", detail: "x"))
        XCTAssertEqual((error as? SmartMailboxToolError)?.code, "UI_NOT_FOUND")
        XCTAssertEqual(error.localizedDescription, "UI_NOT_FOUND: x (stage: fill criterion 2). No smart mailbox was created or changed.")
        XCTAssertTrue(failure(SmartMailboxLocalizationError(detail: "y")).localizedDescription.hasPrefix(
            "LOCALIZATION_UNRESOLVED: y (stage: fill criterion 2)."))
    }

    func testWhatIsLeftBehindIsStatedPlainly() {
        let x = SmartMailboxToolError(code: "UI_MISMATCH", detail: "x")
        let open = failure(x, panelLeftOpen: true).localizedDescription
        XCTAssertTrue(open.contains("Mail's smart mailbox editor is still open; cancel it in Mail."), open)
        XCTAssertFalse(open.contains("No smart mailbox was created or changed"), "not claimed while the editor is open: \(open)")

        let pressed = failure(x, stage: "confirm", defaultPressed: true).localizedDescription
        XCTAssertTrue(pressed.contains("default button had been pressed"), pressed)
        XCTAssertTrue(pressed.contains("list_smart_mailboxes"), pressed)
        XCTAssertFalse(pressed.contains("No smart mailbox was created or changed"), pressed)

        let restore = failure(x, selectionRestored: false, uiRestored: false).localizedDescription
        for needle in ["selection_restored: false", "ui_restored: false", "No smart mailbox was created or changed."] {
            XCTAssertTrue(restore.contains(needle), restore)
        }
        let clean = failure(x).localizedDescription
        for absent in ["selection_restored", "ui_restored", "still open", "default button"] {
            XCTAssertFalse(clean.contains(absent), "\(absent): \(clean)")
        }
    }
}
