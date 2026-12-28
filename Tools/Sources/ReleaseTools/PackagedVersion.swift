import Foundation

/// The version of a bundle, asked of the binary that goes into it (#323, #900). A failed, malformed or stuck answer
/// is an error, never a guess, so that no bundle is published with metadata its binary does not confirm.
public enum PackagedVersion {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    /// The version that both the binary and the manifest state.
    public static func read(binary: URL, manifest: JSON, seconds: Double = 5) throws(Failure) -> String {
        guard manifest.values("version").count == 1 else {
            throw Failure(description: "cannot read packaged manifest version")
        }
        guard case .string(let stated) = manifest.values("version")[0], ReleaseVersion.isCanonical(stated) else {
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

    private static func ask(_ binary: URL, _ seconds: Double) throws(Failure) -> [UInt8] {
        let result: Command.Result
        do { result = try Command.run(binary, ["--version"], seconds: seconds) } catch {
            switch error {
            case .notStarted(let reason): throw Failure(description: "could not run packaged binary --version: \(reason)")
            case .timedOut: throw Failure(description: "packaged binary --version timed out after \(Int(seconds)) seconds")
            }
        }
        guard result.status == 0 else {
            let detail = VersionChecks.quoted(String(decoding: result.errors.prefix(400), as: UTF8.self))
            throw Failure(description: "packaged binary --version failed (exit \(result.status), stderr \(detail))")
        }
        return result.output
    }
}
