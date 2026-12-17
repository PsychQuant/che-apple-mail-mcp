import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763) tasks 3.3 to 3.5: filling Mail's smart mailbox editor through
/// the Accessibility API, against a synthetic interface. Nothing here reaches Mail.
final class SmartMailboxEditorDriverTests: XCTestCase {
    private typealias S = SmartMailboxUIString
    private typealias Row = SmartMailboxEditorPlan.Row
    private typealias Editor = FakeMailUI.Editor

    private let rows = [
        Row(fieldItem: S.fieldFrom.editorIndex, qualifierItem: S.qualifierEndsWith.editorIndex, text: "a \"b\""),
        Row(fieldItem: S.fieldDateReceived.editorIndex, qualifierItem: S.qualifierInLast.editorIndex, text: "3", unitItem: S.unitWeeks.editorIndex),
        Row(fieldItem: S.fieldUnflagged.editorIndex),
    ]
    private let expected = Editor(name: "測試", match: .matchAny, sent: false, trash: true, rows: [
        .init(items: [.fieldFrom, .qualifierEndsWith], text: "a \"b\""),
        .init(items: [.fieldDateReceived, .qualifierInLast, .unitWeeks], text: "3"),
        .init(items: [.fieldUnflagged], text: nil),
    ])

    private func run(_ mail: FakeMailUI, target: String? = nil, name: String = "測試", rows: [Row]? = nil,
                     timeout: TimeInterval = 90) -> SmartMailboxEditorReport {
        let plan = SmartMailboxEditorPlan(
            name: name, matchItem: S.matchAny.editorIndex, includeSentItem: S.includeSent.editorIndex,
            includeTrashItem: S.includeTrash.editorIndex, includeSent: false, includeTrash: true, rows: rows ?? self.rows,
            languages: SmartMailboxFixtures.languages(["L", "M"]),
            target: target.map { .init(name: $0, sectionTitles: ["L-sectionTitle", "M-sectionTitle"]) })
        return SmartMailboxEditorDriver(app: mail.app, plan: plan, timeout: timeout, now: mail.now, sleep: mail.sleep).run()
    }

    private func assertClean(_ report: SmartMailboxEditorReport, _ mail: FakeMailUI, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(mail.editorOpen, "the editor is left open", file: file, line: line)
        XCTAssertFalse(report.panelLeftOpen, file: file, line: line)
        XCTAssertTrue(report.uiRestored, file: file, line: line)
        XCTAssertTrue(report.selectionRestored, file: file, line: line)
    }

    private func assertRefused(_ report: SmartMailboxEditorReport, _ mail: FakeMailUI, _ code: String, _ detail: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        let text = report.failure.localizedDescription
        XCTAssertTrue(text.hasPrefix(code + ": "), text, file: file, line: line)
        XCTAssertTrue(text.contains(detail), text, file: file, line: line)
        XCTAssertFalse(report.confirmed, file: file, line: line)
        XCTAssertNil(mail.saved, "nothing may be saved", file: file, line: line)
        XCTAssertFalse(mail.log.contains("default"), file: file, line: line)
        assertClean(report, mail, file: file, line: line)
    }

    // MARK: - Create and update

    // spec-example: smart-mailboxes / create outcomes
    func testCreateFillsEverythingAndConfirmsOnce() {
        let mail = FakeMailUI()
        let report = run(mail)
        XCTAssertNil(report.error)
        XCTAssertTrue(report.confirmed)
        XCTAssertEqual(mail.saved, expected)
        XCTAssertEqual(mail.log.filter { $0 == "default" }.count, 1)
        XCTAssertEqual(mail.log.first, "open editor", "a create selects nothing in the sidebar")
        assertClean(report, mail)
    }

