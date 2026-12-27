import Foundation

/// An error after the journal was written. The job can be resumed.
struct DistributionError: Error, CustomStringConvertible {
    let job: Text
    let phase: Job.Phase
    let cause: String
    var description: String { "job \(job) after \(phase.rawValue): \(cause)" }
}

/// Puts staged mail into the archives of a tree, so that it can be interrupted anywhere and finished later.
///
/// New mail is written to the root first and stays there until its destination has the files and the index entry. The
/// job owns the files that it makes, known by their inode, and never takes over or removes any other file. The caller
/// brings `threads.json` up to date afterwards.
struct Distribution {
    let registryFile: Text
    var disk = Disk()
    /// Called when a phase is done and not yet journaled, which is the worst moment to stop.
    var checkpoint: (Job.Phase, Text) throws -> Void = { _, _ in }
    /// Called after the private copies of a message were made.
    var copied: () -> Void = {}

    // MARK: Commands

    func execute(plan: JSON, manifest: JSON) throws -> Job {
        guard let plan = plan.object, let root = plan["root_id"]?.text else { throw ArchiveError("plan requires root_id") }
        let mayDefer = plan["skipped_targets"] != nil
        let registry = try Registry(file: registryFile, deferringUnreadable: mayDefer)
        guard try registry.ancestors(root).last == root else { throw ArchiveError("plan root must be the organizational root") }
        return try locked(registry, root) { journals in
            guard try Registry(file: registryFile, deferringUnreadable: mayDefer).digest == registry.digest else {
                throw ArchiveError("registry changed before capture")
            }
            let cleanup = try closeEarlierJobs(journals)
            let before = try registry.currentSnapshot(for: plan)   // a stale plan is refused before anything is written
            let id = Text(uniqueName()), folder = Path.join(journals, id)
            var job = Job(id: id, root: root, phase: .preparing)
            try save(job, folder)
            var preparation = Preparation(registry: registry, disk: disk, folder: folder, job: job)
            preparation.copied = copied
            do {
                let work = try preparation.run(plan: plan, manifest: manifest)
                // Copying can take minutes. Nothing is in an archive yet, and the journal does not say "prepared".
                let now = try Registry(file: registryFile, deferringUnreadable: mayDefer)
                guard now.targets == registry.targets, try now.currentSnapshot(for: plan).skippedHistory == before.skippedHistory else {
                    throw ArchiveError.stalePlan
                }
                try preparation.requireFreePlaces()
                job = preparation.job
                job.work = work
                job.work!.earlierCleanup = cleanup
                job.phase = .prepared
            } catch {
                job = preparation.job
                try abort(&job, folder)
                throw error
            }
            try save(job, folder)
            try checkpoint(.prepared, id)
            return try finish(job, registry, folder)
        }
    }

    func resume(_ id: Text) throws -> Job {
        guard Self.isUniqueName(id) else { throw ArchiveError("invalid job id") }
        // The journal says whether a target may be unreadable, and it is read below.
        let registry = try Registry(file: registryFile, deferringUnreadable: true)
        var found: [(root: Text, folder: Text)] = [], unclear: [String] = []
        for root in registry.targets where root.parentID == nil {
            let folder = Path.join(Path.join(root.indexFolder, "archive-dispatch"), id)
            switch Path.look(folder) {
            case .found(let info): if info.st_mode & S_IFMT == S_IFDIR { found.append((root.id, folder)) }
            case .missing: break
            case .unknown: unclear.append(root.id.string)
            }
        }
        guard found.count == 1, let (root, folder) = found.first else {
            throw ArchiveError("job missing or ambiguous" + (unclear.isEmpty ? "" : "; cannot look below the index folder of: " + unclear.joined(separator: ", ")))
        }
        return try locked(registry, root) { _ in
            var job = try load(folder)
            if job.phase == .preparing || job.phase == .abortedPreparation {
                try abort(&job, folder)
                throw ArchiveError("preparation aborted before archive writes; submit a corrected new plan")
            }
            guard job.id == id, job.root == root else { throw ArchiveError("journal identity mismatch") }
            if job.work?.skipped == nil { _ = try Registry(file: registryFile) }
            return try finish(job, registry, folder)
        }
    }

