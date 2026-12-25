import AppKit
import CoreServices
import Foundation

/// #887 — opens Mail in the background when it is not running. Only `create_draft` uses it: a tool that
/// reads must not make Mail appear, so every other tool keeps the refusal of `preflightAutomation`.
enum MailLauncher {
    /// How long Mail may take to be ready, the launch request included.
    static let limit: TimeInterval = 20
    static let pollInterval: TimeInterval = 0.1

    /// Why Mail cannot be used after the attempt.
    struct Failure: LocalizedError, Equatable {
        let reason: String
        var errorDescription: String? { "Mail was not running, and \(reason)" }
    }

    struct Environment {
        /// The running-application list with the re-reads of #499, so that a running Mail that is missing
        /// from the list for a moment is not taken for a closed one.
        var isRunning: () -> Bool
        /// One look at the list: Mail is there and has finished launching.
        var hasFinishedLaunching: () -> Bool
        /// The Apple Event permission status. It does not return while its target is still launching (measured:
        /// 75 s and 160 s for a slow test app), so it is asked only after `hasFinishedLaunching`.
        var permission: () -> OSStatus
        /// Asks for the launch; the argument is how long the request itself may take.
        var launch: (TimeInterval) throws -> Void
        var now: () -> TimeInterval
        var sleep: (TimeInterval) -> Void

        /// A Mail that is listed but not reachable yet would still be refused as "not running" by `preflightAutomation`.
        func isReady() -> Bool { hasFinishedLaunching() && permission() != OSStatus(procNotFound) }

        static let live = Environment(
            isRunning: { AutomationStatus.isRunning(AutomationStatus.mailBundleId) },
            hasFinishedLaunching: {
                NSRunningApplication.runningApplications(withBundleIdentifier: AutomationStatus.mailBundleId)
                    .contains { $0.isFinishedLaunching }
            },
            permission: { AutomationStatus.determinePermission(AutomationStatus.mailBundleId) },
            launch: MailLauncher.requestLaunch,
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: { Thread.sleep(forTimeInterval: $0) })
    }

    /// Returns whether this call opened Mail. A Mail that is still starting is waited for, not opened again;
    /// with `mayLaunch` false (this call opened Mail before) a closed one is not opened a second time.
    static func openIfNotRunning(_ environment: Environment = .live, mayLaunch: Bool = true) throws -> Bool {
        let end = environment.now() + limit
        var launched = false
        while !environment.isReady() {
            if !launched, !environment.isRunning() {
                guard mayLaunch else { throw Failure(reason: "it closed again after this call had opened it.") }
                try environment.launch(max(0, end - environment.now()))
                launched = true
                continue
            }
            guard environment.now() < end else {
                throw Failure(reason: "it did not finish starting within \(Int(limit)) seconds.")
            }
            environment.sleep(pollInterval)
        }
        return launched
    }

    /// A Mail that has just been opened brings its old windows back, and some of them late: in the live check of
    /// 2026-12-25 a second viewer window was listed only after the call had opened its compose window. The compose
    /// script refuses when a window with the subject was there before, and takes a new one for its own, so the old
    /// ones should be back first. This makes a mix-up less likely and does not rule it out: the viewer window was
    /// late with this wait too. Waits until the window list has not changed for `windowsQuiet`, for at most `windowsLimit`.
    static let windowsQuiet: TimeInterval = 3
    static let windowsLimit: TimeInterval = 10

    static func waitForRestoredWindows(_ environment: Environment = .live, windows: () throws -> String) rethrows {
        let end = environment.now() + windowsLimit
        var seen = try windows(), since = environment.now()
        while environment.now() - since < windowsQuiet, environment.now() < end {
            environment.sleep(0.5)
            let current = try windows()
            if current != seen { seen = current; since = environment.now() }
        }
    }

    /// LaunchServices, without bringing Mail to the front.
    private static func requestLaunch(_ timeout: TimeInterval) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AutomationStatus.mailBundleId) else {
            throw Failure(reason: "macOS did not find the application.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        let answered = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var refusal: Error?
        NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
            lock.lock(); refusal = error; lock.unlock()
            answered.signal()
        }
        // No answer in time is not a refusal: the wait on the running list decides.
        guard answered.wait(timeout: .now() + timeout) == .success else { return }
        lock.lock(); defer { lock.unlock() }
        if let refusal { throw Failure(reason: "macOS could not open it: \(refusal.localizedDescription)") }
    }
}

/// Whether one `create_draft` call opened Mail. The direct write and the GUI path share it, so a call that
/// goes on from one to the other still says so.
final class MailOpening: @unchecked Sendable {
    static let note = " [Mail was not running, so it was opened]"

    private let lock = NSLock()
    private var opened = false
    private var reversed = false

    /// One call asks for at most one launch.
    var mayLaunch: Bool { lock.lock(); defer { lock.unlock() }; return !opened }

    /// The direct write was reversed after the draft had been in Mail's store: from here on this call may
    /// not say that nothing was written, nor ask for a plain retry (#475, #479).
    func recordReversedWrite() { lock.lock(); reversed = true; lock.unlock() }

    /// The error of the GUI path when Mail could not be used.
    func refusal(_ failure: MailLauncher.Failure) -> MailError {
        lock.lock(); defer { lock.unlock() }
        return .operationFailed(reversed
            ? "Mail's compose window was not opened: \(failure.localizedDescription)"
            : Self.nothingWritten(failure.localizedDescription))
    }

    static func nothingWritten(_ why: String) -> String {
        "create_draft did not create this draft: \(why) Nothing was written. Open Mail and call again."
    }

    func record(_ openedNow: Bool) {
        lock.lock(); defer { lock.unlock() }
        opened = opened || openedNow
    }

    /// Empty when Mail was already running.
    var disclosure: String {
        lock.lock(); defer { lock.unlock() }
        return opened ? Self.note : ""
    }

    /// The error of a call that failed after Mail was opened, with the note where the error carries a message.
    func disclosing(_ error: Error) -> Error {
        let note = disclosure
        guard !note.isEmpty, let mail = error as? MailError else { return error }
        switch mail {
        case .invalidParameter(let message): return MailError.invalidParameter(message + note)
        case .operationFailed(let message): return MailError.operationFailed(message + note)
        case .scriptFailed(let message, let code): return MailError.scriptFailed(message: message + note, code: code)
        default: return error
        }
    }
}
