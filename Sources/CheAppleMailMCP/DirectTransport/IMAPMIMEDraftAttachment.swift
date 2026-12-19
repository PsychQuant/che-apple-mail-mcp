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
    /// No directory on the way to the file may be one of these when it is read.
    private let refusedRoots: [String]
    private let localVolumesOnly: Bool

    private static func refused(_ why: String) -> MailError { .invalidParameter(why) }
    private var changed: MailError { Self.refused("'\(filename)' changed or became unreadable after it was checked") }

    /// `alsoRefusing` adds directories to the shared list, and `localVolumesOnly` refuses network volumes,
    /// for this call (#479). What a file is like is reported only after the directory checks passed for
    /// every file, so that a refusal does not describe a file in a refused directory.
    static func validate(_ paths: [String], alsoRefusing directories: [String] = [],
                         localVolumesOnly: Bool = false) async throws -> [Self] {
        guard !paths.isEmpty else { return [] }
        guard paths.count <= countLimit else { throw refused("at most \(countLimit) attachments are allowed") }
        let names = try paths.enumerated().map { try checkedName($1, number: $0 + 1) }
        // The identity is taken before the directory checks, and compared again when the file is read.
        let found = paths.map { path -> (info: stat, code: Int32) in
            var info = stat()
            return fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 ? (info, 0) : (info, errno)
        }
        // Every directory first: the shared check below reports a missing path before it looks at its directory.
        let identities = MailController.denyRootIdentities(MailController.attachmentDenyRoots + directories)
        for path in paths {
            if case .under(let root) = MailController.denyRootVerdict(forResolvedPath: path, identities: identities) {
                throw refused("'\(path)' rejected: resolves under sensitive directory '\(root)'")
            }
        }
        // No Apple Events. This checks the existing sensitive-directory list
        // by identity and spelling, dot components and MAIL_MCP_ATTACHMENT_ROOTS.
        try await MailController.shared.validateAttachmentPaths(paths)
        if !directories.isEmpty { try await MailController.shared.validateAttachmentPaths(paths, denyRoots: directories) }

        var budget = totalLimit
        return try zip(zip(paths, names), found).map { file, found -> Self in
            let (path, name) = file, info = found.info
            guard found.code != ELOOP, found.code != 0 || info.st_mode & S_IFMT != S_IFLNK else {
                throw refused("'\(name)' is reached through a symbolic link")
            }
            guard found.code == 0 else { throw refused("'\(name)' could not be examined: \(String(cString: strerror(found.code)))") }
            guard info.st_mode & S_IFMT == S_IFREG else { throw refused("'\(name)' is not a regular file") }
            guard info.st_nlink == 1 else { throw refused("'\(name)' has more than one hard link") }
            guard isLocalFile(info) else { throw refused("'\(name)' is not downloaded to this computer") }
            if localVolumesOnly {
                var volume = statfs()
                guard statfs(path, &volume) == 0, isLocal(volume) else {
                    throw refused("'\(name)' is not on a volume of this computer")
                }
            }
            guard info.st_size >= 0, info.st_size <= fileLimit else { throw refused("'\(name)' is larger than 10 MiB") }
            guard info.st_size <= budget else { throw refused("the attachments are larger than 15 MiB together, before encoding") }
            budget -= Int(info.st_size)
            return Self(path: path, metadata: info, filename: name, refusedRoots: MailController.attachmentDenyRoots + directories, localVolumesOnly: localVolumesOnly)
        }
    }

    /// The last component, when the path and the name may be used.
    private static func checkedName(_ path: String, number: Int) throws -> String {
        guard path.utf8.first == 47 else { throw refused("attachment \(number) has no absolute path") }
        guard path.utf8.count < PATH_MAX, !path.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
        }) else { throw refused("the path of attachment \(number) is too long, or holds a control character or a line separator") }
        guard let component = path.utf8.split(separator: 47, omittingEmptySubsequences: false).last,
              (1...255).contains(component.count) else { throw refused("the name of attachment \(number) must have 1 to 255 octets") }
        let name = String(decoding: component, as: UTF8.self)
        // Some MIME readers (including ours) unescape encoded words even
        // after reading a filename* parameter. Refuse an ambiguous name
        // rather than letting another decode turn it into a path.
        guard !name.utf8.contains(92), !name.utf8.contains(58), !(name.contains("=?") && name.contains("?=")),
              !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else {
            throw refused("the name of attachment \(number) must not hold a backslash, a colon, a bidirectional control, or both =? and ?=")
        }
        return name
    }

    private static func isLocal(_ volume: statfs) -> Bool { volume.f_flags & UInt32(MNT_LOCAL) != 0 }

    static func isOnLocalVolume(_ descriptor: Int32) -> Bool {
        var volume = statfs()
        return fstatfs(descriptor, &volume) == 0 && isLocal(volume)
    }

    /// Whether the path still names the file that was checked, by a look that opens nothing.
    var isUnchanged: Bool {
        var info = stat()
        return fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 && matches(info)
    }

    /// Opens the file directory by directory from the root, following no link, so that the directories that
    /// are checked are the ones the descriptor was reached through.
    private func openThroughCheckedDirectories() throws -> Int32 {
        let identities = MailController.denyRootIdentities(refusedRoots)
        guard !identities.contains(where: { $0.identity == nil }) else { throw changed }
        let refused = Set(identities.compactMap(\.identity))
        let search = Int32(0x4000_0000) | O_DIRECTORY | O_CLOEXEC   // O_SEARCH: needs no right to list the directory
        var directory = open("/", search)
        guard directory >= 0 else { throw changed }
        defer { close(directory) }
        let components = path.utf8.split(separator: 47, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
        for component in components.dropLast() {
            let next = openat(directory, component, search | O_NOFOLLOW)
            guard next >= 0 else { throw changed }
            close(directory)
            directory = next
            var info = stat()
            guard fstat(directory, &info) == 0,
                  !refused.contains(MailController.FileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))) else { throw changed }
        }
        // O_NONBLOCK avoids hanging if the file was swapped for a FIFO after the check.
        let file = openat(directory, components.last ?? "", O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard file >= 0 else { throw changed }
        return file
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

    /// `isLocal` is a seam for a volume no test can mount.
    func read(isLocal: (Int32) -> Bool = Self.isOnLocalVolume) throws -> Data {
        var info = stat()
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, matches(info) else { throw changed }
        let fd = try openThroughCheckedDirectories()
        defer { close(fd) }
        guard fstat(fd, &info) == 0, matches(info), !localVolumesOnly || isLocal(fd) else { throw changed }
        let size = Int(metadata.st_size)
        var bytes = Data(count: size)
        try bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < size {
                try Task.checkCancellation()
                let count = Darwin.read(fd, base.advanced(by: offset), size - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw changed }
                offset += count
            }
        }
        guard fstat(fd, &info) == 0, matches(info),
              fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0, matches(info) else {
            throw changed
        }
        return bytes
    }
}
