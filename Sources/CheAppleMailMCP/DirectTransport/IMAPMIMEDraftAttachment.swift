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
    /// The directories that `MAIL_MCP_ATTACHMENT_ROOTS` allowed at the check; nil without that setting.
    private let allowedRoots: [String]?
    private let localVolumesOnly: Bool

    private static func refused(_ why: String) -> MailError { .invalidParameter(why) }
    private var changed: MailError { Self.refused("'\(filename)' changed or became unreadable after it was checked") }

    /// `alsoRefusing` adds directories to the shared list, and `localVolumesOnly` refuses network volumes,
    /// for this call (#479). Every path is followed from the root first, and what is said about a file comes
    /// from a look inside the directory reached that way. A file of the closed part of the home directory is thrown
    /// as `AttachmentHomeRule.Refusal`. The direct write (`localVolumesOnly`) looks at every
    /// path and then reports a refused directory first; IMAP stops at the first path. `isLocal` is a seam: no test mounts a volume.
    static func validate(_ paths: [String], alsoRefusing directories: [String] = [], localVolumesOnly: Bool = false,
                         isLocal: (Int32) -> Bool = Self.isOnLocalVolume) async throws -> [Self] {
        guard !paths.isEmpty else { return [] }
        guard paths.count <= countLimit else { throw refused("at most \(countLimit) attachments are allowed") }
        let roots = MailController.attachmentDenyRoots + directories
        let allowed = MailController.attachmentAllowRoots
        if let why = AttachmentHomeRule.refusal(paths, allowed: allowed) { throw AttachmentHomeRule.Refusal(reason: why) }
        var budget = totalLimit
        func accept(_ look: Result<(name: String, info: stat), Finding>) throws {
            budget -= Int(try look.mapError(\.error).get().info.st_size)
            guard budget >= 0 else { throw refused("the attachments are larger than 15 MiB together, before encoding") }
        }
        var looks: [Result<(name: String, info: stat), Finding>] = []
        for (number, path) in paths.enumerated() {
            let found = look(at: path, number: number + 1, refusing: roots, allowed: allowed, isLocal: localVolumesOnly ? isLocal : { _ in true })
            if !localVolumesOnly { try accept(found) }
            looks.append(found)
        }
        if localVolumesOnly {
            let findings = looks.compactMap { if case .failure(let finding) = $0 { finding } else { nil } }
            if let first = findings.min(by: { $0.kind < $1.kind }) { throw first.error }   // the first path of the first kind
            try looks.forEach(accept)
        }
        // No Apple Events. The check every composing tool applies, in its own words, as the last one.
        try await MailController.shared.validateAttachmentPaths(paths)
        return try zip(paths, looks).map { path, look in
            let (name, info) = try look.get()
            return Self(path: path, metadata: info, filename: name, refusedRoots: roots, allowedRoots: allowed, localVolumesOnly: localVolumesOnly)
        }
    }

    /// Why a path is refused. The direct write reports one for a list: the first kind, and within it the first
    /// path. The kinds before `file` say nothing about what stands at the path.
    private struct Finding: Error {
        enum Kind: Int, Comparable {
            case home, directory, path, notAllowed, volume, file
            static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
        }
        let kind: Kind
        let reason: String
        var error: Error { kind == .home ? AttachmentHomeRule.Refusal(reason: reason) : refused(reason) }
    }

    private static func look(at path: String, number: Int, refusing roots: [String], allowed: [String]?,
                             isLocal: (Int32) -> Bool) -> Result<(name: String, info: stat), Finding> {
        func isUnder(_ root: String) -> Bool { MailController.path(path, isUnder: root) }
        if let root = roots.first(where: isUnder) {
            return .failure(Finding(kind: .directory, reason: "attachment \(number) stands under the sensitive directory '\(root)'"))
        }
        guard path.utf8.first == 47 else { return .failure(Finding(kind: .path, reason: "attachment \(number) has no absolute path")) }
        guard path.utf8.count < PATH_MAX else { return .failure(Finding(kind: .path, reason: "the path of attachment \(number) is too long")) }
        // What the path itself says, and what the walk finds. The first kind counts, whichever found it.
        var written: Finding?
        if let problem = nameProblem(path, number: number) { written = Finding(kind: .path, reason: problem) }
        else if let allowed, !MailController.isAllowed(path, by: allowed, identity: { _ in nil }) {   // nothing is looked up yet
            written = Finding(kind: .notAllowed, reason: "attachment \(number) is outside the directories that MAIL_MCP_ATTACHMENT_ROOTS allows")
        }
        if let problem = directoryProblem(path, number: number) { return .failure(Finding(kind: .path, reason: problem)) }
        do {
            return .success(try reach(path, number: number, refusing: roots, allowed: allowed, isLocal: isLocal) { directory, name, _ in
                // Before anything is looked up by an unusable name. An allowed directory can be spelled in another
                // way (letter case, composed or not), as the shared check knows: ask the directory that was reached,
                // not the path.
                if let finding = written {
                    guard finding.kind == .notAllowed, isAllowed(name, in: directory, allowed ?? []) else { throw finding }
                    written = nil
                }
                var info = stat()
                guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                    let code = errno
                    throw Finding(kind: .file, reason: code == ENOENT ? "'\(name)' not found" : "'\(name)' could not be examined: \(String(cString: strerror(code)))")
                }
                if let problem = fileProblem(info) { throw Finding(kind: .file, reason: "'\(name)' \(problem)") }
                return (name, info)
            })
        } catch let found as Finding {
            guard let written, written.kind < found.kind else { return .failure(found) }
            return .failure(written)
        } catch { return .failure(Finding(kind: .directory, reason: "the directories of attachment \(number) could not be examined")) }
    }

    /// Whether the name in the open directory stands under an allowed one, by the path the kernel has for the
    /// directory. Nothing is looked up by the name.
    private static func isAllowed(_ name: String, in directory: Int32, _ allowed: [String]) -> Bool {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(directory, F_GETPATH, &path) == 0 else { return false }
        return MailController.isAllowed(String(cString: path) + "/" + name, by: allowed)
    }

    private static func fileProblem(_ info: stat) -> String? {
        if info.st_mode & S_IFMT == S_IFLNK { return "is reached through a symbolic link" }
        if info.st_mode & S_IFMT != S_IFREG { return "is not a regular file" }
        if info.st_nlink != 1 { return "has more than one hard link" }
        if !isLocalFile(info) { return "is not downloaded to this computer" }
        return info.st_size >= 0 && info.st_size <= fileLimit ? nil : "is larger than 10 MiB"
    }

    /// The octets before the last slash, and after it.
    private static func split(_ path: String) -> (directory: Substring.UTF8View, name: Substring.UTF8View) {
        let slash = path.utf8.lastIndex(of: 47) ?? path.utf8.startIndex
        return (path[..<slash].utf8, path[slash...].utf8.dropFirst())
    }

    private static func holdsControl(_ text: Substring) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.value == 0x2028 || $0.value == 0x2029 }
    }

    /// Why the directories of the path cannot be followed, whatever the file is called.
    private static func directoryProblem(_ path: String, number: Int) -> String? {
        let directory = split(path).directory
        guard !holdsControl(Substring(directory)) else { return "the path of attachment \(number) holds a control character or a line separator" }
        // The walk would follow them; the shared check refuses them too.
        let dots = directory.split(separator: 47).contains { $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8) }
        return dots ? "the path of attachment \(number) holds a '.' or '..' component" : nil
    }

    /// Why the last component cannot be used as a name.
    private static func nameProblem(_ path: String, number: Int) -> String? {
        let octets = split(path).name
        guard (1...255).contains(octets.count) else { return "the name of attachment \(number) must have 1 to 255 octets" }
        let name = Substring(octets)
        guard !octets.elementsEqual(".".utf8), !octets.elementsEqual("..".utf8) else { return "the path of attachment \(number) holds a '.' or '..' component" }
        guard !holdsControl(name) else { return "the name of attachment \(number) holds a control character or a line separator" }
        // Some MIME readers (including ours) unescape encoded words even
        // after reading a filename* parameter. Refuse an ambiguous name
        // rather than letting another decode turn it into a path.
        guard !octets.contains(92), !octets.contains(58), !(name.contains("=?") && name.contains("?=")),
              !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }) else {
            return "the name of attachment \(number) must not hold a backslash, a colon, a bidirectional control, or both =? and ?="
        }
        return nil
    }

    // MARK: - One walk from the root

    private typealias Identity = MailController.FileIdentity

    /// The refused directories as they are now. One that exists and cannot be examined refuses everything.
    private static func refusedIdentities(_ roots: [String]) throws -> [Identity: String] {
        var identities: [Identity: String] = [:]
        for entry in MailController.denyRootIdentities(roots) {
            guard let identity = entry.identity else {
                throw Finding(kind: .directory, reason: "the refused directories could not be examined, so no attachment can be accepted")
            }
            identities[identity] = entry.root
        }
        return identities
    }

    /// Follows the path from the root, one directory at a time and through no link, and hands `body` the last
    /// directory, the name in it, and the identities of the directories passed, the root included. A refused
    /// directory ends it, and so does a volume that is not local, once the directories that exist are passed.
    private static func reach<T>(_ path: String, number: Int = 1, refusing roots: [String], allowed: [String]?, isLocal: (Int32) -> Bool = { _ in true },
                                 _ body: (Int32, String, Set<Identity>) throws -> T) throws -> T {
        let unexaminable = Finding(kind: .directory, reason: "the directories of attachment \(number) could not be examined")
        let refusedNow = try refusedIdentities(roots)
        let parts = split(path), name = String(decoding: parts.name, as: UTF8.self)
        var passed: Set<Identity> = []
        func pass(_ directory: Int32) throws {
            var info = stat()
            guard fstat(directory, &info) == 0 else { throw unexaminable }
            let identity = Identity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
            if let root = refusedNow[identity] {
                throw Finding(kind: .directory, reason: "attachment \(number) stands under the sensitive directory '\(root)'")
            }
            passed.insert(identity)
        }
        let foreign = Finding(kind: .volume, reason: "'\(name)' is not on a volume of this computer")

        let search = Int32(0x4000_0000) | O_DIRECTORY | O_CLOEXEC   // O_SEARCH: needs no right to list the directory
        var directory = open("/", search)
        guard directory >= 0 else { throw unexaminable }
        defer { close(directory) }
        try pass(directory)
        for component in MailController.components(String(Substring(parts.directory))) {
            let next = openat(directory, component, search | O_NOFOLLOW)
            guard next >= 0 else {
                let code = errno
                guard [ENOENT, ENOTDIR, ELOOP].contains(code) else { throw unexaminable }
                guard isLocal(directory) else { throw foreign }
                var info = stat()
                let isLink = fstatat(directory, component, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFLNK
                throw Finding(kind: .file, reason: isLink ? "'\(name)' is reached through a symbolic link" : "'\(name)' not found")
            }
            close(directory)
            directory = next
            try pass(directory)
        }
        guard isLocal(directory) else { throw foreign }
        // By the place that was reached: the path may lead elsewhere than it did for the first look (#479).
        // A link there is refused as a link, by where it leads.
        var info = stat()
        let isLink = fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 && info.st_mode & S_IFMT == S_IFLNK
        guard isLink || AttachmentHomeRule.permits(name, in: directory, allowed: allowed) else {
            throw Finding(kind: .home, reason: AttachmentHomeRule.closedReason(number))
        }
        return try body(directory, name, passed)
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
        do {
            try Task.checkCancellation()
            return try Self.reach(path, refusing: refusedRoots, allowed: allowedRoots, isLocal: localVolumesOnly ? isLocal : { _ in true }) { directory, leaf, passed in
                // Opening is not free of effects (a file provider may fetch the file), so a file that took the place
                // of the checked one is refused first. One that takes it between this look and the open is opened,
                // and refused below before any of it is read.
                var info = stat()
                guard isStillAllowed(leaf, in: directory),
                      fstatat(directory, leaf, &info, AT_SYMLINK_NOFOLLOW) == 0, matches(info) else { throw changed }
                // O_NONBLOCK avoids hanging if the file was swapped for a FIFO after the check.
                let fd = openat(directory, leaf, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
                guard fd >= 0 else { throw changed }
                defer { close(fd) }
                guard fstat(fd, &info) == 0, matches(info), !localVolumesOnly || isLocal(fd) else { throw changed }
                let bytes = try octets(of: fd)
                afterReading()
                try Task.checkCancellation()
                // The file, its path and the directories on the way, as they are after the last octet.
                guard fstat(fd, &info) == 0, matches(info), isUnchanged, isStillAllowed(leaf, in: directory),
                      AttachmentHomeRule.permits(leaf, in: directory, allowed: allowedRoots),
                      try passed.isDisjoint(with: Self.refusedIdentities(refusedRoots).keys) else { throw changed }
                return bytes
            }
        } catch {
            // A cancelled call says so, also when the file changed.
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            throw changed
        }
    }

    /// A path that is written under an allowed directory, and was followed through no link, stays there. One that
    /// was allowed for the directory it reached is asked again.
    private func isStillAllowed(_ leaf: String, in directory: Int32) -> Bool {
        guard let allowedRoots else { return true }
        return MailController.isAllowed(path, by: allowedRoots, identity: { _ in nil }) || Self.isAllowed(leaf, in: directory, allowedRoots)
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
