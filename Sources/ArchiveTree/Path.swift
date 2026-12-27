import Foundation

/// File names and what the file system says about them. Every answer comes from one system call and its error number, so
/// "nothing is there" and "that cannot be told" never look the same.
enum Path {
    enum Problem { case missing, unreadable }

    static func components(_ path: Text) -> [Text] {
        path.string.utf8.split(separator: UInt8(ascii: "/")).filter { !$0.elementsEqual(".".utf8) }.map { Text(String(decoding: $0, as: UTF8.self)) }
    }
    static func isAbsolute(_ path: Text) -> Bool { path.string.utf8.first == UInt8(ascii: "/") }
    static func join(_ folder: Text, _ relative: Text) -> Text {
        isAbsolute(relative) ? relative : absolute(components(folder) + components(relative))
    }
    /// A path as the user gave it, relative to the working folder.
    static func given(_ path: Text) -> Text { join(Text(FileManager.default.currentDirectoryPath), path) }
    static func parent(_ path: Text) -> Text { absolute(components(path).dropLast()) }
    static func name(_ path: Text) -> Text { components(path).last ?? "" }
    static func absolute(_ components: some Sequence<Text>) -> Text { Text("/" + components.map(\.string).joined(separator: "/")) }

    /// The path below `folder`, or nil when it is not inside it.
    static func relative(_ path: Text, to folder: Text) -> [Text]? {
        let path = components(path), folder = components(folder)
        return path.starts(with: folder) ? Array(path.dropFirst(folder.count)) : nil
    }

    /// The way from a folder to a path, with `..` where it has to leave the folder.
    static func way(from folder: Text, to path: Text) -> Text {
        let from = components(folder), to = components(path)
        let shared = zip(from, to).prefix { $0 == $1 }.count
        let way = [Text](repeating: "..", count: from.count - shared) + to.dropFirst(shared)
        return Text(way.isEmpty ? "." : way.map(\.string).joined(separator: "/"))
    }

    /// The path without symbolic links and `..`. What does not exist, or cannot be looked at, stays as it is written.
    static func resolved(_ path: Text) -> Text {
        var waiting = Array(components(path).reversed()), done: [Text] = [], links = 0
        while let component = waiting.popLast() {
            if component == ".." { _ = done.popLast(); continue }
            done.append(component)
            var target = [UInt8](repeating: 0, count: Int(PATH_MAX))
            let length = readlink(absolute(done).string, &target, target.count)
            guard length > 0, links < 40 else { continue }
            links += 1
            let link = Text(String(decoding: target.prefix(length), as: UTF8.self))
            if isAbsolute(link) { done = [] } else { done.removeLast() }
            waiting += components(link).reversed()
        }
        return absolute(done)
    }

    // MARK: Asking the file system

    enum Look { case found(stat), missing, unknown(Int32) }

    static func look(_ path: Text) -> Look {
        var info = stat()
        if stat(path.string, &info) == 0 { return .found(info) }
        return errno == ENOENT || errno == ENOTDIR ? .missing : .unknown(errno)
    }

    /// Whether two paths lead to the same folder; nil when that cannot be told.
    static func areSame(_ one: Text, _ other: Text) -> Bool? {
        if one == other { return true }
        switch (look(one), look(other)) {
        case (.missing, _), (_, .missing): return false
        case (.found(let one), .found(let other)): return Inode(one) == Inode(other)
        default: return nil
        }
    }

    /// Why a folder cannot be used. Listing it needs read permission, and reaching a file in it search permission.
    static func folderProblem(_ path: Text) -> Problem? {
        guard let folder = opendir(path.string) else { return errno == ENOENT || errno == ENOTDIR ? .missing : .unreadable }
        defer { closedir(folder) }
        errno = 0
        if readdir(folder) == nil, errno != 0 { return .unreadable }
        return switch look(Text(path.string + "/.")) {
        case .found: nil
        case .missing: .missing
        case .unknown: .unreadable
        }
    }

    /// Whether there is anything under this name, also a symbolic link that leads nowhere.
    static func isTaken(_ path: Text) -> Bool {
        var info = stat()
        return lstat(path.string, &info) == 0 || errno != ENOENT
    }

    /// The first thing on the way from `folder` to a file below it that is no folder. Links count, because nothing is
    /// written through them.
    static func obstacle(on way: [Text], below folder: Text) -> Text? {
        var path = folder
        for name in way.dropLast() {
            path = join(path, name)
            var info = stat()
            guard lstat(path.string, &info) == 0 else { return errno == ENOENT ? nil : path }
            guard info.st_mode & S_IFMT == S_IFDIR else { return path }
        }
        return nil
    }

    /// The first name that no file on the volume of `folder` can have.
    static func tooLong(_ way: [Text], in folder: Text) -> Text? {
        way.first { name in
            var info = stat()
            return lstat(join(folder, name).string, &info) != 0 && errno == ENAMETOOLONG
        }
    }

    /// The same for a file. A reader asks first, because opening a pipe waits for a writer.
    static func fileProblem(_ path: Text) -> Problem? {
        switch look(path) {
        case .found(let info): info.st_mode & S_IFMT != S_IFREG ? .missing : access(path.string, R_OK) == 0 ? nil : .unreadable
        case .missing: .missing
        case .unknown: .unreadable
        }
    }

    static func read(_ path: Text) throws -> [UInt8] {
        guard fileProblem(path) == nil else { throw ArchiveError("cannot read \(path.string.debugDescription)") }
        do {
            return Array(try Data(contentsOf: URL(filePath: path.string)))
        } catch {
            throw ArchiveError("cannot read \(path.string.debugDescription)")
        }
    }
}

struct Inode: Hashable {
    let device: Int64, number: UInt64
    init(_ info: stat) { (device, number) = (Int64(info.st_dev), info.st_ino) }
    init(device: Int64, number: UInt64) { (self.device, self.number) = (device, number) }
}
