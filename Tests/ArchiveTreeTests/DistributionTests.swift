import Foundation
import Testing
@testable import ArchiveTree

struct Stop: Error {}

/// A root, a child, and one staged mail with an attachment that belongs to the child.
struct DistributionTests {
    let tree: Tree
    var manifest: JSON
    var plan: JSON = nil

    static let mail = """
        ---
        message_id: "<m@example.invalid>"
        thread_key: "topic"
        in_reply_to: ""
        date: 2026-09-14
        sender: sender@example.invalid
        direction: received
        ---

        Subject: topic

        verbatim body

        Attachments:
        - [asset](asset.csv)

        """

    init() throws {
        tree = try Tree(["root": nil, "child": "root"], output: "mail")
        try tree.folder("stage")
        try tree.write("stage/asset.csv", "a,b\n1,2\n")
        try tree.write("stage/mail.md", Self.mail)
        manifest = ["stage_root": .string(tree.path("stage")), "messages": [[
            "message_id": "<m@example.invalid>", "markdown": "mail.md", "filename": "mail.md",
            "entry": ["date": "2026-09-14", "subject": "topic", "thread_key": "topic"],
            "attachments": [["file": "asset.csv", "intake_path": "data/asset.csv", "destination_path": "assets/asset.csv"]],
        ]]]
        plan = try tree.plan([candidate("<m@example.invalid>", "child")])
    }

    // MARK: Helpers

    @discardableResult
    private func execute(_ disk: Disk = Disk(), checkpoint: @escaping (Job.Phase, Text) throws -> Void = { _, _ in }) throws -> JSON {
        try Distribution(registryFile: tree.registryFile, disk: disk, checkpoint: checkpoint).execute(plan: plan, manifest: manifest).result
    }
    private func resume(_ job: Text) throws -> JSON { try Distribution(registryFile: tree.registryFile).resume(job).result }

    /// Runs until the phase is done and not yet journaled, and returns the job.
    private func stop(after phase: Job.Phase) -> Text {
        var job: Text = ""
        #expect(throws: Stop.self) { try execute { if $0 == phase { job = $1; throw Stop() } } }
        return job
    }

