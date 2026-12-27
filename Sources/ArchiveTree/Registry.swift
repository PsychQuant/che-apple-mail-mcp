import Foundation

/// One folder that mail is archived into, as the registry describes it. The paths are resolved.
struct Target: Equatable {
    let id: Text
    let parentID: Text?
    let workspace: Text
    let configFile: Text
    let outputDirectory: Text
    let indexFile: Text
    let purpose: Text
    let filterAxis: Text
    let attachmentRoots: [Text]

    var indexFolder: Text { Path.parent(indexFile) }
    var threadsFile: Text { Path.join(indexFolder, "threads.json") }

    var json: JSON.Object {
        ["id": .string(id), "parent_id": parentID.map(JSON.string) ?? .null, "workspace": .string(workspace),
         "config_file": .string(configFile), "output_dir": .string(outputDirectory), "index_file": .string(indexFile),
         "purpose": .string(purpose), "filter_axis": .string(filterAxis), "attachment_roots": .texts(attachmentRoots)]
    }
}

extension JSON.Object: ExpressibleByDictionaryLiteral {
    init(dictionaryLiteral pairs: (Text, JSON)...) {
        self.init()
        for (key, value) in pairs { self[key] = value }
    }
}

/// The registered archive folders and their trees. It reads; it never writes.
struct Registry {
    let digest: Text
    /// In the order of the file.
    let targets: [Target]
    private let byID: [Text: Target]

    /// Below `HOME`, as for the rest of the plugin; `NSHomeDirectory` does not look at it.
    static let defaultFile: Text = {
        let home = Text(ProcessInfo.processInfo.environment["HOME"] ?? "")
        return Path.join(Path.isAbsolute(home) ? home : Text(NSHomeDirectory()), ".claude/.mail/archives.json")
    }()

    /// With `deferringUnreadable`, a path that cannot be inspected is left for the reader of that target to meet.
    /// Without it, one such path refuses the whole registry (#884).
    init(file: Text, deferringUnreadable: Bool = false) throws {
        try self.init(bytes: Path.read(file), deferringUnreadable: deferringUnreadable)
    }

    init(bytes: [UInt8], deferringUnreadable: Bool = false) throws {
        guard let top = try json(bytes, "the registry").object, Set(top.keys) == ["version", "targets"],
              top["version"] == .literal("1"), let rows = top["targets"]?.array else {
            throw ArchiveError("registry requires version: 1 and targets array, no extra fields")
        }
        digest = sha256(bytes)
        var targets: [Target] = [], byID: [Text: Target] = [:]
        var usedPaths: Set<Text> = [], usedInodes: Set<Inode> = [], usedFolders: Set<Text> = [], usedFolderInodes: Set<Inode> = []
        for row in rows {
            let target = try Target(row)
            guard byID.updateValue(target, forKey: target.id) == nil else { throw ArchiveError("duplicate target id: \(target.id)") }
            targets.append(target)
            // Paths alone miss the spellings that lead to one file on a volume that ignores case, and hard links. An
            // index writer must never share a file with anything else.
            for (field, path) in [("config_file", target.configFile), ("output_dir", target.outputDirectory), ("index_file", target.indexFile)] {
                let inode = try Self.inode(path, "\(target.id).\(field)", deferringUnreadable)
                guard usedPaths.insert(path).inserted, inode.map({ usedInodes.insert($0).inserted }) ?? true else {
                    throw ArchiveError("shared canonical config/output/index path: \(target.id).\(field)")
                }
            }
            let inode = try Self.inode(target.indexFolder, "\(target.id).index_file", deferringUnreadable)
            guard usedFolders.insert(target.indexFolder).inserted, inode.map({ usedFolderInodes.insert($0).inserted }) ?? true else {
                throw ArchiveError("\(target.id): index directories must be distinct (threads.json ownership)")
            }
        }
        (self.targets, self.byID) = (targets, byID)
        for target in targets { _ = try ancestors(target.id) }   // every parent and every circle, also of other trees
    }

    private static func inode(_ path: Text, _ label: String, _ deferringUnreadable: Bool) throws -> Inode? {
        switch Path.look(path) {
        case .found(let info): return Inode(info)
        case .missing: return nil   // the checks of the target report it
        case .unknown:
            guard deferringUnreadable else { throw ArchiveError("\(label): cannot inspect path") }
            return nil
        }
    }

    func target(_ id: Text) throws -> Target {
        guard let target = byID[id] else { throw ArchiveError("unknown parent or target: \(id)") }
        return target
    }

    /// The target and everything above it, the root last.
    func ancestors(_ id: Text) throws -> [Text] {
        var chain: [Text] = [], next: Text? = id
        while let id = next {
            guard !chain.contains(id) else { throw ArchiveError("parent cycle at \(id)") }
            next = try target(id).parentID
            chain.append(id)
        }
        return chain
    }

    /// The root of the tree of a target, and every target of that tree by name.
    func tree(of id: Text) throws -> (root: Text, targets: [Text]) {
        let root = try ancestors(id).last!
        return (root, try targets.map(\.id).filter { try ancestors($0).last == root }.sorted())
    }

