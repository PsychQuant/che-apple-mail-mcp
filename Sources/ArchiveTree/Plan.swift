/// Where each new message goes. A plan changes nothing and authorizes nothing.
struct Plan {
    enum Item: Equatable {
        case alreadyArchived(Text, [Snapshot.Location])
        /// Mail of a target that was left out. It is not written anywhere.
        case withheld(Text, by: [Text])
        case capture(Text, destination: Text, reason: String)
    }

    let snapshot: Snapshot
    let items: [Item]

    var json: JSON {
        let whole = snapshot.json.object!
        var json: JSON.Object = [
            "root_id": .string(snapshot.root), "registry_sha256": .string(snapshot.registryDigest), "index_sha256": whole["index_sha256"]!,
            "items": .array(items.map { item in
                switch item {
                case .alreadyArchived(let message, _):
                    .object(["message_id": .string(message), "action": "already_archived", "locations": whole["history"]!.object![message]!])
                case .withheld(let message, let targets):
                    .object(["message_id": .string(message), "action": "withheld", "skipped_target_ids": .texts(targets)])
                case .capture(let message, let destination, let reason):
                    .object(["message_id": .string(message), "action": "capture", "capture_target_id": .string(snapshot.root),
                             "destination_target_id": .string(destination), "reason": .string(Text(reason))])
                }
            }),
            "execution_status": "planning_only"]
        json["skipped_targets"] = whole["skipped_targets"]
        return .object(json)
    }
}

extension Registry {
    /// `candidates` is the array that the command writes: each new message with the targets that select it.
    func plan(_ snapshot: Snapshot, candidates: JSON) throws -> Plan {
        guard let candidates = candidates.array else { throw ArchiveError("candidates must be an array") }
        let tree = Set(try tree(of: snapshot.root).targets), skipped = Set((snapshot.skipped ?? []).map(\.target))
        var seen: Set<Text> = []
        let items = try candidates.map { row -> Plan.Item in
            guard let row = row.object, Set(row.keys) == ["message_id", "matched_target_ids"] else {
                throw ArchiveError("candidate requires message_id and matched_target_ids")
            }
            guard let message = row["message_id"]?.text, message.isMessageID, seen.insert(message).inserted else {
                throw ArchiveError("duplicate or invalid candidate Message-ID")
            }
            guard let matches = row["matched_target_ids"]?.texts, Set(matches).count == matches.count, tree.isSuperset(of: matches) else {
                throw ArchiveError("matched targets must be unique members of the selected tree")
            }
            guard !matches.isEmpty || snapshot.skipped == nil else {
                throw ArchiveError("candidate \(seen.count): matched_target_ids is empty; a run over the tree leaves out mail that no target matches")
            }
            if let locations = snapshot.history[message] { return .alreadyArchived(message, locations) }
            let (destination, reason) = try destination(matches, root: snapshot.root)
            // Without this, the root would take the mail of a target whose history is unknown, and a sibling would
            // archive again what the index of that target still lists (#884).
            var held = skipped.intersection(matches).union(snapshot.skippedHistory[message] ?? [])
            if held.isEmpty { held = skipped.intersection([destination]) }
            return held.isEmpty ? .capture(message, destination: destination, reason: reason) : .withheld(message, by: held.sorted())
        }
        return Plan(snapshot: snapshot, items: items)
    }

    /// The deepest match when the others are above it, and otherwise the closest target above all of them.
    private func destination(_ matches: [Text], root: Text) throws -> (Text, reason: String) {
        guard let first = matches.first else { return (root, "unclassified_intake") }
        let chains = try matches.map(ancestors)
        let deepest = chains.max { $0.count < $1.count }!
        if Set(deepest).isSuperset(of: matches) { return (deepest[0], "confirmed_match") }
        return (try ancestors(first).first { id in chains.allSatisfy { $0.contains(id) } }!, "ambiguous_intake")
    }
}
