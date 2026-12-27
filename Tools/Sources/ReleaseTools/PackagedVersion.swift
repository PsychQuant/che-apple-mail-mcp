import Foundation
import Synchronization

/// The version of a bundle, asked of the binary that goes into it (#323, #900). A failed, malformed or stuck answer
/// is an error, never a guess, so that no bundle is published with metadata its binary does not confirm.
public enum PackagedVersion {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The version that both the binary and the manifest state.
    public static func read(binary: URL, manifest: Data, seconds: Double = 5) throws(Failure) -> String {
        guard let json = try? JSON(parsing: manifest), json.values("version").count == 1 else {
            throw Failure(description: "cannot read packaged manifest version")
        }
        guard case .string(let stated) = json.values("version")[0], ReleaseVersion.isCanonical(stated) else {
            throw Failure(description: "manifest version must be a canonical MAJOR.MINOR.PATCH value")
        }
        var answer = try ask(binary, seconds)
        if answer.last == UInt8(ascii: "\n") { answer.removeLast() }
        guard let version = String(validating: answer, as: UTF8.self), ReleaseVersion.isCanonical(version) else {
            throw Failure(description: "packaged binary returned an invalid version")
        }
        guard sameBytes(version, stated) else {
            throw Failure(description: "packaged binary version does not match mcpb/manifest.json")
        }
        return version
    }

    /// Where the bundle states its version next to the binary (#312).
    public static func sidecar(of binary: URL) -> URL {
        binary.deletingLastPathComponent().appendingPathComponent(".\(binary.lastPathComponent).version")
    }

    /// What `--version` prints, up to the end of its output: a process that the binary leaves behind can still write to
    /// it. The time limit covers that too.
    private static func ask(_ binary: URL, _ seconds: Double) throws(Failure) -> [UInt8] {
        let process = Process()
        let ended = DispatchGroup()
        let output = Pipe(), errors = Pipe()
        process.executableURL = binary
        process.arguments = ["--version"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        ended.enter()
        process.terminationHandler = { _ in ended.leave() }
        do { try process.run() } catch {
            throw Failure(description: "could not run packaged binary --version: \(error.localizedDescription)")
        }
        let answer = Start(of: output.fileHandleForReading, ended), complaint = Start(of: errors.fileHandleForReading, ended)
        guard ended.wait(timeout: .now() + seconds) == .success else {
            // It may have ended, and only a process it left behind holds the pipe: then its number can be another's.
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            throw Failure(description: "packaged binary --version timed out after \(Int(seconds)) seconds")
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let detail = VersionChecks.quoted(String(decoding: complaint.bytes.prefix(400), as: UTF8.self))
            throw Failure(description: "packaged binary --version failed (exit \(process.terminationStatus), stderr \(detail))")
        }
        return answer.bytes
    }

    /// Reads a pipe to its end in the background and keeps the first 1,000 bytes, more than any version has.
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
                    let count = readDescriptor(pipe.fileDescriptor, &buffer, buffer.count)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return }
                    kept.withLock { $0.append(contentsOf: buffer[..<min(count, 1_000 - $0.count)]) }
                }
            }
        }
    }
}

/// The system call, whose name `PackagedVersion.read` hides inside the type.
private func readDescriptor(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Int {
    read(descriptor, buffer, count)
}
