import Darwin
import Foundation

/// Small, host-selected Mail configuration files. Only ENOENT is absence.
/// Reject links, devices and evicted iCloud files before attempting to open
/// them, then verify the file identity on the descriptor before reading.
public enum LocalMailFile {
    public enum Failure: Error { case unavailable }

    public static func read(_ url: URL, limit: Int = 4 * 1024 * 1024) throws -> Data? {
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
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: limit + 1), data.count == info.st_size else {
            throw Failure.unavailable
        }
        return data
    }
}
