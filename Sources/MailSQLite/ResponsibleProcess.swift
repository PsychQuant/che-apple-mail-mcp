import Darwin
import Foundation

/// The process macOS judges Full Disk Access, Accessibility and Automation for (#772).
///
/// It is not the parent process. The same `~/bin/CheAppleMailMCP` was measured on one Mac under three
/// different ones: itself (a Claude Code background session), Claude Code, and the terminal's host app.
/// A grant given to any other process does nothing.
///
/// `responsibility_get_pid_responsible_for_pid` is private libSystem API, so it is looked up with
/// `dlsym` and every caller has to accept `nil`. #214 read "returns self" as a sign that the call does
/// not work; #772 checked it against other processes, where it returns the host app, so "self" is an
/// answer: the grant that counts is this binary's own.
public struct ResponsibleProcess: Equatable {
    public let pid: pid_t
    public let path: String
    public let isSelf: Bool

    public init(pid: pid_t, path: String, isSelf: Bool) {
        self.pid = pid
        self.path = path
        self.isSelf = isSelf
    }

    private typealias Lookup = @convention(c) (pid_t) -> pid_t

    public static func current() -> ResponsibleProcess? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2),
                                 "responsibility_get_pid_responsible_for_pid") else { return nil }
        let own = getpid()
        let pid = unsafeBitCast(symbol, to: Lookup.self)(own)
        guard pid > 0, let path = executablePath(of: pid) else { return nil }
        return ResponsibleProcess(pid: pid, path: path, isSelf: pid == own)
    }

    /// The path the kernel holds for a running process.
    public static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(cString: buffer)
        return path.isEmpty ? nil : path
    }

    /// One sentence for the check tools, so nobody has to guess which app to look at.
    public static func sentence(_ process: ResponsibleProcess?) -> String {
        guard let process else { return "macOS did not say which process it checks for this server." }
        return process.isSelf
            ? "macOS checks this server's own grant: \(DisplayText.escaped(process.path))"
            : "macOS currently checks the grant of the app that started this server: \(DisplayText.escaped(process.path))"
    }
}
