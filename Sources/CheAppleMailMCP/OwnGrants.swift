import Darwin
import Foundation
import MailSQLite

/// At start-up, use this binary's own grants when that adds a permission and loses none (#772).
///
/// macOS judges Full Disk Access, Accessibility and Automation for the responsible process, which depends
/// on how the session was started. The server can make itself that process by replacing its image with itself,
/// disclaimed, as che-ical-mcp does (PsychQuant/che-ical-mcp#343). One grant on this binary then serves
/// every app that starts it.
///
/// The rule differs from che-ical-mcp's, which switches whenever the host lacks a grant. Here a host can
/// have Full Disk Access while this binary has only Accessibility, and switching would stop every local
/// read. So both sets are read first, each by a child with a time limit, and compared. Automation for
/// System Events, which the GUI compose paths also need, is not compared: it can be read only while
/// System Events runs.
///
/// Fail-open throughout: anything that cannot be read or done leaves the server running as it was.
///
/// Security: this gives a launcher nothing new. Any process that can start this binary can start it
/// disclaimed itself, so a grant on the binary is usable by every program running as the user.
enum OwnGrants {

    /// `auto` (default), `always` or `never`.
    static let settingKey = "CHE_MAIL_OWN_GRANTS"
    /// Set for the replaced image only; it stops a second switch.
    static let sentinelKey = "CHE_MAIL_OWN_GRANTS_SWITCHED"

    enum Setting: Equatable {
        case auto, always, never
        /// Any other value: treated as `auto`, and said so on stderr.
        case unrecognized

        init(_ raw: String?) {
            switch raw {
            case nil, "", "auto": self = .auto
            case "always": self = .always
            case "never": self = .never
            default: self = .unrecognized
            }
        }
    }

    typealias Grant = PermissionReport.Grant
    typealias State = PermissionReport.GrantState

    /// The three states as one process sees them. Automation that macOS would still ask about counts as
    /// not granted, so "cannot tell" there means Mail was closed or the answer was not a known one.
    struct Snapshot: Equatable {
        var fullDiskAccess: State
        var automation: State
        var accessibility: State

        subscript(_ grant: Grant) -> State {
            switch grant {
            case .fullDiskAccess: return fullDiskAccess
            case .automation: return automation
            case .accessibility: return accessibility
            }
        }

        static func live() -> Snapshot {
            let report = PermissionReport.live()
            return Snapshot(fullDiskAccess: report.state(.fullDiskAccess),
                            automation: automationState(report.automation),
                            accessibility: report.state(.accessibility))
        }

        static func automationState(_ state: AutomationStatus.State) -> State {
            state == .notDetermined ? .notGranted : PermissionReport.state(of: state)
        }

    }

    /// What a probe child prints: its three states, and whether it was its own responsible process. The
    /// second part shows that the disclaim took effect, or that the host's grants are the ones read.
    struct Reading: Equatable {
        var snapshot: Snapshot
        var isSelfResponsible: Bool

        // A changed set of fields needs a new number.
        private static let prefix = "own-grants/1"
        private static let words: [(State, String)] = [
            (.granted, "granted"), (.notGranted, "not-granted"), (.cannotTell, "cannot-tell"),
        ]

        var line: String {
            ([Self.prefix, isSelfResponsible ? "self" : "host"] + Grant.allCases.map { grant in
                Self.words.first { $0.0 == snapshot[grant] }!.1
            }).joined(separator: " ")
        }

        init(snapshot: Snapshot, isSelfResponsible: Bool) {
            self.snapshot = snapshot
            self.isSelfResponsible = isSelfResponsible
        }

        init?(line: String) {
            let parts = line.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: " ")
            guard parts.count == 5, parts[0] == Self.prefix, ["self", "host"].contains(parts[1]) else { return nil }
            let states = parts.dropFirst(2).compactMap { word in Self.words.first { $0.1 == word }?.0 }
            guard states.count == 3 else { return nil }
            snapshot = Snapshot(fullDiskAccess: states[0], automation: states[1], accessibility: states[2])
            isSelfResponsible = parts[1] == "self"
        }

