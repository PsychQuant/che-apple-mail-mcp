import Foundation

/// Turns a plan and the staged bundle into a job whose private copies no longer need the stage. It writes only into the
/// folder of the job.
struct Preparation {
    let registry: Registry
    let disk: Disk
    let folder: Text
    private(set) var job: Job

    private var files: [Job.File] = []
    /// The files by the key of their path.
    private var positions: [Text: Int] = [:]
    /// The keys of every folder above them.
    private var parents: Set<Text> = []
    /// File names that an index still uses, also those of mail that has left, and those of the indexes themselves.
    private var reserved: Set<Text> = []
    /// The registered folders, with a slash at the end, and whether they belong to a skipped target.
    private var folders: [(key: Text, isSkipped: Bool)] = []
    private var skippedFiles: Set<Text> = []

    init(registry: Registry, disk: Disk, folder: Text, job: Job) {
        (self.registry, self.disk, self.folder, self.job) = (registry, disk, folder, job)
    }

    /// Called after the private copies of a message were made; for the test that ends the process there.
    var copied: () -> Void = {}

    mutating func run(plan: JSON.Object, manifest: JSON) throws -> Job.Work {
        let current = try registry.currentSnapshot(for: plan), root = current.root
        let (destinations, withheld) = try Self.actions(plan, current)
        guard let manifest = manifest.object, Set(manifest.keys) == ["stage_root", "messages"], let stageRoot = manifest["stage_root"]?.text else {
            throw ArchiveError("manifest requires stage_root and messages")
        }
        guard let messages = manifest["messages"]?.array, messages.count == destinations.count else {
            throw ArchiveError("manifest must contain exactly the new plan messages")
        }
        let stage = Path.resolved(Path.given(stageRoot))
        guard stageRoot.isLabel, Path.folderProblem(stage) == nil else { throw ArchiveError("stage_root must be an existing folder") }

        var indexes: [Text: JSON.Object] = [:], added: [Text: [(Text, JSON.Object)]] = [:]
        for id in current.targets {
            let target = try registry.target(id), index = try json(disk.bytes(at: target.indexFile), "the index of \(id)")
            guard let index = index.object, let emails = index["emails"]?.object else { throw ArchiveError("\(id): index requires an emails mapping") }
            indexes[id] = index
            for (_, entry) in emails.pairs {
                if let file = entry.object?["file"]?.text { reserved.insert(Self.key(Path.join(target.outputDirectory, file))) }
            }
        }
        try addFolders(current)

        var seen: Set<Text> = []
        for message in messages {
            let (id, entry) = try add(message, root: root, destinations: destinations, stage: stage, seen: &seen)
            copied()
            added[root, default: []].append((id, entry))
            if destinations[id]! != root { added[destinations[id]!, default: []].append((id, entry)) }
        }

        func index(_ id: Text, _ change: (Text, JSON.Object) -> JSON.Object = { $1 }) -> JSON {
            var index = indexes[id]!, emails = index["emails"]!.object!
            index["emails"] = nil
            for (message, entry) in added[id] ?? [] { emails[message] = .object(change(message, entry)) }
            index["emails"] = .object(emails)
            return .object(index)
        }
        let captured = index(root)
        let moved = index(root) { [job] message, entry in
            guard let destination = destinations[message], destination != root else { return entry }
            var entry = entry
            entry["distributed_to"] = .object(["target_id": .string(destination), "file": entry["file"]!, "run_id": .string(job.id)])
            return entry
        }
        let digests = Dictionary(uniqueKeysWithValues: current.indexDigests.map { ($0.target, $0.digest) })
        let changed = Set(destinations.values).subtracting([root]).sorted()
        return Job.Work(
            registryDigest: registry.digest, files: files,
            changes: [.intakeIndex: [.init(target: root, before: digests[root]!, after: captured)],
                      .destinationIndexes: changed.map { .init(target: $0, before: digests[$0]!, after: index($0)) },
                      .tombstones: [.init(target: root, before: sha256(captured.encoded(sorted: true)), after: moved)]],
            blobs: job.preparationBlobs.map(\.name), scope: current.indexDigests, reconcile: ([root] + changed).sorted(),
            skipped: current.skipped.map { .array($0.map(\.json)) }, withheld: withheld.sorted())
    }

