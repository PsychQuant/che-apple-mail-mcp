import Darwin
import Foundation
import MailSQLite

/// #817 — `--check-installs`: finds the Claude Code and Claude Desktop installs, checks each one's
/// identity, runs each other install once as `--version --print-tcc-path` under `InstallSupervisor`,
/// reports the running binary in process, and prints one JSON object.
enum InstallCheck {
    static let runTimeout: TimeInterval = 20

    struct GrantValue: Codable, Equatable {
        let name: String
        let state: String
        let code: String
    }

    struct PathValue: Codable, Equatable {
        let name: String
        let availability: String
    }

    enum Classification: Equatable {
        case report(version: String, grants: [GrantValue], paths: [PathValue])
        case failed(reason: String)
    }

    struct InstallResult: Codable, Equatable {
        let install: String
        let extensionName: String?
        let binary: String?
        let status: String
        let reason: String?
        let version: String?
        let ranInProcess: Bool
        let grants: [GrantValue]?
        let paths: [PathValue]?
    }

    struct SearchFailure: Codable, Equatable {
        let place: String
        let reason: String
    }

    struct Result: Codable, Equatable {
        /// The capability marker this binary looks for in the other installs; printing it also keeps it in
        /// the binary.
        let capability: String
        let checkedBy: String
        let checkerVersion: String
        let installs: [InstallResult]
        let searchFailures: [SearchFailure]
        let note: String
    }

    static let note = "The states are each install's own permissions (#772), except when CHE_MAIL_OWN_GRANTS=never "
        + "makes the running binary read those of the app that started it. A server can run with other "
        + "ones: it keeps the permissions of the app that started it when its own would lose one, and "
        + "versions without #772 always do. Call check_fda, check_automation and check_accessibility "
        + "through that server to read the ones it has."

    // MARK: Running

    /// Checks the installs under `home`. `selfPath` is the resolved path of the running binary and
    /// `selfIdentity` the identity of the file there when the check started (nil when it could not be
    /// read); `selfReport` gives its own report in process; `runOther` runs another install.
    static func check(home: String, selfPath: String, selfIdentity: FileIdentity?, selfReport: () -> PermissionReport,
                      runOther: (InstallCandidate, InstallLocator) -> SupervisedRun = runSupervised) -> Result {
        let locator = InstallLocator(home: home)
        var installs: [InstallResult] = []
        var failures: [SearchFailure] = []
        for finding in locator.locate() {
            switch finding {
            case .searchFailure(let place, let reason):
                failures.append(SearchFailure(place: place, reason: reason))
            case .refused(let kind, let name, let status, let reason):
                installs.append(InstallResult(install: kind.rawValue, extensionName: name, binary: nil, status: status,
                                              reason: reason, version: nil, ranInProcess: false, grants: nil, paths: nil))
            case .candidate(let candidate):
                installs.append(result(for: candidate, locator: locator, selfPath: selfPath,
                                       selfIdentity: selfIdentity, selfReport: selfReport, runOther: runOther))
            }
        }
        return Result(capability: InstallCapability.marker, checkedBy: selfPath, checkerVersion: AppVersion.current, installs: installs,
                      searchFailures: failures, note: note)
    }

    static func runSupervised(_ candidate: InstallCandidate, _ locator: InstallLocator) -> SupervisedRun {
        InstallSupervisor.run(path: candidate.path, arguments: ["--version", "--print-tcc-path"],
                              timeout: runTimeout, precheck: { locator.stillTheSame(candidate) })
    }

