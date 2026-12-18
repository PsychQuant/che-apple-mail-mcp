import Foundation
import SwiftMail
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// Exercise the SwiftMail adapter over loopback. This endpoint is always
/// 127.0.0.1 and the credentials are fixed test literals, never Keychain data.
final class VerifiedIMAPWireTests: XCTestCase {
    private enum Problem: Error { case fixture }
    private let identity = LocalIMAPIdentity(accountID: "11111111-1111-4111-8111-111111111111",
        mailbox: "INBOX", uid: 501, uidValidity: 700, messageID: "<one@example.invalid>")

    /// The commands of the last conversation as the client sent them, letter
    /// case kept.
    private var rawTrace: [String] = []

    /// Why the last `exercise` was refused, or nil when it was not.
    private var lastRefusal: String?

    /// What finding the drafts mailbox on the fixture in `mode` gave.
    private func draftsLookup(mode: String) async throws -> (name: String?, refusal: String?) {
        do {
            return (try await withSession(mode: mode) { try await $0.draftsMailbox() }, nil)
        } catch let refused as SendDraftRefusal {
            return (nil, refused.description)
        }
    }

    private func askedForSpecialUse() -> Bool {
        rawTrace.contains { $0.uppercased().hasSuffix("RETURN (SPECIAL-USE)") }
    }

    /// Whether CAPABILITY was sent after the first LIST: the read a deletion
    /// makes before it trusts the listing.
    private func readCapabilitiesAfterListing() -> Bool {
        guard let listed = rawTrace.firstIndex(where: { $0.uppercased().hasPrefix("LIST ") }) else { return false }
        return rawTrace[listed...].contains { $0.uppercased() == "CAPABILITY" }
    }

    private func moves() -> [String] {
        rawTrace.filter { $0.hasPrefix("UID MOVE ") }.map { $0.replacingOccurrences(of: "\"", with: "") }
    }

