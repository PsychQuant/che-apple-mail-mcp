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

    /// Its own type, so that no caller takes it for a reason to try another path.
    struct Refusal: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    static func closedReason(_ number: Int) -> String {
        "attachment \(number) stands in the Library folder or in a hidden folder of the home directory, "
            + "or is a hidden file there, and such files are not attached (the iCloud Drive folder and Library/CloudStorage are open)"
    }

    /// Why the first such path of the list is refused, by its number; nil when there is none.
    static func refusal(_ paths: [String], allowed: [String]?) -> String? {
        for (index, path) in paths.enumerated() where path.utf8.count < PATH_MAX {   // nothing opens a longer one
            guard let place = place(of: path) else { return "the place of attachment \(index + 1) could not be examined" }
            if !permits(place, allowed: allowed) { return closedReason(index + 1) }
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

    /// The names from the root to where the path leads, as the kernel names that place: `/.vol/<device>/<inode>`
    /// has names too. Where nothing stands, a link still leads to its target, and the names that are left are those
    /// that were given. Nil when a place cannot be examined, or has no name in the file system (`/dev/fd/3`).
    private static func place(of path: String) -> [String]? {
        var names = components(path.utf8.first == 47 ? path : FileManager.default.currentDirectoryPath + "/" + path)
        var links = 32   // MAXSYMLINKS
        var exists = names.count   // how many names, from the root, are known not to be missing
        while true {
            let prefix = "/" + names.prefix(exists).joined(separator: "/")
            if let real = kernelPath(prefix) {
                let place = components(real) + names.dropFirst(exists)
                return place.first.map { $0 == "dev" || $0.utf8.first == 46 } == true ? nil : place
            }
            guard [ENOENT, ENOTDIR, ELOOP, ENAMETOOLONG].contains(errno), exists > 0 else { return nil }
            if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: prefix) {
                guard links > 0 else { return nil }
                links -= 1
                names = (target.utf8.first == 47 ? [] : Array(names.prefix(exists - 1))) + components(target) + names.dropFirst(exists)
                exists = names.count
            } else {
                exists -= 1
            }
        }
    }

    /// Of what stands at the path, a link followed; `errno` says why there is none. Nothing is opened.
    private static func kernelPath(_ path: String) -> String? {
        var list = attrlist()
        list.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(bitPattern: Int32(ATTR_CMN_FULLPATH))
        let start = MemoryLayout<UInt32>.size   // the length of the answer stands first
        var answer = [UInt8](repeating: 0, count: start + MemoryLayout<attrreference_t>.size + 3 * Int(PATH_MAX))
        guard answer.withUnsafeMutableBytes({ getattrlist(path, &list, $0.baseAddress!, $0.count, 0) }) == 0 else { return nil }
        return answer.withUnsafeBytes { raw in
            let reference = raw.loadUnaligned(fromByteOffset: start, as: attrreference_t.self)
            let name = raw[(start + Int(reference.attr_dataoffset))...].prefix { $0 != 0 }
            return String(decoding: name, as: UTF8.self)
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
