import Foundation

/// Runs a configured process to its end and returns its status and what it wrote. After a minute, far more than any of
/// these runs needs, it is killed, so that a run that hangs fails instead of holding the suite. The output goes to a
/// file: a pipe would stay open for as long as any process the run left behind.
func outcome(of process: Process) throws -> (status: Int32, output: String) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("process-outcome-\(UUID().uuidString)")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let output = try FileHandle(forWritingTo: file)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let limit = DispatchWorkItem { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: limit)
    process.waitUntilExit()
    limit.cancel()
    return (process.terminationStatus, String(decoding: try Data(contentsOf: file), as: UTF8.self))
}
