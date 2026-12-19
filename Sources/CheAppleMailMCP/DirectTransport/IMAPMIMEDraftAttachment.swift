import Darwin
import Foundation

/// Keep a file identity from before the existing outbound policy check.
/// The append reads one descriptor, never a second path-based copy.
struct IMAPMIMEDraftAttachment {
    static let countLimit = 50
    static let fileLimit = 10 * 1_048_576
    static let totalLimit = 15 * 1_048_576

    private let path: String
    private let metadata: stat
    let filename: String

    private static let invalid = MailError.invalidParameter(
        "attachments require absolute paths to downloaded regular files without symbolic links, hard links or unsafe names")
    private static let changed = MailError.invalidParameter("an attachment changed or became unreadable before the draft was created")

    /// `alsoRefusing` adds directories to the shared list for this call (#479).
    static func validate(_ paths: [String], alsoRefusing directories: [String] = []) async throws -> [Self] {
        guard !paths.isEmpty else { return [] }
        guard paths.count <= countLimit else { throw MailError.invalidParameter("at most \(countLimit) attachments are allowed") }
        var budget = totalLimit
        let files = try paths.map { path -> Self in
            guard path.utf8.first == 47, path.utf8.count < PATH_MAX,
                  !path.unicodeScalars.contains(where: {
                      $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
                  }),
                  let component = path.utf8.split(separator: 47, omittingEmptySubsequences: false).last,
                  (1...255).contains(component.count) else { throw invalid }
            let filename = String(decoding: component, as: UTF8.self)
            // Some MIME readers (including ours) unescape encoded words even
            // after reading a filename* parameter. Refuse an ambiguous name
            // rather than letting another decode turn it into a path.
            guard !filename.utf8.contains(92), !filename.utf8.contains(58),
                  !(filename.contains("=?") && filename.contains("?=")),
                  !filename.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else { throw invalid }
            var info = stat()
            guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, isLocalFile(info) else {
                throw invalid
            }
            guard info.st_size >= 0, info.st_size <= fileLimit, info.st_size <= budget else {
                throw MailError.invalidParameter("attachments allow 10 MiB per file and 15 MiB in total before encoding")
            }
            budget -= Int(info.st_size)
            return Self(path: path, metadata: info, filename: filename)
        }
        // No Apple Events. This checks the existing sensitive-directory list
        // by identity and spelling, dot components and MAIL_MCP_ATTACHMENT_ROOTS.
        try await MailController.shared.validateAttachmentPaths(paths)
        if !directories.isEmpty { try await MailController.shared.validateAttachmentPaths(paths, denyRoots: directories) }
        return files
    }

    // Reject evicted file-provider placeholders before opening them could
    // request a download, including when the selection was made offline.
    static func isLocalFile(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_flags & UInt32(SF_DATALESS) == 0
    }

    private func matches(_ info: stat) -> Bool {
        Self.isLocalFile(info) &&
            info.st_dev == metadata.st_dev && info.st_ino == metadata.st_ino && info.st_size == metadata.st_size &&
            info.st_mtimespec.tv_sec == metadata.st_mtimespec.tv_sec &&
            info.st_mtimespec.tv_nsec == metadata.st_mtimespec.tv_nsec &&
            info.st_ctimespec.tv_sec == metadata.st_ctimespec.tv_sec &&
            info.st_ctimespec.tv_nsec == metadata.st_ctimespec.tv_nsec
    }

    func read() throws -> Data {
        var info = stat()
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, matches(info) else { throw Self.changed }
        // O_NOFOLLOW_ANY also blocks a replaced ancestor. O_NONBLOCK avoids
        // hanging if the file was swapped for a FIFO after the initial stat.
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Self.changed }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, matches(info) else { throw Self.changed }
        let size = Int(metadata.st_size)
        var bytes = Data(count: size)
        try bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < size {
                try Task.checkCancellation()
                let count = Darwin.read(fd, base.advanced(by: offset), size - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw Self.changed }
                offset += count
            }
        }
        guard fstat(fd, &info) == 0, matches(info),
              fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, matches(info) else {
            throw Self.changed
        }
        return bytes
    }
}
