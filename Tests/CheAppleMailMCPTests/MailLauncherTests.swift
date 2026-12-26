import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #887 — `create_draft` opens Mail when it is not running. No test here opens the real Mail.
final class MailLauncherTests: XCTestCase {
    /// A Mail that is listed as soon as it is launched and finishes starting `startsAfter` seconds later (never
    /// when nil), on a clock only the waits and the launch request advance.
    private final class FakeMail: @unchecked Sendable {
        var running: Bool
        var startsAfter: TimeInterval?
        var refusal: MailLauncher.Failure?
        var launchTakes: TimeInterval = 0
        /// Closes Mail when set; the next launch opens it again.
        var closes = false
        private(set) var launches = 0
        private(set) var permissionReads = 0
        private(set) var clock: TimeInterval = 100
        private var launchedAt: TimeInterval?

        init(running: Bool, startsAfter: TimeInterval? = 0) { self.running = running; self.startsAfter = startsAfter }

        private var finished: Bool {
            if closes { return false }
            if running { return true }
            guard let launchedAt, let startsAfter else { return false }
            return clock >= launchedAt + startsAfter
        }

        var environment: MailLauncher.Environment {
            MailLauncher.Environment(
                isRunning: { !self.closes && (self.running || self.launchedAt != nil) },
                hasFinishedLaunching: { self.finished },
                permission: {
                    self.permissionReads += 1
                    XCTAssertTrue(self.finished, "the real check would not return here")
                    return noErr
                },
                launch: { timeout in
                    XCTAssertLessThanOrEqual(timeout, MailLauncher.limit)
                    self.launches += 1
                    if let refusal = self.refusal { throw refusal }
                    self.clock += self.launchTakes
                    self.launchedAt = self.clock
                    self.closes = false
                },
                now: { self.clock }, sleep: { self.clock += $0 })
        }

        /// Listed, but still launching when the call arrives.
        func startLaunching() { launchedAt = clock }
    }

    // MARK: the step itself

    // spec-example: message-composition / a running Mail is not opened again
    func testARunningMailIsNotOpenedAgain() async throws {
        let mail = FakeMail(running: true)
        XCTAssertEqual(try MailLauncher.openIfNotRunning(mail.environment), .alreadyReady)
        XCTAssertEqual(mail.launches, 0)
        let text = try await call(mail, script: { _ in "Draft created successfully" })
        XCTAssertFalse(text.contains("was opened"), text)
    }

    func testAClosedMailIsOpenedOnceAndWaitedFor() throws {
        let mail = FakeMail(running: false, startsAfter: 3)
        XCTAssertEqual(try MailLauncher.openIfNotRunning(mail.environment), .opened)
        XCTAssertEqual(mail.launches, 1)
        XCTAssertEqual(mail.clock, 103, accuracy: 2 * MailLauncher.pollInterval)
    }

    func testAMailThatIsStillLaunchingIsWaitedForAndNotOpened() throws {
        let mail = FakeMail(running: false, startsAfter: 3)
        mail.startLaunching()
        XCTAssertEqual(try MailLauncher.openIfNotRunning(mail.environment), .waited)
        XCTAssertEqual(mail.launches, 0)
        XCTAssertEqual(mail.clock, 103, accuracy: 2 * MailLauncher.pollInterval)
    }

