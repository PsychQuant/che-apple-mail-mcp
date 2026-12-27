import CryptoKit
import Foundation

/// A failed system call.
struct SystemError: Error, CustomStringConvertible {
    let what: String
    let number: Int32

    init(_ what: String, _ number: Int32 = errno) { (self.what, self.number) = (what, number) }
    var isMissing: Bool { number == ENOENT }
    var description: String { "\(what): \(String(cString: strerror(number)))" }
}

/// An open file or folder, closed when nobody holds it.
final class Descriptor {
    private let number: Int32
    init(_ number: Int32, _ what: @autoclosure () -> String) throws {
        let error = errno
        guard number >= 0 else { throw SystemError(what(), error) }
        self.number = number
    }
    deinit { close(number) }

    /// Calls `body` with the number and keeps the file open until it returns.
    func callAsFunction<Result>(_ body: (Int32) throws -> Result) rethrows -> Result {
        try withExtendedLifetime(self) { try body(number) }
    }

    func info() throws -> stat {
        var info = stat()
        guard self({ fstat($0, &info) }) == 0 else { throw SystemError("cannot inspect an open file") }
        return info
    }
}

/// Files below a registered folder. Every folder on the way is opened by itself and never through a symbolic link, so
/// that a link which appears in the meantime cannot lead a write somewhere else.
struct Disk {
    enum Event: Equatable { case syncedFile, syncedFolder, saved(Text) }
    /// For tests: what reached the disk, in order. An error stops the program there.
    var observe: (Event) throws -> Void = { _ in }

    struct Contents: Equatable { let sha256: Text, inode: Inode }

    static let chunk = 1 << 20

    /// The names of a relative path that stays inside its folder.
    static func names(_ relative: Text) throws -> [Text] {
        let names = relative.string.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { Text(String(decoding: $0, as: UTF8.self)) }
        guard !relative.scalars.contains(where: { $0.value < 32 || $0 == "\\" }), !names.contains(where: { ["", ".", ".."].contains($0) }) else {
            throw ArchiveError("bundle paths must be nonempty contained relative paths")
        }
        return names
    }

    /// Calls `body` with the open folder that holds `relative`, and the last name.
    func inFolder<Result>(of relative: Text, below base: Text, creating: Bool = false, _ body: (Descriptor, String) throws -> Result) throws -> Result {
        let names = try Self.names(relative), flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var folder = try Descriptor(Foundation.open("/", flags), "cannot open /")
        for name in Path.components(base) + names.dropLast() {
            var next = folder { openat($0, name.string, flags) }
            if next < 0, errno == ENOENT, creating {
                guard folder({ mkdirat($0, name.string, 0o700) }) == 0 else { throw SystemError("cannot create the folder \(name.string.debugDescription)") }
                try sync(folder)
                next = folder { openat($0, name.string, flags) }
            }
            folder = try Descriptor(next, "cannot open the folder \(name.string.debugDescription) on the way to \(relative.string.debugDescription)")
        }
        return try body(folder, names.last!.string)
    }

    func sync(_ descriptor: Descriptor) throws {
        guard descriptor({ fsync($0) }) == 0 else { throw SystemError("cannot save to disk") }
        try observe(descriptor.info().st_mode & S_IFMT == S_IFDIR ? .syncedFolder : .syncedFile)
    }

    /// A regular file, open for reading. Opening does not wait for the writer of a pipe.
    func open(_ relative: Text, below base: Text) throws -> Descriptor {
        try inFolder(of: relative, below: base) { folder, name in
            let file = try Descriptor(folder { openat($0, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }, "cannot open \(relative.string.debugDescription)")
            guard try file.info().st_mode & S_IFMT == S_IFREG else { throw ArchiveError("expected regular file: \(relative.string.debugDescription)") }
            return file
        }
    }

    /// A new file that only this user can read.
    func create(_ name: String, in folder: Descriptor) throws -> Descriptor {
        try Descriptor(folder { openat($0, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600) }, "cannot create \(name.debugDescription)")
    }

    func read(_ file: Descriptor, _ body: (ArraySlice<UInt8>) throws -> Void) throws {
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        while true {
            let count = file { Foundation.read($0, &buffer, buffer.count) }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw SystemError("cannot read a file") }
            if count == 0 { return }
            try body(buffer[..<count])
        }
    }

    func write(_ bytes: ArraySlice<UInt8>, to file: Descriptor) throws {
        var rest = bytes
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { bytes in file { Foundation.write($0, bytes.baseAddress, bytes.count) } }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw SystemError("cannot write a file") }
            rest = rest.dropFirst(count)
        }
    }

    /// Copies a file and returns the hash of what was copied.
    @discardableResult
    func copy(_ source: Descriptor, to file: Descriptor) throws -> Text {
        var hash = SHA256()
        try read(source) { bytes in
            hash.update(data: bytes)
            try write(bytes, to: file)
        }
        return hex(hash.finalize())
    }

    func bytes(_ relative: Text, below base: Text) throws -> [UInt8] {
        var bytes: [UInt8] = []
        try read(open(relative, below: base)) { bytes += $0 }
        return bytes
    }
    func bytes(at path: Text) throws -> [UInt8] { try bytes(Path.name(path), below: Path.parent(path)) }

    func contents(_ relative: Text, below base: Text) throws -> Contents {
        let file = try open(relative, below: base)
        var hash = SHA256()
        try read(file) { hash.update(data: $0) }
        return Contents(sha256: hex(hash.finalize()), inode: Inode(try file.info()))
    }

    func remove(_ relative: Text, below base: Text) throws {
        try inFolder(of: relative, below: base) { folder, name in
            guard folder({ unlinkat($0, name, 0) }) == 0 else { throw SystemError("cannot remove \(relative.string.debugDescription)") }
            try sync(folder)
        }
    }

    /// Replaces a JSON file in one step: a reader sees the old text or the new one.
    func save(_ json: JSON, as name: Text, below base: Text) throws {
        try inFolder(of: name, below: base, creating: true) { folder, leaf in
            let temporary = ".idd-json-" + uniqueName()
            do {
                let file = try create(temporary, in: folder)
                try write(json.encoded(sorted: true)[...], to: file)
                try sync(file)
                guard folder({ renameat($0, temporary, $0, leaf) }) == 0 else { throw SystemError("cannot replace \(leaf.debugDescription)") }
                try sync(folder)
            } catch {
                _ = folder { unlinkat($0, temporary, 0) }
                throw error
            }
        }
        try observe(.saved(name))
    }
}

/// 32 lower-case hexadecimal digits.
func uniqueName() -> String { UUID().uuidString.filter { $0 != "-" }.lowercased() }
