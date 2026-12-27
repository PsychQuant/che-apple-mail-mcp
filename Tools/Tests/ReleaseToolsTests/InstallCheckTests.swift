import Foundation
import Testing
@testable import InstallCheck
import ReleaseTools

/// The README's form, and whether a marketplace has what it installs.
struct InstallCheckTests {
    static let passes = InstallCommandTests.passes

    private func reason(_ outcome: Result<[String], Refusal>) throws -> String {
        guard case .failure(.invalid(let reason)) = outcome else { Issue.record("\(outcome)"); return "" }
        return reason
    }

    // spectra-scenario: install-instruction-check / Every documented plugin is in the marketplace it names / A listed plugin
    @Test func `A listed plugin resolves, from the documented repository`() {
        var asked: [String] = []
        let result = Result { () throws(Refusal) in
            try InstallCheck.resolve(readme: sampleReadme) { repository throws(Refusal) in asked.append(repository); return manifest() }
        }
        #expect(result == Self.passes)
        #expect(asked == ["other/aggregator"])
    }

    // spectra-scenario: install-instruction-check / Every documented plugin is in the marketplace it names / A plugin that is gone
    @Test func `A plugin that is gone, a marketplace of another name, and two of one name`() throws {
        #expect(try reason(outcome(sampleReadme, manifest("external", "unrelated"))).contains("mail missing"))
        #expect(try reason(outcome(sampleReadme, manifest("renamed"))).contains("external not added"))
        let two = sampleReadme.replacing("claude plugin install", with: "claude plugin marketplace add owner/self\nclaude plugin install")
        #expect(try reason(outcome(two)).contains("ambiguous"))
        #expect(Result { () throws(Refusal) in
            try InstallCheck.resolve(readme: two) { $0 == "owner/self" ? manifest("self") : manifest() }
        } == Self.passes)
        let installFirst = "```sh\nclaude plugin install mail@external\nclaude plugin marketplace add other/aggregator\n```"
        #expect(try reason(outcome(installFirst)).contains("not added"))
    }

    @Test(arguments: [
        ("other/aggregator", "https://github.com/other/aggregator.git # comment"), ("mail@external", "mail@external # trailing comment"),
        ("```bash", "```console"), ("claude plugin marketplace add", "claude \"plugin\" \"marketplace\" \"add\""),
        ("claude plugin", "claude\tplugin"), ("claude plugin", "/plugin"), ("claude plugin", "$ claude plugin"), ("\n", "\r\n")
    ])
    func `Accepted ways to write it`(_ old: String, _ new: String) {
        #expect(outcome(sampleReadme.replacing(old, with: new)) == Self.passes)
    }

    @Test func `Names with dots`() {
        let readme = sampleReadme.replacing("mail@external", with: "mail.v2@external.v2")
        #expect(outcome(readme, manifest("external.v2", "mail.v2")) == .success(["mail.v2@external.v2 via other/aggregator"]))
    }

    @Test func `A name in another Unicode spelling is another name`() throws {
        let readme = sampleReadme.replacing("mail@external", with: "MailKit@external")
        #expect(outcome(readme, manifest("external", "MailKit", "Mail\u{212A}it")) == .success(["MailKit@external via other/aggregator"]))
        #expect(try reason(outcome(readme, manifest("external", "Mail\u{212A}it"))).contains("MailKit missing"))
    }

    @Test(arguments: ["", "claude plugin install mail@external", "```sh\nclaude plugin install mail@external\n```"])
    func `A README without the instructions`(_ readme: String) { #expect(isInvalid(outcome(readme))) }

    @Test(arguments: [
        ("other/aggregator", "other/aggregator#obsolete"), ("mail@external", "mail@external#obsolete"),
        ("mail@external", "\"mail@external#quoted\""), ("mail@external", "\"mail\\@external\""), ("other/aggregator", "other/.."), ("```bash", "```json"), ("mail@external", "mail"),
        ("other/aggregator", "https://example.org/other/aggregator"), ("mail@external", "mail\u{301}@external"),
        ("claude plugin install", "claude plugin marketplace add"), ("claude plugin install mail@external\n```", "claude plugin install mail@external")
    ])
    func `Refused ways to write it`(_ old: String, _ new: String) {
        #expect(isInvalid(outcome(sampleReadme.replacing(old, with: new))))
    }

    @Test(arguments: ["\u{B}", "\u{C}", "\u{1C}", "\u{1D}", "\u{1E}", "\u{85}", "\u{2028}", "\u{2029}", "\r", "\0"])
    func `Characters that hide text`(_ separator: String) {
        #expect(isInvalid(outcome("\(sampleReadme)\n```sh\nclaude plugin\(separator)install removed@external\n```")))
        #expect(isInvalid(outcome("\(sampleReadme)\na\(separator)b\n")))
    }

    @Test func `Limits of size`() {
        let slashes = String(repeating: "/", count: 60_000)
        for tail in [slashes, "'\(slashes)"] { #expect(outcome("\(sampleReadme)\n```sh\n\(tail)\n```") == Self.passes) }
        for tail in ["\(slashes)\(slashes)", "\(slashes)\\\n\(slashes)", String(repeating: "x\n", count: 600_000)] {
            #expect(isInvalid(outcome("\(sampleReadme)\n```sh\n\(tail)\n```")))
        }
        let nine = (0..<9).map { "claude plugin marketplace add other/m\($0)" }.joined(separator: "\n")
        #expect(isInvalid(outcome("```sh\n\(nine)\nclaude plugin install mail@external\n```")))
        #expect(isInvalid(outcome(sampleReadme, Array(repeating: 0x20, count: Readme.maxBytes + 1))))
    }

    @Test func `Unrelated entries do not decide, unreadable ones prevent a pass`() {
        let rest = #""metadata": {"x": 1, "x": 2}, "plugins": [{}, "future-form", {"name": "other space"}, {"name": "mail"}]}"#
        #expect(outcome(sampleReadme, Array(#"{"name": "external", \#(rest)"#.utf8)) == Self.passes)
        for data in [#"{}"#, #"[]"#, #"{"name": "external"}"#, #"{"name": "external", "plugins": [{}, "future-form"]}"#,
                     #"{"name": "external", "plugins": [{"name": "mail", "name": "other"}]}"#,
                     #"{"name": "external", "name": "other", "plugins": []}"#, #"{"name": "ex ternal", "plugins": []}"#] {
            guard case .failure(.uncertain) = outcome(sampleReadme, Array(data.utf8)) else { Issue.record("\(data)"); continue }
        }
        for data in [Array("{".utf8), [0xFF], manifest("external", "mail", "mail")] { #expect(isInvalid(outcome(sampleReadme, data))) }
    }

    @Test func `This repository's README against its own marketplace`() throws {
        func file(_ path: String) throws -> Data { try Data(contentsOf: Repository.root.appendingPathComponent(path)) }
        let readme = String(decoding: try file("README.md"), as: UTF8.self)
        #expect(outcome(readme, Array(try file(".claude-plugin/marketplace.json")))
            == .success(["che-apple-mail-mcp@che-apple-mail-mcp via PsychQuant/che-apple-mail-mcp"]))
    }

    // MARK: The command

    /// Runs the command in a folder with these files. The only `curl` it can find answers with this HTTP status.
    private func check(_ options: [String], _ files: [String: [UInt8]], http: Int = 200, served: [UInt8] = manifest()) throws -> Run {
        try withFolder { folder in
            for (path, data) in files { try Data(data).write(to: folder.appendingPathComponent(path)) }
            try Data(served).write(to: folder.appendingPathComponent("served"))
            let curl = folder.appendingPathComponent("curl")
            try Data("""
                #!/bin/sh
                [ "$2" = --version ] && { echo 'curl 8.4.0 fixture'; exit 0; }
                for last; do [ "$before" = --output ] && cp served "$last"; before=$last; done
                echo "$last" >> asked
                printf \(http)
                """.utf8).write(to: curl)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: curl.path)
            return try run(Repository.tool, ["check-install"] + options, in: folder, environment: ["PATH": "\(folder.path):/usr/bin:/bin"])
        }
    }

    // spectra-scenario: install-instruction-check / What could not be found out is no pass / The exit codes
    @Test func `Exit codes, without a partial success`() throws {
        let readme = ["README.md": Array(sampleReadme.utf8)]
        let found = try check([], readme)
        #expect(found.status == 0)
        #expect(found.output == """
            MEMBERSHIP_RESOLVED: mail@external via other/aggregator
            Scope: remote marketplace membership only.
            Claude loader/install not executed or verified.\n
            """)
        let gone = try check([], readme, http: 404)
        #expect(gone.status == 1 && gone.output.isEmpty && gone.errors.hasPrefix("INSTALL_RESOLUTION_INVALID: "), "\(gone)")
        let unclear = try check([], readme, served: Array("{}".utf8))
        #expect(unclear.status == 2 && unclear.output.isEmpty && unclear.errors.hasPrefix("INSTALL_RESOLUTION_UNCERTAIN: "), "\(unclear)")
        #expect(try check(["--readme=README.md"], readme).status == 0)
        #expect(try check(["--help"], [:]).status == 0)
        #expect(try check([], [:]).status == 1)
        #expect(try check([], ["README.md": [0xFF]]).status == 2)
        for options in [["--readme"], ["--readme", "--checkout-repo"], ["--other", "x"], ["--readme", "a", "--readme", "b"]] { #expect(try check(options, readme).status == 2) }
    }

    // spectra-scenario: install-instruction-check / A pull request reads its own marketplace from the checkout / A coordinated rename
    @Test func `The checkout stands for its own repository only`() throws {
        let readme = """
            ```sh
            claude plugin marketplace add owner/self
            claude plugin install new@new-market
            claude plugin marketplace add other/aggregator
            claude plugin install mail@external
            ```
            """
        let options = ["--readme", "r.md", "--checkout-repo", "Owner/Self", "--checkout-manifest", "local.json"]
        let files = ["r.md": Array(readme.utf8), "local.json": manifest("new-market", "new")]
        let both = try check(options, files)
        #expect(both.status == 0, "\(both.errors)")
        #expect(both.output.contains("Scope: checkout membership for Owner/Self;"))
        #expect(try check(options, files.merging(["local.json": manifest("new-market", "old")]) { $1 }).status == 1)
        #expect(try check(options, ["r.md": Array(readme.utf8)]).status == 1)   // no manifest in the checkout
        #expect(try check(["--readme", "r.md"], files).status == 1)             // without the option every source is remote
        #expect(try check(["--readme", "r.md", "--checkout-manifest", "local.json"], files).status == 1)
    }

    @Test func `A README that is a pipe, a link or too large`() throws {
        try withFolder { folder in
            let pipe = folder.appendingPathComponent("pipe").path, large = folder.appendingPathComponent("large").path
            let link = folder.appendingPathComponent("link").path
            try #require(mkfifo(pipe, 0o600) == 0)
            try Data(repeating: 0x78, count: Readme.maxBytes + 1).write(to: URL(fileURLWithPath: large))
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: large)
            for (path, status) in [(pipe, 1), (large, 1), (link, 2)] {
                #expect(try run(Repository.tool, ["check-install", "--readme", path], in: folder).status == Int32(status), "\(path)")
            }
        }
    }
}