        static func live() -> Reading? {
            guard let responsible = ResponsibleProcess.current() else { return nil }
            return Reading(snapshot: .live(), isSelfResponsible: responsible.isSelf)
        }
    }

    /// Why the server keeps running under the process that started it. Closed set.
    enum StayReason: Equatable {
        case modeReadsNoGrants
        case alreadySwitched
        case turnedOff
        case responsibleProcessUnknown
        case alreadyResponsible
        case hostHasEveryGrant
        case grantsUnreadable
        case nothingToGain
        /// This binary has something the host lacks, but switching would lose these.
        case wouldLose([Grant])
        /// This binary has something the host lacks, but Mail is closed, so nobody can say whether
        /// switching would lose Automation.
        case automationUnknown
    }

    /// Why it switches. Closed set.
    enum SwitchReason: Equatable {
        case gains([Grant])
        /// The mode is about this binary's own grants (`--setup`, `--check-installs`).
        case modeShowsOwnGrants
        case requested
    }

    enum Decision: Equatable {
        case stay(StayReason)
        case switchToOwn(SwitchReason)
    }

    /// The modes that read a grant. The others never touch one, so they start unchanged.
    static func readsGrants(_ mode: RunMode) -> Bool {
        switch mode {
        case .server, .setup, .checkFDA, .checkFDAQuiet, .printTCCPath, .checkInstalls: return true
        case .version, .ownGrants, .setDirectTransportCredential, .forgetDirectTransportSend, .draftReview, .archiveRegistry,
             .archiveDistribution, .usageError:
            return false
        }
    }

    /// `host` and `own` are called only when the decision depends on them: each starts a process.
    static func decide(mode: RunMode, setting: Setting, switched: Bool, responsible: ResponsibleProcess?,
                       host: () -> Snapshot?, own: () -> Snapshot?) -> Decision {
        guard readsGrants(mode) else { return .stay(.modeReadsNoGrants) }
        if switched { return .stay(.alreadySwitched) }
        if setting == .never { return .stay(.turnedOff) }
        guard let responsible else { return .stay(.responsibleProcessUnknown) }
        if responsible.isSelf { return .stay(.alreadyResponsible) }
        if setting == .always { return .switchToOwn(.requested) }
        if mode == .setup || mode == .checkInstalls { return .switchToOwn(.modeShowsOwnGrants) }

        guard let hostStates = host() else { return .stay(.grantsUnreadable) }
        if Grant.allCases.allSatisfy({ hostStates[$0] == .granted }) { return .stay(.hostHasEveryGrant) }
        guard let ownStates = own() else { return .stay(.grantsUnreadable) }
        let gains = Grant.allCases.filter { ownStates[$0] == .granted && hostStates[$0] != .granted }
        if gains.isEmpty { return .stay(.nothingToGain) }
        // A permission that works is not traded for one that is missing or unknown.
        let losses = Grant.allCases.filter { hostStates[$0] == .granted && ownStates[$0] != .granted }
        if !losses.isEmpty { return .stay(.wouldLose(losses)) }
        if hostStates.automation == .cannotTell, ownStates.automation != .granted { return .stay(.automationUnknown) }
        return .switchToOwn(.gains(gains))
    }

    /// The stderr line for a decision, or nil when there is nothing a reader would act on.
    static func note(_ decision: Decision, responsible: ResponsibleProcess?) -> String? {
        func names(_ grants: [Grant]) -> String { grants.map(\.name).joined(separator: " and ") }
        let host = responsible.map { DisplayText.escaped($0.path) } ?? "the app that started this server"
        let binary = DisplayText.escaped(FullDiskAccessHelp.binaryPath())
        switch decision {
        case .switchToOwn(.gains(let grants)):
            return "own grants: \(host) has no \(names(grants)) and this binary does, so macOS is asked to "
                + "check this binary instead (\(settingKey)=never turns this off; #772)"
        case .switchToOwn(.requested):
            return "own grants: macOS is asked to check this binary (\(settingKey)=always; #772)"
        case .stay(.wouldLose(let grants)):
            // The Automation list has no "+": an entry appears only after the binary itself asks.
            let listed = grants.filter { $0 != .automation }
            var steps: [String] = []
            if !listed.isEmpty { steps.append("add \(binary) under \(names(listed)) in System Settings") }
            if grants.contains(.automation) { steps.append("run \(binary) --setup and click Check next to Automation") }
            return "own grants: this server kept the grants of \(host), because its own lack \(names(grants)). "
                + "To use its own, \(steps.joined(separator: ", and ")), then reconnect the server (#772)"
        case .stay(.automationUnknown):
            return "own grants: this server kept the grants of \(host), because Mail was closed and its own "
                + "Automation permission could not be read. Open Mail, then reconnect the server (#772)"
        case .stay, .switchToOwn(.modeShowsOwnGrants):
            return nil
        }
    }

    // MARK: start-up

    /// The note of this start, for the check tools: a client seldom shows a server's stderr.
    nonisolated(unsafe) private(set) static var startUpNote: String?

    /// `text`, followed by why the server did not use its own grants, when it did not.
    static func withStartUpNote(_ text: String) -> String {
        startUpNote.map { text + "\n\n" + $0 } ?? text
    }

    /// Called once, before the launch mode is dispatched. Returns when the server is to go on as it is.
    static func applyAtStartUp(mode: RunMode) {
        let environment = ProcessInfo.processInfo.environment
        let switched = !(environment[sentinelKey] ?? "").isEmpty
        // Read, then removed, so no process this server starts inherits it.
        unsetenv(sentinelKey)
        guard readsGrants(mode) else { return }
        let responsible = ResponsibleProcess.current()
        if switched {
            // The sentinel is an ordinary variable, so it is not proof that a switch happened.
            if let responsible, !responsible.isSelf {
                Diagnostics.emit("own grants: \(sentinelKey) is set, but macOS still checks "
                    + "\(DisplayText.escaped(responsible.path)); going on with its grants (#772)\n")
            }
            return
        }
        let setting = Setting(environment[settingKey])
        if setting == .unrecognized { Diagnostics.emit("\(settingKey) is neither auto, always nor never; using auto\n") }
        // `--check-fda --quiet` is run by the plugin's hook, which waits two seconds.
        let limit = mode == .checkFDAQuiet ? 0.7 : probeTimeout
        let decision = decide(mode: mode, setting: setting, switched: false, responsible: responsible,
                              host: { readGrants(disclaimed: false, timeout: limit) },
                              own: { readGrants(disclaimed: true, timeout: limit) })
        let note = Self.note(decision, responsible: responsible)
        if let note { Diagnostics.emit(note + "\n") }
        guard case .switchToOwn = decision else { startUpNote = note; return }
        let failure = replaceImage()
        Diagnostics.emit("own grants: could not switch (\(failure)); running as before\n")
    }

    // MARK: the two spawns

    private typealias SetDisclaim =
        @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32

    /// Makes the spawned process its own responsible process. Private libSystem API, the call Claude
    /// Desktop's own launcher makes; looked up, never linked.
    static func disclaim(_ attributes: inout posix_spawnattr_t?) -> Bool {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "responsibility_spawnattrs_setdisclaim") else { return false }
        return unsafeBitCast(symbol, to: SetDisclaim.self)(&attributes, 1) == 0
    }

    private static func withCStrings<R>(_ strings: [String],
                                        _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
        let pointers = strings.map { strdup($0) }
        defer { pointers.forEach { free($0) } }
        return body(pointers + [nil])
    }

    /// Replaces this process with the same binary and arguments as its own responsible process. The pid,
    /// the open descriptors (the MCP pipes) and the environment stay. Returns only on failure.
    private static func replaceImage() -> String {
        guard let path = ResponsibleProcess.executablePath(of: getpid()) else { return "own path unknown" }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return "posix_spawnattr_init failed" }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0 else {
            return "POSIX_SPAWN_SETEXEC refused"
        }
        guard disclaim(&attributes) else { return "this macOS has no disclaim call" }
        setenv(sentinelKey, "1", 1)
        defer { unsetenv(sentinelKey) }
        let status = withCStrings(CommandLine.arguments) { posix_spawn(nil, path, nil, &attributes, $0, environ) }
        return String(cString: strerror(status))
    }

    static let probeTimeout: TimeInterval = 3

    /// The grants of this binary itself (`disclaimed`) or of the process responsible for this one, read by
    /// a child so that a permission service that does not answer cannot stop the server from starting.
    /// nil when the reading fails, takes too long, or was made for the other of the two.
    private static func readGrants(disclaimed: Bool, timeout: TimeInterval) -> Snapshot? {
        guard let reading = probe(disclaimed: disclaimed, timeout: timeout),
              reading.isSelfResponsible == disclaimed else { return nil }
        return reading.snapshot
    }

    static func probe(path: String? = ResponsibleProcess.executablePath(of: getpid()),
                      arguments: [String] = [RunMode.ownGrantsFlag],
                      disclaimed: Bool, timeout: TimeInterval) -> Reading? {
        guard let path else { return nil }
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { return nil }
        defer { close(descriptors[0]) }

        var attributes: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        guard posix_spawnattr_init(&attributes) == 0 else { close(descriptors[1]); return nil }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawn_file_actions_init(&actions) == 0 else { close(descriptors[1]); return nil }
        defer { posix_spawn_file_actions_destroy(&actions) }
        // Only the three descriptors named here reach the child: it must not hold the MCP pipes.
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              !disclaimed || disclaim(&attributes),
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDOUT_FILENO) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0
        else { close(descriptors[1]); return nil }

        var child: pid_t = 0
        let status = withCStrings([path] + arguments) {
            posix_spawn(&child, path, &actions, &attributes, $0, environ)
        }
        close(descriptors[1])
        guard status == 0 else { return nil }

        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        var output = Data()
        var finished = false
        // The answer is one short line; anything longer is not it.
        while !finished, output.count <= 256 {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { break }
            var waiting = pollfd(fd: descriptors[0], events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, Int32(min((deadline - now) / 1_000_000 + 1, 1_000)))
            if ready < 0, errno != EINTR { break }
            guard ready > 0 else { continue }
            var buffer = [UInt8](repeating: 0, count: 257)
            let count = read(descriptors[0], &buffer, buffer.count)
            if count > 0 { output.append(contentsOf: buffer[0..<count]) }
            else if count == 0 { finished = true }
            else if errno != EINTR { break }
        }
        // Closing its output does not mean it exited, so it is always killed before it is reaped.
        kill(child, SIGKILL)
        reap(child)
        return finished ? Reading(line: String(decoding: output, as: UTF8.self)) : nil
    }

    /// Waits at most about half a second. A child stuck in the kernel outlives SIGKILL; it is left to a
    /// background thread, as `InstallSupervisor` does.
    private static func reap(_ child: pid_t) {
        var status: Int32 = 0
        for _ in 0..<100 {
            let reaped = waitpid(child, &status, WNOHANG)
            if reaped == child || (reaped < 0 && errno != EINTR) { return }
            usleep(5_000)
        }
        Thread.detachNewThread { var ignored: Int32 = 0; while waitpid(child, &ignored, 0) < 0, errno == EINTR {} }
    }
}
