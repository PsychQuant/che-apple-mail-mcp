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
        case needsUpdate(version: String)
        case report(grants: [GrantValue], paths: [PathValue])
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
        let checkedBy: String
        let checkerVersion: String
        let installs: [InstallResult]
        let searchFailures: [SearchFailure]
        let note: String
    }

    static let note = "The states are the ones macOS gives to the run that read them. Full Disk Access and "
        + "Accessibility are judged for the process macOS holds responsible for that run (often the app that "
        + "started it); Automation is each binary's own grant. A server started by Claude Code or Claude "
        + "Desktop can see different states: call check_fda, check_automation and check_accessibility "
        + "through that server to read its own."

    // MARK: Running

    /// Checks the installs under `home`. `selfPath` is the resolved path of the running binary;
    /// `selfReport` gives its own report in process; `runOther` runs another install.
    static func check(home: String, selfPath: String, selfReport: () -> PermissionReport,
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
                                       selfReport: selfReport, runOther: runOther))
            }
        }
        return Result(checkedBy: selfPath, checkerVersion: AppVersion.current, installs: installs,
                      searchFailures: failures, note: note)
    }

    static func runSupervised(_ candidate: InstallCandidate, _ locator: InstallLocator) -> SupervisedRun {
        InstallSupervisor.run(path: candidate.path, arguments: ["--version", "--print-tcc-path"],
                              timeout: runTimeout, precheck: { locator.stillTheSame(candidate) })
    }

    private static func result(for candidate: InstallCandidate, locator: InstallLocator, selfPath: String,
                               selfReport: () -> PermissionReport,
                               runOther: (InstallCandidate, InstallLocator) -> SupervisedRun) -> InstallResult {
        func make(_ status: String, reason: String? = nil, version: String? = nil, inProcess: Bool = false,
                  grants: [GrantValue]? = nil, paths: [PathValue]? = nil) -> InstallResult {
            InstallResult(install: candidate.kind.rawValue, extensionName: candidate.extensionName,
                          binary: candidate.path, status: status, reason: reason, version: version,
                          ranInProcess: inProcess, grants: grants, paths: paths)
        }
        if candidate.path == selfPath {
            let report = selfReport()
            return make("checked", version: AppVersion.current, inProcess: true,
                        grants: grants(of: report), paths: paths(of: report))
        }
        // Only a binary whose release says it knows --print-tcc-path is run: an older one could start
        // the stdio server instead (releases before 2.27.0 have no --version).
        // The wrapper's sidecar holds the release tag, which may carry a leading "v".
        let declaredText = candidate.declaredVersion.map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }
        guard let declared = declaredText, let version = plainVersion(declared) else {
            return make("not-run", reason: "the install declares no readable version (manifest.json `version` "
                        + "or ~/bin/.CheAppleMailMCP.version), so it is not run")
        }
        if version.numbers.lexicographicallyPrecedes([6, 0, 1]) {
            return make("needs-update", reason: "the install declares \(version.text); releases up to 6.0.0 do not "
                        + "know --print-tcc-path, so it is not run", version: version.text)
        }
        let run = runOther(candidate, locator)
        if run.outcome == .changed {
            return make("changed", reason: "the binary changed after it was found; run the check again")
        }
        switch classify(run) {
        case .needsUpdate(let version):
            return make("needs-update", reason: "releases up to 6.0.0 do not know --print-tcc-path", version: version)
        case .report(let grants, let paths):
            return make("checked", version: version.text, grants: grants, paths: paths)
        case .failed(let reason):
            return make("run-failed", reason: reason)
        }
    }

    // MARK: Classifying a run

    static func classify(_ run: SupervisedRun) -> Classification {
        switch run.outcome {
        case .timedOut: return .failed(reason: "timed out after \(Int(runTimeout)) s")
        case .signaled(let number): return .failed(reason: "ended by signal \(number)")
        case .spawnFailed(let why): return .failed(reason: "could not start: \(why)")
        case .changed: return .failed(reason: "the binary changed")
        case .exited(let code) where code != 0: return .failed(reason: "exited \(code)")
        case .exited: break
        }
        let stdout = String(decoding: run.stdout, as: UTF8.self)
        if run.stderr.isEmpty, run.stdout.count <= 32, let version = plainVersion(stdout) {
            if version.numbers.lexicographicallyPrecedes([6, 0, 1]) {
                return .needsUpdate(version: version.text)
            }
            return .failed(reason: "printed only its version \(version.text)")
        }
        guard let (grants, paths) = parseReport(stdout) else {
            return .failed(reason: "the report is incomplete or has an unexpected value")
        }
        return .report(grants: grants, paths: paths)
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

    /// The `state [code]` pairs `PermissionReport` can print for each grant, from its own decision table.
    static let allowedPairs: [String: Set<String>] = {
        func pairs(_ reports: [PermissionReport], _ grant: PermissionReport.Grant) -> Set<String> {
            Set(reports.map { "\($0.state(grant).word) [\($0.code(grant))]" })
        }
        func report(fda: FDAStatus.Probe = .granted, automation: AutomationStatus.State = .granted,
                    accessibility: AccessibilityStatus.Probe = .granted) -> PermissionReport {
            PermissionReport(binaryPath: "", version: "", fda: fda, automation: automation, accessibility: accessibility)
        }
        return [
            PermissionReport.Grant.fullDiskAccess.name: pairs(
                [FDAStatus.Probe.granted, .denied, .noMailData, .undetermined].map { report(fda: $0) }, .fullDiskAccess),
            PermissionReport.Grant.automation.name: pairs(
                [AutomationStatus.State.granted, .denied, .notDetermined, .targetNotRunning].map { report(automation: $0) },
                .automation),
            PermissionReport.Grant.accessibility.name: pairs(
                [AccessibilityStatus.Probe.granted, .denied, .unsupported].map { report(accessibility: $0) }, .accessibility),
        ]
    }()

    static let availabilities: Set<String> = ["available", "not available", "cannot tell"]

    private static func isAllowed(_ pair: String, for grant: String) -> Bool {
        if allowedPairs[grant]?.contains(pair) == true { return true }
        // Automation's unknown status carries its number: `cannot tell [unknown -50]`.
        guard grant == PermissionReport.Grant.automation.name,
              pair.hasPrefix("cannot tell [unknown "), pair.hasSuffix("]") else { return false }
        let number = pair.dropFirst("cannot tell [unknown ".count).dropLast()
        let digits = number.hasPrefix("-") ? number.dropFirst() : number
        return !digits.isEmpty && digits.count <= 11 && digits.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// Each grant once under `Grants:` with an allowed pair, each path once under `Compose paths:`.
    static func parseReport(_ text: String) -> ([GrantValue], [PathValue])? {
        let grantNames = PermissionReport.Grant.allCases.map(\.name)
        let pathNames = PermissionReport.ComposePath.allCases.map(\.label)
        var section = ""
        var grants: [String: GrantValue] = [:]
        var paths: [String: PathValue] = [:]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line == "Grants:" { section = "grants"; continue }
            if line == "Compose paths:" { section = "paths"; continue }
            for name in grantNames where line.hasPrefix("  \(name): ") {
                guard section == "grants", grants[name] == nil else { return nil }
                let rest = String(line.dropFirst("  \(name): ".count))
                guard let dash = rest.range(of: " — ") else { return nil }
                let pair = String(rest[..<dash.lowerBound])
                guard isAllowed(pair, for: name), let open = pair.firstIndex(of: "[") else { return nil }
                grants[name] = GrantValue(name: name, state: String(pair[..<open].dropLast()),
                                          code: String(pair[pair.index(after: open)...].dropLast()))
            }
            for name in pathNames where line.hasPrefix("  \(name): ") {
                guard section == "paths", paths[name] == nil else { return nil }
                let rest = String(line.dropFirst("  \(name): ".count))
                let value = rest.range(of: " — ").map { String(rest[..<$0.lowerBound]) } ?? rest
                guard availabilities.contains(value) else { return nil }
                paths[name] = PathValue(name: name, availability: value)
            }
        }
        guard grants.count == grantNames.count, paths.count == pathNames.count else { return nil }
        return (grantNames.compactMap { grants[$0] }, pathNames.compactMap { paths[$0] })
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
    static func live() -> Result {
        let me = FullDiskAccessHelp.binaryPath()
        return check(home: NSHomeDirectory(), selfPath: me, selfReport: { PermissionReport.live() })
    }
}
