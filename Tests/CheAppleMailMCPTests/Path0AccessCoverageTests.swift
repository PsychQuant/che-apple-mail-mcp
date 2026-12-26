import Foundation
import CheMCPKit
import XCTest
@testable import CheAppleMailMCP
@testable import MailSQLite

/// Properties of the local reads, the IMAP route and the access policy that were only checked
/// by reading the code (#798). No Mail process, no mail store, no network.
final class Path0AccessCoverageTests: XCTestCase {
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    // MARK: - The executable itself

    /// `main.swift` turns an invalid setting into exit status 2. The server
    /// object is tested elsewhere; this runs the built executable with an
    /// empty home directory and no standard input, started the way the plugin's
    /// wrapper starts it, so the runtime state file is asked for (#797). What it
    /// shows: the status, the diagnostic, and that nothing was written under that
    /// home directory. It does not show what the process touched elsewhere.
    func testTheExecutableStopsWithStatus2OnAnInvalidAccessSetting() throws {
        let binary = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("CheAppleMailMCP")
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            return XCTFail("the server executable was not built next to the test bundle")
        }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("access-exit-\(UUID().uuidString)")
        // `bin` exists, as it does for the wrapper; without it the state file could not be written anyway.
        let bin = home.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("access-exit-\(UUID().uuidString).log")
        addTeardownBlock { try? FileManager.default.removeItem(at: log) }
        for value in ["nevre", "", "Never"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: log.path, contents: nil))
            let process = Process()
            // `exec` keeps the process id, which is what makes the server write the state file.
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "export CHE_APPLE_MAIL_WRAPPER_PID=$$; exec \"$0\"", binary.path]
            // The public name, spelled out: this is the contract, not the constant.
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "CHE_MAIL_APP_ACCESS": value]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            // A file, not a pipe: reading cannot block on a writer that stays open.
            process.standardError = try FileHandle(forWritingTo: log)
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            try process.run()
            if exited.wait(timeout: .now() + 30) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                XCTFail("\(value.debugDescription): the server kept running with an invalid setting")
                continue
            }
            let text = try String(contentsOf: log, encoding: .utf8)
            XCTAssertEqual(process.terminationReason, .exit, value.debugDescription)
            XCTAssertEqual(process.terminationStatus, 2, "\(value.debugDescription): \(text)")
            XCTAssertEqual(text, "CHE_MAIL_APP_ACCESS must be either auto or never.\n", value.debugDescription)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path), ["bin"], "nothing is written under the home directory it was given")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.path), [], "a refused start leaves no runtime state file")
    }

    // MARK: - The account, mailbox and Message-ID of a direct mutation

    private let first = "AAAAAAAA-2222-4333-8444-555555555555"
    private let second = "BBBBBBBB-2222-4333-8444-555555555555"

    private func config() throws -> DirectTransportConfig {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("coverage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let accounts = [(first, "owner@example.invalid"), (second, "other@example.invalid")].map { id, address in
            ["account_id": id, "address": address, "sent_copy": "append", "allowed_from": [String](),
             "smtp": ["host": "smtp.example.invalid", "port": 465],
             "imap": ["host": "imap.example.invalid", "port": 993]] as [String: Any]
        }
        let url = dir.appendingPathComponent(DirectTransportConfig.fileName)
        try JSONSerialization.data(withJSONObject: ["accounts": accounts]).write(to: url)
        return try XCTUnwrap(try DirectTransportConfig.load(from: url))
    }

    private func input(_ changes: [String: Value] = [:]) throws -> IMAPMutationTool.Input {
        let base: [String: Value] = [
            "transport": .string("imap"), "id": .string("42"), "mailbox": .string("INBOX"),
            "account_name": .string("owner@example.invalid"), "account_id": .string(first), "read": .bool(true)
        ]
        return try IMAPMutationTool.Input(tool: "mark_read", arguments: base.merging(changes) { _, new in new })
    }

    private func row(account: String, mailbox: String = "INBOX") throws -> LocalIMAPIdentity {
        try XCTUnwrap(LocalIMAPIdentity.draftReceipt(accountID: account, mailbox: mailbox, uid: 501,
                                                    uidValidity: 700, messageID: "<one@example.invalid>"))
    }

    /// The local row decides the account and the mailbox; the caller's words
    /// only have to agree with it. Each row differs from the first in one way.
    func testADirectMutationIsRefusedWhenTheRowTheAccountOrTheMessageIDDisagree() throws {
        let config = try config()
        let agreed = try input().account(for: try row(account: first), config: config)
        XCTAssertEqual(agreed.address, "owner@example.invalid")
        // A different letter case of the UUID and of the address is the same account.
        XCTAssertNoThrow(try input(["account_id": .string(first.lowercased()),
                                    "account_name": .string("Owner@Example.invalid")])
            .account(for: try row(account: first), config: config))

        let refusals: [(String, IMAPMutationTool.Input, LocalIMAPIdentity, String)] = [
            ("the row belongs to another configured account",
             try input(), try row(account: second), "exact source mailbox"),
            ("account_id names the other account",
             try input(["account_id": .string(second)]), try row(account: first), "exact source mailbox"),
            ("account_name is not the configured address",
             try input(["account_name": .string("other@example.invalid")]), try row(account: first), "exact source mailbox"),
            ("the account is not configured",
             try input(["account_id": .string("CCCCCCCC-2222-4333-8444-555555555555")]), try row(account: first),
             "exact source mailbox"),
            ("the row is in another mailbox",
             try input(), try row(account: first, mailbox: "Archive"), "exact source mailbox"),
            ("the mailbox differs only in letter case",
             try input(["mailbox": .string("inbox")]), try row(account: first), "exact source mailbox"),
            ("expected_message_id differs",
             try input(["expected_message_id": .string("<two@example.invalid>")]), try row(account: first),
             "expected_message_id"),
        ]
        for (name, request, identity, reason) in refusals {
            XCTAssertThrowsError(try request.account(for: identity, config: config), name) { error in
                guard let refusal = error as? IMAPRefusal else { return XCTFail("\(name): \(error)") }
                XCTAssertTrue(refusal.reason.contains(reason), "\(name): \(refusal.reason)")
            }
        }
        // The same Message-ID is accepted.
        XCTAssertNoThrow(try input(["expected_message_id": .string("<one@example.invalid>")])
            .account(for: try row(account: first), config: config))
    }

    // MARK: - README against the classification table

    /// The README lists by name what stays available under `never`. It is the
    /// union of the four routes that do not need Mail, and two of its lines are
    /// one route each. A tool that changes route has to change the README too.
    func testTheToolsTheReadmeKeepsUnderNeverAreTheRoutesThatDoNotNeedMail() throws {
        let readme = try String(contentsOf: repository.appendingPathComponent("README.md"), encoding: .utf8)
        let start = try XCTUnwrap(readme.range(of: "These operations remain available in `never`"))
        let rest = readme[start.upperBound...]
        let end = try XCTUnwrap(rest.range(of: "\n\nA blocked read fallback"))
        var groups: [String: Set<String>] = [:]
        var listed: [String] = []
        for line in rest[..<end.lowerBound].split(separator: "\n") where line.hasPrefix("- **") {
            let title = String(line.dropFirst(4).prefix { $0 != "*" })
            let names = line.split(separator: "`").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
            groups[title] = Set(names)
            listed += names
        }
        XCTAssertEqual(groups.count, 8, "\(groups.keys.sorted())")
        XCTAssertEqual(listed.count, Set(listed).count, "a name is listed twice")
        let withoutMail: [MailToolRoute] = [.independent, .localFirst, .direct, .mailOrIMAP]
        XCTAssertEqual(Set(listed), Set(withoutMail.flatMap(\.names)))
        XCTAssertEqual(listed.count, 44)
        // The two groups the README does not print as one line each: the tools
        // that never read mail data, and the local-first readers.
        let independent = try XCTUnwrap(groups["Diagnostics and local settings"])
            .union(["extract_address", "extract_name_from_address"])
        XCTAssertEqual(independent, Set(MailToolRoute.independent.names))
        XCTAssertEqual(Set(listed).subtracting(independent).subtracting(MailToolRoute.direct.names)
            .subtracting(MailToolRoute.mailOrIMAP.names), Set(MailToolRoute.localFirst.names))
        XCTAssertEqual(groups["Direct transport"], Set(MailToolRoute.direct.names))
        XCTAssertEqual(groups["With explicit IMAP transport"], Set(MailToolRoute.mailOrIMAP.names))
        XCTAssertTrue(Set(listed).isDisjoint(with: MailToolRoute.requiresMail.names))
    }
}