    private func emails(_ id: String) throws -> JSON { try tree.json("\(id)/index.json")["emails"] }
    private func jobs() -> [Text] {
        ((try? FileManager.default.contentsOfDirectory(atPath: tree.path("root/archive-dispatch").string)) ?? []).map { Text($0) }
    }
    private func journal(_ job: Text) throws -> JSON { try tree.json("root/archive-dispatch/\(job)/state.json") }
    private func files(_ job: Text) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: tree.path("root/archive-dispatch/\(job)").string)) ?? []).sorted()
    }
    private func temporaries() -> [String] { tree.names().filter { $0.contains(".idd-") } }

    private func expectMoved(_ location: SourceLocation = #_sourceLocation) throws {
        #expect(!tree.exists("root/mail/mail.md") && !tree.exists("root/data/asset.csv"), sourceLocation: location)
        #expect(tree.text("child/assets/asset.csv") == "a,b\n1,2\n", sourceLocation: location)
        #expect(tree.text("child/mail/mail.md") == Self.mail.replacing("(asset.csv)", with: "(../assets/asset.csv)"), sourceLocation: location)
        let entry = try emails("root")["<m@example.invalid>"]
        #expect(entry["distributed_to"] == ["target_id": "child", "file": "mail.md", "run_id": entry["capture_run_id"]], sourceLocation: location)
        #expect(try emails("child")["<m@example.invalid>"]
            == ["date": "2026-09-14", "subject": "topic", "thread_key": "topic", "file": "mail.md", "capture_run_id": entry["capture_run_id"]], sourceLocation: location)
        #expect(try tree.plan([candidate("<m@example.invalid>", "child")])["items"][0]["action"] == "already_archived", sourceLocation: location)
    }

    private func expectNothingWritten(_ location: SourceLocation = #_sourceLocation) throws {
        #expect(!tree.exists("root/mail/mail.md") && !tree.exists("root/data"), sourceLocation: location)
        #expect(try emails("root") == [:], sourceLocation: location)
    }

    private func expectRefused(_ reason: String, _ location: SourceLocation = #_sourceLocation) throws {
        do {
            try execute()
            Issue.record("not refused", sourceLocation: location)
        } catch {
            #expect("\(error)".contains(reason), "\(error)", sourceLocation: location)
        }
        try expectNothingWritten(location)
    }

    /// One more mail like the first, with its own Message-ID and file.
    private mutating func addSecondMail() throws {
        try tree.write("stage/mail2.md", Self.mail.replacing("<m@", with: "<second@"))
        var second = manifest["messages"][0]
        for (key, value) in [("message_id", "<second@example.invalid>"), ("markdown", "mail2.md"), ("filename", "mail2.md")] as [(Text, JSON)] { second[key] = value }
        manifest["messages"] = .array(manifest["messages"].array! + [second])
        plan = try tree.plan([candidate("<m@example.invalid>", "child"), candidate("<second@example.invalid>", "child")])
    }

    // MARK: The way of one mail

    @Test func `Mail moves to its target with its attachments and its history`() throws {
        let result = try execute()
        #expect(result == ["job_id": result["job_id"], "root_id": "root", "phase": "complete", "reconcile_targets": ["child", "root"], "reconcile_required": .bool(true)])
        try expectMoved()
        #expect(temporaries() == [])
        #expect(files(result["job_id"].text!) == ["state.json"])
        #expect(try resume(result["job_id"].text!) == result)
    }

    @Test mutating func `Mail that nobody matches stays in the root`() throws {
        plan = try tree.plan([candidate("<m@example.invalid>")])
        try execute()
        #expect(tree.exists("root/mail/mail.md") && tree.exists("root/data/asset.csv"))
        #expect(tree.text("root/mail/mail.md").contains("](../data/asset.csv)"))
        #expect(try emails("child") == [:])
        #expect(try emails("root")["<m@example.invalid>"]["distributed_to"] == nil)
    }

    @Test func `The commands answer with JSON`() throws {
        try tree.write("plan.json", plan)
        try tree.write("manifest.json", manifest)
        let answer = try tree.distribute("execute", "--plan", tree.path("plan.json").string, "--manifest", tree.path("manifest.json").string)
        #expect(answer.status == 0, "\(answer.error)")
        try expectMoved()
        #expect(try tree.distribute("resume", "--job-id", answer.output["job_id"].string).output == answer.output)
        #expect(try tree.distribute("resume", "--job-id", "x").error == "invalid job id")
        #expect(try tree.distribute("resume").status == 64)
    }

    // MARK: Interruptions

    @Test(arguments: [Job.Phase.prepared] + Job.Phase.steps)
    func `A job is finished after a stop in any phase`(phase: Job.Phase) throws {
        let job = stop(after: phase)
        let error = #expect(throws: ArchiveError.self) { try execute() }   // the unfinished job comes first
        #expect(error?.description == "unfinished distribution; resume job \(job)")
        #expect(try resume(job)["phase"] == "complete")
        try expectMoved()
        #expect(temporaries() == [])
    }

    /// The program ends right after any file or folder reached the disk.
    @Test func `A job is finished after a stop at any write`() throws {
        var writes = 0, isDone = false
        while !isDone {
            let test = try DistributionTests()
            var left = writes
            writes += 1
            var disk = Disk()
            disk.observe = { _ in
                if left == 0 { throw Stop() }
                left -= 1
            }
            do {
                try test.execute(disk)
                isDone = true
            } catch is Stop {}
            guard !isDone else { break }
            let job = test.jobs().first, phase = try job.flatMap { test.files($0).contains("state.json") ? try test.journal($0)["phase"].string : nil }
            var result: JSON
            if let job, let phase, !["preparing", "aborted_preparation"].contains(phase) {
                result = try test.resume(job)
            } else {
                try test.expectNothingWritten()
                result = try test.execute()
            }
            #expect(result["phase"] == "complete", "stop at write \(writes)")
            try test.expectMoved()
            // A file that was made and not yet journaled cannot be told from somebody else's: it is empty, and it is named.
            let unclaimed = (result["unclaimed_temps"].array ?? []).map { "\($0["target_id"].string)/\($0["anchor"] == "output_dir" ? "mail/" : "")\($0["path"].string)" }
            #expect(test.temporaries().filter { !$0.contains(".idd-json-") } == unclaimed.sorted(), "stop at write \(writes)")
            #expect(test.temporaries().allSatisfy { test.tree.bytes($0).isEmpty })
            for job in test.jobs() { #expect(test.files(job).filter { $0.hasPrefix("blob-") }.allSatisfy { test.tree.bytes("root/archive-dispatch/\(job)/\($0)").isEmpty }) }
        }
        #expect(writes > 60)
    }

    // spectra-scenario: archive-mail-tree-scope / A job of the Python helper
    @Test func `A job that the Python version left unfinished is finished`() throws {
        // The journal is what the program knows, so this one is written the way Python writes it: sorted, two spaces.
        let job = stop(after: .intakeIndex)
        let text = tree.text("root/archive-dispatch/\(job)/state.json")
        #expect(text.hasPrefix("{\n  \"blobs\": [\n    \"blob-"))
        #expect(try JSONParser.parse(Array(text.utf8)).encoded(sorted: true) == Array(text.utf8))
        #expect(try resume(job)["phase"] == "complete")
        try expectMoved()
    }

    @Test mutating func `A stop while mail is copied leaves no copy behind`() throws {
        // The folder of the job is out of reach from then on, as after the end of the program.
        let folder = tree.path("root/archive-dispatch").string
        var distribution = Distribution(registryFile: tree.registryFile)
        distribution.copied = { rename(folder, folder + "-away") }
        #expect(throws: (any Error).self) { try distribution.execute(plan: plan, manifest: manifest) }
        try? FileManager.default.removeItem(atPath: folder)
        rename(folder + "-away", folder)
        let job = try #require(jobs().first)
        #expect(try journal(job)["phase"] == "preparing")
        #expect(files(job).count == 4)   // the journal, the attachment, and the mail for each of the two targets
        try tree.write("root/archive-dispatch/\(job)/of the user", "keep")
        try execute()
        #expect(files(job) == ["of the user", "state.json"])
        try expectMoved()
    }

    @Test func `A temporary file of the job is written again`() throws {
        let job = stop(after: .prepared)
        var state = try journal(job)
        let path = "root/\(state["files"][0]["temp"].string)"
        #expect(state["files"][0]["path"] == "data/asset.csv")
        try tree.folder("root/data")
        try tree.write(path, "partial, and longer than the attachment")
        var info = stat()
        stat(tree.path(path).string, &info)
        state["files"][0]["inode"] = [.literal(String(info.st_dev)), .literal(String(info.st_ino))]
        try tree.write("root/archive-dispatch/\(job)/state.json", state)
        #expect(try resume(job)["unclaimed_temps"] == nil)
        try expectMoved()
        #expect(temporaries() == [])
    }

    @Test func `A temporary file of somebody else is left alone and named`() throws {
        let job = stop(after: .prepared), file = try journal(job)["files"][0]
        #expect(file["path"] == "data/asset.csv")
        try tree.folder("root/data")
        try tree.write("root/\(file["temp"].string)", "of the user")
        #expect(try resume(job)["unclaimed_temps"] == [["target_id": "root", "anchor": "workspace", "path": file["temp"]]])
        try expectMovedExceptData()
        #expect(tree.text("root/\(file["temp"].string)") == "of the user")
    }
    private func expectMovedExceptData() throws {
        #expect(!tree.exists("root/data/asset.csv") && tree.exists("child/mail/mail.md"))
    }

    @Test func `Another writer has to wait`() throws {
        let lock = open(tree.path("root/.archive-registry.lock").string, O_RDWR | O_CREAT, 0o600)
        defer { close(lock) }
        #expect(flock(lock, LOCK_EX | LOCK_NB) == 0)
        try expectRefused("busy")
        flock(lock, LOCK_UN)
        try execute()
        try expectMoved()
    }

    @Test func `The journal knows a temporary file only after the disk does`() throws {
        var disk = Disk(), last: [Disk.Event] = [], seen = 0
        let tree = tree
        disk.observe = { event in
            if event == .saved("state.json") {
                let job = try FileManager.default.contentsOfDirectory(atPath: tree.path("root/archive-dispatch").string)[0]
                let files = try tree.json("root/archive-dispatch/\(job)/state.json")["files"].array ?? []
                if files.contains(where: { $0["inode"] != nil && $0["temp_ready"] == .bool(false) }) {
                    seen += 1
                    // the empty file, its folder, then the journal file, the folder of the journal
                    #expect(last.suffix(4) == [.syncedFile, .syncedFolder, .syncedFile, .syncedFolder])
                }
            }
            last.append(event)
        }
        try execute(disk)
        #expect(seen == 4)
    }

    // MARK: Changes in between

    @Test func `A file of the user in the way is kept, and the mail stays in the root`() throws {
        let job = stop(after: .intakeIndex)
        try tree.write("child/mail/mail.md", "of the user")
        let error = #expect(throws: DistributionError.self) { try resume(job) }
        #expect(error?.phase == .intakeIndex && error?.job == job)
        #expect(tree.text("child/mail/mail.md") == "of the user")
        #expect(tree.exists("root/mail/mail.md"))
        #expect(try emails("root")["<m@example.invalid>"]["distributed_to"] == nil)
    }

    @Test func `An edited file is not removed from the root`() throws {
        let job = stop(after: .tombstones)
        try tree.write("root/mail/mail.md", "an edit")
        #expect(throws: DistributionError.self) { try resume(job) }
        #expect(tree.text("root/mail/mail.md") == "an edit")
        #expect(tree.exists("child/mail/mail.md"))
    }

    @Test(arguments: ["child", "sibling"])
    func `An index that changed in between stops the job`(id: String) throws {
        try tree.add("sibling", "root", output: "mail")
        var test = self
        test.plan = try tree.plan([candidate("<m@example.invalid>", "child")])
        let job = test.stop(after: .intakeIndex)
        try tree.index(id, ["<other@example.invalid>": ["file": "other.md"]])
        let error = #expect(throws: DistributionError.self) { try resume(job) }
        #expect(error?.cause == "scope index changed outside this transaction: \(id)")
        #expect(try emails(id) == ["<other@example.invalid>": ["file": "other.md"]])
        #expect(tree.exists("root/mail/mail.md"))
    }

    @Test func `A changed registry stops the job`() throws {
        let job = stop(after: .intakeIndex)
        try tree.set("child", "purpose", "another")
        #expect(throws: DistributionError.self) { try resume(job) }
        #expect(tree.exists("root/mail/mail.md"))
    }

    @Test func `A stale plan writes nothing`() throws {
        try tree.write("child/index.json", #"{"version":"1.0","emails":{},"changed":true}"#)
        try expectRefused("stale plan")
        #expect(jobs() == [])
    }

    // MARK: Whose file it is

    /// The path of the temporary file of the attachment in the root, and the journal.
    private func attachmentRecord(_ job: Text) throws -> (path: String, state: JSON) {
        let state = try journal(job)
        #expect(state["files"][0]["path"] == "data/asset.csv")
        return ("root/\(state["files"][0]["temp"].string)", state)
    }
    private func inode(_ relative: String) -> JSON {
        var info = stat()
        stat(tree.path(relative).string, &info)
        return [.literal(String(info.st_dev)), .literal(String(info.st_ino))]
    }
    private func expectStop(_ job: Text, _ reason: String, _ location: SourceLocation = #_sourceLocation) {
        let error = #expect(throws: DistributionError.self, sourceLocation: location) { try resume(job) }
        #expect(error?.cause.contains(reason) == true, "\(error?.cause ?? "")", sourceLocation: location)
    }

    @Test(arguments: ["another file", "a second name"])
    func `A temporary file that is not only the one of the job is not written`(what: String) throws {
        let job = stop(after: .prepared)
        var (path, state) = try attachmentRecord(job)
        try tree.folder("root/data")
        try tree.write(path, "of the user")
        state["files"][0]["inode"] = what == "another file" ? [1, 2] : inode(path)
        if what == "a second name" { link(tree.path(path).string, tree.path("second name").string) }
        try tree.write("root/archive-dispatch/\(job)/state.json", state)
        expectStop(job, "ownership changed")
        #expect(tree.text(path) == "of the user")
    }

    @Test func `A file with the same content is still somebody else's`() throws {
        let job = stop(after: .intakeIndex)
        try tree.write("child/mail/mail.md", Self.mail.replacing("(asset.csv)", with: "(../assets/asset.csv)"))
        expectStop(job, "not this job's unchanged file")
        #expect(tree.exists("root/mail/mail.md") && tree.exists("child/mail/mail.md"))
    }

    @Test func `Mail that changed at its destination stays in the root`() throws {
        let job = stop(after: .destinationIndexes)
        try tree.write("child/mail/mail.md", "an edit")
        expectStop(job, "not this job's unchanged file")
        #expect(try emails("root")["<m@example.invalid>"]["distributed_to"] == nil)
        #expect(tree.exists("root/mail/mail.md") && tree.text("child/mail/mail.md") == "an edit")
    }

    @Test func `Files in the place of those of the job are kept`() throws {
        var job = stop(after: .sourceCleanup)
        let (path, state) = try attachmentRecord(job)
        try tree.remove(path)
        try tree.write(path, "of the user")
        expectStop(job, "temporary file changed; refusing cleanup")
        #expect(tree.text(path) == "of the user")

        let test = try DistributionTests()
        job = test.stop(after: .sourceCleanup)
        let blob = "root/archive-dispatch/\(job)/\(try test.journal(job)["blobs"][0].string)"
        try test.tree.remove(blob)
        try test.tree.write(blob, "of the user")
        #expect(try test.resume(job)["unclaimed_preparation_files"] == [try test.journal(job)["blobs"][0]])
        #expect(test.tree.text(blob) == "of the user")
        #expect(state["phase"] == "tombstones")
    }

    @Test func `A journal of another job is refused`() throws {
        let job = stop(after: .intakeIndex)
        var state = try journal(job)
        state["job_id"] = .string(Text(String(repeating: "0", count: 32)))
        try tree.write("root/archive-dispatch/\(job)/state.json", state)
        #expect(throws: ArchiveError("journal identity mismatch")) { try resume(job) }
    }

    @Test(.enabled(if: permissionsBind)) func `A job without skipped targets needs every registered path`() throws {
        try tree.add("stranger", nil, output: "mail")
        try tree.folder("stranger/state")
        try tree.move("stranger/index.json", "stranger/state/index.json")
        try tree.set("stranger", "index_file", path: "stranger/state/index.json")
        var test = self
        test.plan = try tree.plan([candidate("<m@example.invalid>", "child")])
        let job = test.stop(after: .intakeIndex)
        tree.lock("stranger/state")
        #expect(throws: ArchiveError("stranger.index_file: cannot inspect path")) { try resume(job) }
        tree.unlock()
        #expect(try resume(job)["phase"] == "complete")
    }

    // MARK: Refused bundles

    /// One byte more than a volume takes in a name.
    private static let long = String(repeating: "x", count: 256)

    @Test(arguments: [
        ("message_id", "<wrong@example.invalid>", "do not match the capture plan"), ("filename", "a/b.md", "single .md segment"), ("filename", "mail.txt", "single .md segment"),
        ("filename", "..", "contained relative paths"), ("markdown", "../root/config.yaml", "contained relative paths"), ("markdown", "none.md", "No such file"),
        ("entry", ["date": "2000-01-01", "subject": "topic", "thread_key": "topic"], "frontmatter"), ("entry", ["date": "2026-09-14", "subject": "topic", "thread_key": "x"], "frontmatter"),
        ("entry", ["date": "2026-09-14"], "entry requires"), ("attachments", nil, "must be an array"), ("extra", 1, "invalid staged message fields"),
        ("attachments", [["file": "asset.csv"]], "attachment requires"),
    ] as [(Text, JSON, String)])
    func `A wrong message is refused, and a corrected one goes through`(field: Text, value: JSON, reason: String) throws {
        var test = self
        test.manifest["messages"][0][field] = value
        try test.expectRefused(reason)
        let job = try #require(jobs().first)
        #expect(files(job) == ["state.json"])
        #expect(try journal(job)["phase"] == "aborted_preparation")
        try execute()
        try expectMoved()
    }

    @Test(arguments: [
        ("intake_path", "../outside.csv", "contained relative paths"), ("intake_path", "a/./b", "contained relative paths"), ("intake_path", #"a\b"#, "contained relative paths"),
        ("intake_path", "", "contained relative paths"), ("destination_path", "/outside.csv", "outside registered roots"), ("file", "none.csv", "No such file"),
        ("file", "link.csv", "cannot open"), ("file", "pipe.csv", "expected regular file"), ("intake_path", "mail/mail.md", "conflict at the same destination"),
        ("intake_path", "mail", "already in the place"), ("destination_path", "config.yaml", "already in the place"), ("intake_path", "mail/MAIL.md/x", "folder and a file"),
        ("destination_path", "config.yaml/x", "no folder"), ("destination_path", "linked/x", "no folder"), ("destination_path", "threads.json", "reserved"), ("destination_path", "Threads.json/x", "reserved"),
        ("destination_path", .string(Text("new/" + long)), "too long"), ("destination_path", .string(Text("new/\(long)/x.csv")), "too long"),
    ] as [(Text, JSON, String)])
    func `A wrong attachment is refused`(field: Text, value: JSON, reason: String) throws {
        try tree.link("stage/link.csv", to: tree.path("child/config.yaml").string)
        mkfifo(tree.path("stage/pipe.csv").string, 0o600)
        try tree.link("child/linked", to: tree.path("stage").string)
        var test = self
        test.manifest["messages"][0]["attachments"][0][field] = value
        try test.expectRefused(reason)
        #expect(!tree.exists("outside.csv"))
    }

    @Test(arguments: [
        "[another](./asset.csv)", "[another](asset.csv \"title\")", "[ref]: asset.csv", "  [ref]: <asset.csv> 'title'", "[another](\nasset.csv\n)", "[another](<asset.csv>)",
        "[ref]:\n  asset.csv", "[ref]:\n\n\tasset.csv", "[another](%61sset.csv)", "[another](asset.csv#part)", "[another](asset.csv?x)", "[another](../stage/asset.csv)",
        "text ](open\n[another](./asset.csv)", "[another](./x(1)/../asset.csv)", "[another](asset.csv \"see ](\")",
    ])
    func `A second spelling of the link to an attachment is refused`(link: String) throws {
        try tree.write("stage/mail.md", Self.mail + "\n\(link)\n")
        try expectRefused("noncanonical attachment link")
    }

    @Test(arguments: ["[x](https://example.invalid/asset.csv)", "[x](//example.invalid/asset.csv)", "[x](mailto:asset.csv)", "[x](#asset.csv)", "[x](other.csv)", "asset.csv", "[ref] asset.csv", "[x](asset.csv", "[ref]:\n[x]: other.csv"])
    func `Other links stay as they are`(link: String) throws {
        try tree.write("stage/mail.md", Self.mail + "\n\(link)\n")
        try execute()
        #expect(tree.text("child/mail/mail.md").hasSuffix("](../assets/asset.csv)\n\n\(link)\n"))
    }

    @Test func `The manifest has every captured mail once`() throws {
        var test = self
        test.manifest["messages"] = []
        try test.expectRefused("exactly the new plan messages")
        test.manifest = manifest
        try test.addSecondMail()
        test.manifest["messages"][1] = test.manifest["messages"][0]
        try test.expectRefused("do not match the capture plan")
    }

    @Test func `A link in the place of a folder does not lead a file elsewhere`() throws {
        try tree.folder("elsewhere")
        let job = stop(after: .prepared)
        try tree.link("root/data", to: tree.path("elsewhere").string)
        expectStop(job, "cannot open the folder \"data\"")
        #expect(tree.names().filter { $0.hasPrefix("elsewhere/") } == [])
        try tree.remove("root/data")
        #expect(try resume(job)["phase"] == "complete")
        try expectMoved()
    }

    @Test func `An open parenthesis in the mail does not hide the links after it`() throws {
        try tree.write("stage/mail.md", Self.mail.replacing("verbatim body", with: "verbatim ](open ](asset.cs ]("))
        try execute()
        #expect(tree.text("child/mail/mail.md") == Self.mail.replacing("verbatim body", with: "verbatim ](open ](asset.cs ](").replacing("(asset.csv)", with: "(../assets/asset.csv)"))
    }

    @Test func `A journal of the Python helper may be deeper than an index`() throws {
        let job = stop(after: .intakeIndex)
        let deep = try JSONParser.parse(Array((String(repeating: "[", count: 190) + String(repeating: "]", count: 190)).utf8))
        var state = try journal(job)
        for operation in ["intake_index", "tombstones"] as [Text] { state["ops"][operation][0]["after"]["extra"] = [[[[[[[[[[[[[[[[[[[[deep]]]]]]]]]]]]]]]]]]]] }
        // The index as that helper would have written it, and the hash that leads from it to the next step.
        let index = state["ops"]["intake_index"][0]["after"].encoded(sorted: true)
        state["ops"]["tombstones"][0]["before_sha256"] = .string(sha256(index))
        try tree.write("root/index.json", index)
        try tree.write("root/archive-dispatch/\(job)/state.json", state)
        #expect(try resume(job)["phase"] == "complete")
    }

    @Test func `A deep index can be read back from the journal`() throws {
        // As deep as an index may be; the journal holds it four levels further down.
        let deep = String(repeating: "[", count: JSONParser.maxDepth - 1) + String(repeating: "]", count: JSONParser.maxDepth - 1)
        try tree.write("root/index.json", "{\"version\":\"1.0\",\"emails\":{},\"extra\":\(deep)}")
        var test = self
        test.plan = try tree.plan([candidate("<m@example.invalid>", "child")])
        #expect(try resume(test.stop(after: .intakeIndex))["phase"] == "complete")
        try expectMoved()
        try tree.write("root/index.json", "{\"version\":\"1.0\",\"emails\":{},\"extra\":[\(deep)]}")
        #expect(throws: (any Error).self) { try tree.plan([]) }
    }

    @Test func `Two different letters are two names`() throws {
        try tree.index("root", ["<old@example.invalid>": ["file": "Topic-\u{131}.md"]])
        var test = self
        test.manifest["messages"][0]["filename"] = "Topic-i.md"
        test.plan = try tree.plan([candidate("<m@example.invalid>", "child")])
        try test.execute()
        #expect(tree.exists("child/mail/Topic-i.md"))
    }

    @Test func `A file of the user in the way is found before anything is written`() throws {
        try tree.write("child/mail/mail.md", "of the user")
        try expectRefused("already in the place")
        #expect(tree.text("child/mail/mail.md") == "of the user")
    }

    @Test func `The stage is one folder`() throws {
        var test = self
        test.manifest["stage_root"] = .string(Text(tree.path("stage").string + "\0-missing"))
        try test.expectRefused("stage_root")
        test.manifest["stage_root"] = "not there"   // below the working folder
        try test.expectRefused("stage_root")
    }

    @Test func `Two mails of one run do not get names that some volumes take for one`() throws {
        var test = self
        try test.addSecondMail()
        test.manifest["messages"][1]["filename"] = "MAIL.md"
        try test.expectRefused("conflict at the same destination")
    }

    @Test func `An attachment without a link is refused`() throws {
        try tree.write("stage/mail.md", Self.mail.replacing("[asset](asset.csv)", with: "asset.csv"))
        try expectRefused("not linked")
    }

    @Test func `Every link to an attachment is changed, also with a name that needs encoding`() throws {
        var test = self
        try tree.move("stage/asset.csv", "stage/報 (1).csv")
        test.manifest["messages"][0]["attachments"][0]["file"] = "報 (1).csv"
        test.manifest["messages"][0]["attachments"][0]["destination_path"] = "mail/a b.csv"
        let link = "[x](%E5%A0%B1%20%281%29.csv)"
        try tree.write("stage/mail.md", Self.mail.replacing("[asset](asset.csv)", with: "\(link) \(link)"))
        try test.execute()
        #expect(tree.text("child/mail/mail.md").contains("- [x](a%20b.csv) [x](a%20b.csv)\n"))
    }

    @Test(arguments: [
        ("---\n", "", "needs frontmatter"), ("direction: received\n---\n", "direction: received\n", "needs frontmatter"), ("<m@example.invalid>", "<other@example.invalid>", "Message-ID mismatch"),
        ("thread_key:", "message_id: \"<m@example.invalid>\"\nthread_key:", "Message-ID mismatch"), ("date: 2026-09-14\n", "", "frontmatter"),
        ("date: 2026-09-14\nsender: sender@example.invalid\ndirection: received\n---\n", "---\ndate: 2026-09-14\n---\n", "must match staged frontmatter"),
    ])
    func `The mail has to be the one of the manifest`(old: String, new: String, reason: String) throws {
        try tree.write("stage/mail.md", Self.mail.replacing(old, with: new, maxReplacements: 1))
        try expectRefused(reason)
    }

    @Test func `Mail with Windows line ends and with dashes in its Message-ID is accepted`() throws {
        let id: Text = "<a---b@example.invalid>"
        var test = self
        test.manifest["messages"][0]["message_id"] = .string(id)
        test.plan = try tree.plan([candidate(id, "child")])
        try tree.write("stage/mail.md", Self.mail.replacing("<m@example.invalid>", with: id.string).replacing("\n", with: "\r\n"))
        try test.execute()
        #expect(try emails("child").keys == [id])
        #expect(tree.text("child/mail/mail.md").hasSuffix("](../assets/asset.csv)\r\n"))
    }

    // MARK: Places

    @Test(arguments: [("MAIL.md", "mail.md"), ("STRASSE.md", "stra\u{DF}e.md"), ("STRA\u{1E9E}E.md", "strasse.md"), ("\u{130}.md", "i\u{307}.md"), ("caf\u{E9}.md", "cafe\u{301}.md")] as [(JSON, JSON)])
    func `A file name of mail that has left stays taken`(old: JSON, new: JSON) throws {
        try tree.index("root", ["<old@example.invalid>": ["file": old]])
        var test = self
        test.manifest["messages"][0]["filename"] = new
        test.plan = try tree.plan([candidate("<m@example.invalid>")])
        #expect(throws: ArchiveError("filename reserved by historical index entry, including tombstones, or by an index")) { try test.execute() }
        #expect(!tree.exists("root/mail/mail.md"))
    }

    @Test func `An attachment folder outside has to be registered`() throws {
        try tree.folder("outside")
        var test = self
        test.manifest["messages"][0]["attachments"][0]["destination_path"] = .string(tree.path("outside/asset.csv"))
        try test.expectRefused("outside registered roots")
        try tree.set("child", "attachment_roots", [.string(tree.path("outside"))])
        test.plan = try tree.plan([candidate("<m@example.invalid>", "child")])
        try test.execute()
        #expect(tree.text("outside/asset.csv") == "a,b\n1,2\n")
        #expect(tree.text("child/mail/mail.md").contains("](../../outside/asset.csv)"))
    }

    @Test func `Two mails share an attachment`() throws {
        var test = self
        try test.addSecondMail()
        let job = try test.execute()["job_id"].text!
        #expect(files(job) == ["state.json"])
        #expect(try emails("child").keys.count == 2)
        #expect(tree.names().filter { $0.hasSuffix("asset.csv") } == ["child/assets/asset.csv", "stage/asset.csv"])
    }

    @Test(arguments: [("child", "root"), ("root", "child")] as [(Text, Text)])
    func `An attachment that a mail in the root still needs stays there`(first: Text, second: Text) throws {
        var test = self
        try test.addSecondMail()
        test.plan = try tree.plan([candidate("<m@example.invalid>", first), candidate("<second@example.invalid>", second)])
        try test.execute()
        #expect(tree.exists("root/data/asset.csv") && tree.exists("child/assets/asset.csv"))
        #expect(tree.exists("root/mail/mail.md") == (first == "root") && tree.exists("root/mail/mail2.md") == (second == "root"))
    }

    @Test func `A file that both targets need is there before the index names it`() throws {
        try tree.set("child", "workspace", path: "root")
        var test = self
        test.manifest["messages"][0]["attachments"][0]["intake_path"] = "root-only.csv"
        test.manifest["messages"][0]["attachments"][0]["destination_path"] = "shared.csv"
        try test.addSecondMail()
        test.manifest["messages"][1]["attachments"][0]["intake_path"] = "shared.csv"
        test.manifest["messages"][1]["attachments"][0]["destination_path"] = "child-only.csv"
        var isChecked = false
        try test.execute { phase, _ in
            if phase == .intakeIndex { isChecked = tree.exists("root/shared.csv") }
        }
        #expect(isChecked)
        #expect(tree.exists("root/shared.csv") && tree.exists("root/child-only.csv") && !tree.exists("root/root-only.csv"))
    }

    // MARK: Targets that are left out

    /// The tree gains `broken`, whose index is not JSON; one message is captured and one is withheld.
    private func skipping() throws -> DistributionTests {
        try tree.add("broken", "root", output: "mail")
        try tree.write("broken/index.json", "{")
        var test = self
        test.plan = try tree.plan(skipping: true, [candidate("<m@example.invalid>", "child"), candidate("<held@example.invalid>", "broken")])
        return test
    }

    // spectra-scenario: archive-mail-tree-scope / Skipped target unchanged
    @Test func `A target that is left out does not stop the others`() throws {
        #expect(try execute().keys.contains("skipped_targets") == false)
        let test = try DistributionTests().skipping(), result = try test.execute()
        #expect(result["skipped_targets"] == [["target_id": "broken", "reason": "index-not-json: index_file"]])
        #expect(result["withheld"] == ["<held@example.invalid>"])
        #expect(try test.resume(result["job_id"].text!) == result)
        try test.expectMovedExceptData()
        for id in ["root", "child"] { #expect(try test.emails(id).keys == ["<m@example.invalid>"]) }
        #expect(test.tree.text("broken/index.json") == "{" && !test.tree.names().contains { $0.hasPrefix("broken/mail/") })
    }

    // spectra-scenario: archive-mail-tree-scope / Skipped target repaired after planning
    // spectra-scenario: archive-mail-tree-scope / A target breaks after a plan that skipped nothing
    @Test func `Another set of unreadable targets makes the plan stale`() throws {
        let test = try skipping()
        try tree.index("broken", [:])
        try test.expectRefused("stale plan")
        try tree.write("broken/index.json", "{")
        try tree.write("child/index.json", "{")
        try test.expectRefused("stale plan")
        var other = try DistributionTests()
        other.plan = try other.tree.plan(skipping: true, [candidate("<m@example.invalid>", "root")])
        #expect(other.plan["skipped_targets"] == [])
        try other.tree.write("child/index.json", "{")
        try other.expectRefused("stale plan")
    }

    // spectra-scenario: archive-mail-tree-scope / Skipped target repaired while mail is copied
    @Test(arguments: [
        "the target is repaired", "the damaged index lists the mail", "the damaged index no longer lists a mail", "another output folder is registered",
        "a registered link leads elsewhere",
    ])
    func `What changes while mail is copied makes the plan stale`(change: String) throws {
        var test = try skipping()
        let bad: (Text, JSON) = ("<old@example.invalid>", ["file": "../old.md"]), held: (Text, JSON) = ("<held@example.invalid>", ["file": "held.md"])
        try tree.index("broken", [bad.0: bad.1, held.0: held.1])   // left out, and it still parses
        for folder in ["mail2", "mail3"] { try tree.folder("child/\(folder)") }
        try tree.link("child/linked", to: "mail2")
        try tree.set("child", "output_dir", path: "child/linked")
        test.plan = try tree.plan(skipping: true, [candidate("<m@example.invalid>", "child"), candidate("<held@example.invalid>", "child")])
        let tree = tree
        var distribution = Distribution(registryFile: tree.registryFile), isPrepared = false
        distribution.copied = {
            switch change {
            case "the target is repaired": try? tree.index("broken", ["<m@example.invalid>": ["file": "m.md"]])
            case "the damaged index lists the mail": try? tree.index("broken", [bad.0: bad.1, held.0: held.1, "<m@example.invalid>": ["file": "m.md"]])
            case "the damaged index no longer lists a mail": try? tree.index("broken", [bad.0: bad.1])
            case "another output folder is registered": try? tree.set("child", "output_dir", path: "child/mail3")
            default:
                try? tree.remove("child/linked")
                try? tree.link("child/linked", to: "mail3")
            }
        }
        distribution.checkpoint = { _, _ in isPrepared = true }
        #expect(throws: ArchiveError("stale plan; re-plan before capture")) { try distribution.execute(plan: test.plan, manifest: test.manifest) }
        #expect(!isPrepared)   // a stop at any time leaves a job that can be cleaned up
        try test.expectNothingWritten()
        let job = try #require(jobs().first)
        #expect(files(job) == ["state.json"])
        #expect(try journal(job)["phase"] == "aborted_preparation")
    }

    // spectra-scenario: archive-mail-tree-scope / A place taken while mail is copied
    @Test(arguments: ["child/mail/mail.md", "child/assets"]) func `A place that is taken while mail is copied stops the run before it writes`(place: String) throws {
        let tree = tree
        var distribution = Distribution(registryFile: tree.registryFile)
        distribution.copied = { try? tree.write(place, "of somebody else") }
        #expect { try distribution.execute(plan: plan, manifest: manifest) } throws: { "\($0)".contains("bundle file") }
        try expectNothingWritten()
        #expect(try journal(#require(jobs().first))["phase"] == "aborted_preparation")
        try tree.remove(place)
        try execute()
        try expectMoved()
    }

    @Test func `The thread index of a skipped target keeps its place in a workspace`() throws {
        var test = try skipping()
        try tree.folder("root-state")
        try tree.write("root-state/index.json", #"{"version":"1.0","emails":{}}"#)
        try tree.write("root/index.json", "{")
        try tree.set("root", "index_file", path: "root-state/index.json")
        try tree.set("broken", "index_file", path: "root/index.json")
        test.plan = try tree.plan(skipping: true, [candidate("<m@example.invalid>", "child")])
        for place in ["threads.json", "threads.json/x.csv", "index.json/x.csv"] as [Text] {
            test.manifest["messages"][0]["attachments"][0]["intake_path"] = .string(place)
            if place == "index.json/x.csv" { try tree.remove("root/index.json") }   // a missing index is left out too
            #expect(throws: ArchiveError.self) { try test.execute() }
            #expect(!tree.exists("root/threads.json") && !tree.exists("root/index.json/x.csv") && !tree.exists("root/mail/mail.md"))
        }
    }

    // spectra-scenario: archive-mail-tree-scope / A child folder without permission
    // spectra-scenario: archive-mail-tree-scope / A job beside an unreadable tree
    @Test(.enabled(if: permissionsBind)) func `Locked folders do not stop the others or a later resume`() throws {
        var test = try skipping()
        try tree.add("stranger", nil, output: "mail")
        for id in ["broken", "stranger"] {
            try tree.folder("\(id)/state")
            try tree.move("\(id)/index.json", "\(id)/state/index.json")
            try tree.set(Text(id), "index_file", path: "\(id)/state/index.json")
        }
        tree.lock("broken/state")
        test.plan = try tree.plan(skipping: true, [candidate("<m@example.invalid>", "child")])
        #expect(test.plan["skipped_targets"] == [["target_id": "broken", "reason": "index-unreadable: index_file"]])
        let job = test.stop(after: .intakeIndex)
        tree.lock("stranger/state")
        let error = #expect(throws: ArchiveError.self) { try resume(Text(String(repeating: "0", count: 32))) }
        #expect(error?.description == "job missing or ambiguous; cannot look below the index folder of: stranger")
        #expect(try resume(job)["phase"] == "complete")
        try expectMovedExceptData()
    }

    // spectra-scenario: archive-mail-tree-scope / An unreadable target in a run with a filter
    @Test(.enabled(if: permissionsBind)) func `Without the flag a locked folder stops the run before it writes`() throws {
        tree.lock("child/mail")
        try expectRefused("child.output_dir")
        tree.unlock()
        try execute()   // no job was left open
        try expectMoved()
    }

    /// The root workspace holds the folders of every target, so attachment paths can reach them. `broken` is left out;
    /// `inner` is readable and has its workspace inside the folder of `broken`.
    private func nested(_ match: Text, without missing: String? = nil) throws -> DistributionTests {
        var test = try DistributionTests().skipping()
        let tree = test.tree
        try tree.add("inner", "root", output: "mail")
        for folder in ["shared", "common", "states/broken", "states/inner", "broken/mail/inner/mail", "broken/mail/more"] { try tree.folder(folder) }
        for id in ["broken", "inner"] {
            try tree.move("\(id)/config.yaml", "\(id).yaml")
            try tree.move("\(id)/index.json", "states/\(id)/index.json")
            tree.targets[Text(id)]!["config_file"] = .string(tree.path("\(id).yaml"))
            tree.targets[Text(id)]!["index_file"] = .string(tree.path("states/\(id)/index.json"))
        }
        tree.targets["root"]!["workspace"] = .string(tree.base)
        tree.targets["child"]!["attachment_roots"] = [.string(tree.path("common"))]
        tree.targets["broken"]!["attachment_roots"] = [.string(tree.path("shared")), .string(tree.path("common"))]
        tree.targets["inner"]!["workspace"] = .string(tree.path("broken/mail/inner"))
        tree.targets["inner"]!["output_dir"] = .string(tree.path("broken/mail/inner/mail"))
        tree.targets["inner"]!["attachment_roots"] = [.string(tree.path("broken/mail/more"))]
        try tree.save()
        if let missing { try tree.remove(missing) }
        test.plan = try tree.plan(skipping: true, [candidate("<m@example.invalid>", match)])
        return test
    }

    // spectra-scenario: archive-mail-tree-scope / An attachment path inside a skipped target
    @Test(arguments: [
        ("broken/mail/x.csv", nil), ("broken/mail/deep/x.csv", nil), ("Broken/MAIL/x.csv", nil), ("shared/x.csv", nil), ("states/broken/x.csv", nil),
        ("states/broken/index.json", nil), ("states/broken/threads.json", nil), ("broken.yaml", nil),
        // A file in the place of a missing folder would be in the way of the repair.
        ("broken/mail", "broken/mail"), ("broken", "broken"), ("shared", "shared"), ("states/broken", "states/broken"),
    ] as [(Text, String?)])
    func `Nothing is written into a target that is left out`(path: Text, missing: String?) throws {
        var test = try nested("root", without: missing)
        test.manifest["messages"][0]["attachments"][0]["intake_path"] = .string(path)
        let before = test.tree.names()
        try test.expectRefused("skipped target")
        #expect(test.tree.names() == before)
    }

    @Test(arguments: ["broken/mail/inner/x.csv", "broken/mail/more/x.csv", "common/x.csv", "data/x.csv"] as [Text])
    func `A readable target inside one that is left out keeps its folders`(path: Text) throws {
        var test = try nested("root")
        test.manifest["messages"][0]["attachments"][0]["intake_path"] = .string(path)
        try test.execute()
        #expect(test.tree.exists(path.string))
        let inner = try nested("inner")
        try inner.execute()
        #expect(inner.tree.exists("broken/mail/inner/assets/asset.csv"))
    }

    @Test func `Mail that the index of a skipped target lists by now is not captured`() throws {
        let test = try skipping()
        try tree.index("broken", ["<m@example.invalid>": ["file": "../elsewhere/m.md"]])
        try test.expectRefused("stale capture item")
    }

    @Test func `Withheld mail does not come in through the manifest or an edited plan`() throws {
        var test = try skipping()
        let plan = test.plan, captured = plan["items"][0], held = plan["items"][1]
        test.manifest["messages"][0]["message_id"] = "<held@example.invalid>"
        try test.expectRefused("do not match the capture plan")
        test.manifest = manifest
        var child = held, nobody = held, forged = captured
        var both = held
        both["message_id"] = captured["message_id"]
        child["skipped_target_ids"] = ["child"]
        nobody["skipped_target_ids"] = []
        (forged["message_id"], forged["destination_target_id"]) = ("<held@example.invalid>", "broken")
        for (key, value, reason) in [("items", [captured, both], "both withheld and captured"), ("items", [captured, child], "must name skipped"), ("items", [captured, nobody], "must name skipped"), ("items", [captured, forged], "stale capture item"),
                                     ("items", [captured, captured], "stale capture item"), ("items", [["message_id": "<x@y>", "action": "already_archived"]], "unknown ID"),
                                     ("skipped_targets", "broken", "array of targets"), ("skipped_targets", [], "stale plan"), ("root_id", "child", "organizational root")] as [(Text, JSON, String)] {
            test.plan = plan
            test.plan[key] = value
            try test.expectRefused(reason)
        }
    }
}
