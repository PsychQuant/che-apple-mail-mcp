import Foundation

/// `--archive-registry` and `--archive-distribution` of the server binary.
public enum ArchiveCommands {
    public static let registryFlag = "--archive-registry"
    public static let distributionFlag = "--archive-distribution"
    /// `mail-tool.sh` looks for these before it runs the binary.
    static let registryMarker = "che-apple-mail-mcp/archive-registry/1"
    static let distributionMarker = "che-apple-mail-mcp/archive-distribution/1"

    public struct Output: Equatable, Sendable {
        public var standardOutput: [UInt8] = []
        public var standardError: [UInt8] = []
        public var status: Int32 = 0

        /// Writes both and ends the program.
        public func finish() -> Never {
            let disk = Disk()
            for (number, bytes) in [(STDOUT_FILENO, standardOutput), (STDERR_FILENO, standardError)] {
                guard let output = try? Descriptor(dup(number), "") else { exit(74) }
                do { try disk.write(bytes[...], to: output) } catch { exit(74) }
            }
            exit(status)
        }
    }

    static let registryUsage = """
        usage: --archive-registry [--registry FILE] COMMAND
          list                                              every registered target, with what is wrong with its paths
          validate                                          stops when a registered path cannot be used
          match --workspace FOLDER --output-dir FOLDER      the target that archives into a folder
          snapshot --target ID [--skip-unreadable]          what the tree of a target has archived
          plan --target ID --candidates FILE [--skip-unreadable]   where new messages go
        --skip-unreadable leaves out targets other than the root that cannot be read, and names them.
        (\(registryMarker))

        """
    static let distributionUsage = """
        usage: --archive-distribution [--registry FILE] COMMAND
          execute --plan FILE --manifest FILE               puts staged mail into the archives of a tree
          resume --job-id ID                                finishes a job that was interrupted
        (\(distributionMarker))

        """

    public static func registry(_ arguments: [String]) -> Output {
        run(arguments, registryUsage, [
            "list": [], "validate": [], "match": ["--workspace", "--output-dir"], "snapshot": ["--target"], "plan": ["--target", "--candidates"],
        ], flags: ["snapshot": ["--skip-unreadable"], "plan": ["--skip-unreadable"]]) { call in
            if call.command == "match", case .missing = Path.look(call.registry) {
                return .object(["registered": .bool(false), "reason": "registry_absent"])
            }
            let skips = call.flags.contains("--skip-unreadable")
            let registry = try Registry(file: call.registry, deferringUnreadable: skips || call.command == "list" || call.command == "match")
            switch call.command {
            case "list": return try registry.list()
            case "validate": return try registry.validate()
            case "match": return try registry.match(workspace: call.path("--workspace"), output: call.path("--output-dir"))
            default:
                let snapshot = try registry.snapshot(of: call["--target"], skippingUnreadable: skips)
                return call.command == "snapshot" ? snapshot.json
                    : try registry.plan(snapshot, candidates: json(Path.read(call.path("--candidates")), "the candidates")).json
            }
        }
    }

    public static func distribution(_ arguments: [String]) -> Output {
        run(arguments, distributionUsage, ["execute": ["--plan", "--manifest"], "resume": ["--job-id"]]) { call in
            let distribution = Distribution(registryFile: call.registry)
            guard call.command == "execute" else { return try distribution.resume(call["--job-id"]).result }
            return try distribution.execute(plan: json(Path.read(call.path("--plan")), "the plan"),
                                            manifest: json(Path.read(call.path("--manifest")), "the manifest")).result
        }
    }

    // MARK: Arguments

    private struct Call {
        let command: String
        let registry: Text
        let values: [String: String]
        let flags: Set<String>

        subscript(option: String) -> Text { Text(values[option]!) }   // `parse` requires every option of the command
        func path(_ option: String) -> Text { absolute(values[option]!) }
    }

    private static func absolute(_ path: String) -> Text {
        Path.join(Text(FileManager.default.currentDirectoryPath), Text(path))
    }

    private static func run(_ arguments: [String], _ usage: String, _ commands: [String: [String]], flags: [String: Set<String>] = [:],
                            _ body: (Call) throws -> JSON) -> Output {
        if arguments == ["--help"] { return Output(standardOutput: Array(usage.utf8)) }
        guard let call = parse(arguments, commands, flags) else { return Output(standardError: Array(usage.utf8), status: 64) }
        do {
            return Output(standardOutput: try body(call).encoded(sorted: false))
        } catch {
            var response: JSON.Object = ["error": .string(Text("\(error)"))]
            if let error = error as? DistributionError {
                (response["job_id"], response["phase"]) = (.string(error.job), .string(Text(error.phase.rawValue)))
            }
            return Output(standardError: JSON.object(response).encoded(sorted: false), status: 2)
        }
    }

    private static func parse(_ arguments: [String], _ commands: [String: [String]], _ flags: [String: Set<String>]) -> Call? {
        var rest = arguments[...], command: String?, values: [String: String] = [:], given: Set<String> = []
        while let word = rest.popFirst() {
            if word == "--registry" || command.map({ commands[$0]!.contains(word) }) == true {
                guard let value = rest.popFirst(), !value.isEmpty, values.updateValue(value, forKey: word) == nil else { return nil }
            } else if let command, flags[command]?.contains(word) == true {
                given.insert(word)
            } else if command == nil, commands[word] != nil {
                command = word
            } else {
                return nil
            }
        }
        guard let command, commands[command]!.allSatisfy({ values[$0] != nil }) else { return nil }
        return Call(command: command, registry: values["--registry"].map(absolute) ?? Registry.defaultFile, values: values, flags: given)
    }
}