    // spec-example: message-composition / a Mail stuck in its launch does not outlast the limit
    func testAMailStuckInItsLaunchEndsAtTheLimit() {
        let mail = FakeMail(running: false, startsAfter: nil)
        mail.launchTakes = 5   // the launch request counts towards the limit
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment)) {
            XCTAssertEqual($0.localizedDescription, "Mail was not running, so this call opened it, but it was not ready within 20 seconds; its window may be waiting for an answer.")
        }
        XCTAssertEqual(mail.launches, 1, "no second launch request")
        XCTAssertEqual(mail.permissionReads, 0)
        XCTAssertEqual(mail.clock, 100 + MailLauncher.limit, accuracy: 2 * MailLauncher.pollInterval)
    }

    /// Someone else opened Mail: the error must not say that it was closed, or that this call opened it.
    func testAMailStuckInSomeoneElsesLaunchIsReportedAsStarting() {
        let mail = FakeMail(running: false, startsAfter: nil)
        mail.startLaunching()
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment)) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("Mail is starting, but it was not ready within 20 seconds"), $0.localizedDescription)
        }
        XCTAssertEqual(mail.launches, 0)
    }

    func testAListedMailThatAppleEventsDoNotFindIsNotReady() {
        var environment = FakeMail(running: true).environment
        environment.permission = { OSStatus(procNotFound) }
        XCTAssertFalse(environment.isReady())
        environment.permission = { OSStatus(errAEEventNotPermitted) }
        XCTAssertTrue(environment.isReady(), "a denied permission is reported by the next step, not waited for")
    }

    func testARefusedLaunchEndsAtOnce() {
        let mail = FakeMail(running: false)
        mail.refusal = MailLauncher.Failure(reason: "macOS did not find the application.")
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment)) { XCTAssertEqual($0 as? MailLauncher.Failure, mail.refusal) }
        XCTAssertEqual(mail.clock, 100)
    }

    func testAMailThatClosedAgainIsNotOpenedASecondTime() {
        let mail = FakeMail(running: false)
        XCTAssertThrowsError(try MailLauncher.openIfNotRunning(mail.environment, mayLaunch: false)) {
            XCTAssertTrue($0.localizedDescription.contains("closed again"), $0.localizedDescription)
        }
        XCTAssertEqual(mail.launches, 0)
    }

    /// LaunchServices is asked not to bring Mail to the front; only the source can show it without opening Mail.
    func testTheLaunchDoesNotActivateMail() throws {
        let source = try String(contentsOf: Self.sources.appendingPathComponent("MailLauncher.swift"), encoding: .utf8)
        XCTAssertEqual(source.components(separatedBy: "configuration.activates = false").count, 2)
        XCTAssertEqual(source.components(separatedBy: ".activates").count, 2)
    }

    private static let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Sources/CheAppleMailMCP")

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
                        opening: MailOpening = MailOpening(), isReply: Bool = false, readable: Bool = true, configure: (inout DirectDraftPath) -> Void = { _ in },
                        gui: () async throws -> String = { "GUI" }) async throws -> String {
        var path = DirectDraftPath(
            controller: mail,
            reader: !readable ? nil : try EnvelopeIndexReader(databasePath: store.databasePath,
                                            accountMapping: [FixtureDraftStore.account: FixtureDraftStore.sender]),
            enabled: true, databasePath: store.databasePath, mailInfoPlist: store.mailInfoPlist.path)
        path.opening = opening
        path.macOSMajorVersion = 27
        path.uploadDeadline = 1
        path.accountUUIDs = { _ in [FixtureDraftStore.account] }
        path.accountSignatureIDs = { _ in [] }
        configure(&path)
        let ready = path
        return try await DirectDraftPath.createDraft(csvPath: nil, directEnabled: true, format: format, isReply: isReply, direct: {
            await ready.attempt(to: ["a@example.invalid"], subject: subject, body: "Fixture body", cc: nil, bcc: nil,
                                attachments: nil, format: format, fromAddress: FixtureDraftStore.sender)
        }, gui: gui)
    }

    // spec-example: message-composition / the direct write opens a closed Mail and says so
    func testTheDirectWriteOpensMailAndSaysSo() async throws {
        let mail = FakeDirectDraftMail { [store] in try store!.markUploaded($0) }
        mail.opens = .success(.opened)
        let text = try await direct(mail)
        XCTAssertTrue(text.hasPrefix("Draft created successfully"), text)
        XCTAssertTrue(text.contains(MailOpening.note), text)
        XCTAssertEqual(mail.openRequests, 1)
    }

    func testARunningMailIsNotMentioned() async throws {
        let text = try await direct(FakeDirectDraftMail { [store] in try store!.markUploaded($0) })
        XCTAssertFalse(text.contains("was opened"), text)
    }

    // spec-example: message-composition / a Mail that does not start ends the call
    func testAMailThatDoesNotStartEndsTheCallInEveryFormat() async throws {
        for format in [BodyFormat.plain, .markdown] {
            let before = try store.rowCounts()
            let mail = FakeDirectDraftMail { _ in XCTFail("nothing to upload") }
            mail.opens = .failure(MailLauncher.Failure(reason: "Mail was not ready."))
            do {
                _ = try await direct(mail, format: format, gui: { XCTFail("the GUI path needs Mail too"); return "" })
                XCTFail("expected the refusal")
            } catch MailError.operationFailed(let message) {
                XCTAssertEqual(message, "create_draft did not create this draft: Mail was not ready. Nothing was written. "
                    + "Make sure that Mail is open and ready, then call again."
                    + (format == .plain ? "" : " Without Mail, transport: \"imap\" can write format \"markdown\" for an account set up for it."))
            }
            XCTAssertEqual(mail.mailboxRequests, 0)
            XCTAssertEqual(try store.rowCounts(), before)
            XCTAssertEqual(try store.emlxFiles(), [])
        }
    }

    // spec-example: message-composition / a refused call does not open Mail
    func testACallRefusedWithoutMailDoesNotOpenIt() async throws {
        let mail = FakeDirectDraftMail { _ in }
        let text = try await direct(mail, subject: "")
        XCTAssertTrue(text.contains("experimental direct-write not used"), text)
        XCTAssertEqual(mail.openRequests, 0)
        // Gates 1 to 4 need no Mail either.
        let gates: [(String, (inout DirectDraftPath) -> Void)] = [
            ("1 version", { $0.macOSMajorVersion = 26 }), ("2 account", { $0.accountUUIDs = { _ in [] } }),
            ("3 signature", { $0.accountSignatureIDs = { _ in ["S"] } })]
        for (gate, configure) in gates {
            _ = try await direct(mail, configure: configure)
            XCTAssertEqual(mail.openRequests, 0, gate)
        }
        _ = try await direct(mail, readable: false)
        XCTAssertEqual(mail.openRequests, 0, "4 index")
    }

    /// Mail may rewrite its account and signature lists while it starts: gates 2 and 3 are judged again.
    func testGatesTwoAndThreeAreJudgedAgainAfterMailWasOpened() async throws {
        for start in [MailLauncher.Start.opened, .waited] {
        let changes: [(String, (inout DirectDraftPath, FakeDirectDraftMail) -> Void)] = [
            ("changed while Mail started", { path, mail in path.accountUUIDs = { _ in mail.openRequests == 0 ? [FixtureDraftStore.account] : ["x", "y"] } }),
            ("signature", { path, mail in path.accountSignatureIDs = { _ in mail.openRequests == 0 ? [] : ["S"] } })]
        for (reason, change) in changes {
            let before = try store.rowCounts()
            let mail = FakeDirectDraftMail { _ in XCTFail("nothing to upload") }
            mail.opens = .success(start)
            let text = try await direct(mail, configure: { change(&$0, mail) })
            XCTAssertTrue(text.contains("experimental direct-write not used") && text.contains(reason), text)
            XCTAssertEqual(mail.mailboxRequests, 0)
            XCTAssertEqual(try store.rowCounts(), before)
        }
        }
    }

    /// The insert failed and was rolled back, and then Mail cannot be used: something was written before.
    func testARolledBackInsertIsNotReportedAsNothingWritten() {
        let opening = MailOpening()
        opening.recordReversedWrite(uploadRequested: false)
        let message = opening.refusal(MailLauncher.Failure(reason: "Mail closed again.")).localizedDescription
        XCTAssertFalse(message.contains("othing was written"), message)
        XCTAssertTrue(message.contains("rolled back") && message.contains("no upload was requested") && message.contains("call again"), message)
    }

    // spec-example: message-composition / a write reversed before Mail closed is not reported as nothing written
    func testAReversedWriteIsNotReportedAsNothingWritten() async throws {
        let launcher = FakeMail(running: false, startsAfter: nil)
        let mail = FakeDirectDraftMail { _ in throw MailError.scriptFailed(message: "fixture: Mail quit", code: -600) }
        let opening = MailOpening()
        await MailController.shared.setTestSeams(scriptRunner: { _ in XCTFail("no script"); return "" }, refusal: { nil }, mailLauncher: launcher.environment)
        do {
            _ = try await direct(mail, opening: opening, gui: {
                try await MailController.shared.createDraft(to: ["a@example.invalid"], subject: "s", body: "b", opening: opening)
            })
            XCTFail("expected the error")
        } catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("check the Drafts mailbox"), message)
            XCTAssertTrue(message.contains("was not ready within"), message)
            for claim in ["othing was written", "did not create", "call again"] { XCTAssertFalse(message.contains(claim), message) }
        }
    }

    /// The direct write opened Mail and Mail closed again: the GUI path does not open it a second time.
    func testOneCallAsksForAtMostOneLaunch() async throws {
        let launcher = FakeMail(running: false)
        let opening = MailOpening()
        opening.record(.opened)
        await MailController.shared.setTestSeams(scriptRunner: { _ in XCTFail("no script"); return "" }, refusal: { nil }, mailLauncher: launcher.environment)
        do {
            _ = try await MailController.shared.createDraft(to: ["a@example.invalid"], subject: "s", body: "b", opening: opening)
            XCTFail("expected the error")
        } catch { XCTAssertTrue(error.localizedDescription.contains("closed again"), error.localizedDescription) }
        XCTAssertEqual(launcher.launches, 0)
    }

    /// The direct write opened Mail and then stopped at a later gate: the GUI path's result still says so.
    func testTheNoteSurvivesTheMoveToTheGUIPath() async throws {
        let mail = FakeDirectDraftMail { _ in }
        mail.opens = .success(.opened)
        mail.unconfirmed = ["drafts"]
        let opening = MailOpening()
        let text = try await direct(mail, opening: opening, gui: { "GUI" + opening.disclosure })
        XCTAssertTrue(text.hasPrefix("GUI" + MailOpening.note + " [experimental direct-write not used:"), text)
    }

    // MARK: the GUI path

    private func gui(_ launcher: FakeMail?, subject: String = "s", opening: MailOpening?,
                     script: @escaping @Sendable (String) throws -> String = { _ in "Draft created successfully" }) async throws -> String {
        let controller = MailController.shared
        await controller.setTestSeams(scriptRunner: script, refusal: { nil }, mailLauncher: launcher?.environment)
        return try await controller.createDraft(to: ["a@example.invalid"], subject: subject, body: "b", opening: opening)
    }

    // spec-example: message-composition / the GUI path opens a closed Mail before its first script
    func testTheGUIPathOpensMailBeforeItsFirstScript() async throws {
        let mail = FakeMail(running: false, startsAfter: 1)
        let opening = MailOpening()
        nonisolated(unsafe) var scripts = 0
        _ = try await gui(mail, opening: opening, script: { _ in
            scripts += 1
            XCTAssertEqual(mail.launches, 1, "opened before the script")
            return "Draft created successfully"
        })
        XCTAssertGreaterThan(scripts, 0)
        XCTAssertEqual(opening.disclosure, MailOpening.note)
    }

    // spec-example: message-composition / an old window that comes back late is waited for
    func testTheGUIPathWaitsForWindowsThatComeBackLate() async throws {
        let mail = FakeMail(running: false)
        let opening = MailOpening()
        nonisolated(unsafe) var composeAt: TimeInterval?
        _ = try await gui(mail, opening: opening, script: { script in
            if script.contains("id of every window) as text") { return mail.clock < 102 ? "1" : "1, 2" }
            if composeAt == nil { composeAt = mail.clock }
            return "Draft created successfully"
        })
        XCTAssertEqual(try XCTUnwrap(composeAt), 105, accuracy: 0.6)
    }

    func testAWindowListThatKeepsChangingIsNotWaitedForWithoutEnd() async throws {
        let mail = FakeMail(running: false)
        var looks = 0
        MailLauncher.waitForRestoredWindows(mail.environment) { _ in looks += 1; return "\(looks)" }
        XCTAssertEqual(mail.clock, 110, accuracy: 0.6)
    }

    /// Mail was still starting when the call arrived: its old windows are waited for as well.
    func testTheWindowsOfAMailSomeoneElseOpenedAreWaitedFor() async throws {
        let mail = FakeMail(running: false, startsAfter: 1)
        mail.startLaunching()
        let opening = MailOpening()
        nonisolated(unsafe) var looks = 0
        _ = try await gui(mail, opening: opening, script: { script in
            if script.contains("id of every window) as text") { looks += 1; return "1" }
            return "Draft created successfully"
        })
        XCTAssertGreaterThan(looks, 1)
        XCTAssertEqual(opening.disclosure, "", "this call did not open it")
    }

    func testAFailedLookAtTheWindowsDoesNotEndTheCall() async throws {
        let mail = FakeMail(running: false)
        nonisolated(unsafe) var looks = 0
        let text = try await gui(mail, opening: MailOpening(), script: { script in
            if script.contains("id of every window) as text") { looks += 1; throw MailError.scriptFailed(message: "fixture", code: -1712) }
            return "Draft created successfully"
        })
        XCTAssertTrue(text.contains("Draft created successfully"), text)
        XCTAssertEqual(looks, 1)
    }

    func testARunningMailsWindowsAreNotWaitedFor() async throws {
        let mail = FakeMail(running: true)
        _ = try await gui(mail, opening: MailOpening(), script: { script in
            XCTAssertFalse(script.contains("id of every window) as text"))
            return "Draft created successfully"
        })
        XCTAssertEqual(mail.clock, 100)
    }

    func testTheGUIPathRunsNoScriptWhenMailDoesNotStart() async throws {
        do {
            _ = try await gui(FakeMail(running: false, startsAfter: nil), opening: MailOpening(), script: { _ in XCTFail("no script"); return "" })
            XCTFail("expected the refusal")
        } catch MailError.operationFailed(let message) {
            XCTAssertTrue(message.contains("was not ready within 20 seconds"), message)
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
        do { _ = try await MailController.shared.openMailIfNotRunning(mayLaunch: true); XCTFail("expected the refusal") }
        catch { XCTAssertTrue(error.localizedDescription.contains("#362"), error.localizedDescription) }
    }

    // MARK: the tool call

    /// One `create_draft` call through the server, without the direct write.
    private func call(_ mail: FakeMail, script: @escaping @Sendable (String) throws -> String) async throws -> String {
        try XCTSkipIf(DirectDraft.isEnabled, "the variable is set in this environment")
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
        opening.record(.opened); opening.record(.alreadyReady)
        XCTAssertEqual(opening.disclosing(MailError.operationFailed("x")).localizedDescription, "x" + MailOpening.note)
        guard case MailError.scriptFailed(let message, let code) = opening.disclosing(MailError.scriptFailed(message: "y", code: -1743)) else { return XCTFail() }
        XCTAssertEqual(message, "y" + MailOpening.note)
        XCTAssertEqual(code, -1743, "the code keeps its meaning")
        guard case MailError.scriptTimedOut = opening.disclosing(MailError.scriptTimedOut(seconds: 1, automationGranted: true)) else { return XCTFail() }
    }

    /// The other tools keep the refusal: `create_draft` is the only caller of the step.
    func testOnlyCreateDraftOpensMail() throws {
        var callers: [String] = [], launchers: [String] = [], records: [String] = []
        for case let file as URL in FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil)! where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") where !line.contains("func ") && !line.contains("//") {
                if line.contains("openMailIfNotRunning(") { callers.append(file.lastPathComponent) }
                if line.contains("MailLauncher.openIfNotRunning") || line.contains("openApplication(") { launchers.append(file.lastPathComponent) }
                if line.contains("opening: opening") || line.contains("MailOpening()") { records.append(file.lastPathComponent) }
            }
        }
        XCTAssertEqual(launchers.sorted(), ["MailController.swift", "MailController.swift", "MailLauncher.swift"])
        XCTAssertEqual(records.sorted(), ["DirectDraftPath.swift", "Server.swift"], "one record per create_draft call, handed to one call")
        XCTAssertEqual(callers.sorted(), ["DirectDraftPath.swift", "MailController.swift"])
    }
}
