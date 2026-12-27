import ReleaseTools

/// What a `.claude-plugin/marketplace.json` says about its plugins. Only what decides membership is read; an entry of
/// another shape is counted as unreadable, never as absent.
struct Marketplace {
    let repository: String
    let name: String
    /// How often each name is listed. By bytes: a String equals its other Unicode spellings, as the Kelvin sign for K.
    private let entries: [[UInt8]: Int]
    private let hasUnreadableEntries: Bool

    init(_ manifest: [UInt8], of repository: String) throws(Refusal) {
        guard manifest.count <= Readme.maxBytes else { throw .invalid("\(repository): manifest exceeds 1 MiB") }
        guard let json = try? JSON(parsing: manifest) else { throw .invalid("\(repository): malformed marketplace JSON") }
        guard let name = Self.name(json), Readme.isName(name.unicodeScalars) else {
            throw .uncertain("\(repository): unsupported marketplace name/schema")
        }
        let collections = json.values("plugins")
        guard collections.count == 1, case .array(let plugins) = collections[0] else {
            throw .uncertain("\(repository): unsupported plugins collection")
        }
        self.repository = repository
        self.name = name
        let names = plugins.compactMap(Self.name)
        entries = names.reduce(into: [:]) { $0[Array($1.utf8), default: 0] += 1 }
        hasUnreadableEntries = names.count < plugins.count
    }

    private static func name(_ json: JSON) -> String? {
        let names = json.values("name")
        guard names.count == 1, case .string(let name) = names[0], !name.isEmpty else { return nil }
        return name
    }

    func confirm(_ plugin: String, line: Int) throws(Refusal) {
        switch entries[Array(plugin.utf8), default: 0] {
        case 1: return
        case 0 where hasUnreadableEntries:
            throw .uncertain("\(repository): target \(plugin) not confirmed; some entry names are unreadable")
        case 0:
            throw .invalid("README:\(line): plugin \(plugin) missing from \(name) (\(repository)); update README target or restore the entry")
        default: throw .invalid("README:\(line): ambiguous duplicate target plugin \(plugin) in \(repository)")
        }
    }
}

public enum InstallCheck {
    /// Every documented plugin with the repository that lists it, in the order of the README.
    /// - Parameter manifest: the marketplace manifest of a repository.
    public static func resolve(readme: String, manifest: (String) throws(Refusal) -> [UInt8]) throws(Refusal) -> [String] {
        var marketplaces: [Marketplace] = [], resolved: [String] = []
        for instruction in try Readme(readme).instructions {
            let target = instruction.target, place = "README:\(instruction.line)"
            switch instruction.kind {
            case .add:
                if marketplaces.contains(where: { $0.repository.lowercased() == target.lowercased() }) { continue }
                let marketplace = try Marketplace(try manifest(target), of: target)
                guard !marketplaces.contains(where: { $0.name == marketplace.name }) else {
                    throw .invalid("\(place): ambiguous marketplace name \(marketplace.name) from multiple sources")
                }
                marketplaces.append(marketplace)
            case .install:
                let parts = target.split(separator: "@").map(String.init)
                guard let marketplace = marketplaces.first(where: { $0.name == parts[1] }) else {
                    throw .invalid("\(place): marketplace \(parts[1]) not added under that name before install")
                }
                try marketplace.confirm(parts[0], line: instruction.line)
                resolved.append("\(target) via \(marketplace.repository)")
            }
        }
        return resolved
    }

    public static func repository(_ source: String) throws(Refusal) -> String { try Readme.repository(source) }
}
