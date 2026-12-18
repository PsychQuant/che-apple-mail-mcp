import Darwin
import Foundation

extension Array where Element == UInt8 {
    func ends(with suffix: [UInt8]) -> Bool { count >= suffix.count && Array(self[(count - suffix.count)...]) == suffix }
}

/// #817 — which install a finding is about.
enum InstallKind: String, Codable, Equatable {
    case claudeCode = "claude-code"
    case claudeDesktop = "claude-desktop"
}

/// #817 — an install that passed every location rule, with the identity read when it was resolved.
struct InstallCandidate: Equatable {
    let kind: InstallKind
    let extensionName: String?
    let path: String
    let identity: FileIdentity
    /// The version the install declares without running it (the Claude Desktop manifest's `version`, or the
    /// Claude Code wrapper's `.CheAppleMailMCP.version` file), parsed by `DeclaredVersion`; nil when there is
    /// none or it is not a plain version. Shown only: whether an install is run depends on `InstallCapability`.
    let declaredVersion: String?
}

/// #817 — what the locator found at one place.
enum LocatorFinding: Equatable {
    case candidate(InstallCandidate)
    /// A place that holds an install the check will not run (`not-run` or `binary-missing`).
    case refused(kind: InstallKind, extensionName: String?, status: String, reason: String)
    /// A place that exists but could not be reached or read.
    case searchFailure(place: String, reason: String)
}

/// #817 — finds the Claude Code install (`~/bin/CheAppleMailMCP`) and the Claude Desktop extensions.
///
/// A missing place counts as absent; any other error reaching or reading it is a search failure, and
/// the search goes on with the other places. Every path a candidate carries is fully resolved, and its
/// identity was read with `lstat`, so `resolveAgain` can tell whether the same file is still there.
struct InstallLocator {
    static let binaryName = "CheAppleMailMCP"
    static let extensionSuffix = ".che-apple-mail-mcp"
    static let extensionName = "che-apple-mail-mcp"
    static let manifestLimit = 1_048_576

    let home: String

    var binFolder: String { home + "/bin" }
    var extensionsFolder: String { home + "/Library/Application Support/Claude/Claude Extensions" }

    func locate() -> [LocatorFinding] {
        claudeDesktop() + claudeCode()
    }

    // MARK: Claude Code

