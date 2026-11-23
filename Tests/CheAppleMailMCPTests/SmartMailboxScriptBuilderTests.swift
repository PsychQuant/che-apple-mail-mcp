import Foundation
import XCTest
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763) task 2.3: the structure of the Mail-evaluation script for
/// `list_smart_mailbox_messages`. These tests read the generated text; none runs it. One
/// test compiles it with `osacompile` (compile only, never executed) to catch syntax errors
/// that `contains` assertions cannot.
final class SmartMailboxScriptBuilderTests: XCTestCase {
    private let titles = ["Smart Mailboxes", "智慧型信箱"]

    private func script(name: String = "測試-763-a", limit: Int = 50) -> String {
        SmartMailboxScriptBuilder.messagesScript(targetName: name, sectionTitles: titles, limit: limit)
    }

    private func position(_ needle: String, in text: String, file: StaticString = #filePath, line: UInt = #line) -> String.Index {
        guard let range = text.range(of: needle) else {
            XCTFail("missing \(needle.debugDescription)", file: file, line: line)
            return text.endIndex
        }
        return range.lowerBound
    }

    /// The main body: from the main `try` marker to its `on error` handler.
    private func mainBody(_ text: String) -> Substring {
        let start = position(SmartMailboxScriptBuilder.mainTryMarker, in: text)
        let end = position("on error errorMessage number errorNumber", in: text)
        return text[start..<end]
    }

    func testFrontmostIsPolledBeforeAnyMenuIsPressed() {
        let text = script()
        let frontmost = position("set frontmost of process \"Mail\" to true", in: text)
        let notFrontmost = position("MAIL_NOT_FRONTMOST: ", in: text)
        let press = position("perform action \"AXPress\"", in: text)
        XCTAssertLessThan(frontmost, notFrontmost)
        XCTAssertLessThan(notFrontmost, press)
        // The poll: 20 checks 0.1 s apart is the 2-second budget.
        XCTAssertTrue(text.contains("repeat 20 times"), text)
    }

    func testEverythingIsLocatedByIdentifierNeverByWindowTitle() {
        let text = script()
        for identifier in ["\"Mail.messageViewer.window\"", "\"Mail.menuBar.fileMenu.newViewerWindow\"",
                           "\"MailboxesOutlineView\"", "\"AXDisclosureLevel\"", "\"AXDisclosing\"",
                           "\"AXCloseButton\"", "\"AXIdentifier\""] {
            XCTAssertTrue(text.contains(identifier), "missing \(identifier)")
        }
        // No `window "<title>"` reference: titles change when the selection changes.
        XCTAssertNil(text.range(of: #"window\s+""#, options: .regularExpression), text)
        // Section rows are read as static text, smart mailbox rows as a text field (observed).
        XCTAssertTrue(text.contains("value of static text 1 of UI element 1 of"), text)
        XCTAssertTrue(text.contains("value of text field 1 of UI element 1 of"), text)
    }

    func testSelectionIsConfirmedByTheTitleAndTheEditMenuItem() {
        let text = script()
        XCTAssertTrue(text.contains("my findMenuItemById(\"Mail.menuBar.mailboxMenu.editSmartMailbox\")"), text)
        XCTAssertTrue(text.contains("if my titleShowsTarget(windowTitle) and my editItemEnabled() then"), text)
        let select = position("set selected of row targetIndex of theOutline to true", in: text)
        let confirm = position("and my editItemEnabled() then", in: text)
        let read = position("visible messages of message viewer 1", in: mainBody(text).description)
        XCTAssertLessThan(select, confirm)
        XCTAssertNotEqual(read, mainBody(text).description.endIndex)
    }

    func testThePassedSectionTitlesAndLimitAreUsed() {
        let text = script(limit: 7)
        XCTAssertTrue(text.contains("property sectionTitles : {\"Smart Mailboxes\", \"智慧型信箱\"}"), text)
        // One more than the limit, so the caller can tell whether there were more.
        XCTAssertTrue(text.contains("property fetchLimit : 8"), text)
    }

    func testANameWithQuotesAndBackslashesIsEscaped() {
        let text = script(name: #"a"b\c 測試"#)
        XCTAssertTrue(text.contains(#"property targetName : "a\"b\\c 測試""#), text)
        let titled = SmartMailboxScriptBuilder.messagesScript(targetName: "x", sectionTitles: [#"q"t\"#], limit: 1)
        XCTAssertTrue(titled.contains(#"property sectionTitles : {"q\"t\\"}"#), titled)
    }

    func testRestoreRunsAfterTheErrorHandlerSoBothPathsReachIt() {
        let text = script()
        let handler = position("on error errorMessage number errorNumber", in: text)
        let end = position(SmartMailboxScriptBuilder.mainEndMarker, in: text)
        let reselect = position("set selected mailboxes of message viewer 1 to recordedSelection", in: text)
        let collapse = position("if expandedByUs then", in: text)
        let close = position("if openedViewer then", in: text)
        let emit = position("NSJSONSerialization's dataWithJSONObject", in: text)
        XCTAssertLessThan(handler, end)
        // Restore order: reselect, then collapse (collapsing deselects), then close the window.
        XCTAssertLessThan(end, reselect)
        XCTAssertLessThan(reselect, collapse)
        XCTAssertLessThan(collapse, close)
        XCTAssertLessThan(close, emit)
        // Nothing in the main body leaves the script early, past the restore.
        XCTAssertFalse(mainBody(text).contains("return"), String(mainBody(text)))
        // A failing restore step is reported, not thrown.
        XCTAssertTrue(text.contains("set selectionRestored to false"), text)
        XCTAssertTrue(text.contains("set uiRestored to false"), text)
    }

    func testReadsTheMessagesAndTheTitleForTheCrossCheck() {
        let text = script()
        for needle in ["visible messages of message viewer 1", "selected mailboxes of message viewer 1",
                       "date received of", "timeIntervalSince1970", "\"visible_count\"", "\"title\"",
                       "\"selection_restored\"", "\"ui_restored\"", "\"status\"", "\"error_number\""] {
            XCTAssertTrue(text.contains(needle), "missing \(needle)")
        }
    }

    /// Compile only: `osacompile` parses the script and writes a compiled file; it never runs
    /// it, so nothing reaches Mail or System Events.
    func testTheScriptCompiles() throws {
        let osacompile = "/usr/bin/osacompile"
        guard FileManager.default.isExecutableFile(atPath: osacompile) else {
            throw XCTSkip("osacompile is not available on this host")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("smart763-osacompile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("messages.applescript")
        try script(name: #"q"uote\back 測試"#).write(to: source, atomically: true, encoding: .utf8)
        let errorURL = dir.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: errorURL.path, contents: nil)
        let errorHandle = try FileHandle(forWritingTo: errorURL)
        defer { try? errorHandle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: osacompile)
        process.arguments = ["-o", dir.appendingPathComponent("messages.scpt").path, source.path]
        process.standardError = errorHandle
        process.standardOutput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        guard done.wait(timeout: .now() + 30) == .success else {
            process.terminate()
            throw XCTSkip("osacompile did not finish within 30 s")
        }
        let stderr = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, stderr)
    }
}
