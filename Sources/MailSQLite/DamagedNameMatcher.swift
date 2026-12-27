import Foundation

/// Compares attachment names of which Mail may have damaged one or both (#773).
///
/// White space is ignored. A damage mark (`?` or U+FFFD) stands for non-ASCII
/// characters only; every other character must be the same on both sides, in the same
/// order. The recorded UTF-8 names (#183, #518, #773) have one mark for one character.
/// Other charsets have no recorded count, so a run of marks may stand for a run of
/// another length.
///
/// The names and their number come from the sender, so one comparison takes a number of
/// steps that grows with the length of the two names and not with its product.
struct DamagedNameMatcher {

    /// A name without white space, cut at its ASCII characters. No mark can stand for
    /// one of those, so they must be equal, and each run between them is compared with
    /// the run in the same place of the other name.
    struct Name {
        fileprivate var ascii: [Int32] = []
        fileprivate var runs: [[Int32]] = [[]]
        fileprivate(set) var isDamaged = false
    }

    static let maxLength = 1024
    private static let mark: Int32 = 0

    /// Numbers for the non-ASCII characters seen so far: comparing two characters
    /// means normalizing them, comparing two numbers does not.
    private var codes: [Character: Int32] = [:]
    /// Comparisons made so far, for the tests of the bound above.
    private(set) var steps = 0

    /// nil when the name is longer than `maxLength`.
    mutating func name(_ text: String) -> Name? {
        var name = Name()
        var length = 0
        for character in text where !character.isWhitespace {
            length += 1
            guard length <= Self.maxLength else { return nil }
            if character == "?" || character == "\u{FFFD}" {
                name.runs[name.runs.count - 1].append(Self.mark)
                name.isDamaged = true
            } else if let ascii = character.asciiValue {
                name.ascii.append(Int32(ascii))
                name.runs.append([])
            } else {
                let code = codes[character] ?? Int32(codes.count + 1)
                codes[character] = code
                name.runs[name.runs.count - 1].append(code)
            }
        }
        return name
    }

    /// Whether the two can be one name: equal, or equal but for damage.
    mutating func fits(_ a: Name, _ b: Name) -> Bool {
        guard a.ascii.count == b.ascii.count,
              starts(a.ascii[...], with: b.ascii[...]) else { return false }
        for (x, y) in zip(a.runs, b.runs) where !runFits(x, y) { return false }
        return true
    }

    private mutating func runFits(_ a: [Int32], _ b: [Int32]) -> Bool {
        steps += 1
        // Every character stands for something and every mark does too.
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty }
        switch (a.firstIndex(of: Self.mark), b.firstIndex(of: Self.mark)) {
        case (nil, nil):
            return a.count == b.count && starts(a[...], with: b[...])
        case (_?, nil):
            return pattern(a, matches: b)
        case (nil, _?):
            return pattern(b, matches: a)
        case (let firstA?, let firstB?):
            // The marks of each side can stand for the middle of the other. What is left
            // is before the first mark and after the last one.
            let head = min(firstA, firstB)
            let tail = min(a.count - 1 - a.lastIndex(of: Self.mark)!, b.count - 1 - b.lastIndex(of: Self.mark)!)
            return starts(a[..<head], with: b[..<head]) && starts(a.suffix(tail), with: b.suffix(tail))
        }
    }

    /// `text` has no mark. Each run of marks in `pattern` stands for one or more of its
    /// characters, and the characters between two runs are taken at their first place.
    private mutating func pattern(_ pattern: [Int32], matches text: [Int32]) -> Bool {
        var literals = pattern.split(separator: Self.mark, omittingEmptySubsequences: false)
        let head = literals.removeFirst(), tail = literals.removeLast()
        guard text.count > head.count + tail.count,
              starts(text[...], with: head), starts(text.suffix(tail.count), with: tail) else { return false }
        var rest = text[head.count..<(text.count - tail.count)]
        for literal in literals where !literal.isEmpty {
            guard let end = endOfFirst(literal, in: rest.dropFirst()) else { return false }
            rest = rest[end...]
        }
        return !rest.isEmpty
    }

    private mutating func starts(_ text: ArraySlice<Int32>, with prefix: ArraySlice<Int32>) -> Bool {
        guard text.count >= prefix.count else { return false }
        for (x, y) in zip(text, prefix) where !same(x, y) { return false }
        return true
    }

    /// Knuth-Morris-Pratt: never goes back in `text`.
    private mutating func endOfFirst(_ literal: ArraySlice<Int32>, in text: ArraySlice<Int32>) -> Int? {
        let word = Array(literal)
        var fallback = [Int](repeating: 0, count: word.count)
        var length = 0
        for i in word.indices.dropFirst() {
            while length > 0, !same(word[i], word[length]) { length = fallback[length - 1] }
            if same(word[i], word[length]) { length += 1 }
            fallback[i] = length
        }
        length = 0
        for i in text.indices {
            while length > 0, !same(text[i], word[length]) { length = fallback[length - 1] }
            if same(text[i], word[length]) { length += 1 }
            if length == word.count { return i + 1 }
        }
        return nil
    }

    private mutating func same(_ x: Int32, _ y: Int32) -> Bool {
        steps += 1
        return x == y
    }
}
