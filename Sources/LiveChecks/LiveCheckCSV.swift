import Foundation

/// RFC 4180 reading of a live-check record (#816). Each row keeps the physical line it starts on, so a
/// problem can name the line in the file even after a quoted line break. A line break inside a quoted
/// cell is LF, CRLF or a bare CR, each counted as one line.
public enum LiveCheckCSV {

    /// A quoting problem: the row index (0 is the header), the column number (from 1) and its text.
    public struct QuotingProblem: Equatable, Sendable {
        public let row: Int
        public let column: Int
        public let text: String
    }

    public struct Result: Sendable {
        public let rows: [[String]]
        public let problems: [QuotingProblem]
        /// The physical line each row starts on, counting from 1.
        public let starts: [Int]
    }

    public static func split(_ text: String) -> Result {
        let scalars = Array(text.unicodeScalars)
        var rows: [[String]] = []
        var starts: [Int] = [1]
        var problems: [QuotingProblem] = []
        var row: [String] = []
        var cell = String.UnicodeScalarView()
        var i = 0, line = 1
        let n = scalars.count
        var quoted = false   // inside a cell that started with a quote
        var closed = false   // after the closing quote of such a cell
        var started = false  // the current cell has a character or an opening quote
        func next(_ at: Int) -> Unicode.Scalar? { at + 1 < n ? scalars[at + 1] : nil }
        while i < n {
            let ch = scalars[i]
            if quoted {
                if ch == "\"" {
                    if next(i) == "\"" {
                        cell.append("\"")
                        i += 2
                        continue
                    }
                    quoted = false; closed = true
                } else {
                    if ch == "\n" || (ch == "\r" && next(i) != "\n") { line += 1 }
                    cell.append(ch)
                }
                i += 1
                continue
            }
            if ch == "," {
                row.append(String(cell)); cell = String.UnicodeScalarView(); closed = false; started = false
            } else if ch == "\r" || ch == "\n" {
                if ch == "\r" && next(i) == "\n" { i += 1 }
                row.append(String(cell)); rows.append(row)
                row = []; cell = String.UnicodeScalarView(); closed = false; started = false
                line += 1
                starts.append(line)
            } else if ch == "\"" {
                if !started {
                    quoted = true; started = true
                } else {
                    problems.append(QuotingProblem(row: rows.count, column: row.count + 1,
                                                   text: "a quote in a cell that is not enclosed in quotes"))
                    cell.append(ch)
                }
            } else {
                if closed {
                    problems.append(QuotingProblem(row: rows.count, column: row.count + 1,
                                                   text: "text after the closing quote"))
                    closed = false
                }
                cell.append(ch)
                started = true
            }
            i += 1
        }
        if quoted {
            problems.append(QuotingProblem(row: rows.count, column: row.count + 1, text: "a quoted cell is not closed"))
        }
        if !cell.isEmpty || !row.isEmpty || started {
            row.append(String(cell)); rows.append(row)
        }
        return Result(rows: rows, problems: problems, starts: Array(starts.prefix(rows.count)))
    }

    /// One cell written for a record: quoted when it holds a comma, a quote or a line break.
    public static func quote(_ cell: String) -> String {
        guard cell.unicodeScalars.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
            return cell
        }
        return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// A string compared and hashed by its Unicode scalars, not by canonical equivalence: `café` written with
/// U+00E9 and with `e` + U+0301 are two keys, as they are in the reference checker (#816 verify r1).
public struct ExactKey: Hashable, Sendable, Comparable {
    public let string: String
    private let scalars: [UInt32]

    public init(_ string: String) {
        self.string = string
        self.scalars = string.unicodeScalars.map(\.value)
    }

    public static func == (a: ExactKey, b: ExactKey) -> Bool { a.scalars == b.scalars }
    public func hash(into hasher: inout Hasher) { hasher.combine(scalars) }
    public static func < (a: ExactKey, b: ExactKey) -> Bool { a.scalars.lexicographicallyPrecedes(b.scalars) }
}

/// A row as ordered (column, cell) pairs with unique column names (compared by scalars). Setting a name that is
/// already there keeps its position; a new name goes to the end.
public struct LiveCheckRow: Sendable, Equatable {
    public private(set) var names: [String] = []
    private var cells: [ExactKey: String] = [:]

    public init(pairs: [(String, String)] = []) {
        for (name, cell) in pairs { self[name] = cell }
    }

    public subscript(name: String) -> String? {
        get { cells[ExactKey(name)] }
        set {
            let key = ExactKey(name)
            if let newValue {
                if cells[key] == nil { names.append(name) }
                cells[key] = newValue
            } else if cells.removeValue(forKey: key) != nil {
                names.removeAll { ExactKey($0) == key }
            }
        }
    }

    /// The cell under `name`, or an empty string when the row has no such column.
    public func value(_ name: String) -> String { cells[ExactKey(name)] ?? "" }

    public func has(_ name: String) -> Bool { cells[ExactKey(name)] != nil }

    public var pairs: [(name: String, cell: String)] { names.map { ($0, cells[ExactKey($0)]!) } }

    public static func == (a: LiveCheckRow, b: LiveCheckRow) -> Bool {
        a.pairs.map { ExactKey($0.name) } == b.pairs.map { ExactKey($0.name) }
            && a.pairs.map { ExactKey($0.cell) } == b.pairs.map { ExactKey($0.cell) }
    }
}
