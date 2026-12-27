import Foundation

enum CaptureFile {
    static let maxBytes = 16 * 1024 * 1024

    /// The bytes of a regular file that is not a symbolic link. A pipe is refused without waiting for a writer.
    static func read(_ path: String) throws -> [UInt8] {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw Unavailable.system("cannot open \(path.debugDescription)") }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw Unavailable.system("cannot inspect \(path.debugDescription)") }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxBytes else {
            throw Unavailable("source must be a regular file no larger than 16 MiB")
        }
        var bytes: [UInt8] = []
        while bytes.count <= maxBytes, let more = try file.read(upToCount: maxBytes + 1 - bytes.count), !more.isEmpty { bytes += more }
        guard bytes.count <= maxBytes else { throw Unavailable("source exceeds 16 MiB") }
        return bytes
    }
}

/// A directory this process created and only this user can open. Files are made relative to it, so replacing its path
/// does not redirect them.
final class PrivateDirectory {
    private let descriptor: Int32

    init(creating path: String) throws {
        guard mkdir(path, 0o700) == 0 else { throw Unavailable.system("cannot create \(path.debugDescription)") }
        descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw Unavailable.system("cannot open \(path.debugDescription)") }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o7777 == 0o700 else {
            throw Unavailable("review directory must be private and owned by this user")
        }
        // An access list inherited from the folder above can let others in whatever the mode says.
        let none = acl_init(1)
        defer { acl_free(UnsafeMutableRawPointer(none)) }
        guard acl_set_fd_np(descriptor, none, ACL_TYPE_EXTENDED) == 0 else { throw Unavailable.system("cannot make \(path.debugDescription) private") }
    }

    deinit { if descriptor >= 0 { close(descriptor) } }

    func write(_ bytes: [UInt8], to name: String) throws {
        let file = openat(descriptor, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Unavailable.system("cannot create \(name)") }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
    }

    func synchronize() throws {
        guard fsync(descriptor) == 0 else { throw Unavailable.system("cannot save the review directory") }
    }
}

extension Unavailable {
    static func system(_ what: String) -> Unavailable { Unavailable("\(what): \(String(cString: strerror(errno)))") }
}
