import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #656: `list_vip_senders` over a server built with a VIP list path reads only that file, so a
/// handler test does not depend on the developer's VIP list. The index is a throwaway SQLite file
/// (the reader only needs one it can read), and the account mapping is injected so the reader does
/// not read AccountsMap.plist either. Throwing script seams make sure nothing reaches Mail: if the
/// reader did not open, the handler's AppleScript fallback would hit them (#656 verify).
final class HandlerVIPListTests: XCTestCase {
    private final class Scripts: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [String] = []
        func add(_ script: String) { lock.lock(); seen.append(script); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return seen }
    }

    /// `mailAnswers`: what Mail's list script returns; nil fails it.
    private func installSeams(mailAnswers: [String]? = nil) async -> Scripts {
        let scripts = Scripts()
        await MailController.shared.setTestSeams(scriptRunner: { script in
            scripts.add(script)
            throw MailError.operationFailed("HandlerVIPListTests: no Mail in this test")
        }, refusal: nil, scriptListRunner: { script in
            scripts.add(script)
            if let mailAnswers { return mailAnswers }
            throw MailError.operationFailed("HandlerVIPListTests: no Mail in this test")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        return scripts
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("handler656-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        // Were the server's VIP list path ignored, the default would lead here, not to the user's list.
        let original = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = root.appendingPathComponent("Mail").path
        addTeardownBlock { EnvelopeIndexReader.mailStoragePathOverride = original }
        return root
    }

    private func writeIndex(at path: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(path, &db) == SQLITE_OK,
              sqlite3_exec(db, "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY)", nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "HandlerVIPListTests", code: 1)
        }
    }

    // spec-example: sqlite-query-engine / list_vip_senders answers from the server's VIP list path
    func testListVipSendersAnswersFromTheServersVIPListPath() async throws {
        let scripts = await installSeams()
        let root = try makeRoot()
        let index = root.appendingPathComponent("Envelope Index").path
        try writeIndex(at: index)
        let vip = root.appendingPathComponent("VIPMailboxes.plist")
        try PropertyListSerialization.data(fromPropertyList: [["address": "vip@example.invalid"]], format: .xml, options: 0)
            .write(to: vip)
        let server = try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: [:], vipMailboxesPath: vip.path)
        let text = try await server.executeToolCall(name: "list_vip_senders", arguments: [:])
        let decoded = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: String]]
        XCTAssertEqual(decoded, [["address": "vip@example.invalid"]], text)
        XCTAssertTrue(scripts.all.isEmpty, "no AppleScript may run: \(scripts.all)")
    }

    private func server(vipList: Data?, appAccess: MailAccessPolicy) async throws -> CheAppleMailMCPServer {
        let root = try makeRoot()
        let index = root.appendingPathComponent("Envelope Index").path
        try writeIndex(at: index)
        let vip = root.appendingPathComponent("VIPMailboxes.plist")
        try vipList?.write(to: vip)
        return try await CheAppleMailMCPServer(
            databasePath: index, initialSync: false,
            classificationDirectory: root.appendingPathComponent("classification", isDirectory: true),
            accountMapping: [:], vipMailboxesPath: vip.path, appAccess: appAccess)
    }

    // spec-example: sqlite-query-engine / a failed read of the VIP list is logged and Mail is asked
    func testAFailedReadIsLoggedWithItsCauseAndMailIsAsked() async throws {
        let scripts = await installSeams(mailAnswers: ["mail@example.invalid"])
        for (list, cause) in [(nil, "does not exist"), (Data("no plist".utf8), "is not a property list")] as [(Data?, String)] {
            let server = try await server(vipList: list, appAccess: .auto)
            let before = scripts.all.count
            var text = ""
            let stderr = try await capturingStderr {
                text = try await server.executeToolCall(name: "list_vip_senders", arguments: [:])
            }
            XCTAssertEqual(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String], ["mail@example.invalid"], text)
            XCTAssertEqual(scripts.all.count, before + 1)
            XCTAssertTrue(stderr.contains("list_vip_senders local read failed") && stderr.contains(cause), stderr)
        }
    }

    func testAnEmptyListIsAnAnswerAndMailIsNotAsked() async throws {
        let scripts = await installSeams(mailAnswers: ["mail@example.invalid"])
        let empty = try PropertyListSerialization.data(fromPropertyList: [Any](), format: .xml, options: 0)
        for mode in [MailAccessPolicy.auto, .never] {
            let server = try await server(vipList: empty, appAccess: mode)
            let text = try await server.executeToolCall(name: "list_vip_senders", arguments: [:])
            XCTAssertEqual((try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any])?.count, 0, text)
        }
        XCTAssertEqual(scripts.all, [])
    }

    // spec-example: sqlite-query-engine / under never a failed read of the VIP list is a named failure
    func testUnderNeverAFailedReadIsANamedFailure() async throws {
        let scripts = await installSeams(mailAnswers: ["mail@example.invalid"])
        let server = try await server(vipList: nil, appAccess: .never)
        do {
            let text = try await server.executeToolCall(name: "list_vip_senders", arguments: [:])
            XCTFail("answered \(text)")
        } catch {
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("LOCAL_DATA_UNAVAILABLE: list_vip_senders: The VIP list file does not exist."), text)
        }
        XCTAssertEqual(scripts.all, [])
    }
}
