import AppKit
import CoreServices
import Foundation

/// #887 — opens Mail in the background when it is not running. Only `create_draft` uses it: a tool that
/// reads must not make Mail appear, so every other tool keeps the refusal of `preflightAutomation`.
enum MailLauncher {
    /// How long Mail may take to be ready, the launch request included.
    static let limit: TimeInterval = 20
    static let pollInterval: TimeInterval = 0.1

    /// Why Mail is not running after the attempt.
    struct Failure: LocalizedError, Equatable {
        let reason: String
        var errorDescription: String? { "Mail is not running, and \(reason)" }
    }

    struct Environment {
        /// The running-application list with the re-reads of #499, so that a running Mail that is missing
        /// from the list for a moment is not taken for a closed one.
        var isRunning: () -> Bool
        /// One look, for the wait: Mail is in the list and Apple Events find it. A Mail that is listed but
        /// not reachable yet would still be refused as "not running" by `preflightAutomation`.
        var isReady: () -> Bool
        /// Asks for the launch; the argument is how long the request itself may take.
        var launch: (TimeInterval) throws -> Void
        var now: () -> TimeInterval
        var sleep: (TimeInterval) -> Void

        static let live = Environment(
            isRunning: { AutomationStatus.isRunning(AutomationStatus.mailBundleId) },
            isReady: {
                AutomationStatus.Environment.live.isRunning(AutomationStatus.mailBundleId)
                    && AutomationStatus.determinePermission(AutomationStatus.mailBundleId) != OSStatus(procNotFound)
            },
            launch: MailLauncher.requestLaunch,
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: { Thread.sleep(forTimeInterval: $0) })
    }

    /// Returns whether this call opened Mail.
    static func openIfNotRunning(_ environment: Environment = .live) throws -> Bool {
        guard !environment.isRunning() else { return false }
        let end = environment.now() + limit
        try environment.launch(limit)
        while !environment.isReady() {
            guard environment.now() < end else {
                throw Failure(reason: "it did not start within \(Int(limit)) seconds of being opened.")
            }
            environment.sleep(pollInterval)
        }
        return true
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