    /// Runs `body` against a session on the fixture in `mode`, and leaves the
    /// conversation in `rawTrace`.
    private func withSession<T: Sendable>(mode: String,
                                          _ body: @Sendable (SwiftMailSession) async throws -> T) async throws -> T {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/imap_mutations.py")
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", script.path, temp.path, mode]
        python.standardInput = FileHandle.nullDevice
        try python.run()
        defer { if python.isRunning { python.terminate() } }
        let portFile = temp.appendingPathComponent("port")
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        var port: Int?
        while port == nil, python.isRunning && ContinuousClock.now < deadline {
            if let info = try? String(contentsOf: portFile, encoding: .utf8) { port = Int(info) }
            if port == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        guard let port, port > 0 else { throw Problem.fixture }
        let account = DirectTransportConfig.Account(accountID: identity.accountID, address: "fixture@example.invalid",
            smtp: .init(host: "unused.invalid", port: 465), imap: .init(host: "127.0.0.1", port: port),
            sentCopy: .append, allowedFrom: [])
        let client = IMAPServer(host: "127.0.0.1", port: port, transportSecurity: .plainText)
        try await client.connect()
        try await client.login(username: "fixture", password: "test-only")
        let session = SwiftMailSession(account: account, password: "test-only", imap: client)
        let result: Result<T, Error>
        do { result = .success(try await body(session)) } catch { result = .failure(error) }
        await session.close()
        let exitDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while python.isRunning && ContinuousClock.now < exitDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard !python.isRunning, python.terminationReason == .exit, python.terminationStatus == 0 else {
            throw Problem.fixture
        }
        rawTrace = try String(contentsOf: temp.appendingPathComponent("trace"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        return try result.get()
    }

    // spec-example: verified-imap-mutations / Spelling of the capability
    // spectra-scenario: verified-imap-mutations / The capability is advertised in another letter case / Spelling of the capability
    func testASpecialUseCapabilityInAnotherLetterCaseIsRefusedNotGuessed() async throws {
        // Row 1: `Special-Use`, no marks, a mailbox named Trash.
        let odd = try await exercise(.trash, mode: "odd-case-special", expected: nil)
        XCTAssertEqual(odd, [], "a mailbox named Trash is not the Trash mailbox")
        XCTAssertEqual(moves(), [])
        XCTAssertTrue(lastRefusal?.contains("letter case") == true, lastRefusal ?? "no refusal")
        XCTAssertFalse(askedForSpecialUse())
        // Row 2: `Special-Use`, and the plain listing marks Bin. The mark alone is not enough.
        let marked = try await exercise(.trash, mode: "odd-case-marked", expected: nil)
        XCTAssertEqual(marked, [])
        XCTAssertEqual(moves(), [])
        XCTAssertTrue(lastRefusal?.contains("letter case") == true, lastRefusal ?? "no refusal")
        // Row 3: the same spelling, the drafts mailbox.
        let drafts = try await draftsLookup(mode: "odd-case-special")
        XCTAssertNil(drafts.name, "a mailbox was taken for the drafts mailbox because of its name")
        XCTAssertTrue(drafts.refusal?.contains("letter case") == true, drafts.refusal ?? "no refusal")
        XCTAssertFalse(drafts.refusal?.contains("Drafts") == true, "no mailbox name in the refusal")
        XCTAssertFalse(askedForSpecialUse())
        // Row 4: the capabilities cannot be read. That is its own reason.
        let unread = try await draftsLookup(mode: "broken-capability")
        XCTAssertNil(unread.name)
        XCTAssertTrue(unread.refusal?.contains("capabilities could not be read") == true, unread.refusal ?? "no refusal")
        XCTAssertFalse(unread.refusal?.contains("letter case") == true, "a failed read is not a spelling")
        // The same failed read on the Trash side has its own reason too.
        let trashUnread = try await exercise(.trash, mode: "broken-capability", expected: nil)
        XCTAssertEqual(trashUnread, [])
        XCTAssertTrue(lastRefusal?.contains("capabilities could not be read") == true, lastRefusal ?? "no refusal")
        XCTAssertFalse(lastRefusal?.contains("letter case") == true)
        // Row 5: not advertised at all.
        let plain = try await exercise(.trash, mode: "named-trash", expected: nil)
        XCTAssertEqual(plain, [])
        XCTAssertFalse(lastRefusal?.contains("letter case") == true)
        XCTAssertFalse(askedForSpecialUse())
    }

    func testTheSentMailboxIsRefusedTheSameWayAndAPlainMarkStillDecides() async throws {
        // The sent mailbox goes through the same lookup as the drafts mailbox.
        var sentRefusal: String?
        do {
            let name = try await withSession(mode: "odd-case-special") { try await $0.sentMailbox() }
            XCTAssertNil(Optional(name), "a mailbox was taken for the sent mailbox")
        } catch let refused as SendDraftRefusal { sentRefusal = refused.description }
        XCTAssertTrue(sentRefusal?.contains("letter case") == true, sentRefusal ?? "no refusal")
        // A plain listing that marks the drafts mailbox decides without the
        // capabilities being read, whatever their spelling.
        let marked = try await draftsLookup(mode: "odd-case-drafts-marked")
        XCTAssertEqual(marked.name, "Drafts")
        XCTAssertNil(marked.refusal)
        XCTAssertFalse(readCapabilitiesAfterListing(), "the mark decided; the capabilities were not read")
    }

    // spec-example: verified-imap-mutations / Which spellings count
    // spectra-scenario: verified-imap-mutations / The capability is advertised in another letter case / Which spellings count
    func testWhichSpellingsOfTheCapabilityCount() {
        typealias State = SwiftMailSession.SpecialUseAdvertisement
        XCTAssertEqual(State(capabilities: ["IMAP4rev1", "SPECIAL-USE"]), .asLibraryMatches)
        XCTAssertEqual(State(capabilities: ["Special-Use"]), .inAnotherSpelling)
        XCTAssertEqual(State(capabilities: ["special-use"]), .inAnotherSpelling)
        XCTAssertEqual(State(capabilities: ["SPECIAL-USE=1"]), .absent)
        XCTAssertEqual(State(capabilities: ["IMAP4rev1"]), .absent)
        XCTAssertEqual(State(capabilities: []), .absent)
        // The exact spelling wins when a server lists both.
        XCTAssertEqual(State(capabilities: ["special-use", "SPECIAL-USE"]), .asLibraryMatches)
    }

    private func exercise(_ action: IMAPMessageAction, mode: String = "ordinary",
                          expected: IMAPMutationOutcome?) async throws -> [String] {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/imap_mutations.py")
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-I", script.path, temp.path, mode]
        python.standardInput = FileHandle.nullDevice
        try python.run()
        // Do not enter Foundation's nested waitUntilExit run loop on a
        // cooperative worker. The fixture has bounded accept/read timeouts.
        defer { if python.isRunning { python.terminate() } }
        let portFile = temp.appendingPathComponent("port")
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        var port: Int?
        while port == nil, python.isRunning && ContinuousClock.now < deadline {
            if let info = try? String(contentsOf: portFile, encoding: .utf8) { port = Int(info) }
            if port == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        guard let port, port > 0 else { throw Problem.fixture }
        let account = DirectTransportConfig.Account(accountID: identity.accountID, address: "fixture@example.invalid",
            smtp: .init(host: "unused.invalid", port: 465), imap: .init(host: "127.0.0.1", port: port),
            sentCopy: .append, allowedFrom: [])
        let client = IMAPServer(host: "127.0.0.1", port: port, transportSecurity: .plainText)
        try await client.connect()
        try await client.login(username: "fixture", password: "test-only")
        let session = SwiftMailSession(account: account, password: "test-only", imap: client)
        let observed: IMAPMutationOutcome?
        lastRefusal = nil
        do { observed = try await VerifiedIMAP.perform(action, on: identity, using: session) }
        catch let refused as IMAPRefusal { observed = nil; lastRefusal = refused.reason }
        await session.close()
        let exitDeadline = ContinuousClock.now.advanced(by: .seconds(4))
        while python.isRunning && ContinuousClock.now < exitDeadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard !python.isRunning, python.terminationReason == .exit, python.terminationStatus == 0 else {
            throw Problem.fixture
        }
        rawTrace = try String(contentsOf: temp.appendingPathComponent("trace"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let commands = rawTrace.map { $0.uppercased() }
        XCTAssertEqual(observed, expected, commands.joined(separator: "\n"))
        if mode == "broken-special" && action != .trash {
            XCTAssertFalse(commands.contains { $0.contains("SPECIAL-USE") }, "flag changes do not need a Trash query")
        }
        XCTAssertFalse(commands.contains { $0.contains("EXPUNGE") || $0.hasPrefix("CLOSE") ||
            $0.contains("\\DELETED") || $0.contains("BODY[") })
        return commands.filter { ["UID STORE", "UID MOVE", "UID COPY"].contains(where: $0.hasPrefix) }
    }

    // spectra-scenario: verified-imap-mutations / Transfer completion and partial outcomes
    func testAtomicTransfersAndNoFallback() async throws {
        let copied = try await exercise(.copy("Archive"), expected: .confirmed)
        let moved = try await exercise(.move("Archive"), expected: .confirmed)
        let trashed = try await exercise(.trash, expected: .confirmed)
        let unavailable = try await exercise(.move("Archive"), mode: "no-move", expected: nil)
        XCTAssertEqual(copied.map { $0.replacingOccurrences(of: "\"", with: "") }, ["UID COPY 501 ARCHIVE"])
        XCTAssertEqual(moved.map { $0.replacingOccurrences(of: "\"", with: "") }, ["UID MOVE 501 ARCHIVE"])
        XCTAssertEqual(trashed.map { $0.replacingOccurrences(of: "\"", with: "") }, ["UID MOVE 501 BIN"])
        XCTAssertEqual(unavailable, [])
    }

    func testMissingMappingAndLostRepliesNeverTriggerFallbackWrites() async throws {
        for mode in ["no-receipt", "disconnect"] {
            let commands = try await exercise(.move("Archive"), mode: mode, expected: .unknown)
            XCTAssertEqual(commands.count, 1)
            XCTAssertTrue(commands.first?.hasPrefix("UID MOVE 501 ") == true)
        }
    }

    func testOnlyTrashOperationsRequireSpecialUseAndNeverGuessTheRole() async throws {
        let write = try await exercise(.flag(.seen, true), mode: "broken-special", expected: .confirmed)
        XCTAssertEqual(write.count, 1)
        let refused = try await exercise(.trash, mode: "no-trash", expected: nil)
        XCTAssertTrue(refused.isEmpty)
    }

    // spec-example: verified-imap-mutations / Trash marks across the two listings
    // spectra-scenario: verified-imap-mutations / A second Trash appears only in the special-use listing / Trash marks across the two listings
    func testTrashUniquenessCoversThePlainAndTheSpecialUseListings() async throws {
        // Every row: the plain listing marks Bin.
        // Row 1: the special-use listing marks Archive as well.
        let second = try await exercise(.trash, mode: "second-trash", expected: nil)
        XCTAssertEqual(second, [], "a second Trash in the special-use listing refuses the deletion")
        XCTAssertTrue(askedForSpecialUse())
        // Row 2: both listings mark Bin: one mailbox, named twice.
        let same = try await exercise(.trash, mode: "same-trash", expected: .confirmed)
        XCTAssertEqual(same.count, 1)
        XCTAssertEqual(moves(), ["UID MOVE 501 Bin"], "the destination is Bin, letter case included")
        XCTAssertTrue(askedForSpecialUse(), "Bin was accepted after the special-use listing was read")
        // Row 3: the request for the special-use listing fails. Bin alone must not be used.
        let broken = try await exercise(.trash, mode: "broken-special-marked", expected: nil)
        XCTAssertEqual(broken, [])
        XCTAssertTrue(askedForSpecialUse(), "the refusal comes from the failed request, not from a skipped one")
        // Row 4: the capabilities cannot be read after the listing.
        let unread = try await exercise(.trash, mode: "broken-capability", expected: nil)
        XCTAssertEqual(unread, [])
        XCTAssertTrue(readCapabilitiesAfterListing(), "the refusal comes from the failed capability read")
        XCTAssertFalse(askedForSpecialUse())
    }

    /// The union, not the intersection: a mark in either listing counts, and a
    /// second Trash counts even when the plain listing does not show it.
    func testAMarkInEitherListingCountsTowardsTheUnion() async throws {
        _ = try await exercise(.trash, mode: "only-plain", expected: .confirmed)
        XCTAssertEqual(moves(), ["UID MOVE 501 Bin"], "only the plain listing marks Bin")
        XCTAssertTrue(askedForSpecialUse())
        _ = try await exercise(.trash, mode: "only-special", expected: .confirmed)
        XCTAssertEqual(moves(), ["UID MOVE 501 Bin"], "only the special-use listing marks Bin")
        let hidden = try await exercise(.trash, mode: "hidden-second", expected: nil)
        XCTAssertEqual(hidden, [], "a second Trash the plain listing does not show still refuses")
        XCTAssertTrue(askedForSpecialUse())
    }

    func testAServerThatDoesNotAdvertiseSpecialUseIsNotAskedForIt() async throws {
        _ = try await exercise(.trash, expected: .confirmed)
        XCTAssertEqual(moves(), ["UID MOVE 501 Bin"])
        XCTAssertTrue(readCapabilitiesAfterListing())
        XCTAssertFalse(askedForSpecialUse())
        _ = try await exercise(.trash, mode: "no-trash", expected: nil)
        XCTAssertEqual(moves(), [])
        XCTAssertFalse(askedForSpecialUse())
    }

    // spec-example: verified-imap-mutations / Names that only look alike stay distinct
    // spectra-scenario: verified-imap-mutations / A second Trash appears only in the special-use listing / Names that only look alike stay distinct
    func testNamesThatOnlyLookAlikeStayDistinct() {
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        XCTAssertEqual(composed, decomposed, "Swift's == calls them equal; the uniqueness check must not")
        XCTAssertEqual(SwiftMailSession.distinctNames([composed, decomposed]).count, 2)
        XCTAssertEqual(SwiftMailSession.distinctNames(["Bin", "Bin"]), ["Bin"])
        XCTAssertEqual(SwiftMailSession.distinctNames([]), [])
    }

    // spectra-scenario: verified-imap-mutations / Lost response during a flag change / Missing flag evidence
    func testAnOmittedFlagsFieldCannotProveThatAFlagIsClear() async throws {
        let clear = IMAPMessageAction.flag(.seen, false)
        let empty = try await exercise(clear, expected: .unchanged)
        XCTAssertTrue(empty.isEmpty)
        let refused = try await exercise(clear, mode: "missing-flags", expected: nil)
        XCTAssertTrue(refused.isEmpty)
        let lost = try await exercise(clear, mode: "missing-after", expected: .unknown)
        XCTAssertEqual(lost.count, 1)
        XCTAssertTrue(lost.first?.hasPrefix("UID STORE 501 -FLAGS") == true)
        try assertTheOnlyStore(clears: true, flag: "\\SEEN")
    }

    /// Every STORE in the whole trace, with or without `UID`: there is one,
    /// it names UID 501, and its list holds exactly `flag` (#798).
    private func assertTheOnlyStore(clears: Bool, flag: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let stores = rawTrace.map { $0.uppercased() }.filter { $0.hasPrefix("STORE ") || $0.hasPrefix("UID STORE ") }
        XCTAssertEqual(stores.count, 1, "\(stores)", file: file, line: line)
        let command = try XCTUnwrap(stores.first, file: file, line: line)
        XCTAssertTrue(command.hasPrefix("UID STORE 501 \(clears ? "-" : "+")FLAGS"), command, file: file, line: line)
        let open = try XCTUnwrap(command.firstIndex(of: "(")), close = try XCTUnwrap(command.lastIndex(of: ")"))
        XCTAssertEqual(command[command.index(after: open)..<close].split(separator: " ").map(String.init), [flag],
                       command, file: file, line: line)
    }

    func testFlagAdditionUsesAnExplicitUIDAndNeverReplacesAllFlags() async throws {
        for flag: IMAPMutationFlag in [.seen, .flagged] {
            let commands = try await exercise(.flag(flag, true), expected: .confirmed)
            XCTAssertEqual(commands.count, 1)
            XCTAssertTrue(commands.first?.hasPrefix("UID STORE 501 +FLAGS") == true)
            XCTAssertTrue(commands.first?.contains("\\" + flag.rawValue.uppercased()) == true)
            try assertTheOnlyStore(clears: false, flag: "\\" + flag.rawValue.uppercased())
        }
    }
}
