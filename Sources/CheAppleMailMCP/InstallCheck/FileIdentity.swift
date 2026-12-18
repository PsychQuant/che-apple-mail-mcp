import Darwin

/// #817 — the identity of the file at a path itself, read with `lstat` (a final symbolic link is not
/// followed): device, inode, size, and modification and change times as seconds and nanoseconds.
///
/// A failed read is an error value, never an identity, so two failed reads can never compare equal.
struct FileIdentity: Equatable {
    let device: Int64
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int
    /// True for a regular file (not a symbolic link, directory or special file).
    let isRegularFile: Bool
    let isSymbolicLink: Bool

    enum ReadError: Error, Equatable {
        case failed(errno: Int32)
    }

    static func read(_ path: String) -> Result<FileIdentity, ReadError> {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .failure(.failed(errno: errno)) }
        let type = info.st_mode & S_IFMT
        return .success(FileIdentity(
            device: Int64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size),
            modifiedSeconds: Int(info.st_mtimespec.tv_sec), modifiedNanoseconds: Int(info.st_mtimespec.tv_nsec),
            changedSeconds: Int(info.st_ctimespec.tv_sec), changedNanoseconds: Int(info.st_ctimespec.tv_nsec),
            isRegularFile: type == S_IFREG, isSymbolicLink: type == S_IFLNK))
    }
}

/// #817 — `realpath(3)`, or the errno it failed with.
func resolvedPath(_ path: String) -> Result<String, FileIdentity.ReadError> {
    guard let pointer = realpath(path, nil) else { return .failure(.failed(errno: errno)) }
    defer { free(pointer) }
    return .success(String(cString: pointer))
}