    /// Where the plan sends each new message, checked against what the indexes say now.
    private static func actions(_ plan: JSON.Object, _ current: Snapshot) throws -> ([Text: Text], withheld: Set<Text>) {
        guard let items = plan["items"]?.array else { throw ArchiveError("plan items must be an array") }
        let skipped = Set((current.skipped ?? []).map(\.target)), targets = Set(current.targets)
        var destinations: [Text: Text] = [:], withheld: Set<Text> = []
        for item in items {
            guard let item = item.object, let message = item["message_id"]?.text, message.isMessageID else { throw ArchiveError("invalid plan Message-ID") }
            switch item["action"]?.text {
            case "already_archived":
                guard current.history[message] != nil else { throw ArchiveError("plan claims unknown ID is already archived") }
            case "withheld":
                guard let held = item["skipped_target_ids"]?.texts, !held.isEmpty, skipped.isSuperset(of: held) else {
                    throw ArchiveError("withheld item must name skipped targets")
                }
                withheld.insert(message)
            case "capture":
                guard item["capture_target_id"]?.text == current.root, let destination = item["destination_target_id"]?.text, targets.contains(destination),
                      current.history[message] == nil, current.skippedHistory[message] == nil,
                      destinations.updateValue(destination, forKey: message) == nil else { fallthrough }
            default: throw ArchiveError("invalid or stale capture item")
            }
        }
        guard withheld.isDisjoint(with: destinations.keys) else { throw ArchiveError("a message cannot be both withheld and captured") }
        return (destinations, withheld)
    }

    // MARK: One message

    private mutating func add(_ message: JSON, root: Text, destinations: [Text: Text], stage: Text, seen: inout Set<Text>) throws -> (Text, JSON.Object) {
        guard let message = message.object, Set(message.keys) == ["message_id", "markdown", "filename", "entry", "attachments"],
              let markdown = message["markdown"]?.text, let name = message["filename"]?.text else { throw ArchiveError("invalid staged message fields") }
        guard let id = message["message_id"]?.text, let destination = destinations[id], seen.insert(id).inserted else {
            throw ArchiveError("manifest IDs do not match the capture plan")
        }
        guard try Disk.names(name).count == 1, name.string.utf8.suffix(3).elementsEqual(".md".utf8) else {
            throw ArchiveError("archive filename must be a single .md segment")
        }
        let mail = StagedMail(bytes: try disk.bytes(markdown, below: stage)), front = try mail.front()
        guard front.messageIDs == [id] else { throw ArchiveError("staged markdown Message-ID mismatch") }
        guard var entry = message["entry"]?.object, Set(entry.keys) == ["date", "subject", "thread_key"], entry.pairs.allSatisfy({ $0.value.text != nil }) else {
            throw ArchiveError("entry requires date, subject and thread_key strings")
        }
        guard front.dates == [entry["date"]!.text!], front.threads == [entry["thread_key"]!.text!] else {
            throw ArchiveError("entry date/thread_key must match staged frontmatter")
        }
        guard let attachments = message["attachments"]?.array else { throw ArchiveError("attachments must be an array, including empty") }
        let targets = destination == root ? [root] : [root, destination], disk = disk
        var replacements: [Text: [Text: String]] = [:]
        for attachment in attachments {
            guard let attachment = attachment.object, Set(attachment.keys) == ["file", "intake_path", "destination_path"], let file = attachment["file"]?.text,
                  let intakePath = attachment["intake_path"]?.text, let destinationPath = attachment["destination_path"]?.text else {
                throw ArchiveError("attachment requires file/intake_path/destination_path")
            }
            let source = try disk.open(file, below: stage), (blob, digest) = try keep { try disk.copy(source, to: $0) }
            let old = URLPath.encoded(Path.way(from: Path.parent(Path.join(stage, markdown)), to: Path.join(stage, file)))
            try mail.requireOneSpelling(of: old, for: file, from: markdown, in: stage)
            guard mail.links(to: old) else { throw ArchiveError("attachment is not linked in the staged markdown") }
            for id in targets {
                let target = try registry.target(id), (anchor, path) = try target.location(of: id == root ? intakePath : destinationPath)
                let new = URLPath.encoded(Path.way(from: target.outputDirectory, to: Path.join(try target.folder(anchor), path)))
                guard replacements[id, default: [:]].updateValue(new, forKey: Text(old)) == nil else { throw ArchiveError("duplicate attachment link mapping") }
                try addFile(target, anchor, path, blob, digest, isIntake: id == root, isKept: id == destination)
            }
        }
        for id in targets {
            let bytes = mail.replacing(replacements[id] ?? [:])
            let (blob, digest) = try keep { try disk.write(bytes[...], to: $0); return sha256(bytes) }
            try addFile(registry.target(id), "output_dir", name, blob, digest, isIntake: id == root, isKept: id == destination)
        }
        entry["file"] = .string(name)
        entry["capture_run_id"] = .string(job.id)
        return (id, entry)
    }