    // spec-example: smart-mailboxes / Panel opens as a standalone window
    func testCreateWithNoViewerUsesThePanelWindow() {
        let mail = FakeMailUI(); mail.hasViewer = false
        let report = run(mail)
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.saved, expected)
        XCTAssertFalse(mail.log.contains("new viewer"))
        assertClean(report, mail)
    }

    // spec-example: smart-mailboxes / Existing viewer with one selected row
    // spec-example: smart-mailboxes / rows replaced
    // spec-example: smart-mailboxes / window state after an update
    func testUpdateReplacesTheRowsAndRestoresTheSelection() {
        for existing in [1, 3, 5] {
            let mail = FakeMailUI(); mail.existingRows = existing
            let report = run(mail, target: "Existing")
            XCTAssertTrue(report.confirmed, "\(existing): \(String(describing: report.error))")
            XCTAssertEqual(mail.saved, expected, "\(existing)")
            XCTAssertEqual(mail.selectedLabel, "Inbox")
            XCTAssertFalse(mail.log.contains("collapse"), "a section that was expanded stays expanded")
            XCTAssertTrue(mail.hasViewer, "the viewer that was open stays open")
            XCTAssertFalse(mail.log.contains("close viewer"), "\(mail.log)")
            assertClean(report, mail)
        }
    }

    // spec-example: smart-mailboxes / Collapsed section and no viewer window
    // spec-example: smart-mailboxes / window state after an update
    func testUpdateOpensAndClosesAViewerAndTheSection() {
        let mail = FakeMailUI(); mail.hasViewer = false; mail.sectionExpanded = false
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.saved, expected)
        XCTAssertFalse(mail.hasViewer)
        XCTAssertFalse(mail.sectionExpanded)
        XCTAssertEqual(Array(mail.log.suffix(2)), ["collapse", "close viewer"])
        assertClean(report, mail)
    }

    func testASelectionThatCannotBeRestoredIsReported() {
        let mail = FakeMailUI(); mail.selectedLabel = nil
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed)
        XCTAssertFalse(report.selectionRestored)
    }

    // MARK: - Mail ignoring or delaying things

    // spec-example: smart-mailboxes / create outcomes
    func testIgnoredPressesAreMadeAgain() {
        let mail = FakeMailUI()
        mail.ignoredMenuOpens = 2; mail.ignoredEntryPresses = 2; mail.ignoredAddPresses = 1
        let report = run(mail)
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.saved, expected)
    }

    func testASlowCloseIsWaitedFor() {
        let mail = FakeMailUI(); mail.closeDelay = 15
        let report = run(mail)
        XCTAssertTrue(report.confirmed)
        XCTAssertFalse(mail.log.contains("cancel"))
    }

    func testAnEditorThatStaysOpenAfterTheDefaultButtonIsCancelledAndSaysSo() {
        let mail = FakeMailUI(); mail.ignoredDefaultPress = true
        let report = run(mail)
        XCTAssertFalse(report.confirmed)
        XCTAssertTrue(report.defaultPressed, "whether Mail saved is for the plist to say")
        XCTAssertEqual(mail.log.filter { $0 == "default" }.count, 1, "never pressed twice")
        XCTAssertFalse(report.failure.localizedDescription.contains("No smart mailbox was created or changed"))
        assertClean(report, mail)
    }

    /// A window list that cannot be read is no evidence that the editor closed.
    func testMailFallingSilentIsNotTakenForAClosedEditor() {
        let mail = FakeMailUI(); mail.ignoredDefaultPress = true; mail.silenceAfterDefault = 3
        let report = run(mail)
        XCTAssertFalse(report.confirmed)
        assertClean(report, mail)
    }

    // MARK: - Refusals: cancelled, nothing saved

    // spec-example: smart-mailboxes / Another Mail window is open
    // spec-example: smart-mailboxes / create outcomes
    func testABusyMailIsRefusedBeforeAnythingIsPressed() {
        for target in [nil, "Existing"] as [String?] {
            let mail = FakeMailUI(); mail.otherWindows = ["_NS:41"]
            assertRefused(run(mail, target: target), mail, "MAIL_BUSY", "1 open window(s)")
            XCTAssertEqual(mail.log, [], "\(String(describing: target))")
        }
    }

    func testMailNotAnsweringIsNotTakenForAMailWithoutWindows() {
        let mail = FakeMailUI(); mail.answersWindows = false
        assertRefused(run(mail, target: "Existing"), mail, "UI_NOT_FOUND", "did not answer")
        XCTAssertEqual(mail.log, [])
    }

    // spec-example: smart-mailboxes / Popup reads back a different name
    func testAPopupThatTakesAnotherValueCancels() {
        for item in [S.fieldFrom, .qualifierEndsWith, .unitWeeks, .matchAny] {
            let mail = FakeMailUI(); mail.misdirectedItem = item
            assertRefused(run(mail), mail, "UI_MISMATCH", "read")
            XCTAssertTrue(mail.log.contains("cancel"), "\(item)")
        }
    }

    // spec-example: smart-mailboxes / popup lands on another entry
    func testAThirdValueIsNotChosenAgain() {
        let mail = FakeMailUI(); mail.misdirectedItem = .qualifierEndsWith
        assertRefused(run(mail), mail, "UI_MISMATCH", "reads back \"L-qualifierIsEqualTo\" after \"L-qualifierEndsWith\" was chosen")
        XCTAssertEqual(mail.log.filter { $0 == "choose qualifierEndsWith" }.count, 1, "\(mail.log)")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
    }

    // spec-example: smart-mailboxes / Editor opens on another smart mailbox
    // spec-example: smart-mailboxes / window state after an update
    func testAnEditorOnAnotherSmartMailboxIsCancelledUntouched() {
        let mail = FakeMailUI(); mail.editorOpensOn = "Other"
        assertRefused(run(mail, target: "Existing"), mail, "UI_MISMATCH", "opened on \"Other\"")
    }

    // spec-example: smart-mailboxes / No language matches
    func testAnUnknownInterfaceLanguageCancels() {
        let mail = FakeMailUI(); mail.language = "Z"
        assertRefused(run(mail), mail, "LOCALIZATION_UNRESOLVED", "0 of the 2")
        XCTAssertTrue(mail.log.contains("cancel menu"))
    }

    func testTheTargetHasToBeOneRowInTheSection() {
        for (names, found) in [(["Other"], 0), (["Existing", "Existing"], 2)] {
            let mail = FakeMailUI(); mail.smartMailboxes = names
            assertRefused(run(mail, target: "Existing"), mail, "UI_NOT_FOUND", "(\(found) rows named the target")
            XCTAssertFalse(mail.log.contains("open editor"))
        }
    }

    func testTheDeadlineStillCancelsAndRestores() {
        let mail = FakeMailUI(); mail.sectionExpanded = false
        assertRefused(run(mail, target: "Existing", timeout: 2), mail, "UI_MISMATCH", "not filled within 2 seconds")
        XCTAssertTrue(mail.log.contains("cancel"))
        XCTAssertFalse(mail.sectionExpanded)
        XCTAssertEqual(mail.selectedLabel, "Inbox")
    }
}