    private static func result(for candidate: InstallCandidate, locator: InstallLocator, selfPath: String,
                               selfIdentity: FileIdentity?, selfReport: () -> PermissionReport,
                               runOther: (InstallCandidate, InstallLocator) -> SupervisedRun) -> InstallResult {
        func make(_ status: String, reason: String? = nil, version: String? = nil, inProcess: Bool = false,
                  grants: [GrantValue]? = nil, paths: [PathValue]? = nil) -> InstallResult {
            InstallResult(install: candidate.kind.rawValue, extensionName: candidate.extensionName,
                          binary: candidate.path, status: status, reason: reason, version: version,
                          ranInProcess: inProcess, grants: grants, paths: paths)
        }
        if Array(candidate.path.utf8) == Array(selfPath.utf8) {
            // The running image is the file this check started from only when the identity read then is
            // the one found, and the file is still that one after the readings were taken (another install
            // may have run in between); otherwise the image's readings are not the file's.
            let changed = make("changed", reason: "the file at this path is not the one this check started from; "
                               + "run the check again", version: candidate.declaredVersion)
            guard let selfIdentity, selfIdentity == candidate.identity else { return changed }
            let report = selfReport()
            guard locator.stillTheSame(candidate) else { return changed }
            return make("checked", version: AppVersion.current, inProcess: true,
                        grants: grants(of: report), paths: paths(of: report))
        }
        // Only an executable that carries the capability marker is run. A declared version is not proof:
        // the binary and its declaration are replaced separately, and a release that predates the flags may
        // start the stdio server (releases from 2.1.0 to 6.0.0 also ask Mail to check for mail).
        switch InstallCapability.evidence(at: candidate.path, expected: candidate.identity) {
        case .notSupported:
            return make("needs-update", reason: "the binary does not have --check-installs, so it is not run",
                        version: candidate.declaredVersion)
        case .unreadable(let why):
            return make("not-run", reason: "the binary could not be checked for --check-installs (\(why)), "
                        + "so it is not run", version: candidate.declaredVersion)
        case .supported:
            break
        }
        let run = runOther(candidate, locator)
        if run.outcome == .changed {
            return make("changed", reason: "the binary changed after it was found; run the check again",
                        version: candidate.declaredVersion)
        }
        switch classify(run) {
        case .report(let version, let grants, let paths):
            return make("checked", version: version, grants: grants, paths: paths)
        case .failed(let reason):
            return make("run-failed", reason: reason, version: candidate.declaredVersion)
        }
    }

    // MARK: Classifying a run

    static func classify(_ run: SupervisedRun) -> Classification {
        switch run.outcome {
        case .timedOut: return .failed(reason: "timed out after \(Int(runTimeout)) s")
        case .signaled(let number): return .failed(reason: "ended by signal \(number)")
        case .spawnFailed(let why): return .failed(reason: "could not start: \(why)")
        case .changed: return .failed(reason: "the binary changed")
        case .lost(let why): return .failed(reason: why)
        case .exited(let code) where code != 0: return .failed(reason: "exited \(code)")
        case .exited: break
        }
        let stdout = String(decoding: run.stdout, as: UTF8.self)
        if let version = plainVersion(stdout) {
            return .failed(reason: "printed only its version \(version.text)")
        }
        guard let (version, grants, paths) = parseReport(stdout) else {
            return .failed(reason: "the report is incomplete or has a value the report cannot produce")
        }
        return .report(version: version, grants: grants, paths: paths)
    }