    private func finish(_ job: Job, _ registry: Registry, _ folder: Text) throws -> Job {
        var run = Run(registry: registry, disk: disk, folder: folder, job: job)
        do {
            try run.advance(checkpoint)
            return run.job
        } catch let error where error is ArchiveError || error is SystemError {
            throw DistributionError(job: job.id, phase: run.job.phase, cause: "\(error)")
        }
    }

    // MARK: Journals

    static func isUniqueName(_ text: Text) -> Bool {
        text.string.utf8.count == 32 && text.string.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// Only one job at a time writes into a tree.
    private func locked<Result>(_ registry: Registry, _ root: Text, _ body: (_ journals: Text) throws -> Result) throws -> Result {
        let folder = try registry.target(root).indexFolder
        let lock = try disk.inFolder(of: ".archive-registry.lock", below: folder) { parent, name in
            try Descriptor(parent { openat($0, name, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600) }, "cannot open the lock of the tree")
        }
        guard try lock.info().st_mode & S_IFMT == S_IFREG else { throw ArchiveError("tree lock must be a regular file") }
        guard lock({ flock($0, LOCK_EX | LOCK_NB) }) == 0 else {
            throw errno == EWOULDBLOCK ? ArchiveError("registered tree is busy") : SystemError("cannot lock the tree")
        }
        return try withExtendedLifetime(lock) { try body(Path.join(folder, "archive-dispatch")) }
    }

    private func save(_ job: Job, _ folder: Text) throws { try disk.save(job.json, as: "state.json", below: folder) }

    private func load(_ folder: Text) throws -> Job {
        // A journal holds whole indexes a few levels down, and the Python helper took deeper ones.
        try Job(json(disk.bytes("state.json", below: folder), "the journal of job \(Path.name(folder))", maxDepth: 1000))
    }

    /// Cleans up after jobs that ended before they wrote into an archive, and stops at one that did not finish.
    private func closeEarlierJobs(_ journals: Text) throws -> [JSON] {
        guard case .found = Path.look(journals) else { return [] }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: journals.string) else { throw ArchiveError("cannot list the jobs of the tree") }
        var cleanup: [JSON] = []
        for name in names.map({ Text($0) }).sorted() {
            let folder = Path.join(journals, name)
            guard case .found(let info) = Path.look(folder), info.st_mode & S_IFMT == S_IFDIR else { continue }
            var job: Job
            do {
                job = try load(folder)
            } catch let error as SystemError where error.isMissing {
                continue   // no journal, so nothing was written
            }
            if job.phase == .preparing || job.phase == .abortedPreparation {
                try abort(&job, folder)
                if !job.unclaimedBlobs.isEmpty {
                    cleanup.append(.object(["job_id": .string(name), "unclaimed_preparation_files": .texts(job.unclaimedBlobs)]))
                }
            } else if job.phase != .complete {
                throw ArchiveError("unfinished distribution; resume job \(name)")
            }
        }
        return cleanup
    }

    private func abort(_ job: inout Job, _ folder: Text) throws {
        try job.removeBlobs(disk, folder)
        job.phase = .abortedPreparation
        try save(job, folder)
    }
}

