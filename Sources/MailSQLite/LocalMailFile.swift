import Darwin
import Foundation

/// Small, host-selected Mail configuration files. Only ENOENT is absence.
/// Reject links, devices and evicted iCloud files before attempting to open
/// them, then verify the file identity on the descriptor before reading and
/// again on the path after it.
///
/// What a returned value guarantees: when the read ended, the path still led to
/// the file that was opened, and that file's size, modification time and change
/// time were those it had before the first byte was read. A rewrite in place, a
/// replacement and a removal during the read are therefore refused, also when the
/// size stays the same. Not seen: a write that leaves both times as they were
/// (one within the file system's time resolution, or through a memory map whose
/// times are updated later), and a file that was already half written before the
/// read began.
public enum LocalMailFile {
    public enum Failure: Error { case unavailable }

    public static func read(_ url: URL, limit: Int = 4 * 1024 * 1024) throws -> Data? {
        try read(url, limit: limit, duringRead: {})
    }

    /// `duringRead` runs between the check on the descriptor and the read. For tests.
    static func read(_ url: URL, limit: Int, duringRead: () throws -> Void) throws -> Data? {
        guard url.isFileURL, limit > 0, limit < Int.max else { throw Failure.unavailable }
        // Foundation can abbreviate these macOS aliases even on a temporary
        // URL. Resolving arbitrary symlinks here would defeat O_NOFOLLOW_ANY.
        let raw = url.path
        guard !raw.utf8.contains(0) else { throw Failure.unavailable }
        let path = raw.hasPrefix("/var/") || raw.hasPrefix("/tmp/") ? "/private" + raw : raw

        func readable(_ info: stat) -> Bool {
            info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1
                && info.st_flags & UInt32(SF_DATALESS) == 0
                && info.st_size > 0 && info.st_size <= limit
        }
        func same(_ a: timespec, _ b: timespec) -> Bool { a.tv_sec == b.tv_sec && a.tv_nsec == b.tv_nsec }
        var before = stat()
        guard fstatat(AT_FDCWD, path, &before, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.unavailable
        }
        guard readable(before) else { throw Failure.unavailable }
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, readable(info), info.st_dev == before.st_dev,
              info.st_ino == before.st_ino, info.st_size == before.st_size else { throw Failure.unavailable }
        try duringRead()
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: limit + 1), data.count == info.st_size else {
            throw Failure.unavailable
        }
        // The times are the descriptor's from before the read, the path is looked up anew.
        var after = stat()
        guard fstatat(AT_FDCWD, path, &after, AT_SYMLINK_NOFOLLOW_ANY) == 0, readable(after),
              after.st_dev == info.st_dev, after.st_ino == info.st_ino, after.st_size == info.st_size,
              same(after.st_mtimespec, info.st_mtimespec), same(after.st_ctimespec, info.st_ctimespec)
        else { throw Failure.unavailable }
        return data
    }
}