    func claudeCode() -> [LocatorFinding] {
        let binReal: String
        switch resolvedPath(binFolder) {
        case .success(let path): binReal = path
        case .failure(.failed(let code)):
            if code == ENOENT, !Self.exists(binFolder) { return [] }
            return [.searchFailure(place: "~/bin", reason: "cannot be resolved: \(errnoDescription(code))")]
        }
        let path = binReal + "/" + Self.binaryName
        // The identity comes from the folder that was resolved, opened without following a link, so a
        // component swapped for a symbolic link after `realpath` cannot lend another file's identity.
        let binFd = open(binReal, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard binFd >= 0 else {
            let code = errno
            return [.searchFailure(place: "~/bin", reason: "cannot be opened: \(errnoDescription(code))")]
        }
        defer { close(binFd) }
        switch Self.identity(in: binFd, name: Self.binaryName) {
        case .failure(.failed(let code)):
            return code == ENOENT ? [] : [.searchFailure(place: "~/bin/\(Self.binaryName)", reason: errnoDescription(code))]
        case .success(let identity):
            if identity.isSymbolicLink {
                return [.refused(kind: .claudeCode, extensionName: nil, status: "not-run",
                                 reason: "~/bin/\(Self.binaryName) is a symbolic link; the plugin's wrapper puts a regular file there")]
            }
            guard identity.isRegularFile, faccessat(binFd, Self.binaryName, X_OK, 0) == 0 else {
                return [.refused(kind: .claudeCode, extensionName: nil, status: "binary-missing",
                                 reason: "~/bin/\(Self.binaryName) is not an executable regular file")]
            }
            let declared = DeclaredVersion.sidecar(readSmallText(binReal + "/." + Self.binaryName + ".version", limit: 64))
            return [.candidate(InstallCandidate(kind: .claudeCode, extensionName: nil, path: path, identity: identity,
                                                declaredVersion: declared))]
        }
    }

    // MARK: Claude Desktop

    func claudeDesktop() -> [LocatorFinding] {
        let rootReal: String
        switch resolvedPath(extensionsFolder) {
        case .success(let path): rootReal = path
        case .failure(.failed(let code)):
            if code == ENOENT, !Self.exists(extensionsFolder) { return [] }
            return [.searchFailure(place: "the Claude Desktop extensions folder", reason: "cannot be resolved: \(errnoDescription(code))")]
        }
        let listing = listFolder(rootReal)
        if let code = listing.openError {
            return [.searchFailure(place: "the Claude Desktop extensions folder", reason: errnoDescription(code))]
        }
        let suffix = Array(Self.extensionSuffix.utf8)
        var findings: [LocatorFinding] = listing.names.filter { Array($0.utf8).ends(with: suffix) }
            .sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            .compactMap { desktopEntry($0, rootReal: rootReal) }
        if listing.undecodable > 0 {
            findings.append(.searchFailure(place: "the Claude Desktop extensions folder",
                                           reason: "\(listing.undecodable) entry name(s) ending in \(Self.extensionSuffix) are not valid UTF-8"))
        }
        if let code = listing.readError {
            // The entries read before the error are still checked; the rest of the folder is not known.
            findings.append(.searchFailure(place: "the Claude Desktop extensions folder",
                                           reason: "reading it stopped early: \(errnoDescription(code))"))
        }
        return findings
    }

    /// The finding for one entry of the extensions folder, or nil when it is not this extension or is gone.
    func desktopEntry(_ name: String, rootReal: String? = nil) -> LocatorFinding? {
        let root: String
        if let rootReal { root = rootReal } else {
            guard case .success(let path) = resolvedPath(extensionsFolder) else { return nil }
            root = path
        }
        let entry = root + "/" + name
        let folder: String
        switch resolvedPath(entry) {
        case .success(let path): folder = path
        case .failure(.failed(let code)):
            if case .failure(.failed(let entryCode)) = FileIdentity.read(entry), entryCode == ENOENT { return nil }
            return .searchFailure(place: "the extension entry \(name)", reason: "cannot be resolved: \(errnoDescription(code))")
        }
        var folderInfo = stat()
        guard stat(folder, &folderInfo) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            return .searchFailure(place: "the extension entry \(name)", reason: "cannot be read: \(errnoDescription(code))")
        }
        guard folderInfo.st_mode & S_IFMT == S_IFDIR else { return nil }
        guard Self.isDirectlyInside(folder, root: root) else {
            return .refused(kind: .claudeDesktop, extensionName: name, status: "not-run",
                            reason: "the extension folder resolves outside the extensions folder")
        }
        let declared: String?
        switch readManifest(folder + "/manifest.json") {
        case .failure(.failed(let code)):
            if code == ENOENT { return nil }
            return .searchFailure(place: "the extension entry \(name)", reason: "manifest.json cannot be read: \(errnoDescription(code))")
        case .success(let manifest):
            guard manifest.name == Self.extensionName else { return nil }
            declared = DeclaredVersion.manifest(manifest.version)
        }
        // From the extension folder down, every step is taken on a descriptor and never follows a link:
        // `server` must be a folder and the binary a regular file, both directly inside the extension.
        let place = "the extension entry \(name)"
        let folderFd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folderFd >= 0 else {
            let code = errno
            if code == ENOENT { return nil }
            if code == ELOOP || code == ENOTDIR {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "not-run",
                                reason: "the extension folder changed while it was checked")
            }
            return .searchFailure(place: place, reason: "cannot be opened: \(errnoDescription(code))")
        }
        defer { close(folderFd) }
        let serverFd = openat(folderFd, "server", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard serverFd >= 0 else {
            let code = errno
            if code == ENOENT {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "binary-missing",
                                reason: "server/\(Self.binaryName) does not exist")
            }
            if code == ELOOP || code == ENOTDIR {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "not-run",
                                reason: "server is a symbolic link or not a folder, so the binary could be outside the extension")
            }
            return .searchFailure(place: place, reason: "server cannot be opened: \(errnoDescription(code))")
        }
        defer { close(serverFd) }
        Self.afterServerOpened?()
        switch Self.identity(in: serverFd, name: Self.binaryName) {
        case .failure(.failed(let code)):
            if code == ENOENT {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "binary-missing",
                                reason: "server/\(Self.binaryName) does not exist")
            }
            return .searchFailure(place: place, reason: "the binary cannot be read: \(errnoDescription(code))")
        case .success(let identity):
            if identity.isSymbolicLink {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "not-run",
                                reason: "server/\(Self.binaryName) is a symbolic link, so it could resolve outside the extension")
            }
            guard identity.isRegularFile, faccessat(serverFd, Self.binaryName, X_OK, 0) == 0 else {
                return .refused(kind: .claudeDesktop, extensionName: name, status: "binary-missing",
                                reason: "server/\(Self.binaryName) is not an executable regular file")
            }
            return .candidate(InstallCandidate(kind: .claudeDesktop, extensionName: name,
                                               path: folder + "/server/" + Self.binaryName, identity: identity,
                                               declaredVersion: declared))
        }
    }

    /// Test hook: runs after the Desktop `server` folder is opened and before the binary's identity is read.
    nonisolated(unsafe) static var afterServerOpened: (() -> Void)?

    /// True when resolving the candidate's install again gives the same path and the same identity, and the
    /// path that will be executed, opened in one lookup that refuses a symbolic link in any component
    /// (`O_NOFOLLOW_ANY`), is that file. The descriptor walk alone could describe a folder that the path no
    /// longer reaches.
    func stillTheSame(_ candidate: InstallCandidate) -> Bool {
        let again: LocatorFinding?
        switch candidate.kind {
        case .claudeCode: again = claudeCode().first
        case .claudeDesktop: again = candidate.extensionName.flatMap { desktopEntry($0) }
        }
        guard case .candidate(let now)? = again else { return false }
        guard Array(now.path.utf8) == Array(candidate.path.utf8), now.identity == candidate.identity else { return false }
        // One lookup of the path itself, refusing a symbolic link in any component, and the identity of the
        // file it opened.
        let fd = open(candidate.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return false }
        return FileIdentity(info) == candidate.identity
    }

    // MARK: Helpers

    // Paths are compared as bytes, never as Swift strings: `String` equality and `hasPrefix` treat
    // canonically equivalent spellings as equal, and a "/" followed by a combining mark is one `Character`.

    /// The bytes of a path up to its last "/" (empty when it has none).
    static func parentBytes(of path: String) -> [UInt8] {
        let bytes = Array(path.utf8)
        guard let slash = bytes.lastIndex(of: 0x2F) else { return [] }
        return Array(bytes[..<slash])
    }

    /// True when `folder` is an entry directly inside `root`, comparing bytes.
    static func isDirectlyInside(_ folder: String, root: String) -> Bool {
        parentBytes(of: folder) == Array(root.utf8)
    }

    /// A file name's bytes as a string, or nil when they are not valid UTF-8 (never decoded with replacement).
    static func decodedName(_ bytes: [UInt8]) -> String? {
        String(validating: bytes, as: UTF8.self)
    }

    /// The identity of `name` inside the folder open on `folder`, read without following a final link.
    static func identity(in folder: Int32, name: String) -> Result<FileIdentity, FileIdentity.ReadError> {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return .failure(.failed(errno: errno)) }
        return .success(FileIdentity(info))
    }

    /// True when something (a file, folder or symbolic link) is at `path` itself.
    static func exists(_ path: String) -> Bool {
        if case .success = FileIdentity.read(path) { return true }
        return false
    }

    /// The entry names of a folder that are valid UTF-8, and how many names ending in the extension suffix
    /// are not (those cannot be named exactly, so they are reported, not decoded with replacement).
    /// `readdir` errors are reported instead of read as the end of the folder.
    private func listFolder(_ path: String) -> (names: [String], undecodable: Int, openError: Int32?, readError: Int32?) {
        guard let folder = opendir(path) else { return ([], 0, errno, nil) }
        var names: [String] = []
        var undecodable = 0
        let suffix = Array(Self.extensionSuffix.utf8)
        while true {
            errno = 0
            guard let entry = readdir(folder) else {
                let code = errno
                closedir(folder)
                return (names, undecodable, nil, code == 0 ? nil : code)
            }
            let bytes = withUnsafeBytes(of: entry.pointee.d_name) { Array($0.prefix(Int(entry.pointee.d_namlen))) }
            guard let name = Self.decodedName(bytes) else {
                if bytes.ends(with: suffix) { undecodable += 1 }
                continue
            }
            if name != "." && name != ".." { names.append(name) }
        }
    }

    /// The manifest's `name` and `version`, read without blocking from a regular file of at most 1 MB. A
    /// manifest that is not such a file, or not a JSON object with a string `name`, gives an empty name.
    private func readManifest(_ path: String) -> Result<(name: String, version: String?), FileIdentity.ReadError> {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .failure(.failed(errno: errno)) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .failure(.failed(errno: errno)) }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= Self.manifestLimit else { return .success(("", nil)) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count <= Self.manifestLimit {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { return .failure(.failed(errno: errno)) }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        guard data.count <= Self.manifestLimit,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String else { return .success(("", nil)) }
        return .success((name, object["version"] as? String))
    }

    /// A small regular file's text, read without blocking and without following a final symbolic link.
    private func readSmallText(_ path: String, limit: Int) -> String? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { return nil }
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: limit + 1)
        while bytes.count <= limit {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 { break }
            bytes.append(contentsOf: buffer[0..<count])
        }
        guard bytes.count <= limit else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}

func errnoDescription(_ code: Int32) -> String {
    String(cString: strerror(code))
}