    /// A private copy in the journal: a retry does not depend on the temporary export. The journal knows the empty file
    /// before mail is written into it, so that it can always be cleaned up.
    private mutating func keep(_ write: (Descriptor) throws -> Text) throws -> (Text, digest: Text) {
        let name = "blob-" + uniqueName()
        return try disk.inFolder(of: Text(name), below: folder) { parent, leaf in
            let file = try disk.create(leaf, in: parent)
            try disk.sync(file)
            try disk.sync(parent)
            job.preparationBlobs.append(.init(name: Text(name), inode: Inode(try file.info())))
            try disk.save(job.json, as: "state.json", below: folder)
            let digest = try write(file)
            try disk.sync(file)
            try disk.sync(parent)
            return (Text(name), digest)
        }
    }

    // MARK: Where files may go

    /// Attachment paths are free below a workspace, which may hold the folder of a skipped target. A path belongs to the
    /// closest registered folder around it, and to a readable target when both kinds register that folder (#884).
    private mutating func addFolders(_ current: Snapshot) throws {
        for (ids, isSkipped) in [((current.skipped ?? []).map(\.target), true), (current.targets, false)] {
            for id in ids {
                let target = try registry.target(id)
                reserved.formUnion([target.indexFile, target.threadsFile].map(Self.key))   // the thread index is written after the job
                folders += ([target.outputDirectory, isSkipped ? target.indexFolder : target.workspace] + target.attachmentRoots)
                    .map { (Text(Self.key($0).string + "/"), isSkipped) }
                if isSkipped {
                    skippedFiles.formUnion([target.workspace, target.configFile, target.indexFile, target.threadsFile].map(Self.key))
                }
            }
        }
    }

    /// One key for the names that a volume that ignores case and the form of accents takes for one file.
    private static func key(_ path: Text) -> Text {
        // The dotless i has the capital I, and is no i.
        func mapped(_ text: String, _ mapping: (Unicode.Scalar.Properties) -> String) -> String {
            text.unicodeScalars.map { $0 == "\u{131}" ? "\u{131}" : mapping($0.properties) }.joined()
        }
        // Lower case first: the capital of ß has no other capital, and the capital of ß itself is SS.
        let lower = mapped(path.string.decomposedStringWithCanonicalMapping, \.lowercaseMapping)
        return Text(mapped(mapped(lower, \.uppercaseMapping), \.lowercaseMapping))
    }

    private func requireFree(_ path: Text, below folder: Text) throws {
        let way = Path.components(path), place = Path.join(folder, path)
        if let name = Path.tooLong(way, in: folder) { throw ArchiveError("the name of a bundle file is too long: \(name.string.debugDescription)") }
        if let obstacle = Path.obstacle(on: way, below: folder) {
            throw ArchiveError("no folder on the way to a bundle file: \(obstacle.string.debugDescription)")
        }
        guard !Path.isTaken(place) else { throw ArchiveError("something is already in the place of a bundle file: \(place.string.debugDescription)") }
    }

    /// Asked again after everything was copied, which can take minutes.
    func requireFreePlaces() throws {
        for file in files { try requireFree(file.path, below: registry.target(file.target).folder(file.anchor)) }
    }

