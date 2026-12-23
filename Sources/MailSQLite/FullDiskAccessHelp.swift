import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Shared, actionable guidance for the case where Apple Mail's Envelope Index
/// (the SQLite fast path) can't be read because **Full Disk Access (FDA)** is
/// not granted to the process responsible for this server.
///
/// Whose grant counts (#211 → #214 → #772): macOS checks the **responsible process**, not necessarily
/// this binary. #211 told users to grant the binary, which did nothing for a server started by Claude
/// Code in a terminal; #214 therefore named the terminal first. A background session has neither as its
/// responsible process, so that advice failed too. Since #772 the server switches to its own grants at
/// start-up when that adds a permission and loses none (`OwnGrants`), so one instruction holds for every
/// way of starting it: grant this binary. The text also names the process checked right now
/// (`ResponsibleProcess`).
///
/// Full Disk Access has no request API: an app can only open the settings pane. A Developer ID-signed
/// build keeps the grant across version bumps (TCC binds it to the signing identity, not the cdhash).
public enum FullDiskAccessHelp {

    /// Deep-link that opens System Settings → Privacy & Security → Full Disk Access.
    public static let settingsDeepLink =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"

    /// Absolute path of the currently-running binary: the entry to add in System Settings.
    ///
    /// Uses `_NSGetExecutablePath` (the real executable path) rather than
    /// `argv[0]`, which is not guaranteed to be the executable: a PATH launch
    /// gives a bare name, a symlink launch gives the link, and a launcher can
    /// rewrite it (#211 CODEX-4). Falls back to argv[0] only if that API fails.
    public static func binaryPath() -> String {
        #if canImport(Darwin)
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)   // first call: learn required size
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: Int(size))
            if _NSGetExecutablePath(&buffer, &size) == 0 {
                let path = String(cString: buffer)
                if !path.isEmpty {
                    // resolvingSymlinksInPath gives the canonical real path —
                    // the exact entry TCC matches against.
                    return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                }
            }
        }
        #endif
        // Fallback: argv[0], best-effort.
        let argv0 = CommandLine.arguments.first ?? ""
        guard !argv0.isEmpty else { return "the CheAppleMailMCP binary" }
        if argv0.hasPrefix("/") { return argv0 }
        let cwd = FileManager.default.currentDirectoryPath
        return URL(fileURLWithPath: argv0, relativeTo: URL(fileURLWithPath: cwd))
            .standardizedFileURL.path
    }

    /// A full, multi-line actionable block. `reason` is a short lead-in
    /// describing what concretely failed (e.g. the SQLite open error).
    public static func guidance(reason: String) -> String {
        """
        \(reason)
        Apple Mail's Envelope Index (the SQLite fast path) requires Full Disk \
        Access. macOS checks it for the *responsible process*, which is not always \
        this server. \(ResponsibleProcess.sentence(.current()))

        Grant it once, to this server:
          1. Open Full Disk Access settings: \(settingsDeepLink)
          2. Add and enable \(binaryPath())
          3. Reconnect the server (/mcp in Claude Code, or quit and reopen Claude Desktop).

        \(ownGrantsNote)

        With a Developer ID-signed build, the grant survives version bumps (it binds \
        to the signing identity, not the binary hash).
        """
    }

    /// What makes "grant this server" the right advice whatever started it (#772).
    public static let ownGrantsNote = """
        When it starts, the server uses its own grants if that adds a permission and \
        loses none, so the same entry serves every app that starts it. Give it all three: \
        Full Disk Access, Accessibility, and Automation for Mail (run it with --setup and \
        click Check). While it lacks one that the app starting it has, it keeps that app's grants.
        """

    /// Compact one-line suffix for short tool-call error strings.
    ///
    public static func unavailableSuffix() -> String {
        "Grant Full Disk Access to this server, \(binaryPath()), via \(settingsDeepLink), then "
            + "reconnect it (/mcp in Claude Code, or quit and reopen Claude Desktop). If access is "
            + "already granted, run check_fda: it retries opening the index and says which process "
            + "macOS checks."
    }
}
