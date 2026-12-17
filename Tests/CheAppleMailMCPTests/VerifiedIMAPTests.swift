import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

final class VerifiedIMAPTests: XCTestCase {
    private let target = LocalIMAPIdentity(accountID: "11111111-1111-4111-8111-111111111111", mailbox: "INBOX",
                                           uid: 501, uidValidity: 700, messageID: "<one@example.invalid>")

    // The session is driven by a single operation at a time. Inspect only after it has returned.
    final class Fixture: VerifiedIMAPSession, @unchecked Sendable {
        struct Closed: Error {}
        var boxes = IMAPMutationMailboxes(selectable: ["INBOX", "Archive", "Bin"], trash: ["Bin"],
                                          move: true, uidPlus: true)
        var source = [IMAPMutationMessage(uid: 501, messageID: "<one@example.invalid>",
                                          seen: false, flagged: true, deleted: false)]
        var destination: [IMAPMutationMessage] = []
        var selected = ""
        var generation: UInt32 = 700
        var destinationGeneration: UInt32 = 800
        var lockMailbox = false
        var ignoreWrite = false
        var loseResponse = false
        var keepSource = false
        var lostReadback = false
        var corruptCopy = false
        var generationChanges = false
        var wrongMapping = false
        var noMapping = false
        var moveLeavesUID = false
        var draftRole = "INBOX"
        /// The drafts mailbox lookup refuses with this text (a SPECIAL-USE spelling, #781).
        var draftsRefusal: String?
        var didClose = false
        var calls: [String] = []
        var writes: [String] = []

        func mutationMailboxes(needTrash: Bool) async throws -> IMAPMutationMailboxes { boxes }
        func selectForMutation(_ name: String) async throws -> UInt32 {
            calls.append("select \(name)")
            if lockMailbox || (!writes.isEmpty && lostReadback) { throw Closed() }
            selected = name
            if generationChanges && !writes.isEmpty { return 99 }
            return name == "INBOX" ? generation : destinationGeneration
        }
        func mutationMatches(_ messageID: String) async throws -> [IMAPMutationMessage] {
            calls.append("search \(selected)")
            return selected == "INBOX" ? source : destination
        }
        func mutationContainsUID(_ uid: UInt32) async throws -> Bool {
            moveLeavesUID || (selected == "INBOX" ? source : destination).contains { $0.uid == uid }
        }
        func changeFlag(_ flag: IMAPMutationFlag, value: Bool, uid: UInt32) async throws {
            writes.append("\(selected) \(uid) \(flag.rawValue) \(value)")
            if loseResponse { throw Closed() }
            if ignoreWrite { return }
            guard let i = source.firstIndex(where: { $0.uid == uid }) else { throw Closed() }
            if flag == .seen { source[i].seen = value } else { source[i].flagged = value }
        }
        func transferUID(_ uid: UInt32, destination name: String, move: Bool) async throws -> IMAPTransferReceipt? {
            writes.append("\(selected) \(uid) \(move ? "move" : "copy") \(name)")
            if loseResponse { throw Closed() }
            guard let first = source.first else { throw Closed() }
            destination = [IMAPMutationMessage(uid: 601, messageID: corruptCopy ? "<x@example.invalid>" : first.messageID,
                                               seen: first.seen, flagged: first.flagged, deleted: false)]
            if move && !keepSource { source.removeAll() }
            if noMapping { return nil }
            return IMAPTransferReceipt(sourceUID: wrongMapping ? 502 : uid, destinationUID: 601,
                                       destinationValidity: 800)
        }
    }

