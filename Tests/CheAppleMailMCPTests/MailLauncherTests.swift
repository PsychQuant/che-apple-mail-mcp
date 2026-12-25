import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #887 — `create_draft` opens Mail when it is not running. No test here opens the real Mail.
final class MailLauncherTests: XCTestCase {
    /// A Mail that appears `startsAfter` seconds after the launch request, on a clock only the waits advance.
    private final class FakeMail: @unchecked Sendable {
        var running: Bool
        var startsAfter: TimeInterval?
        var refusal: MailLauncher.Failure?
        private(set) var launches = 0
        private(set) var clock: TimeInterval = 100
        private var launchedAt: TimeInterval?

        init(running: Bool, startsAfter: TimeInterval? = 0) { self.running = running; self.startsAfter = startsAfter }

        private var isUp: Bool {
            if running { return true }
            guard let launchedAt, let startsAfter else { return false }
            return clock >= launchedAt + startsAfter
        }

        var environment: MailLauncher.Environment {
            MailLauncher.Environment(
                isRunning: { self.isUp }, isReady: { self.isUp },
                launch: { _ in
                    self.launches += 1
                    if let refusal = self.refusal { throw refusal }
                    self.launchedAt = self.clock
                },
                now: { self.clock }, sleep: { self.clock += $0 })
        }
    }

    // MARK: the step itself

    // spec-example: message-composition / a running Mail is not opened again
    func testARunningMailIsNotOpenedAgain() throws {
        let mail = FakeMail(running: true)
        XCTAssertFalse(try MailLauncher.openIfNotRunning(mail.environment))
        XCTAssertEqual(mail.launches, 0)
    }

    func testAClosedMailIsOpenedOnceAndWaitedFor() throws {
        let mail = FakeMail(running: false, startsAfter: 3)
        XCTAssertTrue(try MailLauncher.openIfNotRunning(mail.environment))
        XCTAssertEqual(mail.launches, 1)
        XCTAssertEqual(mail.clock, 103, accuracy: 2 * MailLauncher.pollInterval)
    }

