import Foundation
@testable import ReleaseTools
import Testing

struct ReleaseVersionTests {
    /// #303: the tag must be one that the server's own `SemVer()` parses.
    @Test(arguments: [
        ("v2.27.0", true), ("v01.02.03", true), ("v9223372036854775807.0.0", true),
        ("v9223372036854775808.0.0", false), ("v10000000000000000000.0.0", false),
        ("V2.27.0", false), ("2.27.0", false), ("v2.27", false), ("v2.27.0.1", false), ("v2..0", false), ("v2.27.0-rc1", false),
        ("v2.27.0\n", false), ("v2.27.0\0", false), ("vA.27.0", false), ("v\u{FF12}.27.0", false), ("v2\u{301}.27.0", false),
        ("v1.+1.0", false), ("", false)
    ])
    func `Release tags`(_ text: String, _ valid: Bool) {
        #expect(ReleaseVersion.isTag(text) == valid)
    }

    @Test(arguments: [("2.27.0", true), ("0.0.0", true), ("02.27.0", false), ("9223372036854775808.0.0", false), ("2.27.0 ", false)])
    func `Canonical versions`(_ text: String, _ valid: Bool) {
        #expect(ReleaseVersion.isCanonical(text) == valid)
    }
}

struct JSONTests {
    @Test func `Values keep their order, their duplicates and their text`() throws {
        let json = try JSON(parsing: #" {"a": [1, -0.5e+3, true, null], "b\u0000\ud83d\ude00": "x\ny", "a": {}} "#.utf8)
        #expect(json == .object([
            .init(key: "a", value: .array([.number("1"), .number("-0.5e+3"), .bool(true), .null])),
            .init(key: "b\0😀", value: .string("x\ny")), .init(key: "a", value: .object([]))
        ]))
        #expect(json.values("a").count == 2)
    }

    @Test(arguments: ["", "{", "[1,]", "{\"a\":1,}", "01", "1.", "NaN", "'a'", "\"\\x\"", "\"\\ud800\"", "\"\\ud800\\u0041\"",
                      "\"a\nb\"", "[1] 2", "\u{FEFF}{}", "tru", "\"\\u12\"", String(repeating: "[", count: 100_000)])
    func `Text that is not JSON is refused`(_ text: String) {
        #expect(throws: JSON.Malformed.self) { try JSON(parsing: text.utf8) }
    }

    @Test func `A string that is not UTF-8 is refused`() {
        #expect(throws: JSON.Malformed.self) { try JSON(parsing: [0x22, 0xFF, 0x22]) }
    }
}

/// #796: server.json names the release. #311, #303: so does mcpb/manifest.json, byte for byte.
struct VersionChecksTests {
    static func address(_ tag: String, _ file: String) -> String { "https://example.org/owner/repo/releases/download/v\(tag)/\(file)" }

    static func entry(version: String = #""9.8.7""#, package: String = #""9.8.7""#, address: String = address("9.8.7", "Server"),
                      more: String = "") -> String {
        #"{"name": "x", "version": \#(version), "packages": [{"version": \#(package), "identifier": "\#(address)"}\#(more)]}"#
    }

    static func problems(_ text: String) throws -> [String] {
        VersionChecks.serverEntryProblems(try JSON(parsing: text.utf8), releasing: "9.8.7")
    }

    @Test(arguments: [address("9.8.7", "Server"), address("9.8.7", "server-9.8.7.mcpb"), address("9.8.7", "伺服器"),
                      address("9.8.7", "Server#說明 v9.8.6"), address("9.8.7", "Server?label=測試"),
                      "https://example.org:8443/o/r/releases/download/v9.8.7/Server"])
    func `An entry that agrees passes`(_ address: String) throws {
        #expect(try Self.problems(Self.entry(address: address)) == [])
    }

