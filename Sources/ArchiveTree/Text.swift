/// A string compared by its bytes. Swift compares strings by canonical equivalence, which makes one key of two
/// Message-IDs or file names that differ in how an accent is written.
struct Text: Hashable, Comparable, ExpressibleByStringLiteral, CustomStringConvertible {
    let string: String

    init(_ string: String) { self.string = string }
    init(stringLiteral string: String) { self.string = string }

    var description: String { string }
    var scalars: String.UnicodeScalarView { string.unicodeScalars }

    static func == (one: Text, other: Text) -> Bool { one.string.utf8.elementsEqual(other.string.utf8) }
    static func < (one: Text, other: Text) -> Bool { one.string.utf8.lexicographicallyPrecedes(other.string.utf8) }
    func hash(into hasher: inout Hasher) {
        for byte in string.utf8 { hasher.combine(byte) }
    }

    /// Not blank, and without control characters.
    var isLabel: Bool { !scalars.allSatisfy(\.properties.isWhitespace) && !scalars.contains { $0.value < 32 } }

    var isMessageID: Bool {
        scalars.count > 2 && scalars.first == "<" && scalars.last == ">"
            && !scalars.contains { $0.properties.isWhitespace || $0.value < 32 }
    }
}

/// Why a command stops. The text is shown to the user.
struct ArchiveError: Error, Equatable, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }

    static let stalePlan = ArchiveError("stale plan; re-plan before capture")
}
