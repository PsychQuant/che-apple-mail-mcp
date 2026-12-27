/// The checks that every file which states the version names the release being made.
public enum VersionChecks {
    /// mcpb/manifest.json (#311): what is wrong with its `version`, or nil when it is exactly `version`. The value is
    /// compared here, byte for byte: a shell variable drops a NUL and command substitution drops a final newline (#303).
    public static func manifestProblem(_ manifest: JSON, releasing version: String) -> String? {
        mismatch("version", manifest.values("version"), version)
    }

    /// server.json, the MCP registry entry (#796): one line for every place that does not name `version`. The version
    /// is in the entry's own `version`, in each package's `version`, and in each package's download address: in the
    /// tag, and in the file name when that carries one.
    ///
    /// `fileSha256` is not checked: it is the hash of a signed file that does not exist before the release.
    public static func serverEntryProblems(_ entry: JSON, releasing version: String) -> [String] {
        guard case .object = entry else { return ["the top level is not an object"] }
        let lists = entry.values("packages")
        guard lists.count < 2 else { return ["packages is written \(lists.count) times"] }
        guard case .array(let packages)? = lists.first, !packages.isEmpty else { return ["packages is missing or empty"] }
        var problems = [mismatch("version", entry.values("version"), version)]
        for (number, package) in packages.enumerated() {
            let place = "packages[\(number)]"
            guard case .object = package else { return ["\(place) is not an object"] }
            problems.append(mismatch("\(place).version", package.values("version"), version))
            let addresses = package.values("identifier")
            guard addresses.count < 2 else {
                problems.append("\(place).identifier is written \(addresses.count) times")
                continue
            }
            guard case .string(let address)? = addresses.first, let release = releasePath(address) else {
                problems.append("\(place).identifier holds no release tag, releasing \(quoted(version))")
                continue
            }
            problems.append(mismatch("the release tag in \(place).identifier", [.string(release.tag)], version))
            for named in release.file.matches(of: versionInFileName) {
                problems.append(mismatch("the file name in \(place).identifier", [.string(String(named.output))], version))
            }
        }
        return problems.compactMap { $0 }
    }

    private static func mismatch(_ place: String, _ found: [JSON], _ version: String) -> String? {
        guard found.count < 2 else { return "\(place) is written \(found.count) times" }
        if case .string(let text)? = found.first {
            return sameBytes(text, version) ? nil : "\(place) is \(quoted(text)), releasing \(quoted(version))"
        }
        return "\(place) is \(found.isEmpty ? "missing" : "not a string"), releasing \(quoted(version))"
    }

    private static var versionInFileName: Regex<Substring> {
        /[0-9]+(?:\.[0-9]+){2}(?:-(?:alpha|beta|rc)(?:[.-]?[0-9]+)*)?/.matchingSemantics(.unicodeScalar)
    }

    /// The tag without its `v`, and the file name, of `https://HOST/OWNER/REPO/releases/download/vVERSION/FILE`. Only
    /// the path counts: a client never sends the fragment, and a query does not say where the file is.
    static func releasePath(_ address: String) -> (tag: String, file: String)? {
        let scheme = "https://"
        guard address.hasPrefix(scheme) else { return nil }
        // Scalars, not Characters: a combining mark would hide the `?`, `#` or `/` before it.
        let rest = address.unicodeScalars.dropFirst(scheme.unicodeScalars.count).prefix { $0 != "?" && $0 != "#" }
        guard !rest.contains(where: { $0.properties.isWhitespace || $0.properties.generalCategory == .control }) else { return nil }
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        guard parts.count == 7, parts[3] == "releases", parts[4] == "download", parts[5].hasPrefix("v"),
              parts[0].wholeMatch(of: /[A-Za-z0-9.\-]+(?::[0-9]+)?/.matchingSemantics(.unicodeScalar)) != nil,
              [1, 2, 6].allSatisfy({ !parts[$0].isEmpty }) else { return nil }
        return (String(parts[5].dropFirst()), parts[6])
    }

    /// In single quotes, with every character that a terminal would hide or act on escaped.
    static func quoted(_ text: String) -> String {
        "'" + text.unicodeScalars.map { scalar in
            switch scalar {
            case "\n": "\\n"
            case "\r": "\\r"
            case "\t": "\\t"
            case "\\", "'": "\\\(scalar)"
            case " "..."~": String(scalar)
            default: "\\u{\(String(scalar.value, radix: 16))}"
            }
        }.joined() + "'"
    }
}