    /// A whole output that is one line holding a plain `x.y.z` without leading zeros.
    static func plainVersion(_ text: String) -> (text: String, numbers: [Int])? {
        var line = text
        if line.hasSuffix("\n") { line.removeLast() }
        let parts = line.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  part == "0" || !part.hasPrefix("0"), part.count <= 9, let number = Int(part) else { return nil }
            numbers.append(number)
        }
        return (line, numbers)
    }

    // MARK: Parsing a report

    static let availabilities: Set<String> = ["available", "not available", "cannot tell"]

    /// The probe result whose code is `code`, for each grant; nil for a code `PermissionReport` cannot print.
    static func fdaProbe(_ code: String) -> FDAStatus.Probe? {
        [FDAStatus.Probe.granted, .denied, .noMailData, .undetermined].first { probeReport(fda: $0).code(.fullDiskAccess) == code }
    }

    static func automationState(_ code: String) -> AutomationStatus.State? {
        if let known = [AutomationStatus.State.granted, .denied, .notDetermined, .targetNotRunning]
            .first(where: { probeReport(automation: $0).code(.automation) == code }) { return known }
        guard code.hasPrefix("unknown "), let status = OSStatus(code.dropFirst("unknown ".count)) else { return nil }
        let state = AutomationStatus.State.unknown(status)
        return probeReport(automation: state).code(.automation) == code ? state : nil
    }

    static func accessibilityProbe(_ code: String) -> AccessibilityStatus.Probe? {
        [AccessibilityStatus.Probe.granted, .denied, .unsupported].first { probeReport(accessibility: $0).code(.accessibility) == code }
    }

    private static func probeReport(fda: FDAStatus.Probe = .granted, automation: AutomationStatus.State = .granted,
                                    accessibility: AccessibilityStatus.Probe = .granted) -> PermissionReport {
        PermissionReport(binaryPath: "", version: "", fda: fda, automation: automation, accessibility: accessibility)
    }

    /// The report's version (from its first line), and each grant once under `Grants:` and each path once
    /// under `Compose paths:`. The codes are turned back into probe results, and the states and paths must
    /// be exactly the ones `PermissionReport` prints for those results; anything else is not a report.
    static func parseReport(_ text: String) -> (String, [GrantValue], [PathValue])? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let prefix = "CheAppleMailMCP "
        let suffix = " — permission check (--print-tcc-path)"
        guard let first = lines.first, first.hasPrefix(prefix), first.hasSuffix(suffix),
              let version = plainVersion(String(first.dropFirst(prefix.count).dropLast(suffix.count))) else { return nil }
        let grantNames = PermissionReport.Grant.allCases.map(\.name)
        let pathNames = PermissionReport.ComposePath.allCases.map(\.label)
        var section = ""
        var seenSections: Set<String> = []
        var grants: [String: (state: String, code: String)] = [:]
        var paths: [String: String] = [:]
        for line in lines.dropFirst() {
            if line == "Grants:" || line == "Compose paths:" {
                section = line == "Grants:" ? "grants" : "paths"
                guard seenSections.insert(section).inserted else { return nil }
                continue
            }
            for name in grantNames where line.hasPrefix("  \(name): ") {
                guard section == "grants", grants[name] == nil else { return nil }
                let rest = String(line.dropFirst("  \(name): ".count))
                guard let dash = rest.range(of: " — ") else { return nil }
                let pair = String(rest[..<dash.lowerBound])
                guard pair.hasSuffix("]"), let open = pair.range(of: " [") else { return nil }
                grants[name] = (String(pair[..<open.lowerBound]), String(pair[open.upperBound...].dropLast()))
            }
            for name in pathNames where line.hasPrefix("  \(name): ") {
                guard section == "paths", paths[name] == nil else { return nil }
                let rest = String(line.dropFirst("  \(name): ".count))
                let value = rest.range(of: " — ").map { String(rest[..<$0.lowerBound]) } ?? rest
                guard availabilities.contains(value) else { return nil }
                paths[name] = value
            }
        }
        guard let fda = grants[PermissionReport.Grant.fullDiskAccess.name].flatMap({ fdaProbe($0.code) }),
              let automation = grants[PermissionReport.Grant.automation.name].flatMap({ automationState($0.code) }),
              let accessibility = grants[PermissionReport.Grant.accessibility.name].flatMap({ accessibilityProbe($0.code) })
        else { return nil }
        let expected = probeReport(fda: fda, automation: automation, accessibility: accessibility)
        let expectedGrants = Self.grants(of: expected)
        let expectedPaths = Self.paths(of: expected)
        for grant in expectedGrants where grants[grant.name]?.state != grant.state { return nil }
        for path in expectedPaths where paths[path.name] != path.availability { return nil }
        return (version.text, expectedGrants, expectedPaths)
    }

    static func grants(of report: PermissionReport) -> [GrantValue] {
        PermissionReport.Grant.allCases.map {
            GrantValue(name: $0.name, state: report.state($0).word, code: report.code($0))
        }
    }

    static func paths(of report: PermissionReport) -> [PathValue] {
        PermissionReport.ComposePath.allCases.map { path in
            let availability: String
            switch report.availability(of: path) {
            case .available: availability = "available"
            case .notAvailable: availability = "not available"
            case .cannotTell: availability = "cannot tell"
            }
            return PathValue(name: path.label, availability: availability)
        }
    }

    // MARK: Output

    /// Pretty JSON with every control character, U+0085, U+2028 and U+2029 escaped.
    static func json(_ result: Result) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        guard let data = try? encoder.encode(result) else { return "{\"error\": \"the result could not be encoded\"}" }
        var text = ""
        for scalar in String(decoding: data, as: UTF8.self).unicodeScalars {
            switch scalar.value {
            case 0x7F...0x9F, 0x2028, 0x2029: text += String(format: "\\u%04X", scalar.value)
            default: text.unicodeScalars.append(scalar)
            }
        }
        return text
    }

    /// The live check: this process's own resolved path and report.
    /// The identity of the running binary's file, read as early as the check can (nil when it cannot).
    static func runningFileIdentity() -> FileIdentity? {
        try? FileIdentity.read(FullDiskAccessHelp.binaryPath()).get()
    }

    /// The home the wrapper and the plugin command use (`$HOME`), so `~/bin` here is the `~/bin` they mean;
    /// `NSHomeDirectory()` only when `HOME` is not an absolute path.
    static func homeFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        // A byte test: `hasPrefix("/")` would miss a "/" followed by a combining mark (one Character).
        if let home = environment["HOME"], home.utf8.first == UInt8(ascii: "/") { return home }
        return NSHomeDirectory()
    }

    static func live(selfIdentity: FileIdentity?) -> Result {
        let me = FullDiskAccessHelp.binaryPath()
        return check(home: homeFolder(), selfPath: me, selfIdentity: selfIdentity,
                     selfReport: { PermissionReport.live() })
    }
}
