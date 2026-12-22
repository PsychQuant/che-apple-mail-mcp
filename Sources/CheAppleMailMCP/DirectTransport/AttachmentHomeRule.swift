import Darwin
import Foundation

/// #479 — which files of the home directory this process does not read into a draft: everything in `Library` and in
/// the entries whose name begins with a dot, but for `Library/CloudStorage` and iCloud Drive, where the user's own
/// documents are. A path is judged by where it leads, as the kernel names that place: links are followed, and the
/// letter case and the form of the names are those on disk.
///
/// A refusal is final. The GUI path knows a shorter list of refused directories, so a call that went on to it would
/// attach the file after all.
enum AttachmentHomeRule {
    /// A test puts the home directory somewhere else.
    nonisolated(unsafe) static var homeOverride: String?
    static var home: String { homeOverride ?? NSHomeDirectory() }

    private static let open: [[String]] = [["library", "cloudstorage"], ["library", "mobile documents", "com~apple~clouddocs"]]
    /// What macOS protects and this process may read. `MAIL_MCP_ATTACHMENT_ROOTS` does not open these.
    private static let closed: [[String]] = DirectDraftAttachment.refusedLibraryDirectories.map { directory in
        ["library"] + directory.split(separator: "/").map { AllowedRootsValidator.fold($0) }
    }

    /// Why the first such path of the list is refused, by its number; nil when there is none.
    static func refusal(_ paths: [String], allowed: [String]?) -> String? {
        for (index, path) in paths.enumerated() where path.utf8.count < PATH_MAX {   // nothing opens a longer one
            guard let place = place(of: path) else { return "the directories of attachment \(index + 1) could not be examined" }
            if !permits(place, allowed: allowed) {
                return "attachment \(index + 1) stands in the Library folder or in a hidden folder of the home directory, "
                    + "or is a hidden file there, and such files are not attached (iCloud Drive and Library/CloudStorage are open)"
            }
        }
        return nil
    }

    /// For a name in a directory that is open already.
    static func permits(_ name: String, in directory: Int32, allowed: [String]?) -> Bool {
        kernelPath(directory).map { permits(components($0) + [name], allowed: allowed) } ?? false
    }

    private static func permits(_ place: [String], allowed: [String]?) -> Bool {
        guard let home = Self.place(of: home) else { return false }
        guard place.count > home.count, place.starts(with: home, by: sameOctets) else { return true }
        let inHome = place.dropFirst(home.count).map { AllowedRootsValidator.fold(Substring($0)) }
        guard inHome[0] == "library" || inHome[0].utf8.first == 46 else { return true }
        if closed.contains(where: { inHome.starts(with: $0) }) { return false }
        if open.contains(where: { inHome.count > $0.count && inHome.starts(with: $0) }) { return true }
        // An allowed directory that itself stands here was named on purpose. One around it, such as the home
        // directory, was not.
        return (allowed ?? []).contains { root in
            guard let root = Self.place(of: root), root.count > home.count, root.starts(with: home, by: sameOctets) else { return false }
            let first = AllowedRootsValidator.fold(Substring(root[home.count]))
            return (first == "library" || first.utf8.first == 46) && place.starts(with: root, by: sameOctets)
        }
    }

    private static func sameOctets(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    /// The names from the root to where the path leads. What does not exist yet keeps the names it was given.
    /// Nil when a directory on the way cannot be examined.
    private static func place(of path: String) -> [String]? {
        var target = path
        if let real = realpath(path, nil) {
            target = String(cString: real)
            free(real)
        } else if ![ENOENT, ENOTDIR, ELOOP].contains(errno) { return nil }
        if target.utf8.first != 47 { target = FileManager.default.currentDirectoryPath + "/" + target }
        var directory = components(target), rest: [String] = []
        while true {
            let descriptor = Darwin.open("/" + directory.joined(separator: "/"), Int32(0x4000_0000) | O_DIRECTORY | O_CLOEXEC)   // O_SEARCH
            if descriptor >= 0 {
                defer { close(descriptor) }
                return kernelPath(descriptor).map { components($0) + rest }
            }
            guard [ENOENT, ENOTDIR, ELOOP].contains(errno), let last = directory.popLast() else { return nil }
            rest.insert(last, at: 0)
        }
    }

    private static func kernelPath(_ descriptor: Int32) -> String? {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(descriptor, F_GETPATH, &path) == 0 ? String(cString: path) : nil
    }

    /// The octets between slashes, as the file system reads them (#671).
    private static func components(_ path: String) -> [String] {
        path.utf8.split(separator: 47).map { String(decoding: $0, as: UTF8.self) }
    }
}
