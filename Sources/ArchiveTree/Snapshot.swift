import Foundation

/// Why a target is left out of a run over the tree. A fixed code and a field name, never text of the index or a path:
/// both can hold what a sender wrote, and the reason is shown (#884).
struct Unreadable: Error, Equatable, CustomStringConvertible {
    enum Code: String, CaseIterable {
        case indexMissing = "index-missing", indexUnreadable = "index-unreadable", indexNotJSON = "index-not-json"
        case indexWrongShape = "index-wrong-shape", indexBadEntry = "index-bad-entry", indexPathOutside = "index-path-outside"
        case folderMissing = "folder-missing", folderUnreadable = "folder-unreadable"
    }

    let target: Text
    let code: Code
    var field = "index_file"

    var reason: Text { Text("\(code.rawValue): \(field)") }
    var description: String { "\(target): \(reason)" }
}

/// What the indexes of one tree say has been archived.
struct Snapshot {
    struct Location: Equatable {
        let target: Text
        let file: Text
        let isPresent: Bool
    }

    struct Skipped: Equatable {
        let target: Text
        let reason: Text
        var json: JSON { .object(["target_id": .string(target), "reason": .string(reason)]) }
    }

    let root: Text
    let registryDigest: Text
    /// The read targets and the hash of the bytes of their indexes, by name.
    fileprivate(set) var indexDigests: [(target: Text, digest: Text)] = []
    fileprivate(set) var history: [Text: [Location]] = [:]
    fileprivate(set) var order: [Text] = []
    /// Nil in a run that does not leave targets out: the fields say that the snapshot may be missing one.
    fileprivate(set) var skipped: [Skipped]?
    /// The Message-IDs that the index of a skipped target still shows, so that their mail is not captured again.
    fileprivate(set) var skippedHistory: [Text: [Text]] = [:]
    fileprivate var skippedOrder: [Text] = []

    var targets: [Text] { indexDigests.map(\.target) }

    var json: JSON {
        var history = JSON.Object(), indexes = JSON.Object(), recorded = JSON.Object()
        for id in order {
            history[id] = .array(self.history[id]!.map {
                .object(["target_id": .string($0.target), "file": .string($0.file), "state": $0.isPresent ? "present" : "historical_index_only"])
            })
        }
        for (target, digest) in indexDigests { indexes[target] = .string(digest) }
        for id in skippedOrder { recorded[id] = .texts(skippedHistory[id]!) }
        var json: JSON.Object = [
            "root_id": .string(root), "target_ids": .texts(targets), "registry_sha256": .string(registryDigest),
            "index_sha256": .object(indexes), "history": .object(history), "unique_message_ids": .literal(String(order.count)),
            "historical_index_only": .literal(String(self.history.values.joined().count { !$0.isPresent }))]
        if let skipped {
            json["skipped_targets"] = .array(skipped.map(\.json))
            json["skipped_history"] = .object(recorded)
        }
        return .object(json)
    }
}

extension Registry {
    /// The history of the tree of a target. With `skippingUnreadable`, a target that cannot be read is named and left
    /// out. The root never is, because every new message is captured there; nor is a target whose configuration cannot
    /// be read, because its mail could not be told apart (#884).
    func snapshot(of id: Text, skippingUnreadable: Bool = false) throws -> Snapshot {
        let tree = try tree(of: id)
        var snapshot = Snapshot(root: tree.root, registryDigest: digest, skipped: skippingUnreadable ? [] : nil)
        if skippingUnreadable { for id in tree.targets { try requireConfiguration(target(id)) } }
        for id in tree.targets {
            let target = try target(id)
            if !skippingUnreadable {
                let errors = pathErrors(target)
                guard errors.isEmpty else { throw ArchiveError(errors.joined(separator: "; ")) }
            }
            do throws(Unreadable) {
                let (digest, locations) = try index(of: target)
                snapshot.indexDigests.append((id, digest))
                for (message, location) in locations {
                    if snapshot.history[message] == nil { snapshot.order.append(message) }
                    snapshot.history[message, default: []].append(location)
                }
            } catch {
                guard skippingUnreadable, id != tree.root else { throw error }
                snapshot.skipped?.append(.init(target: id, reason: error.reason))
                for message in recordedMessages(target) {
                    if snapshot.skippedHistory[message] == nil { snapshot.skippedOrder.append(message) }
                    snapshot.skippedHistory[message, default: []].append(id)
                }
            }
        }
        return snapshot
    }

