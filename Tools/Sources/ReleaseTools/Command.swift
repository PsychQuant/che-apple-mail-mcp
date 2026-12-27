import Foundation
import Synchronization

/// Runs a program without a shell and without input, and waits for a limited time.
public enum Command {
    public struct Result: Equatable, Sendable {
        /// 128 and more after a signal, as a shell reports it.
        public let status: Int32
        /// The first 1,000 bytes.
        public let output: [UInt8], errors: [UInt8]

        public init(status: Int32, output: [UInt8], errors: [UInt8] = []) {
            (self.status, self.output, self.errors) = (status, output, errors)
        }
    }

    public enum Failure: Error, Equatable { case notStarted(String), timedOut }

    /// Waits for the end of the output too: a process that the program leaves behind can still write to it.
    public static func run(_ program: URL, _ arguments: [String], seconds: Double) throws(Failure) -> Result {
        let process = Process()
        let ended = DispatchGroup()
        let output = Pipe(), errors = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        ended.enter()
        process.terminationHandler = { _ in ended.leave() }
        do { try process.run() } catch { throw .notStarted(error.localizedDescription) }
        let answer = Start(of: output.fileHandleForReading, ended), complaint = Start(of: errors.fileHandleForReading, ended)
        guard ended.wait(timeout: .now() + seconds) == .success else {
            // It may have ended, and only a process it left behind holds the pipe: then its number can be another's.
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw .timedOut
        }
        let status = process.terminationReason == .exit ? process.terminationStatus : 128 + process.terminationStatus
        return Result(status: status, output: answer.bytes, errors: complaint.bytes)
    }

    /// Reads a pipe to its end in the background and keeps the first 1,000 bytes.
    private final class Start: Sendable {
        private let kept = Mutex<[UInt8]>([])
        var bytes: [UInt8] { kept.withLock { $0 } }

        init(of pipe: FileHandle, _ ended: DispatchGroup) {
            ended.enter()
            // A thread of its own: a pipe that stays open would block a shared one. It holds the handle, so that the
            // descriptor is not closed and given to another pipe under it.
            Thread.detachNewThread { [self] in
                defer { ended.leave() }
                var buffer = [UInt8](repeating: 0, count: 65_536)
                while true {
                    let count = read(pipe.fileDescriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return }
                    kept.withLock { $0.append(contentsOf: buffer[..<min(count, 1_000 - $0.count)]) }
                }
            }
        }
    }
}
