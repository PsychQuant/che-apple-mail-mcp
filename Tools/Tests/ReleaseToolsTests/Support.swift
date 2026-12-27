import Foundation

enum Repository {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    /// The built ReleaseTool. It stands next to the test bundle on macOS; on Linux the tests are a plain executable, and
    /// their "bundle" is the folder that holds both.
    static let tool = {
        let bundle = Bundle(for: Marker.self).bundleURL
        return (bundle.pathExtension == "xctest" ? bundle.deletingLastPathComponent() : bundle).appendingPathComponent("ReleaseTool")
    }()
    private final class Marker {}
}

struct Run {
    let status: Int32
    let output: String
    let errors: String
}

/// Runs a program to its end, or for a minute. The output goes to files, so that a full pipe cannot stop it.
func run(_ program: URL, _ arguments: [String], in folder: URL, environment: [String: String] = [:]) throws -> Run {
    let output = folder.appendingPathComponent(UUID().uuidString), errors = folder.appendingPathComponent(UUID().uuidString)
    for file in [output, errors] { try Data().write(to: file) }
    defer { for file in [output, errors] { try? FileManager.default.removeItem(at: file) } }
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    process.currentDirectoryURL = folder
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardError = try FileHandle(forWritingTo: errors)
    try process.run()
    let limit = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
    process.waitUntilExit()
    limit.cancel()
    return Run(status: process.terminationStatus, output: String(decoding: try Data(contentsOf: output), as: UTF8.self),
               errors: String(decoding: try Data(contentsOf: errors), as: UTF8.self))
}

/// Writes a program for a test to run. A child process writes it: a file that this process holds open for writing is
/// inherited by whatever another test starts at that moment, and Linux then refuses to run it ("text file busy").
func writeProgram(_ text: String, to file: URL) throws {
    let made = try run(URL(fileURLWithPath: "/bin/sh"), ["-c", #"printf %s "$2" > "$1" && chmod 755 "$1""#, "sh", file.path, text],
                       in: file.deletingLastPathComponent())
    guard made.status == 0 else { throw CocoaError(.fileWriteUnknown) }
}

func withFolder<Result>(_ body: (URL) throws -> Result) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("release-tools-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
}
