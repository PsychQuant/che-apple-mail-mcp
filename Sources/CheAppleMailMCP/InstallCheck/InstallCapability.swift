import Darwin
import Foundation

/// #817 — evidence, read from the executable itself without running it, that a binary has
/// `--check-installs` and `--print-tcc-path`.
///
/// A declared version (the wrapper's sidecar, the extension's manifest) is not bound to the executable:
/// the wrapper replaces the binary and its sidecar separately, so a newer declaration can sit beside a
/// binary that predates `--version` and would start the stdio server. The marker below is compiled into
/// every binary that has the flags; the plugin command looks for the same bytes with a bounded perl scan.
enum InstallCapability {
    /// Kept in the binary by `InstallCheck.Result.capability`, which prints it.
    static let marker = "che-apple-mail-mcp/check-installs/1"
    /// The largest executable scanned; a larger file is not run.
    static let scanLimit = 512 * 1_048_576
    /// The size of one read; the marker can straddle two reads.
    static let chunkSize = 1_048_576

    enum Evidence: Equatable {
        case supported
        case notSupported
        /// The file could not be read, is not the file that was resolved, or is too large to scan.
        case unreadable(String)
    }

    /// Scans the file at `path` for the marker, after checking with `fstat` on the opened descriptor that
    /// it is the file whose identity was read when the install was resolved.
    static func evidence(at path: String, expected: FileIdentity) -> Evidence {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return .unreadable(errnoDescription(errno)) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .unreadable(errnoDescription(errno)) }
        guard FileIdentity(info) == expected else { return .unreadable("the file changed after it was found") }
        guard info.st_size <= scanLimit else { return .unreadable("the file is larger than \(scanLimit) bytes") }
        let needle = Array(marker.utf8)
        var carry: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var total = 0
        while true {
            // Never ask for more than one byte past the budget, so a file that grows is noticed at the limit.
            let count = Darwin.read(fd, &buffer, min(buffer.count, scanLimit + 1 - total))
            if count < 0 {
                if errno == EINTR { continue }
                return .unreadable(errnoDescription(errno))
            }
            if count == 0 { return .notSupported }
            total += count
            guard total <= scanLimit else { return .unreadable("the file grew past \(scanLimit) bytes while it was read") }
            let window = carry + buffer[0..<count]
            if contains(window, needle) { return .supported }
            carry = Array(window.suffix(needle.count - 1))
        }
    }

    static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard let first = needle.first, haystack.count >= needle.count else { return false }
        var index = 0
        let last = haystack.count - needle.count
        while index <= last {
            if haystack[index] == first && haystack[index..<(index + needle.count)].elementsEqual(needle) { return true }
            index += 1
        }
        return false
    }
}

/// #817 — the version an install declares, used only to show it. Parsed strictly: a value that is not
/// exactly a plain `x.y.z` (no leading zeros, at most 32 characters) is shown as no version.
enum DeclaredVersion {
    /// A manifest's `version` string, taken as it is.
    static func manifest(_ value: String?) -> String? {
        guard let value else { return nil }
        guard !value.hasSuffix("\n"), InstallCheck.plainVersion(value) != nil else { return nil }
        return value
    }

    /// The wrapper's sidecar: leading and trailing ASCII whitespace trimmed, then one leading `v` dropped.
    static func sidecar(_ text: String?) -> String? {
        guard let text else { return nil }
        let ascii: Set<Character> = [" ", "\t", "\n", "\r", "\r\n", "\u{0B}", "\u{0C}"]
        var value = Substring(text)
        while let first = value.first, ascii.contains(first) { value = value.dropFirst() }
        while let last = value.last, ascii.contains(last) { value = value.dropLast() }
        if value.hasPrefix("v") { value = value.dropFirst() }
        return manifest(String(value))
    }
}