    // spectra-scenario: release-checks / A file names another version / Every place that states the version
    @Test(arguments: [
        ("version is '9.8.6'", entry(version: #""9.8.6""#)),
        ("version is '9.8.7\\n'", entry(version: #""9.8.7\n""#)),
        ("version is '9.8.7\\u{0}'", entry(version: #""9.8.7\u0000""#)),
        ("version is not a string", entry(version: "9.8")),
        ("version is not a string", entry(version: "null")),
        ("version is written 2 times", entry(version: #""9.8.6", "version": "9.8.7""#)),
        ("version is missing", #"{"packages": [{"version": "9.8.7", "identifier": "\#(address("9.8.7", "Server"))"}]}"#),
        ("packages[0].version is '9.8.6'", entry(package: #""9.8.6""#)),
        ("packages[1].version is '9.8.6'", entry(more: #", {"version": "9.8.6", "identifier": "\#(address("9.8.7", "Server"))"}"#)),
        ("the release tag in packages[0].identifier is '9.8.6'", entry(address: address("9.8.6", "Server"))),
        ("the file name in packages[0].identifier is '9.8.6'", entry(address: address("9.8.7", "server-9.8.6.mcpb"))),
        ("the file name in packages[0].identifier is '9.8.7-rc.1'", entry(address: address("9.8.7", "server-9.8.7-rc.1.mcpb"))),
        ("packages[0].identifier is written 2 times", entry(address: #"x", "identifier": "\#(address("9.8.7", "Server"))"#)),
        ("packages is missing or empty", #"{"version": "9.8.7", "packages": []}"#),
        ("packages[0] is not an object", #"{"version": "9.8.7", "packages": [1]}"#),
        ("the top level is not an object", "[]")
    ])
    func `Every place that states the version is compared`(_ message: String, _ text: String) throws {
        let problems = try Self.problems(text)
        #expect(problems.count == 1)
        #expect(problems.first?.hasPrefix(message) == true, "\(problems)")
    }

    /// A client does not send the fragment, and what a query says is not where the file is.
    @Test(arguments: [
        "https://example.org/Server", "https://example.org/o/r/releases/latest/download/Server#/releases/download/v9.8.7/Server",
        "https://example.org/Server?from=/releases/download/v9.8.7/Server", "https://[broken/o/r/releases/download/v9.8.7/x",
        "https://[broken]/o/r/releases/download/v9.8.7/x", "https://example.org\u{FF0F}x/o/r/releases/download/v9.8.7/x",
        address("9.8.7", "../v9.8.6/Server"), address("9.8.7", ""), address("9.8.7", "a b"), address("9.8.7\\n", "Server"), "http://example.org/o/r/releases/download/v9.8.7/Server",
        "https:///o/r/releases/download/v9.8.7/Server", "/o/r/releases/download/v9.8.7/Server"
    ])
    func `A tag outside the path is not the release tag`(_ address: String) throws {
        #expect(try Self.problems(Self.entry(address: address)) == ["packages[0].identifier holds no release tag, releasing '9.8.7'"])
    }

    // spectra-scenario: release-checks / A file names another version / Bytes that a shell would drop
    @Test(arguments: [
        (#"{"version": "9.8.7"}"#, nil), (#"{"version": "9.8.7\n"}"#, "version is '9.8.7\\n', releasing '9.8.7'"),
        (#"{"version": "9.8.7\u0000"}"#, "version is '9.8.7\\u{0}', releasing '9.8.7'"),
        ("{}", "version is missing, releasing '9.8.7'"), (#"{"version": 9.8}"#, "version is not a string, releasing '9.8.7'"),
        (#"{"version": "1", "version": "9.8.7"}"#, "version is written 2 times")
    ] as [(String, String?)])
    func `The manifest version is compared byte for byte`(_ text: String, _ problem: String?) throws {
        #expect(VersionChecks.manifestProblem(try JSON(parsing: text.utf8), releasing: "9.8.7") == problem)
    }
}
