import Foundation
import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763) tasks 3.3 and 3.5: the structure of the editor script for
/// `create_smart_mailbox` and `update_smart_mailbox`. These tests read the generated text;
/// none runs it. One test compiles both variants with `osacompile` (compile only, never
/// executed) to catch syntax errors that text assertions cannot.
final class SmartMailboxScriptBuilderTests: XCTestCase {
    private typealias Plan = SmartMailboxScriptBuilder.EditorPlan

    private func plan(name: String = "Plan-763", target: Plan.Target? = nil) -> Plan {
        Plan(name: name,
             matchItem: SmartMailboxUIString.matchAny.editorIndex,
             includeSentItem: SmartMailboxUIString.includeSent.editorIndex,
             includeTrashItem: SmartMailboxUIString.includeTrash.editorIndex,
             includeSent: true, includeTrash: false,
             rows: [
                Plan.Row(fieldItem: SmartMailboxUIString.fieldFrom.editorIndex,
                         qualifierItem: SmartMailboxUIString.qualifierContains.editorIndex, text: "example.test"),
                Plan.Row(fieldItem: SmartMailboxUIString.fieldDateReceived.editorIndex,
                         qualifierItem: SmartMailboxUIString.qualifierInLast.editorIndex, text: "7",
                         unitItem: SmartMailboxUIString.unitDays.editorIndex),
                Plan.Row(fieldItem: SmartMailboxUIString.fieldHasAttachment.editorIndex),
             ],
             languages: SmartMailboxFixtures.languages(["L1", "L2"]),
             target: target)
    }

    private var createScript: String { SmartMailboxScriptBuilder.editorScript(plan()) }
    private var updateScript: String {
        SmartMailboxScriptBuilder.editorScript(plan(target: .init(name: "Old-763", sectionTitles: ["S-ONE", "S-TWO"])))
    }
    private var both: [(String, String)] { [("create", createScript), ("update", updateScript)] }

    private func position(_ needle: String, in text: Substring, file: StaticString = #filePath, line: UInt = #line) -> Substring.Index {
        guard let range = text.range(of: needle) else {
            XCTFail("missing \(needle.debugDescription)", file: file, line: line)
            return text.endIndex
        }
        return range.lowerBound
    }

    private func occurrences(of needle: String, in text: Substring) -> [Substring.Index] {
        var result: [Substring.Index] = []
        var start = text.startIndex
        while let range = text.range(of: needle, range: start..<text.endIndex) {
            result.append(range.lowerBound)
            start = range.upperBound
        }
        return result
    }

