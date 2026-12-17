import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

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
                     timeout: TimeInterval = 90, languages: [SmartMailboxEditorPlan.Language]? = nil,
                     beforeConfirm: @escaping () -> String? = { nil }) -> SmartMailboxEditorReport {
        let plan = SmartMailboxEditorPlan(
            name: name, matchItem: S.matchAny.editorIndex, includeSentItem: S.includeSent.editorIndex,
            includeTrashItem: S.includeTrash.editorIndex, includeSent: false, includeTrash: true, rows: rows ?? self.rows,
            languages: languages ?? SmartMailboxFixtures.languages(["L", "M"]),
            target: target.map { .init(name: $0, sectionTitles: ["L-sectionTitle", "M-sectionTitle"]) })
        return SmartMailboxEditorDriver(app: mail.app, plan: plan, timeout: timeout, now: mail.now, sleep: mail.sleep,
                                        beforeConfirm: beforeConfirm).run()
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

    // MARK: - Identity of the windows this run uses (#763 verify round 1)

    /// Cleanup closes only the viewer this run opened, not one the user opened meanwhile.
    // spec-example: smart-mailboxes / window identity
    func testAViewerTheUserOpensDuringTheRunIsLeftOpen() {
        let mail = FakeMailUI(); mail.hasViewer = false
        mail.schedule(2) { mail.openUserViewer() }
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertTrue(mail.log.contains("close viewer"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("close user viewer"), "\(mail.log)")
        XCTAssertTrue(mail.userViewerOpen)
        assertClean(report, mail)
    }

    /// An editor that is replaced by another before the default button is never confirmed:
    /// its replacement's contents were not read by this run.
    // spec-example: smart-mailboxes / window identity
    func testAReplacedEditorIsNotConfirmed() {
        let mail = FakeMailUI(); mail.replacePanelWhenSentToggles = true
        let report = run(mail, target: "Existing")
        XCTAssertTrue(mail.log.contains("replace editor"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertNil(mail.saved)
        XCTAssertFalse(report.confirmed)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
    }

    // MARK: - Unreadable is not empty

    /// Children that cannot be read are not taken for "no sheet": nothing is pressed.
    // spec-example: smart-mailboxes / unreadable window contents
    func testAnUnreadableViewerIsNotTakenForOneWithoutASheet() {
        let mail = FakeMailUI(); mail.viewerChildrenReadable = false
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("did not answer"), report.failure.localizedDescription)
        XCTAssertEqual(mail.log, [])
    }

    /// After the default button, a viewer whose children cannot be read does not prove the
    /// editor closed; an editor that ignored the press is then cancelled.
    // spec-example: smart-mailboxes / unreadable window contents
    func testAnUnreadableViewerAfterTheDefaultButtonIsNotTakenForAClosedEditor() {
        let mail = FakeMailUI(); mail.ignoredDefaultPress = true; mail.viewerChildrenUnreadableAfterDefault = 10
        let report = run(mail, target: "Existing")
        XCTAssertFalse(report.confirmed)
        XCTAssertTrue(report.defaultPressed)
        XCTAssertTrue(report.failure.localizedDescription.contains("stayed open"), report.failure.localizedDescription)
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
        XCTAssertFalse(mail.editorOpen)
    }

    /// The target is renamed in the store while the editor is open: the check made immediately
    /// before the default button reads the store, sees it, and the editor is cancelled.
    // spec-example: smart-mailboxes / target changed before confirming
    func testATargetRenamedInTheStoreCancelsBeforeTheDefaultButton() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smart763drv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String) throws {
            let entry = SmartMailboxFixtures.plistEntry(id: "OLD-1", name: name, criteria: [["Header": "subject", "Expression": "old"]])
            try PropertyListSerialization.data(fromPropertyList: [entry], format: .binary, options: 0)
                .write(to: dir.appendingPathComponent("SyncedSmartMailboxes.plist"))
        }
        try write("Existing")
        let store = SmartMailboxStore(directory: dir.path)
        let snapshot = try XCTUnwrap(try store.list().first).mailbox

        // Unchanged store: the default button is pressed.
        let calm = FakeMailUI()
        let pressed = run(calm, target: "Existing", beforeConfirm: { SmartMailboxEditor.targetChange(snapshot, in: try? store.list()) })
        XCTAssertTrue(pressed.confirmed, "\(String(describing: pressed.error))")
        XCTAssertTrue(calm.log.contains("default"))

        // A sync renames the target while the editor is open.
        let mail = FakeMailUI()
        let report = run(mail, target: "Existing", beforeConfirm: {
            try? write("Renamed")
            return SmartMailboxEditor.targetChange(snapshot, in: try? store.list())
        })
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_MISMATCH: smart mailbox OLD-1 changed in Mail's store"),
                      report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertNil(mail.saved)
        assertClean(report, mail)
    }

    /// The store check runs past the time limit: that is what is reported, whatever comes after.
    // spec-example: smart-mailboxes / deadline before confirming
    func testAStoreCheckThatRunsPastTheLimitIsReportedAsTheLimit() {
        let mail = FakeMailUI()
        let report = run(mail, target: "Existing", beforeConfirm: { mail.sleep(200); mail.closeEditorNow(); return nil })
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertTrue(report.failure.localizedDescription.contains("within 90 seconds"), report.failure.localizedDescription)
    }

    // MARK: - Deadline and text fields

    /// The deadline is checked again immediately before the default button.
    // spec-example: smart-mailboxes / deadline before confirming
    func testTheDefaultButtonIsNotPressedAfterTheDeadline() {
        let mail = FakeMailUI(); mail.defaultButtonReadTakes = 120
        let report = run(mail, target: "Existing")
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertNil(mail.saved)
        XCTAssertFalse(report.defaultPressed)
        XCTAssertTrue(report.failure.localizedDescription.contains("within 90 seconds"), report.failure.localizedDescription)
        XCTAssertFalse(mail.editorOpen)
    }

    /// A text field showing neither its old value nor the requested one cancels at once.
    // spec-example: smart-mailboxes / text field shows a third value
    func testATextFieldShowingAThirdValueCancels() {
        let mail = FakeMailUI(); mail.fieldValueFilter = { String($0.dropLast()) }
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_MISMATCH: "), report.failure.localizedDescription)
        XCTAssertEqual(mail.log.filter { $0 == "set value 0" }.count, 1, "\(mail.log)")
        XCTAssertFalse(mail.log.contains("default"))
        XCTAssertNil(mail.saved)
        assertClean(report, mail)
    }

    // spec-example: smart-mailboxes / Popup reads back a different name
    func testAPopupThatTakesAnotherValueCancels() {
        for item in [S.fieldFrom, .qualifierEndsWith, .unitWeeks, .matchAny] {
            let mail = FakeMailUI(); mail.misdirectedItem = item
            assertRefused(run(mail), mail, "UI_MISMATCH", "read")
            XCTAssertTrue(mail.log.contains("cancel"), "\(item)")
        }
        // The scenario's own case: `contains` is chosen and the popup shows another comparison.
        let mail = FakeMailUI(); mail.misdirectedItem = .qualifierContains
        let contains = [Row(fieldItem: S.fieldSubject.editorIndex, qualifierItem: S.qualifierContains.editorIndex, text: "x")]
        assertRefused(run(mail, rows: contains), mail, "UI_MISMATCH", "after \"L-qualifierContains\" was chosen")
        XCTAssertTrue(mail.log.contains("choose qualifierContains"), "\(mail.log)")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
    }

    // MARK: - What Mail does not answer for is not taken as absent (#763 fix round 2)

    /// Two viewers appear after the press: which one is the tool's is not known, so none is closed.
    // spec-example: smart-mailboxes / window identity
    func testAViewerTheUserOpensAlongsideTheToolsIsNotClosed() {
        let mail = FakeMailUI(); mail.hasViewer = false; mail.userViewerOpensWithNewViewer = true
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("2 viewer windows appeared"), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("close user viewer"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("close viewer"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("open editor"), "\(mail.log)")
        XCTAssertTrue(mail.userViewerOpen)
        XCTAssertFalse(report.uiRestored, "a window the tool opened may be left")
    }

    /// The viewer the tool asked for shows only after it gave up: that is reported.
    // spec-example: smart-mailboxes / window identity
    func testAViewerThatOpensAfterTheWaitIsReportedAsLeftBehind() {
        let mail = FakeMailUI(); mail.hasViewer = false; mail.newViewerDelay = 12
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertFalse(report.uiRestored)
        XCTAssertFalse(mail.log.contains("close viewer"), "\(mail.log)")
    }

    /// The window list answered for the busy check and then no more: no menu item is pressed.
    // spec-example: smart-mailboxes / unreadable window contents
    func testAWindowListThatStopsAnsweringPressesNothing() {
        let mail = FakeMailUI(); mail.windowsAnswerOnce = true
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("did not answer"), report.failure.localizedDescription)
        XCTAssertEqual(mail.log, [])
        XCTAssertTrue(report.uiRestored)
    }

    /// An editor that stops answering for its identifier after an ignored default press is still open.
    // spec-example: smart-mailboxes / unreadable window contents
    func testAnEditorThatStopsTellingItsIdentifierIsNotTakenForClosed() {
        let mail = FakeMailUI(); mail.ignoredDefaultPress = true; mail.panelIdentifierUnreadableAfterDefault = true
        let report = run(mail, target: "Existing")
        XCTAssertFalse(report.confirmed)
        XCTAssertTrue(report.defaultPressed)
        XCTAssertTrue(report.failure.localizedDescription.contains("stayed open"), report.failure.localizedDescription)
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
        XCTAssertFalse(mail.editorOpen)
        XCTAssertFalse(report.panelLeftOpen)
    }

    /// A criterion control that does not tell its role is not skipped.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testACriterionControlThatDoesNotTellItsRoleStopsTheRun() {
        let mail = FakeMailUI(); mail.rowRolesReadable = false
        assertRefused(run(mail), mail, "UI_MISMATCH", "criterion")
        XCTAssertFalse(mail.log.contains { $0.hasPrefix("choose ") }, "\(mail.log)")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
    }

    /// A section that does not tell whether it is expanded is not taken for collapsed.
    // spec-example: smart-mailboxes / unreadable sidebar state
    func testASectionThatDoesNotTellItsStateIsLeftAsItIs() {
        let mail = FakeMailUI(); mail.sectionDisclosureReadable = false
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("expanded"), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("collapse"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("expand"), "\(mail.log)")
        XCTAssertTrue(mail.sectionExpanded)
        XCTAssertTrue(report.uiRestored)
    }

    /// A window that appears after the first check is seen before any menu item is pressed.
    // spec-example: smart-mailboxes / Another Mail window is open
    func testAWindowThatAppearsAfterTheFirstCheckIsSeenBeforeAnyPress() {
        for target in [nil, "Existing"] as [String?] {
            let mail = FakeMailUI(); mail.composeWindowAppearsAfterReads = 1
            assertRefused(run(mail, target: target), mail, "MAIL_BUSY", "1 open window(s)")
            XCTAssertEqual(mail.log.filter { $0 != "select Existing" && $0 != "select Inbox" }, [], "\(String(describing: target)): \(mail.log)")
            XCTAssertFalse(mail.log.contains("open editor"))
        }
    }

    /// A menu item that does not tell whether it is enabled is not pressed.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testAMenuItemThatDoesNotTellItsStateIsNotPressed() {
        let mail = FakeMailUI(); mail.menuEnabledReadable = false
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertEqual(mail.log, [])
        let noViewer = FakeMailUI(); noViewer.hasViewer = false; noViewer.menuEnabledReadable = false
        _ = run(noViewer, target: "Existing")
        XCTAssertEqual(noViewer.log, [], "the new-viewer item is not pressed either")
    }

    /// A row that does not tell its name could be the target's namesake: nothing is selected.
    // spec-example: smart-mailboxes / unreadable sidebar state
    func testASidebarRowThatDoesNotTellItsNameStopsTheSelection() {
        let mail = FakeMailUI(); mail.smartMailboxes = ["Existing", "Existing"]; mail.unreadableSmartMailboxRow = 1
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("select Existing"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("open editor"), "\(mail.log)")
    }

    /// Menu entries are read once, while the menu is open; Mail may drop them when it closes.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testMenuEntriesThatStopAnsweringOnceTheMenuClosesAreNotReadAgain() {
        let mail = FakeMailUI(); mail.menuEntriesDieOnClose = true
        let report = run(mail)
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.saved, expected)
    }

    /// A popup that shows a third value for a moment cancels, like a text field.
    // spec-example: smart-mailboxes / popup lands on another entry
    func testAPopupShowingAThirdValueWhileWaitingCancels() {
        let mail = FakeMailUI(); mail.transientChoice = (.qualifierEndsWith, .qualifierIsEqualTo)
        assertRefused(run(mail), mail, "UI_MISMATCH", "reads back \"L-qualifierIsEqualTo\" after \"L-qualifierEndsWith\" was chosen")
        XCTAssertEqual(mail.log.filter { $0 == "choose qualifierEndsWith" }.count, 1, "\(mail.log)")
    }

    /// What the editor shows is read back after the store check: a change made in the panel
    /// while that check ran is seen, and the editor is cancelled.
    // spec-example: smart-mailboxes / editor changed during the store check
    func testAnEditorChangedDuringTheStoreCheckIsNotConfirmed() {
        let mail = FakeMailUI()
        let report = run(mail, target: "Existing", beforeConfirm: { mail.typeIntoNameField("別的名稱"); return nil })
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_MISMATCH: the name field reads"), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertNil(mail.saved)
        assertClean(report, mail)
    }

    /// The second read of the default button runs past the limit and gives nothing: the limit is reported.
    // spec-example: smart-mailboxes / deadline before confirming
    func testAFailedButtonReadPastTheLimitReportsTheLimit() {
        let mail = FakeMailUI(); mail.defaultButtonSecondReadTakes = 120; mail.defaultButtonSecondReadFails = true
        let report = run(mail)
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertTrue(report.failure.localizedDescription.contains("within 90 seconds"), report.failure.localizedDescription)
    }

    /// The requested text first shown at the read that ends an attempt is the result, not a mismatch.
    // spec-example: smart-mailboxes / requested value at the end of an attempt
    func testTheRequestedValueSeenAtTheEndOfAnAttemptIsAccepted() {
        let mail = FakeMailUI(); mail.nameAppliesOnEndingRead = true
        let report = run(mail)
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.log.filter { $0 == "set name" }.count, 1, "\(mail.log)")
        XCTAssertEqual(mail.saved?.name, "測試")
    }

    /// A popup that stopped telling its value after an ignored press is not pressed a second time.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testAPopupThatStopsTellingItsValueIsNotPressedAgain() {
        let mail = FakeMailUI(); mail.ignoredMenuOpens = 1; mail.popupValueUnreadableAfterPress = true
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("did not tell its value"), report.failure.localizedDescription)
        XCTAssertEqual(mail.popupPresses, 1)
    }

    /// A menu that was open before the run touched the popup is not the run's to cancel.
    // spec-example: smart-mailboxes / menu that does not close
    func testAMenuTheRunDidNotOpenIsNotCancelled() {
        let mail = FakeMailUI(); mail.menusStartOpen = true
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertEqual(mail.popupPresses, 0)
        XCTAssertFalse(mail.log.contains("cancel menu"), "\(mail.log)")
    }

    /// A window refused after the run opened a viewer is not reported as "nothing was opened".
    // spec-example: smart-mailboxes / window that opens while the menu item is looked for
    func testAWindowRefusedAfterAViewerWasOpenedSaysSo() {
        // The window list is read a fixed number of times before the editor item is pressed;
        // the first count at which the viewer is already open is the case under test.
        var seen = false
        for reads in 2...14 where !seen {
            let mail = FakeMailUI(); mail.hasViewer = false; mail.composeWindowAppearsAfterReads = reads
            let text = run(mail, target: "Existing").failure.localizedDescription
            guard mail.log.contains("new viewer"), text.hasPrefix("MAIL_BUSY: ") else { continue }
            seen = true
            XCTAssertTrue(text.contains("the editor was not opened and no smart mailbox was changed"), text)
            XCTAssertFalse(text.contains("nothing was opened"), text)
            XCTAssertFalse(mail.log.contains("open editor"), "\(mail.log)")
        }
        XCTAssertTrue(seen, "no read count reached a refusal after the viewer was opened")
    }

    /// A viewer of the user's that opens while the new-viewer item is looked for is found by
    /// the look made after it, and used: the item is not pressed.
    // spec-example: smart-mailboxes / window identity
    func testAViewerThatAppearsWhileTheNewViewerItemIsReadIsUsed() {
        let mail = FakeMailUI(); mail.hasViewer = false; mail.userViewerAppearsOnEnabledRead = true
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertNotNil(mail.saved)
        XCTAssertFalse(mail.log.contains("new viewer"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("close user viewer"), "\(mail.log)")
        XCTAssertTrue(mail.userViewerOpen)
    }

    /// The editor is gone when the last store check returns: its default button is not pressed.
    // spec-example: smart-mailboxes / editor gone before confirming
    func testAnEditorThatClosedDuringTheLastCheckIsNotConfirmed() {
        let mail = FakeMailUI()
        let report = run(mail, target: "Existing", beforeConfirm: { mail.closeEditorNow(); return nil })
        XCTAssertFalse(report.confirmed)
        XCTAssertFalse(report.defaultPressed)
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
    }

    /// A section this run expanded that no longer tells its state is not written to.
    // spec-example: smart-mailboxes / unreadable sidebar state
    func testCleanupDoesNotCollapseASectionThatDoesNotTellItsState() {
        let mail = FakeMailUI(); mail.sectionExpanded = false; mail.disclosureUnreadableAfterExpand = true
        let report = run(mail, target: "Existing")
        XCTAssertTrue(mail.log.contains("expand"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("collapse"), "\(mail.log)")
        XCTAssertFalse(report.uiRestored)
    }

    /// A viewer found on the last look before the press is used; no second one is opened.
    // spec-example: smart-mailboxes / window identity
    func testAViewerSeenOnTheLastLookIsUsedNotJoinedByAnother() {
        let mail = FakeMailUI(); mail.hasViewer = false; mail.userViewerAppearsAfterReads = 1
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed, "the update goes through in that viewer: \(String(describing: report.error))")
        XCTAssertNotNil(mail.saved)
        XCTAssertFalse(mail.log.contains("new viewer"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains("close user viewer"), "\(mail.log)")
        XCTAssertTrue(mail.userViewerOpen)
        XCTAssertTrue(report.uiRestored, "nothing was opened")
    }

    /// A window that opens while the menu item's state is read is seen before the press.
    // spec-example: smart-mailboxes / window that opens while the menu item is looked for
    func testAWindowThatAppearsWhileTheMenuItemIsReadIsSeenBeforeThePress() {
        for target in [nil, "Existing"] as [String?] {
            let mail = FakeMailUI(); mail.composeWindowAppearsOnEnabledRead = true
            if target != nil { mail.hasViewer = false }
            assertRefused(run(mail, target: target), mail, "MAIL_BUSY", "1 open window(s)")
            XCTAssertEqual(mail.log, [], "\(String(describing: target))")
        }
    }

    /// The popup opened to recognise the language has to tell its value first, like any popup.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testAPopupThatDoesNotTellItsValueIsNotOpenedForTheLanguage() {
        let mail = FakeMailUI(); mail.popupValuesReadable = false
        let report = run(mail)
        XCTAssertEqual(report.stage, "recognise the interface language")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("cancel menu"), "no menu was opened: \(mail.log)")
    }

    /// The last read of the default button runs past the time limit: it is not pressed.
    // spec-example: smart-mailboxes / deadline before confirming
    func testTheDefaultButtonIsNotPressedWhenItsLastReadRunsPastTheLimit() {
        let mail = FakeMailUI(); mail.defaultButtonSecondReadTakes = 120
        let report = run(mail, target: "Existing")
        XCTAssertFalse(mail.log.contains("default"), "\(mail.log)")
        XCTAssertNil(mail.saved)
        XCTAssertFalse(report.defaultPressed)
        XCTAssertTrue(report.failure.localizedDescription.contains("within 90 seconds"), report.failure.localizedDescription)
    }

    /// The names used to find the target are the ones that were checked: a row that answers
    /// once and then no more is still counted as the target's namesake.
    // spec-example: smart-mailboxes / unreadable sidebar state
    func testTheSidebarIsReadOnceForCheckingAndChoosing() {
        let mail = FakeMailUI(); mail.smartMailboxes = ["Existing", "Existing"]; mail.smartMailboxRowAnswersOnce = 1
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("2 rows named the target"), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("select Existing"), "\(mail.log)")
    }

    /// A popup entry that does not tell whether it is enabled is not pressed.
    // spec-example: smart-mailboxes / unreadable editor controls
    func testAPopupEntryThatDoesNotTellItsStateIsNotPressed() {
        let mail = FakeMailUI(); mail.popupEntriesEnabledReadable = false
        assertRefused(run(mail), mail, "UI_NOT_FOUND", "did not tell whether it is enabled")
        XCTAssertFalse(mail.log.contains { $0.hasPrefix("choose ") }, "\(mail.log)")
    }

    /// The editor is gone before its first criterion row shows: that is a lost panel.
    // spec-example: smart-mailboxes / window identity
    func testAnEditorLostBeforeItsRowsShowIsNotFound() {
        let mail = FakeMailUI(); mail.editorClosesRightAfterOpening = true
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("default"))
    }

    /// A checkbox that shows a third state while it is polled cancels.
    // spec-example: smart-mailboxes / popup lands on another entry
    func testACheckboxShowingAThirdStateCancels() {
        let mail = FakeMailUI(); mail.checkboxTransientMixed = true
        assertRefused(run(mail), mail, "UI_MISMATCH", "checkbox")
    }

    /// A control that kept its old value while it was polled and shows a third one when the
    /// next attempt looks at it is not operated again: the first value is the one that counts.
    // spec-example: smart-mailboxes / third value at the next attempt
    func testAThirdValueSeenAtTheNextAttemptCancels() {
        let box = FakeMailUI(); box.lateThird = .checkbox
        assertRefused(run(box), box, "UI_MISMATCH", "checkbox")
        XCTAssertEqual(box.log.filter { $0 == "press checkbox" }.count, 1, "\(box.log)")

        let name = FakeMailUI(); name.lateThird = .name
        assertRefused(run(name), name, "UI_MISMATCH", "the name field reads back \"third\"")
        XCTAssertEqual(name.log.filter { $0 == "set name" }.count, 1, "\(name.log)")

        let popup = FakeMailUI(); popup.lateThird = .popup
        assertRefused(run(popup), popup, "UI_MISMATCH", "before it was set")
        XCTAssertEqual(popup.log.filter { $0 == "choose qualifierEndsWith" }.count, 1, "\(popup.log)")
    }

    /// A menu that could not be closed is not pressed over, by the popup that owns it or another.
    // spec-example: smart-mailboxes / menu that does not close
    func testAMenuThatDoesNotCloseIsNotPressedOver() {
        let mail = FakeMailUI(); mail.menuCancelIgnored = true
        let report = run(mail)
        XCTAssertTrue(report.failure.localizedDescription.hasPrefix("UI_NOT_FOUND: "), report.failure.localizedDescription)
        XCTAssertTrue(report.failure.localizedDescription.contains("could not be closed"), report.failure.localizedDescription)
        XCTAssertFalse(mail.log.contains("press over open menu"), "\(mail.log)")
        XCTAssertFalse(mail.log.contains { $0.hasPrefix("choose ") }, "\(mail.log)")
        XCTAssertNil(mail.saved)
    }

    /// The selected row's name is taken from the reading of the sidebar already made.
    // spec-example: smart-mailboxes / selection restored
    func testTheSelectedRowIsRecordedFromTheSidebarReading() {
        let mail = FakeMailUI(); mail.selectedLabel = "Other"; mail.smartMailboxRowAnswersOnce = 1
        let report = run(mail, target: "Existing")
        XCTAssertTrue(report.confirmed, "\(String(describing: report.error))")
        XCTAssertEqual(mail.selectedLabel, "Other", "\(mail.log)")
        XCTAssertTrue(report.uiRestored)
    }

    /// The name field keeps another value than the one it was given.
    // spec-example: smart-mailboxes / text field shows a third value
    func testANameFieldShowingAThirdValueCancels() {
        let mail = FakeMailUI(); mail.nameValueFilter = { String($0.dropLast()) }
        assertRefused(run(mail), mail, "UI_MISMATCH", "the name field reads back")
        XCTAssertEqual(mail.log.filter { $0 == "set name" }.count, 1, "\(mail.log)")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
    }

    /// A third value seen while waiting cancels, even though the field then shows the requested one.
    // spec-example: smart-mailboxes / text field shows a third value
    func testAThirdValueSeenWhileWaitingCancels() {
        let mail = FakeMailUI(); mail.nameTransientValue = "zzz"
        assertRefused(run(mail), mail, "UI_MISMATCH", "the name field reads back \"zzz\"")
        XCTAssertEqual(mail.log.filter { $0 == "set name" }.count, 1, "\(mail.log)")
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

    /// The field menu matches a complete language and one that lacks an item: not resolved.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testAnIncompleteLanguageWithTheSameProbeNamesCancels() {
        var twin = SmartMailboxFixtures.languages(["L"])[0]
        twin.items[S.unitWeeks.editorIndex - 1] = []
        twin.missing = 1
        let mail = FakeMailUI()
        assertRefused(run(mail, languages: SmartMailboxFixtures.languages(["L", "M"]) + [twin]), mail,
                      "LOCALIZATION_UNRESOLVED", "2 of the 3")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
    }

    /// The one language the field menu matches lacks a name: nothing is chosen from it.
    // spec-example: smart-mailboxes / incomplete interface languages
    func testTheOnlyMatchingLanguageBeingIncompleteCancels() {
        var only = SmartMailboxFixtures.languages(["L"])[0]
        only.missing = 1   // the section title, which no plan row uses
        let mail = FakeMailUI()
        assertRefused(run(mail, languages: [only]), mail, "LOCALIZATION_UNRESOLVED", "has no name for 1 item")
        XCTAssertFalse(mail.log.contains { $0.hasPrefix("choose ") }, "\(mail.log)")
        XCTAssertTrue(mail.log.contains("cancel"), "\(mail.log)")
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
