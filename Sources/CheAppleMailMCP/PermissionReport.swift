import Foundation
import MailSQLite

/// #817 — the report `--print-tcc-path` prints: the three grants a compose path
/// depends on, as this run sees them, and the compose paths they allow.
///
/// Pure: the probes are read by `live()` only, so the decision table and the
/// text are tested without Mail. The live probes are the existing non-prompting
/// ones (`FDAStatus`, `AutomationStatus`, `AccessibilityStatus`): no prompt, no
/// settings pane, Mail is not launched.
///
/// The path table follows the TCC ladder in `compose-wrapper-free.md`:
/// (a) GUI compose needs Accessibility + Automation, (a′) the opt-in direct-write
/// draft needs Full Disk Access + Automation, (b) `open_mailto` needs none.
struct PermissionReport {

    enum Grant: Equatable, CaseIterable {
        case fullDiskAccess, automation, accessibility

        var name: String {
            switch self {
            case .fullDiskAccess: return "Full Disk Access"
            case .automation: return "Automation (Mail)"
            case .accessibility: return "Accessibility"
            }
        }

        /// Whose grant macOS checks. Full Disk Access and Accessibility go to the
        /// responsible process (#214, `FullDiskAccessHelp`, `AccessibilityStatus`);
        /// the signed binary holds its own Automation grant (#288, `AutomationStatus`).
        var judgedFor: String {
            switch self {
            case .fullDiskAccess, .accessibility:
                return "the process macOS holds responsible for this run, often the app that "
                    + "started it (a terminal, Claude.app), and this binary only when it is its own "
                    + "responsible process"
            case .automation:
                return "this binary's own grant"
            }
        }
    }

    enum GrantState: Equatable {
        case granted, notGranted, cannotTell

        var word: String {
            switch self {
            case .granted: return "granted"
            case .notGranted: return "not granted"
            case .cannotTell: return "cannot tell"
            }
        }
    }

    enum Availability: Equatable {
        case available
        /// The grants that are not granted.
        case notAvailable([Grant])
        /// No needed grant is denied, but these cannot be read.
        case cannotTell([Grant])
    }

    enum ComposePath: CaseIterable {
        case directWriteDraft, guiCompose, openMailto

        var label: String {
            switch self {
            case .directWriteDraft: return "Direct-write draft"
            case .guiCompose: return "GUI compose"
            case .openMailto: return "open_mailto"
            }
        }

        var needs: [Grant] {
            switch self {
            case .directWriteDraft: return [.fullDiskAccess, .automation]
            case .guiCompose: return [.accessibility, .automation]
            case .openMailto: return []
            }
        }

        /// What else the path depends on that this run cannot see.
        var note: String {
            switch self {
            case .directWriteDraft:
                return "create_draft writes the draft into Mail's store. Also needs, in the server's "
                    + "environment, CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1 and a CHE_MAIL_APP_ACCESS "
                    + "other than never, and a call that meets the direct-write conditions "
                    + "(message-composition spec); this run cannot see those."
            case .guiCompose:
                return "compose_email, create_draft, update_draft, reply_email and forward_email with "
                    + "a body type into Mail's own compose window. Automation for System Events is "
                    + "also needed and is not read here."
            case .openMailto:
                return "Opens a compose window through the system's default mail client; no "
                    + "attachments, and you save or send it yourself."
            }
        }
    }

    let binaryPath: String
    let version: String
    let fda: FDAStatus.Probe
    let automation: AutomationStatus.State
    let accessibility: AccessibilityStatus.Probe
    /// The process macOS checks Full Disk Access and Accessibility for (#772); nil when it cannot be read.
    var responsible: ResponsibleProcess?

    // MARK: decision table

    static func state(of probe: FDAStatus.Probe) -> GrantState {
        switch probe {
        case .granted: return .granted
        case .denied: return .notGranted
        case .noMailData, .undetermined: return .cannotTell
        }
    }

    static func state(of state: AutomationStatus.State) -> GrantState {
        switch state {
        case .granted: return .granted
        case .denied: return .notGranted
        case .notDetermined, .targetNotRunning, .unknown: return .cannotTell
        }
    }

    static func state(of probe: AccessibilityStatus.Probe) -> GrantState {
        switch probe {
        case .granted: return .granted
        case .denied: return .notGranted
        case .unsupported: return .cannotTell
        }
    }

    func state(_ grant: Grant) -> GrantState {
        switch grant {
        case .fullDiskAccess: return Self.state(of: fda)
        case .automation: return Self.state(of: automation)
        case .accessibility: return Self.state(of: accessibility)
        }
    }

    /// A denied grant outranks one that cannot be read: the path is then known
    /// not to work, whatever the unreadable grant turns out to be.
    func availability(of path: ComposePath) -> Availability {
        let missing = path.needs.filter { state($0) == .notGranted }
        if !missing.isEmpty { return .notAvailable(missing) }
        let unknown = path.needs.filter { state($0) == .cannotTell }
        if !unknown.isEmpty { return .cannotTell(unknown) }
        return .available
    }