    /// What is wrong with the registered paths of a target.
    func pathErrors(_ target: Target) -> [String] {
        func error(_ field: String, _ problem: Path.Problem?) -> [String] {
            problem.map { ["\(target.id).\(field): " + ($0 == .unreadable ? "cannot be read" : "missing or wrong path type")] } ?? []
        }
        return error("workspace", Path.folderProblem(target.workspace)) + error("config_file", Path.fileProblem(target.configFile))
            + error("output_dir", Path.folderProblem(target.outputDirectory)) + error("index_file", Path.fileProblem(target.indexFile) ?? Path.folderProblem(target.indexFolder))
            + target.attachmentRoots.flatMap { root in
                Path.folderProblem(root).map { ["\(target.id).attachment_roots: " + ($0 == .unreadable ? "cannot read" : "missing") + " directory \(root)"] } ?? []
            }
    }

    // MARK: Answers

    func list() throws -> JSON {
        .object(["targets": .array(try targets.sorted { $0.id < $1.id }.map { target in
            var row = target.json
            row["root_id"] = .string(try ancestors(target.id).last!)
            row["errors"] = .texts(pathErrors(target).map { Text($0) })
            return .object(row)
        })])
    }

    func validate() throws -> JSON {
        let errors = targets.sorted { $0.id < $1.id }.flatMap(pathErrors)
        guard errors.isEmpty else { throw ArchiveError(errors.joined(separator: "; ")) }
        return .object(["valid": .bool(true), "target_count": .literal(String(targets.count))])
    }

    /// Which target a run belongs to that archives into `output`.
    func match(workspace: Text, output: Text) throws -> JSON {
        let output = Path.resolved(output), workspace = Path.resolved(workspace)
        let compared = targets.map { (target: $0, isSame: Path.areSame(output, $0.outputDirectory)) }
        guard let target = compared.first(where: { $0.isSame == true })?.target else {
            let unclear = compared.filter { $0.isSame == nil }.map(\.target.id.string)
            guard unclear.isEmpty else {
                throw ArchiveError("cannot tell whether this folder is the output_dir of: " + unclear.joined(separator: ", "))
            }
            return .object(["registered": .bool(false), "reason": "target_unregistered"])
        }
        guard Path.areSame(workspace, target.workspace) == true else { throw ArchiveError("registered output belongs to a different workspace") }
        return .object(["registered": .bool(true), "target_id": .string(target.id), "root_id": .string(try ancestors(target.id).last!),
                        "config_file": .string(target.configFile)])
    }
}

extension JSON: ExpressibleByStringLiteral {
    init(stringLiteral text: String) { self = .string(Text(text)) }
}

/// The parsed bytes, or an error that names the document.
func json(_ bytes: [UInt8], _ name: String, maxDepth: Int = JSONParser.maxDepth) throws -> JSON {
    do {
        return try JSONParser.parse(bytes, maxDepth: maxDepth)
    } catch {
        switch error {
        case .malformed(let what): throw ArchiveError("cannot read valid JSON of \(name): \(what)")
        case .unstorableKey: throw ArchiveError("cannot read valid JSON of \(name): a key holds half of a surrogate pair")
        }
    }
}

extension Target {
    private static let fields: Set<Text> = ["id", "parent_id", "workspace", "config_file", "output_dir", "index_file", "purpose", "filter_axis"]

    fileprivate init(_ row: JSON) throws {
        guard let row = row.object, Self.fields.isSubset(of: row.keys), Set(row.keys).isSubset(of: Self.fields.union(["attachment_roots"])) else {
            throw ArchiveError("each target requires exactly " + Self.fields.sorted().map(\.string).joined(separator: ", "))
        }
        func label(_ value: JSON?, _ name: String) throws -> Text {
            guard let text = value?.text, text.isLabel else { throw ArchiveError("\(name) must be a nonempty string without controls") }
            return text
        }
        let id = try label(row["id"], "id")
        guard id.scalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || $0 == "_" || $0 == "-") }),
              id.scalars.first != "_", id.scalars.first != "-" else {
            throw ArchiveError("invalid target id: \(id)")
        }
        func path(_ value: JSON?, _ field: Text) throws -> Text {
            let path = try label(value, "\(id).\(field)")
            guard Path.isAbsolute(path) else { throw ArchiveError("\(id).\(field) must be absolute") }
            return Path.resolved(path)
        }
        self.id = id
        parentID = row["parent_id"] == .null ? nil : try label(row["parent_id"], "\(id).parent_id")
        workspace = try path(row["workspace"], "workspace")
        configFile = try path(row["config_file"], "config_file")
        outputDirectory = try path(row["output_dir"], "output_dir")
        indexFile = try path(row["index_file"], "index_file")
        purpose = try label(row["purpose"], "\(id).purpose")
        filterAxis = try label(row["filter_axis"], "\(id).filter_axis")
        guard let roots = row["attachment_roots"].map(\.array) ?? [] else { throw ArchiveError("\(id).attachment_roots must be an array") }
        attachmentRoots = try roots.map { try path($0, "attachment_roots") }
        guard Set(attachmentRoots).count == attachmentRoots.count else { throw ArchiveError("\(id).attachment_roots contains duplicate paths") }
    }
}