    /// The main body: from the main `try` marker to its `on error` handler.
    private func mainBody(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> Substring {
        let whole = text[...]
        let start = position(SmartMailboxScriptBuilder.mainTryMarker, in: whole, file: file, line: line)
        let end = position("on error errorMessage number errorNumber", in: text[start...], file: file, line: line)
        return text[start..<end]
    }

    // MARK: - Confirming only after everything was set and read back

    func testTheDefaultButtonIsPressedOnceAfterTheConfirmMarker() {
        for (label, text) in both {
            let main = mainBody(text)
            let presses = occurrences(of: "my pressDefault(", in: main)
            XCTAssertEqual(presses.count, 1, label)
            XCTAssertEqual(occurrences(of: "my pressDefault(", in: text[...]).count, 1,
                           "\(label): the default button is pressed nowhere outside the main body")
            let marker = position(SmartMailboxScriptBuilder.confirmMarker, in: main)
            XCTAssertEqual(occurrences(of: SmartMailboxScriptBuilder.confirmMarker, in: text[...]).count, 1, label)
            if let press = presses.first { XCTAssertLessThan(marker, press, label) }
        }
    }

    func testEverySettingAndEveryReadBackSitsBeforeTheConfirmMarker() {
        for (label, text) in both {
            let main = mainBody(text)
            let marker = position(SmartMailboxScriptBuilder.confirmMarker, in: main)
            for call in ["my setName()", "my setMatch()", "my setCheckbox(", "my fillRow(", "my verifyRow(",
                         "my checkName()", "my checkMatch()", "my checkCheckbox(", "my changeRowCount(",
                         "my detectLanguage()", "my defaultEnabled("] {
                let calls = occurrences(of: call, in: main)
                XCTAssertFalse(calls.isEmpty, "\(label): the main body never calls \(call)")
                for index in calls { XCTAssertLessThan(index, marker, "\(label): \(call) after the confirm marker") }
            }
            // Both checkboxes are set and both are read back.
            XCTAssertEqual(occurrences(of: "my setCheckbox(", in: main).count, 2, label)
            XCTAssertEqual(occurrences(of: "my checkCheckbox(", in: main).count, 2, label)
            // The read-back pass comes after the last setting.
            let lastSet = occurrences(of: "my setCheckbox(", in: main).last ?? main.endIndex
            XCTAssertLessThan(lastSet, position("my checkName()", in: main), label)
            XCTAssertLessThan(position("my fillRow(", in: main), position("my verifyRow(", in: main), label)
        }
    }

    func testEachSettingHandlerReadsItsControlBack() {
        let text = createScript
        func handler(_ name: String) -> Substring {
            let start = position("on \(name)(", in: text[...])
            let end = position("end \(name)", in: text[start...])
            return text[start..<end]
        }
        XCTAssertTrue(handler("setName").contains("my checkName()"))
        XCTAssertTrue(handler("setMatch").contains("my checkMatch()"))
        XCTAssertTrue(handler("setCheckbox").contains("UI_MISMATCH"))
        XCTAssertTrue(handler("fillRow").contains("my verifyRow(i, spec)"))
        XCTAssertTrue(handler("checkName").contains("UI_MISMATCH"))
        XCTAssertTrue(handler("checkMatch").contains("UI_MISMATCH"))
        XCTAssertTrue(handler("checkCheckbox").contains("UI_MISMATCH"))
        XCTAssertTrue(handler("verifyRow").contains("UI_MISMATCH"))
    }

    // MARK: - Cancel and restore run after the main body, on success and on error

    func testCancelAndRestoreBlocksSitAfterTheMainBody() {
        for (label, text) in both {
            let whole = text[...]
            let end = position(SmartMailboxScriptBuilder.mainEndMarker, in: whole)
            XCTAssertLessThan(position("on error errorMessage number errorNumber", in: whole), end, label)
            let cancels = occurrences(of: "my pressCancel(", in: whole)
            XCTAssertEqual(cancels.count, 1, "\(label): one cancel site")
            for index in cancels { XCTAssertLessThan(end, index, label) }
            let cancelGuard = position("if menuPressed and not confirmed then", in: whole)
            XCTAssertLessThan(end, cancelGuard, label)
            if let cancel = cancels.first { XCTAssertLessThan(cancelGuard, cancel, label) }
            var previous = cancelGuard
            for block in ["-- Restore 1", "-- Restore 2", "-- Restore 3"] {
                let index = position(block, in: whole)
                XCTAssertLessThan(previous, index, "\(label): \(block) is out of order")
                previous = index
            }
            XCTAssertFalse(mainBody(text).contains("my pressCancel("), label)
            XCTAssertFalse(mainBody(text).contains("my closeWindow("), label)
        }
    }

    func testTheCancelFlagIsSetRightAfterTheEditorMenuItemIsPressed() {
        for (label, text, item) in [("create", createScript, SmartMailboxScriptBuilder.newSmartMailboxMenuItem),
                                    ("update", updateScript, SmartMailboxScriptBuilder.editSmartMailboxMenuItem)] {
            let main = mainBody(text)
            let press = position("if not my pressMenuItem(\"\(item)\")", in: main)
            let flag = position("set menuPressed to true", in: main)
            XCTAssertLessThan(press, flag, label)
            XCTAssertEqual(main[press..<flag].filter { $0 == "\n" }.count, 1, "\(label): nothing between the press and the flag")
            XCTAssertEqual(occurrences(of: "set menuPressed to true", in: text[...]).count, 1, label)
            // An editor that was already open is not ours to cancel: refused before the press.
            XCTAssertLessThan(position("a smart mailbox editor is already open in Mail", in: main), press, label)
        }
    }

    /// A key event goes to whatever window has the focus, which need not be the editor
    /// (live, 2026-11-27: a send alert was open on a message being written).
    func testNoKeyboardEventIsEverSent() {
        for (label, text) in both {
            for needle in ["key code", "keystroke"] {
                XCTAssertFalse(text.lowercased().contains(needle), "\(label) sends \(needle)")
            }
            XCTAssertTrue(text.contains("perform action \"AXCancel\" of menu 1"), "\(label): an open menu is closed by its own action")
        }
    }

    // spec-example: smart-mailboxes / Another Mail window is open
    func testABusyMailIsRefusedBeforeMailIsBroughtForward() {
        for (label, text) in both {
            let main = mainBody(text)
            let refusal = position("error \"MAIL_BUSY: ", in: main)
            let front = position("set frontmost of process \"Mail\" to true", in: main)
            let firstPress = occurrences(of: "my pressMenuItem(", in: main).first ?? main.endIndex
            XCTAssertLessThan(position("my busyWindowCount()", in: main), refusal, label)
            XCTAssertLessThan(refusal, front, label)
            XCTAssertLessThan(refusal, firstPress, label)
        }
    }

    func testFrontmostIsPolledBeforeAnyMenuItemIsPressed() {
        for (label, text) in both {
            let main = mainBody(text)
            let front = position("set frontmost of process \"Mail\" to true", in: main)
            let refusal = position("MAIL_NOT_FRONTMOST: ", in: main)
            let firstPress = occurrences(of: "my pressMenuItem(", in: main).first ?? main.endIndex
            XCTAssertLessThan(front, refusal, label)
            XCTAssertLessThan(refusal, firstPress, label)
            XCTAssertTrue(main[front..<refusal].contains("repeat 20 times"), "\(label): frontmost is polled")
        }
    }

    // MARK: - Create and update variants

    func testCreatePressesTheNewItemAndHasNoTarget() {
        let text = createScript
        XCTAssertTrue(text.contains("property isUpdate : false"))
        XCTAssertFalse(text.contains("property isUpdate : true"))
        XCTAssertTrue(text.contains("my pressMenuItem(\"\(SmartMailboxScriptBuilder.newSmartMailboxMenuItem)\")"))
        XCTAssertFalse(text.contains("my pressMenuItem(\"\(SmartMailboxScriptBuilder.editSmartMailboxMenuItem)\")"))
        XCTAssertTrue(text.contains("property targetName : \"\""))
        XCTAssertTrue(text.contains("property sectionTitles : {}"))
        XCTAssertTrue(text.contains("property mailboxName : \"Plan-763\""))
    }

    func testUpdateSelectsTheTargetThenPressesTheEditItem() {
        let text = updateScript
        XCTAssertTrue(text.contains("property isUpdate : true"))
        XCTAssertTrue(text.contains("property targetName : \"Old-763\""))
        XCTAssertTrue(text.contains("property sectionTitles : {\"S-ONE\", \"S-TWO\"}"))
        XCTAssertTrue(text.contains("property mailboxName : \"Plan-763\""), "the new name, not the target's")
        let main = mainBody(text)
        let select = position("my selectRow(wi, p, targetIndex)", in: main)
        let edit = position("my pressMenuItem(\"\(SmartMailboxScriptBuilder.editSmartMailboxMenuItem)\")", in: main)
        XCTAssertLessThan(position("if isUpdate then", in: main), select)
        XCTAssertLessThan(select, edit)
        XCTAssertFalse(text.contains("my pressMenuItem(\"\(SmartMailboxScriptBuilder.newSmartMailboxMenuItem)\")"))
    }

    func testRowsAreRemovedBeforeRowsAreAdded() {
        for (label, text) in both {
            let main = mainBody(text)
            let remove = position("\"\(SmartMailboxScriptBuilder.removeRowButtonIdentifier)\"", in: main)
            let add = position("\"\(SmartMailboxScriptBuilder.addRowButtonIdentifier)\"", in: main)
            let fill = position("my fillRow(", in: main)
            XCTAssertLessThan(remove, add, label)
            XCTAssertLessThan(add, fill, "\(label): every row exists before any is filled")
        }
    }

    func testThePlanIsCarriedAsIndicesAndText() {
        let text = createScript
        let from = SmartMailboxUIString.fieldFrom.editorIndex, contains = SmartMailboxUIString.qualifierContains.editorIndex
        let received = SmartMailboxUIString.fieldDateReceived.editorIndex, inLast = SmartMailboxUIString.qualifierInLast.editorIndex
        let days = SmartMailboxUIString.unitDays.editorIndex, attachment = SmartMailboxUIString.fieldHasAttachment.editorIndex
        XCTAssertTrue(text.contains("property rowSpecs : {{\(from), \(contains), true, \"example.test\", 0}, "
            + "{\(received), \(inLast), true, \"7\", \(days)}, {\(attachment), 0, false, \"\", 0}}"), text)
        XCTAssertTrue(text.contains("property matchItem : \(SmartMailboxUIString.matchAny.editorIndex)"))
        XCTAssertTrue(text.contains("property sentItem : \(SmartMailboxUIString.includeSent.editorIndex)"))
        XCTAssertTrue(text.contains("property trashItem : \(SmartMailboxUIString.includeTrash.editorIndex)"))
        XCTAssertTrue(text.contains("property wantSent : true"))
        XCTAssertTrue(text.contains("property wantTrash : false"))
        XCTAssertTrue(text.contains("{\"L1-fieldFrom\"}"))
        XCTAssertTrue(text.contains("{\"L2-fieldFrom\"}"))
    }

    // MARK: - Text that reaches the script

    func testQuotesAndBackslashesAreEscaped() {
        var odd = plan(name: #"q"uote\back"#, target: .init(name: #"t"arget\x"#, sectionTitles: [#"s"ec\tion"#]))
        odd.rows = [Plan.Row(fieldItem: 1, qualifierItem: 2, text: #"v"alue\end"#)]
        let text = SmartMailboxScriptBuilder.editorScript(odd)
        XCTAssertTrue(text.contains(#"property mailboxName : "q\"uote\\back""#), text)
        XCTAssertTrue(text.contains(#"property targetName : "t\"arget\\x""#))
        XCTAssertTrue(text.contains(#"property sectionTitles : {"s\"ec\\tion"}"#))
        XCTAssertTrue(text.contains(#"{1, 2, true, "v\"alue\\end", 0}"#))
    }

    /// Displayed names reach the script only through the plan: with synthetic ASCII names in
    /// the plan, no CJK (or kana, or hangul) character appears anywhere in the script.
    func testNoLocalizedNameIsCompiledIntoTheScript() {
        func isEastAsian(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x2FA1F: return true
            default: return false
            }
        }
        for (label, text) in both {
            let found = text.unicodeScalars.filter(isEastAsian)
            XCTAssertTrue(found.isEmpty, "\(label): \(String(String.UnicodeScalarView(found)))")
            // English names of the menu entries are not compiled in either.
            for name in ["\"From\"", "\"Any recipient\"", "\"Subject\"", "\"Entire message\"", "\"contains\"",
                         "\"Smart Mailboxes\"", "\"days\"", "\"weeks\""] {
                XCTAssertFalse(text.contains(name), "\(label): \(name)")
            }
        }
    }

    /// A stored element reference names its window by title and goes stale when the viewer
    /// retitles itself; the script addresses elements by index only.
    func testNoElementIsAddressedByTitle() throws {
        for (label, text) in both {
            for byTitle in ["window \"", "sheet \"", "outline \"", "checkbox \"", "menu item \"", "text field \"",
                            "menu bar item \"", "scroll area \"", "splitter group \""] {
                XCTAssertFalse(text.contains(byTitle), "\(label): \(byTitle)")
            }
            // `row "` and `button "` also occur in error texts (`in row " & i`): there the quote
            // closes a string and a space follows; a specifier by title has the title right after.
            let specifier = try NSRegularExpression(pattern: #"\b(row|button) "[^ ]"#)
            XCTAssertEqual(specifier.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, label)
        }
    }

    /// A step whose reference did not resolve is done again after finding the panel again,
    /// except the two buttons that make the panel go away: a second press could act on a
    /// panel that is not this run's.
    func testOnlyTheDefaultAndCancelButtonsAreNeverRepeated() {
        for (label, text) in both {
            func body(_ name: String) -> Substring {
                let start = position("on \(name)(", in: text[...]), end = position("end \(name)\n", in: text[...])
                return text[start..<end]
            }
            for name in ["pressDefault", "pressCancel"] {
                XCTAssertFalse(body(name).contains("repeat"), "\(label): \(name) is repeated")
            }
            for name in ["clickEl", "elValue", "setElValue", "setNameValue", "areaPositions"] {
                XCTAssertTrue(body(name).contains("repeat with attempt from 1 to 3"), "\(label): \(name)")
                XCTAssertTrue(body(name).contains("set pp to my currentPanel()"), "\(label): \(name) finds the panel again")
            }
        }
    }

    func testTheResultCarriesExactlyTheDocumentedKeys() {
        for (label, text) in both {
            let keys = occurrences(of: "forKey:\"", in: text[...]).map { index -> String in
                let rest = text[text.index(index, offsetBy: 8)...]
                return String(rest.prefix { $0 != "\"" })
            }
            XCTAssertEqual(keys.sorted(), ["confirmed", "error_number", "message", "panel_left_open", "panel_retries",
                                           "selection_restored",
                                           "stage", "status", "ui_restored", "version"], label)
            // The parser tells a failure after the default button from one before it by this stage.
            let main = mainBody(text)
            let stage = position("set stage to \"\(SmartMailboxEditorScriptResult.confirmStage)\"", in: main)
            XCTAssertLessThan(stage, position("my pressDefault(", in: main), label)
            XCTAssertEqual(occurrences(of: "set stage to ", in: main[stage...]).count, 1,
                           "\(label): no later stage follows the confirm stage")
        }
    }

    // MARK: - Compile only

    /// `osacompile` parses the script and writes a compiled file; it never runs it, so
    /// nothing reaches Mail or System Events.
    func testBothVariantsCompile() throws {
        let osacompile = "/usr/bin/osacompile"
        guard FileManager.default.isExecutableFile(atPath: osacompile) else {
            throw XCTSkip("osacompile is not available on this host")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smart763-osacompile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let odd = #"q"uote\back 測試"#
        let variants = [
            ("create", SmartMailboxScriptBuilder.editorScript(plan(name: odd))),
            ("update", SmartMailboxScriptBuilder.editorScript(plan(name: odd, target: .init(name: odd, sectionTitles: [odd, "智慧型信箱"])))),
        ]
        for (label, script) in variants {
            let source = dir.appendingPathComponent("\(label).applescript")
            try script.write(to: source, atomically: true, encoding: .utf8)
            let errorURL = dir.appendingPathComponent("\(label).stderr")
            FileManager.default.createFile(atPath: errorURL.path, contents: nil)
            let errorHandle = try FileHandle(forWritingTo: errorURL)
            defer { try? errorHandle.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: osacompile)
            process.arguments = ["-o", dir.appendingPathComponent("\(label).scpt").path, source.path]
            process.standardError = errorHandle
            process.standardOutput = FileHandle.nullDevice
            let done = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in done.signal() }
            try process.run()
            guard done.wait(timeout: .now() + 60) == .success else {
                process.terminate()
                throw XCTSkip("osacompile did not finish within 60 s")
            }
            let stderr = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            XCTAssertEqual(process.terminationStatus, 0, "\(label): \(stderr)")
        }
    }
}
