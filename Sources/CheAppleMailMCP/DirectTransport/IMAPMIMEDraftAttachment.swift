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
    /// for this call (#479). Every path is followed from the root first, and what is said about a file comes
    /// from a look inside the directory reached that way. A refused directory is reported before anything
    /// else, so that a refusal does not describe a file in it. `isLocal` is a seam: no test mounts a volume.
    static func validate(_ paths: [String], alsoRefusing directories: [String] = [], localVolumesOnly: Bool = false,
                         isLocal: (Int32) -> Bool = Self.isOnLocalVolume) async throws -> [Self] {
        guard !paths.isEmpty else { return [] }
        guard paths.count <= countLimit else { throw refused("at most \(countLimit) attachments are allowed") }
        let names = paths.enumerated().map { number, path in Result { try checkedName(path, number: number + 1) } }
        let roots = MailController.attachmentDenyRoots + directories
        let looks = zip(paths, names).enumerated().map { number, entry -> Result<stat, Error> in
            Result {
                try checkWalkable(entry.0, number: number + 1)
                return try reach(entry.0, number: number + 1, refusing: roots) { directory, leaf, _ in
                    let name = try entry.1.get()   // after the directories, which count whatever the name is
                    guard !localVolumesOnly || isLocal(directory) else { throw refused("'\(name)' is not on a volume of this computer") }
                    var info = stat()
                    guard fstatat(directory, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw unreachable(name, errno) }
                    return info
                }
            }
        }
        // One order for the whole list: refused directories, paths that cannot be used, paths outside the
        // allowed directories, and only then what a file is like.
        for look in looks { if case .failure(let error as RefusedDirectory) = look { throw refused(error.reason) } }
        for (number, path) in paths.enumerated() { try checkWalkable(path, number: number + 1) }
        let usable = try names.map { try $0.get() }
        if let allowed = MailController.attachmentAllowRoots,
           let outside = paths.firstIndex(where: { path in !allowed.contains { path == $0 || path.hasPrefix("\($0)/") } }) {
            throw refused("attachment \(outside + 1) is outside the directories that MAIL_MCP_ATTACHMENT_ROOTS allows")
        }
        let found = try looks.map { try $0.get() }
        // No Apple Events. The shared check adds dot components and MAIL_MCP_ATTACHMENT_ROOTS.
        try await MailController.shared.validateAttachmentPaths(paths)

        var budget = totalLimit
        return try zip(zip(paths, usable), found).map { file, found -> Self in
            let (path, name) = file, info = found
            guard info.st_mode & S_IFMT != S_IFLNK else { throw refused("'\(name)' is reached through a symbolic link") }
            guard info.st_mode & S_IFMT == S_IFREG else { throw refused("'\(name)' is not a regular file") }
            guard info.st_nlink == 1 else { throw refused("'\(name)' has more than one hard link") }
            guard isLocalFile(info) else { throw refused("'\(name)' is not downloaded to this computer") }
            guard info.st_size >= 0, info.st_size <= fileLimit else { throw refused("'\(name)' is larger than 10 MiB") }
            guard info.st_size <= budget else { throw refused("the attachments are larger than 15 MiB together, before encoding") }
            budget -= Int(info.st_size)
            return Self(path: path, metadata: info, filename: name, refusedRoots: roots, localVolumesOnly: localVolumesOnly)
        }
    }

    // MARK: - One walk from the root

    private typealias Identity = MailController.FileIdentity

    private struct RefusedDirectory: Error { let reason: String }

    private static func unreachable(_ name: String, _ code: Int32) -> MailError {
        refused(code == ENOENT ? "'\(name)' not found" : "'\(name)' could not be examined: \(String(cString: strerror(code)))")
    }

    /// The refused directories as they are now. One that exists and cannot be examined refuses everything.
    private static func refusedIdentities(_ roots: [String]) throws -> [Identity: String] {
        var identities: [Identity: String] = [:]
        for entry in MailController.denyRootIdentities(roots) {
            guard let identity = entry.identity else {
                throw RefusedDirectory(reason: "the refused directories could not be examined, so no attachment can be accepted")
            }
            identities[identity] = entry.root
        }
        return identities
    }

    /// Follows the path from the root, one directory at a time and through no link, and hands `body` the last
    /// directory, the name in it, and the identities of the directories passed. A refused directory ends it.
    private static func reach<T>(_ path: String, number: Int = 1, refusing roots: [String], _ body: (Int32, String, Set<Identity>) throws -> T) throws -> T {
        let refusedNow = try refusedIdentities(roots)
        let search = Int32(0x4000_0000) | O_DIRECTORY | O_CLOEXEC   // O_SEARCH: needs no right to list the directory
        var directory = open("/", search)
        guard directory >= 0 else { throw RefusedDirectory(reason: "the directories of attachment \(number) could not be examined") }
        defer { close(directory) }
        let components = path.utf8.split(separator: 47, omittingEmptySubsequences: true).map { String(decoding: $0, as: UTF8.self) }
        let leaf = components.last ?? ""
        var passed: Set<Identity> = []
        for component in components.dropLast() {
            let next = openat(directory, component, search | O_NOFOLLOW)
            guard next >= 0 else {
                let code = errno
                var info = stat()
                if fstatat(directory, component, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFLNK {
                    throw refused("'\(leaf)' is reached through a symbolic link")
                }
                guard code == ENOENT || code == ENOTDIR else {
                    throw RefusedDirectory(reason: "the directories of attachment \(number) could not be examined")
                }
                throw refused("'\(leaf)' not found")
            }
            close(directory)
            directory = next
            var info = stat()
            guard fstat(directory, &info) == 0 else { throw RefusedDirectory(reason: "the directories of attachment \(number) could not be examined") }
            let identity = Identity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
            if let root = refusedNow[identity] { throw RefusedDirectory(reason: "attachment \(number) stands under the sensitive directory '\(root)'") }
            passed.insert(identity)
        }
        return try body(directory, leaf, passed)
    }

    /// Whether the directories of the path can be followed, whatever the file is called.
    private static func checkWalkable(_ path: String, number: Int) throws {
        guard path.utf8.first == 47 else { throw refused("attachment \(number) has no absolute path") }
        guard path.utf8.count < PATH_MAX, !path.unicodeScalars.contains(where: {
            $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029
        }) else { throw refused("the path of attachment \(number) is too long, or holds a control character or a line separator") }
        // The walk would follow them; the shared check refuses them too.
        guard !path.utf8.split(separator: 47).contains(where: { $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8) }) else {
            throw refused("the path of attachment \(number) holds a '.' or '..' component")
        }
    }

    /// The last component, when it may be used as a name.
    private static func checkedName(_ path: String, number: Int) throws -> String {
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

    static func isOnLocalVolume(_ descriptor: Int32) -> Bool {
        var volume = statfs()
        return fstatfs(descriptor, &volume) == 0 && volume.f_flags & UInt32(MNT_LOCAL) != 0
    }

    /// Whether the path still names the file that was checked, by a look that opens nothing.
    var isUnchanged: Bool {
        var info = stat()
        return fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 && matches(info)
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

    /// `isLocal` and `afterReading` are seams for a volume no test can mount and for a change at that point.
    func read(isLocal: (Int32) -> Bool = Self.isOnLocalVolume, afterReading: () -> Void = {}) throws -> Data {
        guard isUnchanged else { throw changed }
        do {
            return try Self.reach(path, refusing: refusedRoots) { directory, leaf, passed in
                // O_NONBLOCK avoids hanging if the file was swapped for a FIFO after the check.
                let fd = openat(directory, leaf, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                guard fd >= 0 else { throw changed }
                defer { close(fd) }
                var info = stat()
                guard fstat(fd, &info) == 0, matches(info), !localVolumesOnly || isLocal(fd) else { throw changed }
                try Task.checkCancellation()
                let bytes = try octets(of: fd)
                afterReading()
                try Task.checkCancellation()
                // The file, its path and the directories on the way, as they are after the last octet.
                guard fstat(fd, &info) == 0, matches(info), isUnchanged,
                      try passed.isDisjoint(with: Self.refusedIdentities(refusedRoots).keys) else { throw changed }
                return bytes
            }
        } catch let error as CancellationError { throw error } catch { throw changed }
    }

    private func octets(of fd: Int32) throws -> Data {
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
        return bytes
    }
}
