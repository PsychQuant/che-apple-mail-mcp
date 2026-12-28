/// Equal byte for byte. `==` on String also takes canonically equivalent text as equal.
public func sameBytes(_ one: String, _ other: String) -> Bool {
    one.utf8.elementsEqual(other.utf8)
}

/// What counts as a version when a release is made (#303, #900): ASCII digits, and components the server's own
/// `SemVer()` can hold.
public enum ReleaseVersion {
    /// `MAJOR.MINOR.PATCH`, each of 1 to 19 ASCII digits. The changelog uses it; a leading zero passes.
    public static func isPlain(_ text: String) -> Bool {
        components(text) != nil
    }

    /// A release tag: `v` and a plain version whose components fit in Int64. 19 digits can exceed it.
    public static func isTag(_ text: String) -> Bool {
        text.utf8.first == UInt8(ascii: "v")
            && (components(String(decoding: text.utf8.dropFirst(), as: UTF8.self))?.allSatisfy { Int64($0) != nil } ?? false)
    }

    /// The form a binary and the bundle manifest state: like a tag without its `v`, and without leading zeros.
    public static func isCanonical(_ text: String) -> Bool {
        components(text)?.allSatisfy { Int64($0) != nil && ($0 == "0" || $0.first != "0") } ?? false
    }

    private static func components(_ text: String) -> [String]? {
        let parts = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ (1...19).contains($0.count) && $0.allSatisfy { (0x30...0x39).contains($0) } })
        else { return nil }
        return parts.map { String(decoding: $0, as: UTF8.self) }
    }
}