extension Job {
    /// Removes the private copies of the mail. A file under such a name that is not the one the job made is kept.
    fileprivate mutating func removeBlobs(_ disk: Disk, _ folder: Text) throws {
        var unclaimed: [Text] = []
        for blob in preparationBlobs {
            guard blob.name.string.hasPrefix("blob-"), Distribution.isUniqueName(Text(String(blob.name.string.dropFirst(5)))) else {
                throw ArchiveError("invalid preparation blob name")
            }
            try disk.inFolder(of: blob.name, below: folder) { parent, name in
                var info = stat()
                guard parent({ fstatat($0, name, &info, AT_SYMLINK_NOFOLLOW) }) == 0 else {
                    guard errno == ENOENT else { throw SystemError("cannot inspect \(name)") }
                    return
                }
                guard info.st_mode & S_IFMT == S_IFREG, Inode(info) == blob.inode else {
                    unclaimed.append(blob.name)
                    return
                }
                guard parent({ unlinkat($0, name, 0) }) == 0 else { throw SystemError("cannot remove \(name)") }
                try disk.sync(parent)
            }
        }
        if !unclaimed.isEmpty { unclaimedBlobs = unclaimed }
    }
}

// MARK: - Steps

/// The steps of a prepared job. Each of them can be repeated: what it already did is recognized and left as it is.
struct Run {
    let registry: Registry
    let disk: Disk
    let folder: Text
    var job: Job

    private var work: Job.Work { job.work! }   // a prepared job has it: `Job.init` reads both or throws

    private func save() throws { try disk.save(job.json, as: "state.json", below: folder) }

    mutating func advance(_ checkpoint: (Job.Phase, Text) throws -> Void) throws {
        guard work.registryDigest == registry.digest else { throw ArchiveError("registry changed; cannot resume against different paths") }
        let next = Job.Phase.steps.firstIndex(of: job.phase).map { $0 + 1 } ?? 0
        for phase in Job.Phase.steps[next...] {
            try requireKnownIndexes()
            switch phase {
            case .intakeFiles, .destinationFiles:
                for index in work.files.indices where work.files[index].phase == phase { try publish(index) }
            case .intakeIndex, .destinationIndexes:
                for change in work.changes[phase]! { try update(change) }
            case .tombstones:
                try verifyDestinations()
                for change in work.changes[phase]! { try update(change) }
            case .sourceCleanup:
                try verifyDestinations()
                try verifyTombstones()
                for file in work.files where !file.isKept {
                    do { try verify(file) } catch let error as SystemError where error.isMissing { continue }
                    try disk.remove(file.path, below: base(file))
                }
            case .complete:
                try verifyDestinations()
                try verifyTombstones()
                try removeTemporaries()
                try job.removeBlobs(disk, folder)
            case .preparing, .prepared, .abortedPreparation: break   // not among the steps
            }
            try checkpoint(phase, job.id)
            job.phase = phase
            try save()
        }
    }

    private func base(_ file: Job.File) throws -> Text { try registry.target(file.target).folder(file.anchor) }

    // MARK: Files

    /// Copies a private copy to a temporary file beside its place and links it there, which fails when something is
    /// already at that place.
    mutating func publish(_ index: Int) throws {
        let base = try base(work.files[index])
        while work.files[index].inode == nil { try createTemporary(index, base) }
        if !work.files[index].isTemporaryReady { try fillTemporary(index, base) }
        let file = work.files[index]
        try disk.inFolder(of: file.path, below: base, creating: true) { folder, name in
            try disk.inFolder(of: file.temporary, below: base) { from, temporary in
                let failure = folder { to in from { linkat($0, temporary, to, name, 0) == 0 ? nil : errno } }
                switch failure {
                case nil: try disk.sync(folder)
                case EEXIST: break   // from an earlier try, or a file of somebody else: the check below tells
                case let number?: throw SystemError("cannot place \(file.path.string.debugDescription)", number)
                }
            }
        }
        try verify(file)
    }