    private func requireConfiguration(_ target: Target) throws {
        guard Path.fileProblem(target.configFile) == nil, let bytes = try? Path.read(target.configFile),
              String(validating: bytes, as: UTF8.self) != nil else {
            throw ArchiveError("\(target.id).config_file: missing or cannot be read")
        }
    }

    /// The hash of an index and where each of its messages is.
    private func index(of target: Target) throws(Unreadable) -> (Text, [(Text, Snapshot.Location)]) {
        func unreadable(_ code: Unreadable.Code, _ field: String = "index_file") -> Unreadable { .init(target: target.id, code: code, field: field) }
        let folders = [("workspace", target.workspace), ("output_dir", target.outputDirectory)] + target.attachmentRoots.map { ("attachment_roots", $0) }
        for (field, folder) in folders {
            if let problem = Path.folderProblem(folder) { throw unreadable(problem == .missing ? .folderMissing : .folderUnreadable, field) }
        }
        if case .missing = Path.look(target.indexFile) { throw unreadable(.indexMissing) }
        guard Path.fileProblem(target.indexFile) == nil, Path.folderProblem(target.indexFolder) == nil,
              let bytes = try? Path.read(target.indexFile) else { throw unreadable(.indexUnreadable) }
        let index: JSON
        do {
            index = try JSONParser.parse(bytes)
        } catch {
            if case .unstorableKey = error { throw unreadable(.indexBadEntry) }
            throw unreadable(.indexNotJSON)
        }
        guard index.object?["version"] == "1.0", let emails = index.object?["emails"]?.object else { throw unreadable(.indexWrongShape) }
        var locations: [(Text, Snapshot.Location)] = []
        for (message, entry) in emails.pairs {
            guard message.isMessageID, let file = entry.object?["file"]?.text, !file.string.isEmpty, !file.scalars.contains("\0") else {
                throw unreadable(.indexBadEntry)
            }
            guard !Path.isAbsolute(file), !Path.components(file).contains("..") else { throw unreadable(.indexPathOutside) }
            let path = Path.join(target.outputDirectory, file)
            let look = Path.look(path)
            if case .unknown(let number) = look {
                throw number == ENAMETOOLONG ? unreadable(.indexBadEntry) : unreadable(.folderUnreadable, "output_dir")
            }
            let resolved = Path.resolved(path)
            guard Path.relative(resolved, to: target.outputDirectory) != nil else { throw unreadable(.indexPathOutside) }
            var isPresent = false
            if case .found(let info) = look { isPresent = info.st_mode & S_IFMT == S_IFREG }
            locations.append((message, .init(target: target.id, file: file, isPresent: isPresent)))
        }
        return (sha256(bytes), locations)
    }

    /// The Message-IDs in the index of a target that is left out; none when it does not parse. A key without angle
    /// brackets stands for the Message-ID that has them.
    private func recordedMessages(_ target: Target) -> [Text] {
        guard Path.fileProblem(target.indexFile) == nil, let bytes = try? Path.read(target.indexFile),
              let emails = (try? JSONParser.parse(bytes, lenient: true))?.object?["emails"]?.object else { return [] }
        var seen: Set<Text> = []
        return emails.keys.map { $0.isMessageID ? $0 : Text("<\($0)>") }.filter { $0.isMessageID && seen.insert($0).inserted }
    }
}
