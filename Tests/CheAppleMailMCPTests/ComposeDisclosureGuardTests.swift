import CheMCPKit
import XCTest
@testable import CheAppleMailMCP

/// #237/#304 — source-invariant guard on what the compose_email / create_draft
/// schemas TELL a calling agent. #237 installed it to make the legacy path's
/// consequence visible; #304 deleted that path, so the same guard now pins the
/// replacement contract: plain-only, and the six refusal conditions stated up
/// front.
///
/// The 2026-07-09 regression report happened because every wrapper-relevant
/// fact lived outside the calling agent's view: `from_address` silently forced
/// the legacy injection path and neither the result string nor the parameter
/// description said so. The schema is what the agent reads before it calls, so
/// a description rewrite must not be able to silently drop what it needs.
final class ComposeDisclosureGuardTests: XCTestCase {

    private func serverSwiftSource() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // CheAppleMailMCPTests/
            .deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent()   // <package root>/
            .appendingPathComponent("Sources/CheAppleMailMCP/Server.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// A custom sender uses the verified From popup; no legacy route remains.
    func testFromAddressDescriptions_describeVerifiedPopup() throws {
        let source = try serverSwiftSource()
        let lines = source.components(separatedBy: "\n")
        let fromAddressLines = lines.filter { $0.contains("\"from_address\": .object") }
        XCTAssertGreaterThanOrEqual(fromAddressLines.count, 2,
            "expected from_address schema entries for compose_email + create_draft")
        for line in fromAddressLines {
            XCTAssertFalse(line.contains("legacy"),
                "#304: there is no legacy path left to route to: \(line.prefix(160))")
            XCTAssertTrue(line.contains("#219"),
                "from_address description must reference the verified From popup (#219): \(line.prefix(160))")
        }
    }

    /// #304 still applies to Mail's editor. Inspect the actual tool definitions
    /// so a rich format on a Mail-only tool cannot be hidden by reformatting.
    // spectra-scenario: message-composition / Schema advertises the single permitted format
    func testFormatDescriptionsLimitRichTextToExplicitIMAPDrafts() throws {
        let tools = CheAppleMailMCPServer.defineTools()
        for name in ["compose_email", "create_draft", "reply_email", "forward_email", "update_draft"] {
            let tool = try XCTUnwrap(tools.first { $0.name == name })
            guard case .object(let schema) = tool.inputSchema,
                  case .object(let props)? = schema["properties"],
                  case .object(let format)? = props["format"],
                  case .string(let description)? = format["description"] else {
                return XCTFail("missing format description for \(name)")
            }
            XCTAssertTrue(description.contains("ONLY supported"), description)
            if name == "create_draft" {
                XCTAssertTrue(description.contains("transport=imap"))
                XCTAssertEqual(format["enum"], .array([.string("plain"), .string("html"), .string("markdown")]))
            } else {
                XCTAssertEqual(format["enum"], .array([.string("plain")]), name)
            }
        }
    }

    /// The compose_email / create_draft tool descriptions must state the
    /// refusal conditions, so a calling agent can fix the call BEFORE it fails
    /// rather than discovering the conditions from an error. This is the same
    /// guard #237 installed, re-aimed: what used to need disclosing was a
    /// silent degradation, and what needs stating now is a refusal.
    func testToolDescriptions_stateTheRefusalConditions() throws {
        let source = try serverSwiftSource()
        let lines = source.components(separatedBy: "\n")
        for tool in ["compose_email", "create_draft"] {
            guard let nameIdx = lines.firstIndex(where: { $0.contains("name: \"\(tool)\"") }) else {
                XCTFail("tool \(tool) not found in Server.swift")
                continue
            }
            let window = lines[nameIdx..<min(nameIdx + 3, lines.count)].joined(separator: "\n")
            // Pin the CONDITION LIST, not just a phrase (#237 verify DA-6: a
            // rewrite keeping the phrase but dropping the conditions would
            // otherwise pass — the same silent-drop failure one level up).
            for condition in ["'plain'", "subject", "from_address", "Accessibility",
                              "open_mailto", "non-ASCII", "display name", "list_signatures"] {
                XCTAssertTrue(window.contains(condition),
                    "\(tool) description must state refusal condition '\(condition)': \(window.prefix(240))")
            }
            XCTAssertTrue(window.contains("FAILS"),
                "\(tool) description must say the call fails rather than degrades: \(window.prefix(240))")
            // Eight since the named-signature (#322) and length (#388) refusals.
            XCTAssertTrue(window.contains("Eight named input/eligibility reasons") && window.contains("MAILTO_URL_TOO_LONG"),
                "\(tool) description must state the enumeration is closed at eight, with the named length reason: \(window.prefix(240))")
        }
    }
}