    /// The journal knows the empty file before mail is written into it. Without that, a file under this name could be
    /// anybody's; then it is left alone and named, and the job takes another name.
    private mutating func createTemporary(_ index: Int, _ base: Text) throws {
        let file = work.files[index]
        let inode = try disk.inFolder(of: file.temporary, below: base, creating: true) { folder, name in
            do {
                let temporary = try disk.create(name, in: folder)
                try disk.sync(temporary)
                try disk.sync(folder)
                return Inode(try temporary.info()) as Inode?
            } catch let error as SystemError where error.number == EEXIST {
                return nil
            }
        }
        if let inode {
            job.work!.files[index].inode = inode
        } else {
            job.work!.unclaimedTemporaries.append(.object(["target_id": .string(file.target), "anchor": .string(file.anchor), "path": .string(file.temporary)]))
            job.work!.files[index].temporary = Job.File.temporary(beside: file.path, job: job.id, uniqueName())
        }
        try save()
    }

    private mutating func fillTemporary(_ index: Int, _ base: Text) throws {
        let file = work.files[index]
        try disk.inFolder(of: file.temporary, below: base) { parent, name in
            let temporary = try Descriptor(parent { openat($0, name, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }, "cannot open a temporary file")
            let info = try temporary.info()
            guard Inode(info) == file.inode, info.st_nlink == 1 else { throw ArchiveError("unfinished temporary file ownership changed") }
            guard temporary({ ftruncate($0, 0) }) == 0 else { throw SystemError("cannot empty a temporary file") }
            try disk.copy(disk.open(file.blob, below: folder), to: temporary)
            try disk.sync(temporary)
            try disk.sync(parent)
        }
        guard try disk.contents(file.temporary, below: base) == .init(sha256: file.sha256, inode: file.inode!) else {
            throw ArchiveError("temporary copy failed verification")
        }
        job.work!.files[index].isTemporaryReady = true
        try save()
    }

    private func verify(_ file: Job.File) throws {
        let contents = try disk.contents(file.path, below: base(file))
        guard contents.sha256 == file.sha256, contents.inode == file.inode else {
            throw ArchiveError("archive file exists but is not this job's unchanged file")
        }
    }

    private func removeTemporaries() throws {
        for file in work.files {
            let base = try base(file), contents: Disk.Contents
            do {
                contents = try disk.contents(file.temporary, below: base)
            } catch let error as SystemError where error.isMissing {
                continue
            }
            guard contents.inode == file.inode, contents.sha256 == file.sha256 else { throw ArchiveError("temporary file changed; refusing cleanup") }
            try disk.remove(file.temporary, below: base)
        }
    }

    // MARK: Indexes

    private func indexDigest(_ target: Text) throws -> Text { sha256(try disk.bytes(at: registry.target(target).indexFile)) }

    private func update(_ change: Job.IndexChange) throws {
        let actual = try indexDigest(change.target)
        if actual == change.afterDigest { return }
        guard actual == change.before else { throw ArchiveError("index changed outside this transaction; manual reconciliation required") }
        let file = try registry.target(change.target).indexFile
        try disk.save(change.after, as: Path.name(file), below: Path.parent(file))
    }

    /// Every index of the tree is as the job found it or as it leaves it.
    private func requireKnownIndexes() throws {
        var known = Dictionary(uniqueKeysWithValues: work.scope.map { ($0.target, Set([$0.digest])) })
        for change in work.changes.values.joined() { known[change.target, default: []].insert(change.afterDigest) }
        for (target, digests) in known.sorted(by: { $0.key < $1.key }) where !digests.contains(try indexDigest(target)) {
            throw ArchiveError("scope index changed outside this transaction: \(target)")
        }
    }

    private func verifyDestinations() throws {
        for file in work.files where file.isKept { try verify(file) }
        for change in work.changes[.destinationIndexes]! where try indexDigest(change.target) != change.afterDigest {
            throw ArchiveError("destination index changed before source cleanup")
        }
    }

    private func verifyTombstones() throws {
        for change in work.changes[.tombstones]! where try indexDigest(change.target) != change.afterDigest {
            throw ArchiveError("source index changed before cleanup")
        }
    }
}

extension Job.IndexChange {
    var afterDigest: Text { sha256(after.encoded(sorted: true)) }
}
