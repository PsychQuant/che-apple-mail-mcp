import Foundation
import ReleaseTools
import Testing

/// The command as release.sh and package-mcpb.sh run it.
struct ReleaseToolTests {
    @Test func `The repository's own files name the newest release`() throws {
        try withFolder { folder in
            func tool(_ arguments: String...) throws -> Run { try run(Repository.tool, arguments, in: folder) }
            let root = Repository.root.path
            let newest = try tool("changelog", "newest", "\(root)/CHANGELOG.md")
            #expect(newest.status == 0)
            let version = newest.output.trimmingCharacters(in: .newlines)
            #expect(try tool("changelog", "has", version, "\(root)/CHANGELOG.md").status == 0)
            #expect(try tool("changelog", "has", "0.0.0", "\(root)/CHANGELOG.md").status == 1)
            #expect(try tool("check-tag", "v\(version)").status == 0)
            #expect(try tool("check-tag", version).status == 1)
            let manifest = try tool("check-manifest", version, "\(root)/mcpb/manifest.json")
            #expect(manifest.status == 0, "\(manifest.errors)")
            let entry = try tool("check-server-json", version, "\(root)/server.json")
            #expect(entry.status == 0, "\(entry.errors)")
            let other = try tool("check-server-json", "0.0.0", "\(root)/server.json")
            #expect(other.status == 1)
            #expect(other.errors.contains("server.json: packages[0].version is '\(version)', releasing '0.0.0'\n"), "\(other.errors)")
        }
    }

    @Test func `A file that cannot be read and a wrong use exit 2`() throws {
        try withFolder { folder in
            for arguments in [["check-server-json", "9.8.7"], ["check-manifest", "9.8.7"], ["changelog", "newest"], [], ["changelog"],
                              ["check-tag"], ["changelog", "has"], ["check-tag", "v1.0.0", "x"], ["packaged-version", "/bin/echo", "none.json"]] {
                #expect(try run(Repository.tool, arguments, in: folder).status == 2, "\(arguments)")
            }
            try Data("{".utf8).write(to: folder.appendingPathComponent("server.json"))
            let broken = try run(Repository.tool, ["check-server-json", "9.8.7"], in: folder)
            #expect(broken.status == 2)
            #expect(broken.errors.contains("could not read server.json"))
            #expect(try run(Repository.tool, ["packaged-version", "/bin/echo", "server.json"], in: folder).status == 2)
        }
    }