    private mutating func addFile(_ target: Target, _ anchor: Text, _ path: Text, _ blob: Text, _ digest: Text, isIntake: Bool, isKept: Bool) throws {
        _ = try Disk.names(path)
        let absolute = Path.join(try target.folder(anchor), path), key = Self.key(absolute), asFolder = Array((key.string + "/").utf8)
        let around = folders.filter { asFolder.starts(with: $0.key.string.utf8) }.max { one, other in
            (one.key.string.utf8.count, one.isSkipped ? 0 : 1) < (other.key.string.utf8.count, other.isSkipped ? 0 : 1)
        }
        guard !skippedFiles.contains(key), around?.isSkipped != true else { throw ArchiveError("bundle file would be written into a skipped target") }
        let above = sequence(first: Path.parent(key)) { $0 == "/" ? nil : Path.parent($0) }
        guard !reserved.contains(key), !above.contains(where: reserved.contains) else { throw ArchiveError("filename reserved by historical index entry, including tombstones, or by an index") }
        if let position = positions[key] {
            let other = files[position]
            guard other.sha256 == digest, Path.join(try registry.target(other.target).folder(other.anchor), other.path) == absolute else { throw ArchiveError("two bundle files conflict at the same destination") }
            files[position].isKept = files[position].isKept || isKept
            if isIntake { files[position].phase = .intakeFiles }
            return
        }
        guard !parents.contains(key), !above.contains(where: { positions[$0] != nil }) else {
            throw ArchiveError("one bundle path is both a folder and a file")
        }
        try requireFree(path, below: target.folder(anchor))
        positions[key] = files.count
        parents.formUnion(above)
        files.append(.init(target: target.id, anchor: anchor, path: path, blob: blob, sha256: digest, phase: isIntake ? .intakeFiles : .destinationFiles,
                           isKept: isKept, temporary: Job.File.temporary(beside: path, job: job.id, String(files.count)), inode: nil))
    }
}

extension Job.File {
    static func temporary(beside path: Text, job: Text, _ suffix: String) -> Text {
        Text((Path.components(path).dropLast().map(\.string) + [".idd-\(job)-\(suffix)"]).joined(separator: "/"))
    }
}

extension Target {
    /// The folder that an anchor of the journal stands for.
    func folder(_ anchor: Text) throws -> Text {
        switch anchor {
        case "workspace": return workspace
        case "output_dir": return outputDirectory
        case _ where attachmentRoots.contains(anchor): return anchor
        default: throw ArchiveError("unregistered attachment anchor")
        }
    }

    /// The registered folder of an attachment path and the way from there. A relative path is below the workspace.
    fileprivate func location(of path: Text) throws -> (anchor: Text, path: Text) {
        guard Path.isAbsolute(path) else {
            _ = try Disk.names(path)
            return ("workspace", path)
        }
        guard !Path.components(path).contains(".."), !path.scalars.contains(where: { $0.value < 32 }) else { throw ArchiveError("invalid absolute attachment path") }
        let resolved = Path.resolved(path)
        let anchors: [(Text, Text)] = [("workspace", workspace), ("output_dir", outputDirectory)] + attachmentRoots.map { ($0, $0) }
        for (anchor, folder) in anchors.sorted(by: { $0.1.scalars.count > $1.1.scalars.count }) {
            if let rest = Path.relative(resolved, to: folder), !rest.isEmpty { return (anchor, Text(rest.map(\.string).joined(separator: "/"))) }
        }
        throw ArchiveError("absolute attachment destination is outside registered roots")
    }
}

extension Registry {
    /// The snapshot that the plan was made from, or an error when the tree or its skipped targets have changed. A plan
    /// made with `--skip-unreadable` has the field also when it is empty: a target that broke since then makes it stale.
    func currentSnapshot(for plan: JSON.Object) throws -> Snapshot {
        guard let root = plan["root_id"]?.text else { throw ArchiveError("plan requires root_id") }
        let skipped = try plan["skipped_targets"].map { rows in
            guard let rows = rows.array, let ids = JSON.array(rows.map { $0.object?["target_id"] ?? .null }).texts else {
                throw ArchiveError("plan skipped_targets must be an array of targets")
            }
            return Set(ids)
        }
        let current = try snapshot(of: root, skippingUnreadable: skipped != nil)
        guard plan["registry_sha256"] == .string(digest), plan["index_sha256"] == current.json.object!["index_sha256"],
              skipped == current.skipped.map({ Set($0.map(\.target)) }) else { throw ArchiveError.stalePlan }
        return current
    }
}
