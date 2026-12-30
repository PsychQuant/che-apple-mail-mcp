import Foundation
import CheMCPKit
import DraftReview
import ArchiveTree

// #320 — ignore SIGPIPE process-wide, before any transport starts.
//
// The kernel's default disposition kills the process on a write to a broken
// pipe BEFORE write() returns to Swift, so no try?/do-catch can intercept it.
// This server has ~26 FileHandle.standardError.write sites and a stdout-based
// stdio transport; a host that closes its read end while the server lives
// turned any of them into a silent SIGKILL-style death (verified on the real
// binary: broken-pipe stderr + a startup diagnostic → killed by signal 13).
//
// With SIG_IGN the write returns EPIPE as an errno instead: the throwing
// stderr writes swallow it (advisory diagnostics must not kill the server),
// and stdin EOF still ends the stdio receive loop. StdioShutdownTests (#329)
// separately pin progress during blocked Mail work; SIG_IGN does not provide
// that scheduling guarantee.
signal(SIGPIPE, SIG_IGN)

// Entry point for che-apple-mail-mcp.
// Parse the launch mode BEFORE starting the stdio server so the onboarding
// flags (--setup / --check-fda, #213) divert cleanly and the default MCP stdio
// path stays byte-for-byte untouched.
let runMode = RunMode.parse(CommandLine.arguments)
// #772: may replace this process with itself, so it comes before anything is opened or read from stdin.
OwnGrants.applyAtStartUp(mode: runMode)
switch runMode {
case .server:
    // Read once, before anything is written: a start this setting refuses leaves no state file behind (#797).
    let appAccess: MailAccessPolicy
    do {
        appAccess = try MailAccessPolicy.configured()
    } catch {
        Diagnostics.emit(error.localizedDescription + "\n")
        exit(2)
    }
    do {
        try publishWrapperRuntimeState(version: AppVersion.current)
    } catch {
        MailController.emitDiagnostic("wrapper runtime state update failed: \(error.localizedDescription)")
    }
    let server = try await CheAppleMailMCPServer(appAccess: appAccess)
    try await server.run()
case .checkInstalls:
    // #817: the identity of this binary's file is read first, so a file replaced while the check runs is
    // not reported with this image's readings. Other installs run under a supervisor whose signal
    // handlers kill the supervised group (InstallSupervisor.handledSignals).
    InstallSupervisor.installSignalHandlers()
    let startIdentity = InstallCheck.runningFileIdentity()
    print(InstallCheck.json(InstallCheck.live(selfIdentity: startIdentity)))
case .printTCCPath:
    // #817: status only — no prompt, no settings pane, Mail is not launched.
    print(PermissionReport.live().text)
case .checkFDA:
    exit(SetupCLI.runCheckFDA())
case .checkFDAQuiet:
    exit(SetupCLI.runCheckFDAQuiet())
case .setup:
    await SetupWindow.run()
case .setDirectTransportCredential(let address):
    let outcome = DirectTransportCLI.setCredential(
        address: address, readPassword: DirectTransportCLI.readPasswordFromStandardInput,
        store: { try DirectTransportCredential.store(address: $0, password: $1) })
    Diagnostics.emit(outcome.message + "\n")
    exit(outcome.status)
case .forgetDirectTransportSend(let messageID):
    let outcome = DirectTransportCLI.forget(
        messageID: messageID, records: SendRecordStore(directory: ClassificationPolicyStore.defaultDirectory))
    Diagnostics.emit(outcome.message + "\n")
    exit(outcome.status)
case .ownGrants:
    // Ends by itself if the server that started it is gone and a permission service does not answer.
    alarm(10)
    guard let reading = OwnGrants.Reading.live() else { exit(1) }
    print(reading.line)
case .draftReview(let arguments):
    let answer = DraftReviewCommand.run(arguments)
    print(answer.output, terminator: "")
    Diagnostics.emit(answer.error)
    exit(answer.status)
case .archiveRegistry(let arguments):
    ArchiveCommands.registry(arguments).finish()
case .archiveDistribution(let arguments):
    ArchiveCommands.distribution(arguments).finish()
case .usageError(let message):
    Diagnostics.emit(message + "\n")
    exit(64)
case .version:
    // #303: lets `scripts/release.sh` interrogate the ACTUAL shipped artifact
    // (each slice of the universal binary) instead of separately compiling a
    // host-only probe — which a legal `#if arch(...)` or `#if compiler(...)`
    // in Version.swift could make disagree with what ships.
    print(AppVersion.current)
}
