import Foundation
import InstallCheck
import ReleaseTools

// The checks that scripts/release.sh, scripts/package-mcpb.sh, the Makefile and GitHub Actions call (#900). From the repository root:
//   swift run --package-path Tools ReleaseTool <command>
let usage = """
    check-tag vX.Y.Z                      exit 0 when it is a tag the server's own version parser can read
    changelog newest [PATH]               print the newest released version
    changelog has VERSION [PATH]          exit 0 when VERSION has a released header
    changelog notes VERSION [PATH]        print the body of that version's section
    check-manifest VERSION [PATH]         exit 0 when mcpb/manifest.json names VERSION
    check-server-json VERSION [PATH]      exit 0 when every version in server.json is VERSION
    packaged-version BINARY MANIFEST      print the version both state, and write it next to BINARY
    check-install [--readme PATH] [--checkout-repo OWNER/REPO [--checkout-manifest PATH]]
                                          exit 0 when every plugin that the README installs is in the marketplace it
                                          names; OWNER/REPO is read from this checkout, every other one from GitHub.
                                          Exit 2 also when that could not be found out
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

/// Never runs a command of the README, and says so.
func checkInstall(_ options: [String]) -> Never {
    if options == ["--help"] || options == ["-h"] {
        print(usage)
        exit(0)
    }
    var given: [String: String] = [:], rest = options[...]
    while let option = rest.popFirst() {
        let parts = option.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard ["--readme", "--checkout-repo", "--checkout-manifest"].contains(parts[0]),
              let value = parts.count == 2 ? parts[1] : rest.popFirst(), parts.count == 2 || !value.hasPrefix("--"),
              given.updateValue(value, forKey: parts[0]) == nil else { fail(usage, code: 2) }
    }
    do {
        guard given["--checkout-manifest"] == nil || given["--checkout-repo"] != nil else {
            throw Refusal.invalid("--checkout-manifest requires --checkout-repo")
        }
        let checkout = try given["--checkout-repo"].map { try InstallCheck.repository($0) }
        let document = try InstallCheck.document(at: given["--readme"] ?? "README.md", "README")
        guard let readme = String(validating: document, as: UTF8.self) else { throw Refusal.uncertain("README is not UTF-8") }
        let download = Download()
        let resolved = try InstallCheck.resolve(readme: readme) { repository throws(Refusal) in
            guard repository.lowercased() == checkout?.lowercased() else { return try download.manifest(of: repository) }
            return try InstallCheck.document(at: given["--checkout-manifest"] ?? ".claude-plugin/marketplace.json",
                                             "checkout marketplace manifest")
        }
        for line in resolved { print("MEMBERSHIP_RESOLVED: \(line)") }
        print(checkout.map { "Scope: checkout membership for \($0); remote membership for other repositories." }
              ?? "Scope: remote marketplace membership only.")
        print("Claude loader/install not executed or verified.")
        exit(0)
    } catch Refusal.invalid(let reason) {
        fail("INSTALL_RESOLUTION_INVALID: \(reason)")
    } catch Refusal.uncertain(let reason) {
        fail("INSTALL_RESOLUTION_UNCERTAIN: \(reason)", code: 2)
    } catch {
        fail("INSTALL_RESOLUTION_UNCERTAIN: \(error)", code: 2)
    }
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
    let manifest = json(at: arguments[2])
    do {
        let version = try PackagedVersion.read(binary: binary, manifest: manifest)
        try Data("\(version)\n".utf8).write(to: PackagedVersion.sidecar(of: binary))
        print(version)
    } catch {
        fail("error: \(error)")
    }
case ("check-install", _):
    checkInstall(Array(arguments.dropFirst()))
default:
    fail(usage, code: 2)
}
