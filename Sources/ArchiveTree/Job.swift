/// One distribution as its journal, `state.json`, records it. The Python version wrote the same fields, so a job that
/// it left unfinished can be finished here.
struct Job {
    enum Phase: String, CaseIterable {
        case preparing, prepared
        case intakeFiles = "intake_files", intakeIndex = "intake_index", destinationFiles = "destination_files"
        case destinationIndexes = "destination_indexes", tombstones, sourceCleanup = "source_cleanup", complete
        case abortedPreparation = "aborted_preparation"

        /// The steps that a prepared job goes through.
        static let steps: [Phase] = [.intakeFiles, .intakeIndex, .destinationFiles, .destinationIndexes, .tombstones, .sourceCleanup, .complete]
    }

    /// A private copy of mail in the journal, with the inode that proves whose file it is.
    struct Blob { let name: Text, inode: Inode }

    struct File {
        let target: Text
        /// `workspace`, `output_dir`, or the path of a registered attachment root.
        let anchor: Text
        let path: Text
        let blob: Text
        let sha256: Text
        var phase: Phase
        /// False for a copy in the intake whose message belongs elsewhere.
        var isKept: Bool
        var temporary: Text
        var inode: Inode?
        var isTemporaryReady = false
    }

    struct IndexChange { let target: Text, before: Text, after: JSON }

    struct Work {
        let registryDigest: Text
        var files: [File]
        let changes: [Phase: [IndexChange]]
        let blobs: [Text]
        /// The hash of every index of the tree when the job began.
        let scope: [(target: Text, digest: Text)]
        let reconcile: [Text]
        /// What the run left out; nil when it was not allowed to.
        let skipped: JSON?
        let withheld: [Text]
        var unclaimedTemporaries: [JSON] = []
        var earlierCleanup: [JSON] = []
    }

    let id: Text
    let root: Text
    var phase: Phase
    var preparationBlobs: [Blob] = []
    /// Files under a name of this job that are not the ones it made. They are left alone and named.
    var unclaimedBlobs: [Text] = []
    var work: Work?

    /// What the command prints.
    var result: JSON {
        var result: JSON.Object = ["job_id": .string(id), "root_id": .string(root), "phase": .string(Text(phase.rawValue)),
                                   "reconcile_targets": .texts(work?.reconcile ?? []), "reconcile_required": .bool(true)]
        if let work {
            if let skipped = work.skipped { (result["skipped_targets"], result["withheld"]) = (skipped, .texts(work.withheld)) }
            if !work.unclaimedTemporaries.isEmpty { result["unclaimed_temps"] = .array(work.unclaimedTemporaries) }
            if !work.earlierCleanup.isEmpty { result["prior_preparation_cleanup"] = .array(work.earlierCleanup) }
        }
        if !unclaimedBlobs.isEmpty { result["unclaimed_preparation_files"] = .texts(unclaimedBlobs) }
        return .object(result)
    }
}

// MARK: - Journal

extension Inode {
    fileprivate var json: JSON { .array([.literal(String(device)), .literal(String(number))]) }
    fileprivate init(_ json: JSON?) throws {
        guard let pair = json?.array, pair.count == 2, case .literal(let device) = pair[0], case .literal(let number) = pair[1],
              let device = Int64(device), let number = UInt64(number) else { throw ArchiveError.journal }
        self.init(device: device, number: number)
    }
}

extension ArchiveError {
    fileprivate static let journal = ArchiveError("the journal of the job cannot be read")
}

extension JSON.Object {
    fileprivate func text(_ key: Text) throws -> Text {
        guard let text = self[key]?.text else { throw ArchiveError.journal }
        return text
    }
    fileprivate func texts(_ key: Text) throws -> [Text] {
        guard let texts = self[key]?.texts else { throw ArchiveError.journal }
        return texts
    }
    fileprivate func objects(_ key: Text) throws -> [JSON.Object] {
        guard let array = self[key]?.array else { throw ArchiveError.journal }
        return try array.map { row in
            guard let object = row.object else { throw ArchiveError.journal }
            return object
        }
    }
    fileprivate func phase(_ key: Text) throws -> Job.Phase {
        guard let phase = Job.Phase(rawValue: try text(key).string) else { throw ArchiveError.journal }
        return phase
    }
    fileprivate func flag(_ key: Text) throws -> Bool {
        guard case .bool(let flag) = self[key] else { throw ArchiveError.journal }
        return flag
    }
}

