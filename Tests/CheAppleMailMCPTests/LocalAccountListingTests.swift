import CheMCPKit
import SQLite3
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

final class LocalAccountListingTests: XCTestCase {
    private let id = "11111111-1111-4111-8111-111111111111"
    private let exchange = "22222222-2222-4222-8222-222222222222"
    private let owner = "owner@example.invalid"
    private let alias = "alias@example.invalid"

    /// A disabled account with an alias, distinguishable from a local row.
    private var native: String {
        ["Work", owner, id, owner + "\u{1D}" + alias, "false"].joined(separator: "\u{1F}")
    }

    /// nil directories means the scan must fail. An empty list is a successful scan.
    private func makeServer(_ mode: MailAccessPolicy, directories: [String]?, mapping: [String: String],
                            reply: String? = nil, withIndex: Bool = false) async throws
        -> (CheAppleMailMCPServer, ManagedAtomicCounter) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("accounts-\(UUID())")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("V10")
        if let directories {
            try fm.createDirectory(at: storage, withIntermediateDirectories: false)
            for uuid in directories {
                try fm.createDirectory(at: storage.appendingPathComponent(uuid), withIntermediateDirectories: false)
            }
            try Data().write(to: storage.appendingPathComponent(UUID().uuidString))
            try fm.createSymbolicLink(at: storage.appendingPathComponent(UUID().uuidString), withDestinationURL: root)
        }
        let previous = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = storage.path
        addTeardownBlock { EnvelopeIndexReader.mailStoragePathOverride = previous }
        let index = root.appendingPathComponent("Envelope Index")
        if withIndex {
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open(index.path, &db) == SQLITE_OK,
                  sqlite3_exec(db, "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY)", nil, nil, nil) == SQLITE_OK
            else { throw NSError(domain: "LocalAccountListingTests", code: 1) }
        }
        let calls = ManagedAtomicCounter()
        await MailController.shared.setTestSeams(scriptRunner: { _ in
            calls.increment()
            guard let reply else { throw MailError.operationFailed("fixture unavailable") }
            return reply
        }, refusal: nil, scriptListRunner: { _ in
            calls.increment()
            throw MailError.operationFailed("unexpected list script")
        }, automationGranted: false)
        addTeardownBlock { await MailController.shared.setTestSeams(scriptRunner: nil, refusal: nil) }
        let server = try await CheAppleMailMCPServer(
            databasePath: index.path, initialSync: false, classificationDirectory: root,
            accountMapping: mapping, appAccess: mode)
        return (server, calls)
    }

    private func list(_ server: CheAppleMailMCPServer, _ configured: Value? = nil) async throws -> [[String: Any]] {
        let arguments = configured.map { ["include_configured": $0] } ?? [:]
        let raw = try await server.executeToolCall(name: "list_accounts", arguments: arguments)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
    }

    private func expectFailure(_ server: CheAppleMailMCPServer, _ configured: Value?, containing reason: String) async {
        do {
            _ = try await list(server, configured)
            XCTFail("list_accounts unexpectedly succeeded for \(String(describing: configured))")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains(reason), error.localizedDescription)
        }
    }

    private func assertLocal(_ row: [String: Any], uuid: String, address: String?) {
        XCTAssertEqual(row["id"] as? String, uuid)
        XCTAssertEqual(row["uuid"] as? String, uuid)
        XCTAssertEqual(row["name"] as? String, address ?? uuid)
        XCTAssertEqual(row["display_name"] as? String, address ?? uuid)
        XCTAssertEqual(row["user_name"] as? String, address ?? "")
        XCTAssertEqual(row["email_addresses"] as? [String], address.map { [$0] } ?? [])
        XCTAssertEqual(row["account_source"] as? String, "local")
        XCTAssertEqual(row["identity_complete"] as? Bool, false)
        XCTAssertTrue(row["enabled"] is NSNull)
    }

    // spectra-scenario: sqlite-query-engine / List all accounts
    // spectra-scenario: sqlite-query-engine / List all accounts / One mapped account
    func testMappedDirectoryWithoutIndexIgnoresFilesLinksAndMappingOnlyEntries() async throws {
        let (server, calls) = try await makeServer(.auto, directories: [id], mapping: [id: owner, exchange: alias], reply: native)
        for option: Value? in [nil, .bool(false)] {
            let rows = try await list(server, option)
            XCTAssertEqual(rows.count, 1)
            assertLocal(try XCTUnwrap(rows.first), uuid: id, address: owner)
        }
        XCTAssertEqual(calls.value, 0)
    }

    func testLocalAccountInfoUsesTheSameUnknownEnabledState() async throws {
        let (server, calls) = try await makeServer(.never, directories: [id], mapping: [id: owner], withIndex: true)
        let raw = try await server.executeToolCall(name: "get_account_info", arguments: ["account_name": .string(owner)])
        assertLocal(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]),
                    uuid: id, address: owner)
        XCTAssertEqual(calls.value, 0)
    }

    func testAccountInfoWorksWithoutIndexAndNeverSubstitutesADifferentID() async throws {
        let (server, calls) = try await makeServer(.never, directories: [id], mapping: [id: owner])
        let raw = try await server.executeToolCall(name: "get_account_info", arguments: ["account_name": .string(owner)])
        assertLocal(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]),
                    uuid: id, address: owner)
        do {
            _ = try await server.executeToolCall(name: "get_account_info", arguments: [
                "account_name": .string(owner), "account_id": .string(exchange)
            ])
            XCTFail("account_id cannot resolve to a different directory just because the address matched")
        } catch MailError.invalidParameter { }
        XCTAssertEqual(calls.value, 0)
    }

    /// A name the account directories do not carry (an Exchange account whose directory maps
    /// to no address) is still asked of Mail in `auto`, and never in `never` (#777 round 2).
    func testAccountInfoAsksMailForANameTheDirectoriesDoNotCarry() async throws {
        let (auto, asked) = try await makeServer(.auto, directories: [exchange], mapping: [:], reply: native)
        _ = try? await auto.executeToolCall(name: "get_account_info", arguments: ["account_name": .string("Work Exchange")])
        XCTAssertGreaterThan(asked.value, 0, "auto asks Mail for the account by name")

        // `never`: the unmapped directory may be that account, so the answer is "cannot tell".
        let (never, silent) = try await makeServer(.never, directories: [exchange], mapping: [:])
        do {
            _ = try await never.executeToolCall(name: "get_account_info", arguments: ["account_name": .string("Work Exchange")])
            XCTFail("never cannot answer for that name")
        } catch { XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), error.localizedDescription) }
        XCTAssertEqual(silent.value, 0)
        // Every directory mapped: an address is not a display name, so a name that matches no
        // address still cannot be told from an account's display name.
        let (mapped, quiet) = try await makeServer(.never, directories: [id], mapping: [id: owner])
        do {
            _ = try await mapped.executeToolCall(name: "get_account_info", arguments: ["account_name": .string("Work Exchange")])
            XCTFail("never cannot answer for that name")
        } catch { XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), error.localizedDescription) }
        XCTAssertEqual(quiet.value, 0)
        // A name the address mapping resolves to a UUID that has no directory is not an
        // explicit account_id: it still cannot be told.
        let (stale, still) = try await makeServer(.never, directories: [id], mapping: [id: owner, exchange: alias])
        do {
            _ = try await stale.executeToolCall(name: "get_account_info", arguments: ["account_name": .string(alias)])
            XCTFail("never cannot answer for that name")
        } catch { XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE"), error.localizedDescription) }
        XCTAssertEqual(still.value, 0)
    }

    func testConfiguredIsAnOptionalBooleanOnTheWire() throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "list_accounts" })
        guard case .object(let input) = tool.inputSchema,
              case .object(let fields)? = input["properties"],
              case .object(let flag)? = fields["include_configured"] else {
            return XCTFail("missing include_configured input schema")
        }
        XCTAssertEqual(flag["type"], .string("boolean"))
        if case .array(let required)? = input["required"] {
            XCTAssertFalse(required.contains(.string("include_configured")))
        }
    }

    // spectra-scenario: sqlite-query-engine / Missing address in the local mapping
    func testMixedListSurvivesFailedOrForbiddenNativeLookup() async throws {
        let unknown = UUID().uuidString
        for mode: MailAccessPolicy in [.auto, .never] {
            // AccountMapper represents an opaque Exchange AccountURL by its UUID.
            let (server, calls) = try await makeServer(mode, directories: [id, exchange, unknown],
                                                       mapping: [id: owner, exchange: exchange])
            let rows = try await list(server)
            XCTAssertEqual(rows.count, 3)
            for uuid in [id, exchange, unknown] {
                let row = try XCTUnwrap(rows.first { $0["id"] as? String == uuid })
                assertLocal(row, uuid: uuid, address: uuid == id ? owner : nil)
            }
            XCTAssertEqual(calls.value, mode == .auto ? 1 : 0)
        }
    }

    // spectra-scenario: sqlite-query-engine / Configured aliases or enabled state requested
    func testAutoConsultsMailOnceForFailedScanMissingMappingOrExplicitMetadata() async throws {
        let cases: [([String]?, Bool)] = [(nil, false), ([id], false), ([id], true)]
        for (directories, configured) in cases {
            let (server, calls) = try await makeServer(.auto, directories: directories,
                                                       mapping: configured ? [id: owner] : [:], reply: native)
            let rows = try await list(server, configured ? .bool(true) : nil)
            XCTAssertEqual(rows.count, 1)
            let row = try XCTUnwrap(rows.first)
            XCTAssertEqual(row["id"] as? String, id)
            XCTAssertEqual(row["account_source"] as? String, "mail")
            XCTAssertEqual(row["email_addresses"] as? [String], [owner, alias])
            XCTAssertEqual(row["enabled"] as? Bool, false)
            XCTAssertEqual(calls.value, 1)
        }
    }

    // spectra-scenario: sqlite-query-engine / Configured aliases or enabled state requested
    func testConfiguredRequiresNativeSuccessAndStrictBoolean() async throws {
        let (server, calls) = try await makeServer(.auto, directories: [id], mapping: [id: owner], withIndex: true)
        for bad: Value in [.null, .string("true"), .int(1), .array([]), .object([:])] {
            await expectFailure(server, bad, containing: "include_configured")
        }
        XCTAssertEqual(calls.value, 0)
        await expectFailure(server, .bool(true), containing: "fixture unavailable")
        XCTAssertEqual(calls.value, 1)
        let (restricted, forbidden) = try await makeServer(.never, directories: [id], mapping: [id: owner], reply: native)
        await expectFailure(restricted, .bool(true), containing: "MAIL_APP_DISABLED")
        XCTAssertEqual(forbidden.value, 0)
    }

    // spectra-scenario: sqlite-query-engine / Empty directory and inaccessible directory
    func testEmptyScanDiffersFromUnavailableStorage() async throws {
        for mode: MailAccessPolicy in [.auto, .never] {
            let (empty, none) = try await makeServer(mode, directories: [], mapping: [id: owner], reply: native)
            let rows = try await list(empty)
            XCTAssertTrue(rows.isEmpty)
            XCTAssertEqual(none.value, 0)
            let (missing, calls) = try await makeServer(mode, directories: nil, mapping: [:], withIndex: true)
            do {
                _ = try await list(missing)
                XCTFail("Two unavailable sources cannot establish an empty account list")
            } catch {
                if mode == .never { XCTAssertTrue(error.localizedDescription.contains("LOCAL_DATA_UNAVAILABLE")) }
            }
            XCTAssertEqual(calls.value, mode == .auto ? 1 : 0)
        }
    }
}
