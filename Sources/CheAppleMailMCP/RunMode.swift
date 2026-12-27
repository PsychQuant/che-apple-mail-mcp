import ArchiveTree
import DraftReview
import Foundation

/// How the binary was launched, parsed from `argv` **before** the stdio MCP
/// server starts. `--setup` / `--check-fda` divert to the onboarding paths
/// (#213); the default (no recognized flag) keeps the MCP stdio path
/// byte-for-byte untouched — that path must never link the GUI runloop.
public enum RunMode: Equatable {
    case server        // default — the stdio MCP server
    case setup         // --setup — the SwiftUI Full Disk Access setup window
    case checkFDA      // --check-fda — headless one-shot status print + open the pane
    /// `--check-fda --quiet` — exit status ONLY: no output, no settings pane
    /// (#355). A caller that wants to *detect* a missing grant (the plugin's
    /// session-start hook) must not, by asking, throw System Settings in the
    /// user's face on every session.
    case checkFDAQuiet
    case version       // --version — print AppVersion.current and exit (#303)
    /// `--print-tcc-path` (#817): print the Full Disk Access, Automation and
    /// Accessibility states this run sees and the compose paths they allow,
    /// then exit. No prompt, no settings pane, Mail is not launched.
    case printTCCPath
    /// `--check-installs` (#817): find the Claude Code and Claude Desktop installs, run each other one's
    /// `--version --print-tcc-path` under a supervisor, and print one JSON object.
    case checkInstalls
    /// `--direct-transport-set-credential <address>` (#742): store the password
    /// read from standard input in the server's own keychain item.
    case setDirectTransportCredential(address: String)
    /// `--direct-transport-forget <message-id>` (#742): remove an unknown entry
    /// from the record of sent drafts.
    case forgetDirectTransportSend(messageID: String)
    /// `--own-grants` alone (#772): print the three grant states this run sees as one line, for
    /// `OwnGrants.probeOwn`. Internal: the server starts it, not a user.
    case ownGrants
    /// `--draft-review …` (#900): prepare or compare captured mails, offline. Everything after the flag is its own.
    case draftReview([String])
    case archiveRegistry([String])
    case archiveDistribution([String])
    /// A direct-transport flag without its value, or both at once.
    case usageError(String)

    static let ownGrantsFlag = "--own-grants"

    /// Parse from raw `argv` (argv[0] is the binary path; flags follow). `--setup`
    /// wins over `--check-fda` if both are somehow present (GUI is the richer path).
    public static func parse(_ arguments: [String]) -> RunMode {
        let words = Array(arguments.dropFirst())
        if words == [ownGrantsFlag] { return .ownGrants }
        // First, because a file name after it can look like any of the flags below.
        switch words.first {
        case DraftReviewCommand.flag: return .draftReview(Array(words.dropFirst()))
        case ArchiveCommands.registryFlag: return .archiveRegistry(Array(words.dropFirst()))
        case ArchiveCommands.distributionFlag: return .archiveDistribution(Array(words.dropFirst()))
        default: break
        }
        let credential = words.firstIndex(of: "--direct-transport-set-credential")
        let forget = words.firstIndex(of: "--direct-transport-forget")
        if credential != nil && forget != nil {
            return .usageError("--direct-transport-set-credential and --direct-transport-forget cannot be combined")
        }
        // These change state, so they run only as the whole command line: a
        // `--version` or `--setup` that also carries one must not store or forget.
        if credential != nil {
            guard words.count == 2, credential == 0 else {
                return .usageError("--direct-transport-set-credential takes exactly one argument, the account's address, and nothing else")
            }
            return .setDirectTransportCredential(address: words[1])
        }
        if forget != nil {
            guard words.count == 2, forget == 0 else {
                return .usageError("--direct-transport-forget takes exactly one argument, the Message-ID the result named, and nothing else")
            }
            return .forgetDirectTransportSend(messageID: words[1])
        }
        let flags = Set(words)
        // #817: a status report wins over the flags that act (open a window or a
        // pane) and over --version, as che-ical-mcp dispatches its --print-tcc-path.
        // #817: `--check-installs` wins over `--version`, so the plugin command can call
        // `--version --check-installs`: a release from 2.27.0 to 6.0.0 answers with its version and stops. Older
        // releases start the server on unknown flags, which is why callers first look for the capability marker.
        if flags.contains("--check-installs") { return .checkInstalls }
        if flags.contains("--print-tcc-path") { return .printTCCPath }
        if flags.contains("--setup") { return .setup }
        if flags.contains("--check-fda") {
            return flags.contains("--quiet") ? .checkFDAQuiet : .checkFDA
        }
        if flags.contains("--version") { return .version }
        return .server
    }
}