extension Job {
    private static let changeKeys: [(Phase, Text)] = [(.intakeIndex, "intake_index"), (.destinationIndexes, "destination_indexes"), (.tombstones, "tombstones")]

    var json: JSON {
        var json: JSON.Object = [
            "version": .literal("1"), "job_id": .string(id), "root_id": .string(root), "phase": .string(Text(phase.rawValue)),
            "preparation_blobs": .array(preparationBlobs.map { .object(["name": .string($0.name), "inode": $0.inode.json]) })]
        if !unclaimedBlobs.isEmpty { json["unclaimed_preparation_files"] = .texts(unclaimedBlobs) }
        guard let work else { return .object(json) }
        var changes = JSON.Object(), scope = JSON.Object()
        for (phase, key) in Self.changeKeys {
            changes[key] = .array(work.changes[phase]!.map {
                .object(["target_id": .string($0.target), "before_sha256": .string($0.before), "after": $0.after])
            })
        }
        for (target, digest) in work.scope { scope[target] = .string(digest) }
        json["registry_sha256"] = .string(work.registryDigest)
        json["files"] = .array(work.files.map { file in
            .object(["target_id": .string(file.target), "anchor": .string(file.anchor), "path": .string(file.path), "blob": .string(file.blob),
                     "sha256": .string(file.sha256), "phase": .string(Text(file.phase.rawValue)), "retain": .bool(file.isKept),
                     "temp": .string(file.temporary), "inode": file.inode?.json ?? .null, "temp_ready": .bool(file.isTemporaryReady)])
        })
        json["ops"] = .object(changes)
        json["blobs"] = .texts(work.blobs)
        json["scope_sha256"] = .object(scope)
        json["reconcile_targets"] = .texts(work.reconcile)
        json["prior_preparation_cleanup"] = .array(work.earlierCleanup)
        if let skipped = work.skipped { (json["skipped_targets"], json["withheld"]) = (skipped, .texts(work.withheld)) }
        if !work.unclaimedTemporaries.isEmpty { json["unclaimed_temps"] = .array(work.unclaimedTemporaries) }
        return .object(json)
    }

    init(_ json: JSON) throws {
        guard let json = json.object, json["version"] == .literal("1") else { throw ArchiveError.journal }
        id = try json.text("job_id")
        root = try json.text("root_id")
        phase = try json.phase("phase")
        preparationBlobs = try json.objects("preparation_blobs").map { Blob(name: try $0.text("name"), inode: try Inode($0["inode"])) }
        if json["unclaimed_preparation_files"] != nil { unclaimedBlobs = try json.texts("unclaimed_preparation_files") }
        guard phase != .preparing, phase != .abortedPreparation else { return }
        guard let operations = json["ops"]?.object, let scope = json["scope_sha256"]?.object else { throw ArchiveError.journal }
        var changes: [Phase: [IndexChange]] = [:]
        for (phase, key) in Self.changeKeys {
            changes[phase] = try operations.objects(key).map { row in
                guard let after = row["after"], after.object != nil else { throw ArchiveError.journal }
                return IndexChange(target: try row.text("target_id"), before: try row.text("before_sha256"), after: after)
            }
        }
        work = Work(
            registryDigest: try json.text("registry_sha256"),
            files: try json.objects("files").map { row in
                File(target: try row.text("target_id"), anchor: try row.text("anchor"), path: try row.text("path"), blob: try row.text("blob"),
                     sha256: try row.text("sha256"), phase: try row.phase("phase"), isKept: try row.flag("retain"), temporary: try row.text("temp"),
                     inode: row["inode"] == .null ? nil : try Inode(row["inode"]), isTemporaryReady: try row.flag("temp_ready"))
            },
            changes: changes, blobs: try json.texts("blobs"), scope: try scope.keys.map { ($0, try scope.text($0)) },
            reconcile: try json.texts("reconcile_targets"), skipped: json["skipped_targets"],
            withheld: json["withheld"] == nil ? [] : try json.texts("withheld"),
            unclaimedTemporaries: json["unclaimed_temps"]?.array ?? [], earlierCleanup: json["prior_preparation_cleanup"]?.array ?? [])
    }
}