    // spectra-scenario: release-checks / A file names another version / release.sh stops before the tag
    /// The check as release.sh ships it, from its `if !` to its `fi`: it stops the release, and it stands before the tag.
    @Test(arguments: ["check-server-json", "check-manifest", "changelog has", "check-tag"])
    func `release.sh stops before the tag`(_ command: String) throws {
        let text = try String(contentsOf: Repository.root.appendingPathComponent("scripts/release.sh"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let starts = lines.indices.filter { lines[$0].hasPrefix("if ! \"$RELEASE_TOOL\" \(command) ") }
        let start = try #require(starts.count == 1 ? starts[0] : nil, "\(starts.count) checks")
        let end = try #require(lines[start...].firstIndex(of: "fi"))
        let tag = try #require(lines.firstIndex { $0.hasPrefix("git tag -a ") })
        #expect(end < tag)
        func script(_ version: String) -> String {
            """
            set -euo pipefail
            die() {
                echo "error: $*" >&2
                exit 1
            }
            VERSION=\(version)
            VERSION_NO_V=9.8.7

            """ + lines[start...end].joined(separator: "\n") + "\necho reached\n"
        }
        try withFolder { folder in
            for version in ["9.8.7", "9.8.6"] {
                try FileManager.default.createDirectory(at: folder.appendingPathComponent("mcpb"), withIntermediateDirectories: true)
                let files = ["server.json": VersionChecksTests.entry(version: "\"\(version)\""),
                             "mcpb/manifest.json": "{\"version\": \"\(version)\"}", "CHANGELOG.md": "## [\(version)]\nx\n"]
                for (name, content) in files { try Data(content.utf8).write(to: folder.appendingPathComponent(name)) }
                let passes = version == "9.8.7"
                let tag = command == "check-tag" && !passes ? "v9.8.7-rc1" : "v9.8.7"
                let done = try run(URL(fileURLWithPath: "/bin/bash"), ["-c", script(tag)], in: folder,
                                   environment: ["RELEASE_TOOL": Repository.tool.path])
                #expect((done.status == 0) == passes, "\(done.errors)")
                #expect(done.output.contains("reached") == passes)
                #expect(done.errors.contains("error: ") == !passes)
            }
        }
    }
}

struct PackagedVersionTests {
    private func read(_ script: String, manifest: String = #"{"version": "3.1.0"}"#, seconds: Double = 5) throws -> Result<String, PackagedVersion.Failure> {
        try withFolder { folder in
            let binary = folder.appendingPathComponent("Server")
            try Data("#!/bin/sh\n[ \"$1\" = --version ] || exit 99\n\(script)\n".utf8).write(to: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
            let manifest = try JSON(parsing: manifest.utf8)
            return Result { () throws(PackagedVersion.Failure) in
                try PackagedVersion.read(binary: binary, manifest: manifest, seconds: seconds)
            }
        }
    }

    @Test(arguments: ["printf '3.1.0\\n'", "printf 3.1.0"])
    func `The version both state`(_ script: String) throws {
        #expect(try read(script) == .success("3.1.0"))
    }

    @Test(arguments: [
        ("printf '2.99.0\\n'", "does not match mcpb/manifest.json"), ("printf '3.1.0\\nextra\\n'", "invalid version"),
        ("printf '3.1.0\\n\\n'", "invalid version"), ("printf '3.1.0\\0'", "invalid version"), ("printf '\\377'", "invalid version"),
        ("true", "invalid version"), ("echo 3.1.0; (/bin/sleep 1; echo extra) & exit 0", "invalid version"),
        ("exec /usr/bin/yes", "timed out"), ("echo fixture-error >&2; exit 1", "(exit 1, stderr 'fixture-error\\n')")
    ])
    func `An answer that is not that version`(_ script: String, _ reason: String) throws {
        guard case .failure(let failure) = try read(script) else { Issue.record("no failure"); return }
        #expect(failure.description.contains(reason), "\(failure)")
    }

    @Test(arguments: [#"{"version": "3.1.0\n"}"#, #"{"version": "3.1.\u00000"}"#, #"{"version": 3.1}"#, #"{"version": null}"#, "{}",
                      #"{"version": "3.1.0", "version": "3.1.0"}"#, #"{"version": "03.1.0"}"#])
    func `A manifest without a canonical version`(_ manifest: String) throws {
        guard case .failure(let failure) = try read("printf '3.1.0\\n'", manifest: manifest) else { Issue.record("no failure"); return }
        #expect(failure.description.contains("manifest version"))
    }

    /// Also when the binary leaves a process behind that keeps its output open.
    @Test(arguments: ["exec /bin/sleep 30", "/bin/sleep 30 & wait", "echo 3.1.0; /bin/sleep 30 & exit 0"])
    func `A binary that does not answer is stopped`(_ script: String) throws {
        let start = ContinuousClock.now
        guard case .failure(let failure) = try read(script, seconds: 1) else { Issue.record("no failure"); return }
        #expect(failure.description.contains("timed out after 1 seconds"))
        #expect(ContinuousClock.now - start < .seconds(15))
    }

    @Test func `A binary that cannot run`() throws {
        let manifest = try JSON(parsing: #"{"version": "3.1.0"}"#.utf8)
        try withFolder { folder in
            _ = #expect(throws: PackagedVersion.Failure.self) {
                try PackagedVersion.read(binary: folder.appendingPathComponent("none"), manifest: manifest)
            }
        }
    }
}