    private func refuse(_ fixture: Fixture, _ action: IMAPMessageAction,
                        file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await VerifiedIMAP.perform(action, on: target, using: fixture)
            XCTFail("expected a pre-write refusal", file: file, line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("IMAP_"), error.localizedDescription,
                          file: file, line: line)
        }
        XCTAssertEqual(fixture.writes, [], file: file, line: line)
    }

    // spectra-scenario: verified-imap-mutations / A stale generation stops the write
    // spectra-scenario: verified-imap-mutations / A stale generation stops the write / Changed generation
    func testRefusesWrongGenerationUIDMessageIDOrAmbiguousSearchBeforeWriting() async {
        let cases: [(Fixture) -> Void] = [
            { $0.generation = 701 }, { $0.source[0].uid = 500 },
            { $0.source[0].messageID = "<other@example.invalid>" },
            { $0.source[0].messageID = "<ONE@example.invalid>" },
            { $0.source[0].deleted = true }, { $0.source = [] },
            { $0.source.append($0.source[0]) }, { $0.lockMailbox = true },
            { $0.boxes.selectable.removeFirst() }, { $0.boxes.selectable.append("INBOX") }
        ]
        for update in cases {
            let f = Fixture()
            update(f)
            await refuse(f, .flag(.seen, true))
        }
    }

    func testFlagEditsOnlyTheIntendedBitAndRechecksIt() async throws {
        let f = Fixture()
        for (action, expected) in [
            (IMAPMessageAction.flag(.seen, true), IMAPMutationOutcome.confirmed),
            (.flag(.seen, true), .unchanged), (.flag(.flagged, false), .confirmed),
            (.flag(.seen, false), .confirmed), (.flag(.flagged, true), .confirmed)
        ] {
            let actual = try await VerifiedIMAP.perform(action, on: target, using: f)
            XCTAssertEqual(actual, expected)
        }
        XCTAssertEqual(f.writes, ["INBOX 501 seen true", "INBOX 501 flagged false",
                                  "INBOX 501 seen false", "INBOX 501 flagged true"])
        XCTAssertFalse(f.source[0].seen)
        XCTAssertTrue(f.source[0].flagged)
    }

    func testAConcurrentLocalChangeStopsTheVerifiedRemoteOperation() async throws {
        for action in [IMAPMessageAction.flag(.seen, true), .copy("Archive"), .move("Archive"), .trash] {
            let f = Fixture()
            do {
                _ = try await VerifiedIMAP.perform(action, on: target, using: f) { throw Fixture.Closed() }
                XCTFail("a stale local mapping cannot authorize dispatch")
            } catch is IMAPRefusal {}
            XCTAssertTrue(f.calls.contains("search INBOX"))
            XCTAssertTrue(f.writes.isEmpty)
        }
    }

    // spectra-scenario: verified-imap-mutations / Lost response during a flag change
    func testChangedGenerationDeniedOrLostReadbackNeverRepeatsAnUncertainWrite() async throws {
        let failures: [(Fixture) -> Void] = [
            { $0.loseResponse = true }, { $0.ignoreWrite = true },
            { $0.lostReadback = true }, { $0.generationChanges = true }
        ]
        for failure in failures {
            let f = Fixture()
            failure(f)
            let result = try await VerifiedIMAP.perform(.flag(.seen, true), on: target, using: f)
            XCTAssertEqual(result, .unknown)
            XCTAssertEqual(f.writes.count, 1)
        }
    }

    // spectra-scenario: verified-imap-mutations / Transfer completion and partial outcomes
    func testNativeCopyMoveAndTrashEachUseOneVerifiedUIDAndDestination() async throws {
        for (operation, command) in [(IMAPMessageAction.copy("Archive"), "copy Archive"),
                                     (.move("Archive"), "move Archive"), (.trash, "move Bin")] {
            let f = Fixture()
            let result = try await VerifiedIMAP.perform(operation, on: target, using: f)
            XCTAssertEqual(result, .confirmed)
            XCTAssertEqual(f.writes, ["INBOX 501 \(command)"])
            XCTAssertEqual(f.destination.first?.uid, 601)
            XCTAssertEqual(f.source.count, operation == .copy("Archive") ? 1 : 0)
        }
    }

    func testTransferRefusesAmbiguousMissingAndUnsupportedDestinations() async {
        for action in [IMAPMessageAction.copy("INBOX"), .copy("Missing"), .move("inbox"), .move("Archive ")] {
            await refuse(Fixture(), action)
        }
        let f = Fixture()
        f.boxes.move = false
        await refuse(f, .move("Archive"))
        await refuse(f, .trash)
        f.boxes.move = true
        f.boxes.uidPlus = false
        await refuse(f, .copy("Archive"))
        f.boxes.uidPlus = true
        for trash in [[], ["Bin", "Archive"], ["INBOX"], ["Missing"]] {
            f.boxes.trash = trash
            await refuse(f, .trash)
        }
        f.destination = f.source
        await refuse(f, .copy("Archive"))
    }

    func testBadReceiptWrongCopyAndSurvivingSourceCannotBeReportedAsConfirmed() async throws {
        let failures: [(Fixture) -> Void] = [
            { $0.loseResponse = true }, { $0.wrongMapping = true }, { $0.corruptCopy = true },
            { $0.keepSource = true }, { $0.noMapping = true }, { $0.moveLeavesUID = true },
            { $0.generationChanges = true }, { $0.destinationGeneration = 801 }
        ]
        for failure in failures {
            let f = Fixture()
            failure(f)
            let result = try await VerifiedIMAP.perform(.move("Archive"), on: target, using: f)
            XCTAssertEqual(result, .unknown)
            XCTAssertEqual(f.writes.count, 1)
        }
    }
}

extension VerifiedIMAPTests.Fixture: DirectTransportSession {
    func draftsMailbox() async throws -> String {
        if let draftsRefusal { throw SendDraftRefusal(description: draftsRefusal) }
        return draftRole
    }
    func sentMailbox() async throws -> String { throw Closed() }
    func drafts(withMessageID messageID: String, in mailbox: String) async throws -> [DraftSummary] { throw Closed() }
    func drafts(withSubjectContaining subject: String, in mailbox: String) async throws -> [DraftSummary] { throw Closed() }
    func fetchDraft(_ summary: DraftSummary, in mailbox: String) async throws -> FetchedDraft { throw Closed() }
    func sentCopyExists(messageID: String, in mailbox: String) async throws -> Bool { throw Closed() }
    func prepareSubmission() async throws { XCTFail("No SMTP preparation"); throw Closed() }
    func submit(_ message: Data, from sender: String, to recipients: [String]) async -> SubmitOutcome {
        XCTFail("No SMTP"); return .unknown(detail: "unexpected")
    }
    func appendSentCopy(_ message: Data, to mailbox: String) async throws { throw Closed() }
    func appendDraft(_ message: Data, to mailbox: String) async -> AppendOutcome {
        XCTFail("No APPEND"); return .unknown(detail: "unexpected")
    }
    func canExpungeOneMessage() async -> Bool { false }
    func removeDraft(_ draft: FetchedDraft, in mailbox: String) async throws { XCTFail("No permanent deletion"); throw Closed() }
    func close() async { didClose = true }
}