    // MARK: text

    /// The probe's own result, so two results with the same state get their own
    /// next step (#817 verify r1: an unexpected open error is not missing Mail data).
    func code(_ grant: Grant) -> String {
        switch grant {
        case .fullDiskAccess:
            switch fda {
            case .granted: return "granted"
            case .denied: return "denied"
            case .noMailData: return "no-mail-data"
            case .undetermined: return "undetermined"
            }
        case .automation:
            switch automation {
            case .granted: return "granted"
            case .denied: return "denied"
            case .notDetermined: return "not-determined"
            case .targetNotRunning: return "mail-not-running"
            case .unknown(let status): return "unknown \(status)"
            }
        case .accessibility:
            switch accessibility {
            case .granted: return "granted"
            case .denied: return "denied"
            case .unsupported: return "unsupported"
            }
        }
    }

    func detail(_ grant: Grant) -> String {
        switch grant {
        case .fullDiskAccess:
            switch fda {
            case .granted: return "the Envelope Index opened for reading"
            case .denied: return "opening the Envelope Index was refused"
            case .noMailData:
                return "no Envelope Index was found: Mail is not set up here, or a Full Disk Access "
                    + "denial hides ~/Library/Mail"
            case .undetermined: return "opening the Envelope Index failed with an unexpected error"
            }
        case .automation:
            switch automation {
            case .granted: return "Apple Events to Mail are permitted"
            case .denied: return "a denial is recorded for this binary"
            case .notDetermined:
                return "no decision recorded yet; the first Mail tool that sends an Apple Event "
                    + "shows the prompt"
            case .targetNotRunning:
                return "Mail is not running, so the permission cannot be read (this check does not "
                    + "launch Mail)"
            case .unknown(let code): return "unexpected Apple Events status \(code)"
            }
        case .accessibility:
            switch accessibility {
            case .granted: return "GUI scripting is allowed"
            case .denied: return "GUI scripting is not allowed"
            case .unsupported: return "not a macOS environment"
            }
        }
    }

    private static func names(_ grants: [Grant]) -> String {
        grants.map(\.name).joined(separator: " and ")
    }

    func pathLine(_ path: ComposePath) -> String {
        let status: String
        switch availability(of: path) {
        case .available:
            status = path.needs.isEmpty ? "available — needs no permission" : "available"
        case .notAvailable(let grants):
            status = "not available — \(Self.names(grants)) not granted"
        case .cannotTell(let grants):
            status = "cannot tell — \(Self.names(grants)) cannot be read (see Grants)"
        }
        return "\(path.label): \(status)"
    }

    var text: String {
        var lines: [String] = []
        lines.append("CheAppleMailMCP \(version) — permission check (--print-tcc-path)")
        lines.append("")
        lines.append("Binary: \(Self.escapedForDisplay(binaryPath))")
        if let responsible {
            lines.append("Responsible process: \(Self.escapedForDisplay(responsible.path))"
                + (responsible.isSelf ? " (this binary)" : ""))
        }
        lines.append("")
        lines.append("These are the states macOS gives to this run. A server that Claude Code or "
            + "Claude Desktop starts can see different ones, because Full Disk Access and "
            + "Accessibility are judged for the process macOS holds responsible for the run. "
            + "To read a running server's own states, call check_fda, check_automation and "
            + "check_accessibility through that server.")
        lines.append("")
        lines.append("Grants:")
        for grant in Grant.allCases {
            lines.append("  \(grant.name): \(state(grant).word) [\(code(grant))] — \(detail(grant)).")
            lines.append("    Judged for: \(grant.judgedFor).")
        }
        lines.append("")
        lines.append("Compose paths:")
        for path in ComposePath.allCases {
            lines.append("  " + pathLine(path))
            if !path.needs.isEmpty {
                lines.append("    Needs: \(Self.names(path.needs)).")
            }
            lines.append("    \(path.note)")
        }
        lines.append("")
        lines.append("Every path above is refused when the server's CHE_MAIL_APP_ACCESS is never.")
        return lines.joined(separator: "\n")
    }

    /// #817: control characters, U+0085, U+2028 and U+2029 (and the backslash, so the result is
    /// unambiguous) written as `\u{XXXX}`, so a path never breaks the report into extra lines.
    static func escapedForDisplay(_ text: String) -> String {
        var shown = ""
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value) || scalar.value == 0x2028
                || scalar.value == 0x2029 || scalar == "\\" {
                shown += String(format: "\\u{%04X}", scalar.value)
            } else {
                shown.unicodeScalars.append(scalar)
            }
        }
        return shown
    }

    // MARK: live

    /// Reads the three existing non-prompting probes for this run.
    static func live() -> PermissionReport {
        PermissionReport(binaryPath: FullDiskAccessHelp.binaryPath(),
                         version: AppVersion.current,
                         fda: FDAStatus.probe(),
                         automation: AutomationStatus.probe(),
                         accessibility: AccessibilityStatus.probe(),
                         responsible: ResponsibleProcess.current())
    }
}
