import Foundation
@testable import ArchiveTree

extension JSON: ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral, ExpressibleByIntegerLiteral {
    public init(arrayLiteral values: JSON...) { self = .array(values) }
    public init(dictionaryLiteral pairs: (Text, JSON)...) {
        var object = Object()
        for (key, value) in pairs { object[key] = value }
        self = .object(object)
    }
    public init(nilLiteral: ()) { self = .null }
    public init(integerLiteral value: Int) { self = .literal(String(value)) }

    subscript(key: Text) -> JSON {
        get { object?[key] ?? .null }
        set {
            var object = object!
            object[key] = newValue
            self = .object(object)
        }
    }
    subscript(index: Int) -> JSON {
        get { array![index] }
        set {
            var array = array!
            array[index] = newValue
            self = .array(array)
        }
    }
    var keys: [Text] { object?.keys ?? [] }
    var string: String { text?.string ?? "" }
}

/// Permissions do not bind the superuser.
let permissionsBind = geteuid() != 0

/// Registered archive folders in a temporary directory, which is removed with the object.
final class Tree {
    let base: Text
    var targets: [Text: JSON.Object] = [:]
    private var order: [Text] = []
    private var locked: [(String, mode_t)] = []

    var registryFile: Text { path("archives.json") }

    init(_ parents: KeyValuePairs<String, String?>, output: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "archive-tree-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        base = Path.resolved(Text(folder.path(percentEncoded: false)))
        for (id, parent) in parents { try add(id, parent, output: output) }
    }

    deinit {
        for (path, mode) in locked.reversed() { chmod(path, mode) }
        try? FileManager.default.removeItem(atPath: base.string)
    }

    /// The tree of the registry tests: `a` and `b` below `root`, `leaf` below `a`, and `other` in a tree of its own.
    static func registry() throws -> Tree {
        try Tree(["root": nil, "a": "root", "b": "root", "leaf": "a", "other": nil], output: "output")
    }

    func path(_ relative: String) -> Text { Path.join(base, Text(relative)) }

    func add(_ id: String, _ parent: String?, output: String) throws {
        try folder("\(id)/\(output)")
        try write("\(id)/config.yaml", "filters: []\n")
        try index(id, [:])
        let id = Text(id)
        order.append(id)
        targets[id] = ["id": .string(id), "parent_id": parent.map { .string(Text($0)) } ?? .null, "workspace": .string(path("\(id)")),
                       "config_file": .string(path("\(id)/config.yaml")), "output_dir": .string(path("\(id)/\(output)")),
                       "index_file": .string(path("\(id)/index.json")), "purpose": .string(id), "filter_axis": "test"]
        try save()
    }

    func set(_ id: Text, _ field: Text, _ value: JSON) throws {
        targets[id]![field] = value
        try save()
    }
    func set(_ id: Text, _ field: Text, path relative: String) throws { try set(id, field, .string(path(relative))) }

    var document: JSON { ["version": 1, "targets": .array(order.map { .object(targets[$0]!) })] }
    func save() throws { try write("archives.json", document) }

    // MARK: Files

    func folder(_ relative: String) throws {
        try FileManager.default.createDirectory(atPath: path(relative).string, withIntermediateDirectories: true)
    }
    func write(_ relative: String, _ text: String) throws { try write(relative, Array(text.utf8)) }
    func write(_ relative: String, _ json: JSON) throws { try write(relative, json.encoded(sorted: false)) }
    func write(_ relative: String, _ bytes: [UInt8]) throws { try Data(bytes).write(to: URL(filePath: path(relative).string)) }
    func index(_ id: String, _ emails: JSON) throws { try write("\(id)/index.json", ["version": "1.0", "emails": emails]) }
    func link(_ relative: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path(relative).string, withDestinationPath: target)
    }
    func move(_ relative: String, _ to: String) throws { try FileManager.default.moveItem(atPath: path(relative).string, toPath: path(to).string) }
    func remove(_ relative: String) throws { try FileManager.default.removeItem(atPath: path(relative).string) }

    func exists(_ relative: String) -> Bool { FileManager.default.fileExists(atPath: path(relative).string) }
    func text(_ relative: String) -> String { String(decoding: bytes(relative), as: UTF8.self) }
    func bytes(_ relative: String) -> [UInt8] { (try? Data(contentsOf: URL(filePath: path(relative).string))).map(Array.init) ?? [] }
    func json(_ relative: String) throws -> JSON { try JSONParser.parse(bytes(relative)) }

    /// Every file and folder below, without the journals and the lock of a distribution.
    func names() -> [String] {
        (FileManager.default.enumerator(atPath: base.string)?.allObjects as? [String] ?? [])
            .filter { !$0.contains("archive-dispatch") && !$0.hasSuffix(".archive-registry.lock") }.sorted()
    }

    /// Takes the permissions away until the tree is gone, or until `unlock`.
    func lock(_ relative: String, _ mode: mode_t = 0) {
        var info = stat()
        stat(path(relative).string, &info)
        locked.append((path(relative).string, info.st_mode & 0o777))
        chmod(path(relative).string, mode)
    }
    func unlock() {
        for (path, mode) in locked.reversed() { chmod(path, mode) }
        locked = []
    }

    // MARK: Commands

    struct Answer {
        let status: Int32
        let output: JSON
        let error: String
    }

    func command(_ arguments: String...) throws -> Answer { try command(arguments) }
    func command(_ arguments: [String]) throws -> Answer { try answer(ArchiveCommands.registry(["--registry", registryFile.string] + arguments)) }
    func distribute(_ arguments: String...) throws -> Answer { try answer(ArchiveCommands.distribution(["--registry", registryFile.string] + arguments)) }

    private func answer(_ output: ArchiveCommands.Output) throws -> Answer {
        Answer(status: output.status, output: output.standardOutput.isEmpty ? .null : try JSONParser.parse(output.standardOutput),
               error: output.standardError.isEmpty ? "" : (try? JSONParser.parse(output.standardError))?["error"].string ?? String(decoding: output.standardError, as: UTF8.self))
    }

    func registry(deferring: Bool = false) throws -> Registry { try Registry(file: registryFile, deferringUnreadable: deferring) }

    func plan(of id: Text = "root", skipping: Bool = false, _ candidates: JSON) throws -> JSON {
        let registry = try registry(deferring: skipping)
        return try registry.plan(registry.snapshot(of: id, skippingUnreadable: skipping), candidates: candidates).json
    }
}

func candidate(_ message: Text, _ targets: Text...) -> JSON {
    ["message_id": .string(message), "matched_target_ids": .texts(targets)]
}
