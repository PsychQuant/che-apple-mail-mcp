import Foundation
import ReleaseTools

// The release checks that scripts/release.sh and scripts/package-mcpb.sh call (#900). From the repository root:
//   swift run --package-path Tools ReleaseTool <command>
let usage = """
    check-tag vX.Y.Z                      exit 0 when it is a tag the server's own version parser can read
    changelog newest [PATH]               print the newest released version
    changelog has VERSION [PATH]          exit 0 when VERSION has a released header
    changelog notes VERSION [PATH]        print the body of that version's section
    check-manifest VERSION [PATH]         exit 0 when mcpb/manifest.json names VERSION
    check-server-json VERSION [PATH]      exit 0 when every version in server.json is VERSION
    packaged-version BINARY MANIFEST      print the version both state, and write it next to BINARY
    Exit 1: the check failed. Exit 2: wrong use, or a file that cannot be read.
    """

func fail(_ message: String, code: Int32 = 1) -> Never {
    // The throwing write: the other one aborts on a broken pipe (#346), and Linux's `stderr` is a mutable global.
    try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
    exit(code)
}

func contents(of path: String) -> Data {
    do { return try Data(contentsOf: URL(fileURLWithPath: path)) } catch {
        fail("could not read \(path): \(error.localizedDescription)", code: 2)
    }
}

func json(at path: String) -> JSON {
    do { return try JSON(parsing: contents(of: path)) } catch {
        fail("could not read \(path): \(error) at byte \(error.offset)", code: 2)
    }
}

func changelog(at path: String?) -> (path: String, log: Changelog) {
    let path = path ?? "CHANGELOG.md"
    guard let log = Changelog(contents(of: path)) else { fail("could not read \(path): not UTF-8", code: 2) }
    return (path, log)
}

let arguments = Array(CommandLine.arguments.dropFirst())
func argument(_ index: Int) -> String? { index < arguments.count ? arguments[index] : nil }

switch (arguments.first, arguments.count) {
case ("check-tag", 2):
    exit(ReleaseVersion.isTag(arguments[1]) ? 0 : 1)
case ("changelog", 2...3) where arguments[1] == "newest":
    let (path, log) = changelog(at: argument(2))
    guard let version = log.newest else { fail("no released \"## [x.y.z]\" header found in \(path)") }
    print(version)
case ("changelog", 3...4) where arguments[1] == "has":
    exit(changelog(at: argument(3)).log.has(arguments[2]) ? 0 : 1)
case ("changelog", 3...4) where arguments[1] == "notes":
    let (path, log) = changelog(at: argument(3))
    guard let notes = log.notes(arguments[2]) else { fail("no released section for [\(arguments[2])] in \(path)") }
    print(notes)
case ("check-manifest", 2...3):
    let path = argument(2) ?? "mcpb/manifest.json"
    if let problem = VersionChecks.manifestProblem(json(at: path), releasing: arguments[1]) { fail("    \(path): \(problem)") }
case ("check-server-json", 2...3):
    let path = argument(2) ?? "server.json"
    let problems = VersionChecks.serverEntryProblems(json(at: path), releasing: arguments[1])
    if !problems.isEmpty { fail(problems.map { "    \(path): \($0)" }.joined(separator: "\n")) }
case ("packaged-version", 3):
    let binary = URL(fileURLWithPath: arguments[1])
    do {
        let version = try PackagedVersion.read(binary: binary, manifest: try? Data(contentsOf: URL(fileURLWithPath: arguments[2])))
        try Data("\(version)\n".utf8).write(to: PackagedVersion.sidecar(of: binary))
        print(version)
    } catch {
        fail("error: \(error)")
    }
default:
    fail(usage, code: 2)
}
