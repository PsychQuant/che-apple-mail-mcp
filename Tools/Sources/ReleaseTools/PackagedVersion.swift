import Foundation

/// The version of a bundle, asked of the binary that goes into it (#323, #900). A failed, malformed or stuck answer
/// is an error, never a guess, so that no bundle is published with metadata its binary does not confirm.
public enum PackagedVersion {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The version that both the binary and the manifest state.
    public static func read(binary: URL, manifest: Data?, seconds: Double = 5) throws(Failure) -> String {
        guard let manifest, let json = try? JSON(parsing: manifest), json.values("version").count == 1 else {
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

    /// The start of what `--version` prints. The output goes to files, not to pipes: a process that the binary leaves
    /// behind would keep a pipe open past the time limit.
    private static func ask(_ binary: URL, _ seconds: Double) throws(Failure) -> [UInt8] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("packaged-version-\(UUID().uuidString)")
        let output = folder.appendingPathComponent("out"), errors = folder.appendingPathComponent("err")
        defer { try? FileManager.default.removeItem(at: folder) }
        let process = Process()
        let ended = DispatchSemaphore(value: 0)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: output)
            try Data().write(to: errors)
            process.executableURL = binary
            process.arguments = ["--version"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = try FileHandle(forWritingTo: output)
            process.standardError = try FileHandle(forWritingTo: errors)
            process.terminationHandler = { _ in ended.signal() }
            try process.run()
        } catch {
            throw Failure(description: "could not run packaged binary --version: \(error.localizedDescription)")
        }
        guard ended.wait(timeout: .now() + seconds) == .success else {
            kill(process.processIdentifier, SIGKILL)
            throw Failure(description: "packaged binary --version timed out after \(Int(seconds)) seconds")
        }
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            let detail = VersionChecks.quoted(String(decoding: start(of: errors, 400), as: UTF8.self))
            throw Failure(description: "packaged binary --version failed (exit \(process.terminationStatus), stderr \(detail))")
        }
        return start(of: output, 100)
    }

    private static func start(of file: URL, _ count: Int) -> [UInt8] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        return Array((try? handle.read(upToCount: count)) ?? Data())
    }
}