    func testAMailThatDoesNotStartEndsAtTheLimit() {
        let mail = FakeMail(running: false, startsAfter: nil)
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment)) {
            XCTAssertEqual($0.localizedDescription, "Mail is not running, and it did not start within 20 seconds of being opened.")
        }
        XCTAssertEqual(mail.launches, 1, "no second launch request")
        XCTAssertEqual(mail.clock, 100 + MailLauncher.limit, accuracy: 2 * MailLauncher.pollInterval)
    }

    func testARefusedLaunchEndsAtOnce() {
        let mail = FakeMail(running: false)
        mail.refusal = MailLauncher.Failure(reason: "macOS did not find the application.")
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment)) { XCTAssertEqual($0 as? MailLauncher.Failure, mail.refusal) }
        XCTAssertEqual(mail.clock, 100)
    }

    // MARK: the direct write

    private var store: FixtureDraftStore!
    private var originalMailRoot: String?

    override func setUp() async throws {
        store = try FixtureDraftStore()
        originalMailRoot = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = store.mailRoot.path
        // Nothing below may reach the real Mail folder; a run with the override lost must not start.
        XCTAssertEqual(EnvelopeIndexReader.mailStoragePath, store.mailRoot.path)
    }

    override func tearDown() async throws {
        await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil)
        EnvelopeIndexReader.mailStoragePathOverride = originalMailRoot
        store.remove()
        store = nil
    }

    private func direct(_ mail: FakeDirectDraftMail, subject: String = "Fixture subject", format: BodyFormat = .plain,
                        opening: MailOpening = MailOpening(), gui: () async throws -> String = { "GUI" }) async throws -> String {
        var path = DirectDraftPath(
            controller: mail,
            reader: try EnvelopeIndexReader(databasePath: store.databasePath,
                                            accountMapping: [FixtureDraftStore.account: FixtureDraftStore.sender]),
            enabled: true, databasePath: store.databasePath, mailInfoPlist: store.mailInfoPlist.path)
        path.opening = opening
        path.macOSMajorVersion = 27
        path.uploadDeadline = 1
        path.accountUUIDs = { _ in [FixtureDraftStore.account] }
        path.accountSignatureIDs = { _ in [] }
        let ready = path
        return try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: format, direct: {
            await ready.attempt(to: ["a@example.invalid"], subject: subject, body: "Fixture body", cc: nil, bcc: nil,
                                attachments: nil, format: format, fromAddress: FixtureDraftStore.sender)
        }, gui: gui)
    }

    // spec-example: message-composition / the direct write opens a closed Mail and says so
    func testTheDirectWriteOpensMailAndSaysSo() async throws {
        let mail = FakeDirectDraftMail { try self.store.markUploaded($0) }
        mail.opens = .success(true)
        let text = try await direct(mail)
        XCTAssertTrue(text.hasPrefix("Draft created successfully"), text)
        XCTAssertTrue(text.contains(MailOpening.note), text)
        XCTAssertEqual(mail.openRequests, 1)
    }

    func testARunningMailIsNotMentioned() async throws {
        let text = try await direct(FakeDirectDraftMail { try self.store.markUploaded($0) })
        XCTAssertFalse(text.contains("was opened"), text)
    }

    // spec-example: message-composition / a Mail that does not start ends the call
    func testAMailThatDoesNotStartEndsTheCallInEveryFormat() async throws {
        for format in [BodyFormat.plain, .markdown] {
            let before = try store.rowCounts()
            let mail = FakeDirectDraftMail { _ in XCTFail("nothing to upload") }
            mail.opens = .failure(MailLauncher.Failure(reason: "it did not start within 20 seconds of being opened."))
            do {
                _ = try await direct(mail, format: format, gui: { XCTFail("the GUI path needs Mail too"); return "" })
                XCTFail("expected the refusal")
            } catch MailError.invalidParameter(let message) {
                XCTAssertEqual(message, "create_draft did not create this draft: Mail is not running, and it did not start within "
                    + "20 seconds of being opened. Nothing was written. Open Mail and call again.")
            }
            XCTAssertEqual(mail.mailboxRequests, 0)
            XCTAssertEqual(try store.rowCounts(), before)
            XCTAssertEqual(try store.emlxFiles(), [])
        }
    }

    // spec-example: message-composition / a refused call does not open Mail
    func testACallRefusedWithoutMailDoesNotOpenIt() async throws {
        let mail = FakeDirectDraftMail { _ in }
        _ = try await direct(mail, subject: "")
        XCTAssertEqual(mail.openRequests, 0)
    }

    /// The direct write opened Mail and then stopped at a later gate: the GUI path's result still says so.
    func testTheNoteSurvivesTheMoveToTheGUIPath() async throws {
        let mail = FakeDirectDraftMail { _ in }
        mail.opens = .success(true)
        mail.unconfirmed = ["drafts"]
        let opening = MailOpening()
        let text = try await direct(mail, opening: opening, gui: { "GUI" + opening.disclosure })
        XCTAssertTrue(text.hasPrefix("GUI" + MailOpening.note + " [experimental direct-write not used:"), text)
    }

    // MARK: the GUI path

    private func gui(_ launcher: FakeMail?, subject: String = "s", opening: MailOpening?,
                     script: @escaping (String) throws -> String = { _ in "Draft created successfully" }) async throws -> String {
        let controller = MailController.shared
        await controller.setTestSeams(scriptRunner: script, refusal: { nil }, mailLauncher: launcher?.environment)
        return try await controller.createDraft(to: ["a@example.invalid"], subject: subject, body: "b", opening: opening)
    }

    // spec-example: message-composition / the GUI path opens a closed Mail before its first script
    func testTheGUIPathOpensMailBeforeItsFirstScript() async throws {
        let mail = FakeMail(running: false, startsAfter: 1)
        let opening = MailOpening()
        _ = try await gui(mail, opening: opening, script: { _ in
            XCTAssertEqual(mail.launches, 1, "opened before the script")
            return "Draft created successfully"
        })
        XCTAssertEqual(opening.disclosure, MailOpening.note)
    }

    func testTheGUIPathRunsNoScriptWhenMailDoesNotStart() async throws {
        do {
            _ = try await gui(FakeMail(running: false, startsAfter: nil), opening: MailOpening(), script: { _ in XCTFail("no script"); return "" })
            XCTFail("expected the refusal")
        } catch MailError.operationFailed(let message) {
            XCTAssertTrue(message.contains("did not start within 20 seconds"), message)
            XCTAssertTrue(message.contains("Nothing was written."), message)
        }
    }

    /// Only a caller that hands in the record may open Mail.
    func testWithoutTheRecordMailIsNotOpened() async throws {
        let mail = FakeMail(running: false)
        _ = try await gui(mail, opening: nil)
        XCTAssertEqual(mail.launches, 0)
    }

    func testARefusedCallOnTheGUIPathDoesNotOpenMail() async throws {
        let mail = FakeMail(running: false)
        let controller = MailController.shared
        await controller.setTestSeams(scriptRunner: { _ in "" }, refusal: { ComposeRefusal.accessibilityNotGranted }, mailLauncher: mail.environment)
        do {
            _ = try await controller.createDraft(to: ["a@example.invalid"], subject: "s", body: "b", opening: MailOpening())
            XCTFail("a refused call")
        } catch {}
        XCTAssertEqual(mail.launches, 0)
    }

    func testARealMailIsNeverOpenedFromAUnitTest() async throws {
        try XCTSkipIf(MailController.liveAppleScriptAllowedInTests, "live scripts are allowed in this run")
        do { _ = try await MailController.shared.openMailIfNotRunning(); XCTFail("expected the refusal") }
        catch { XCTAssertTrue(error.localizedDescription.contains("#362"), error.localizedDescription) }
    }

    // MARK: the tool call

    /// One `create_draft` call through the server, without the direct write.
    private func call(_ mail: FakeMail, script: @escaping (String) throws -> String) async throws -> String {
        let server = try await CheAppleMailMCPServer(databasePath: store.root.appendingPathComponent("none").path,
                                                     classificationDirectory: store.root, accountMapping: [:])
        await MailController.shared.setTestSeams(scriptRunner: script, refusal: { nil }, mailLauncher: mail.environment)
        return try await server.executeToolCall(name: "create_draft", arguments: [
            "to": .array([.string("a@example.invalid")]), "subject": .string("s"), "body": .string("b")])
    }

    // spec-example: message-composition / the tool result and a later error both say that Mail was opened
    func testTheToolCallSaysThatMailWasOpened() async throws {
        let opened = try await call(FakeMail(running: false), script: { _ in "Draft created successfully" })
        XCTAssertTrue(opened.hasSuffix(MailOpening.note), opened)
        let running = try await call(FakeMail(running: true), script: { _ in "Draft created successfully" })
        XCTAssertFalse(running.contains("was opened"), running)
        do {
            _ = try await call(FakeMail(running: false), script: { _ in throw MailError.scriptFailed(message: "fixture", code: -1) })
            XCTFail("expected the script's error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(MailOpening.note), error.localizedDescription)
        }
    }

    // MARK: errors after Mail was opened

    func testAnErrorAfterMailWasOpenedSaysSo() {
        let opening = MailOpening()
        XCTAssertEqual(opening.disclosing(MailError.operationFailed("x")).localizedDescription, "x")
        opening.record(true); opening.record(false)
        XCTAssertEqual(opening.disclosing(MailError.operationFailed("x")).localizedDescription, "x" + MailOpening.note)
        guard case MailError.scriptFailed(let message, let code) = opening.disclosing(MailError.scriptFailed(message: "y", code: -1743)) else { return XCTFail() }
        XCTAssertEqual(message, "y" + MailOpening.note)
        XCTAssertEqual(code, -1743, "the code keeps its meaning")
        guard case MailError.scriptTimedOut = opening.disclosing(MailError.scriptTimedOut(seconds: 1, automationGranted: true)) else { return XCTFail() }
    }

    /// The other tools keep the refusal: `create_draft` is the only caller of the step.
    func testOnlyCreateDraftOpensMail() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/CheAppleMailMCP")
        var callers: [String] = []
        for case let file as URL in FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            where line.contains("openMailIfNotRunning()") && !line.contains("func ") && !line.contains("//") {
                callers.append(file.lastPathComponent)
            }
        }
        XCTAssertEqual(callers.sorted(), ["DirectDraftPath.swift", "MailController.swift"])
    }
}
