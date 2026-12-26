import Foundation

/// The lists a project gives the checker: its subject columns, its build component, the operating systems
/// it runs on, its tiers and its access paths (#816; shared format `live-check-record`, claude-code-logos f24cb45).
public struct LiveCheckProject: Sendable {
    public var subjectColumns: [String]
    public var buildComponent: String
    public var osNames: [String]
    public var tiers: [String]
    public var paths: [String]

    public init(subjectColumns: [String], buildComponent: String, osNames: [String], tiers: [String], paths: [String]) {
        self.subjectColumns = subjectColumns
        self.buildComponent = buildComponent
        self.osNames = osNames
        self.tiers = tiers
        self.paths = paths
    }
}

/// The shared live-check format, ported from the reference checker of the capability `live-check-record`
/// (PsychQuantAgent/claude-code-logos, `plugins/live-checks/tests/test_live_checks.py` at f24cb45). Problems
/// name lines and columns, never the value of a cell.
public enum LiveCheckFormat {

    public static let sharedColumns = ["when", "duration_s", "environment", "result", "evidence",
                                       "issue", "input_scale", "difficulty", "paths", "steps"]
    public static let results = ["passed", "failed", "unknown", "not run"]
    public static let defaultTiers = ["single", "several", "across"]
    /// Cells a `not run` row leaves empty.
    public static let notRunEmpty = ["duration_s", "environment", "evidence", "input_scale", "difficulty", "paths", "steps"]
    /// Cells a passed or failed row fills.
    public static let runFilled = ["environment", "evidence", "input_scale", "difficulty", "paths", "steps"]

    static let notOnlyRow = "a not run row is not the only row of its subject"
    static let tie = "two rows of one subject at the same instant"

    // Every pattern uses [0-9], never \d, so only ASCII digits match.
    private static let whenPattern = regex(
        "([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\\.([0-9]{1,6}))?([+-])([01][0-9]|2[0-3]):([0-5][0-9])")
    private static let durationPattern = regex("[0-9]+(\\.[0-9]+)?")
    private static let envToken = "[\\x{21}-\\x{27}\\x{2a}-\\x{3a}\\x{3c}-\\x{7e}]+"
    private static let envItemPattern = regex("\(envToken) \(envToken)( \\(([0-9A-Fa-f]{7,40}|unknown)\\))?")
    private static let commitSuffix = regex(" \\(([0-9A-Fa-f]{7,40}|unknown)\\)\\z", anchored: false)
    private static let port = "(6553[0-5]|655[0-2][0-9]|65[0-4][0-9]{2}|6[0-4][0-9]{3}|[1-5][0-9]{4}|[1-9][0-9]{0,3})"
    private static let label = "[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?"
    private static let evidencePattern = regex(
        "https://\(label)(\\.\(label))+(:\(port))?([/?#][^\\s\\x{00}-\\x{1f}\\x{7f}-\\x{9f}]*)?")
    private static let issuePattern = regex("(#[1-9][0-9]*|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[1-9][0-9]*)")
    // Python's `\\s` (str.isspace) also covers U+001C to U+001F, which ICU's `\\s` does not (#816 verify r1).
    private static let scaleItemPattern = regex("[0-9]+ [^\\s;\\x{1c}-\\x{1f}]+( [^\\s;\\x{1c}-\\x{1f}]+)*")
    private static let stepsPattern = regex("[1-9][0-9]*")

    // MARK: - Header

    public static func headerProblems(_ header: [String], subjectColumns: [String]) -> [String] {
        var problems: [String] = []
        let names = header.map(ExactKey.init)
        for name in sharedColumns + subjectColumns where !names.contains(ExactKey(name)) {
            problems.append("\(name) is missing")
        }
        var seen = Set<ExactKey>()
        for (index, name) in header.enumerated() {
            let column = index + 1
            if name.isEmpty {
                problems.append("the header name in column \(column) is empty")
            } else if seen.contains(ExactKey(name)) {
                problems.append("the header name in column \(column) appears twice")
            }
            seen.insert(ExactKey(name))
            if hasSurroundingWhitespace(name) {
                problems.append("the header name in column \(column) has surrounding whitespace")
            }
            if name.contains("@") {
                problems.append("the header name in column \(column) contains @")
            }
            if holdsControl(name) {
                problems.append("the header name in column \(column) holds a line break or control character")
            }
        }
        return problems
    }

    /// Column numbers of header names that have a problem of their own.
    static func headerBadColumns(_ header: [String]) -> Set<Int> {
        var bad = Set<Int>()
        for (index, name) in header.enumerated() {
            if name.isEmpty || count(name, in: header) > 1 || hasSurroundingWhitespace(name)
                || name.contains("@") || holdsControl(name) {
                bad.insert(index + 1)
            }
        }
        return bad
    }

    // MARK: - Cells

    static func items(_ cell: String) -> [String] { cell.components(separatedBy: "; ") }

    /// The instant of a `when` cell, in microseconds since 1970-01-01T00:00:00Z, or nil when the cell is not
    /// a valid moment in the shared format.
    public static func instant(_ cell: String) -> Int64? {
        guard let groups = wholeMatch(whenPattern, cell), !cell.hasSuffix("-00:00") else { return nil }
        guard let year = Int64(groups[0]), let month = Int64(groups[1]), let day = Int64(groups[2]),
              let hour = Int64(groups[3]), let minute = Int64(groups[4]), let second = Int64(groups[5]),
              let offH = Int64(groups[8]), let offM = Int64(groups[9]) else { return nil }
        guard (1...12).contains(month), day >= 1, day <= daysIn(month: month, year: year),
              hour < 24, minute < 60, second < 60, year >= 1 else { return nil }
        let fraction = groups[6].isEmpty ? "0" : groups[6].padding(toLength: 6, withPad: "0", startingAt: 0)
        guard let micro = Int64(fraction) else { return nil }
        let sign: Int64 = groups[7] == "-" ? -1 : 1
        let days = daysFromCivil(year: year, month: month, day: day)
        let local = days * 86_400 + hour * 3_600 + minute * 60 + second
        let utc = local - sign * (offH * 3_600 + offM * 60)
        return utc * 1_000_000 + micro
    }

    static func environmentOK(_ cell: String, project: LiveCheckProject) -> Bool {
        let parts = items(cell)
        guard parts.count >= 2, parts.allSatisfy({ wholeMatch(envItemPattern, $0) != nil }) else { return false }
        func name(_ item: String) -> String { String(item.split(separator: " ", maxSplits: 1)[0]) }
        func carriesCommit(_ item: String) -> Bool { firstMatch(commitSuffix, item) }
        var builds = parts.enumerated().filter { name($0.element) == project.buildComponent }
        if project.osNames.contains(project.buildComponent) {
            // The build's name is also an operating-system name: the build is the item that carries the commit.
            builds = builds.filter { carriesCommit($0.element) }
        }
        let buildIndices = Set(builds.map(\.offset))
        let others = parts.enumerated().filter { !buildIndices.contains($0.offset) }.map(\.element)
        // The operating-system item and the build item are two different items.
        guard others.contains(where: { project.osNames.contains(name($0)) }) else { return false }
        return builds.count == 1 && carriesCommit(builds[0].element) && !others.contains(where: carriesCommit)
    }

    static func formatOK(_ column: String, _ cell: String, project: LiveCheckProject) -> Bool {
        switch column {
        case "when": return instant(cell) != nil
        case "duration_s": return wholeMatch(durationPattern, cell) != nil
        case "environment": return environmentOK(cell, project: project)
        case "result": return results.contains(cell)
        case "evidence": return wholeMatch(evidencePattern, cell) != nil
        case "issue": return wholeMatch(issuePattern, cell) != nil
        case "input_scale": return items(cell).allSatisfy { wholeMatch(scaleItemPattern, $0) != nil }
        case "difficulty": return project.tiers.contains { ExactKey($0) == ExactKey(cell) }
        case "paths": return items(cell).allSatisfy { item in project.paths.contains { ExactKey($0) == ExactKey(item) } && !item.contains(";") }
        case "steps": return wholeMatch(stepsPattern, cell) != nil
        default: return false
        }
    }

    // MARK: - Rows

    /// Problems of one row as (column, rest of the text) pairs. `present` names the shared columns whose
    /// cells are in the row; a shared column outside it is not judged. nil means every column is present.
    static func rowProblemPairs(_ row: LiveCheckRow, project: LiveCheckProject, present: Set<String>? = nil,
                                evidenceLike: Set<String> = []) -> [(String, String)] {
        func there(_ column: String) -> Bool { present.map { $0.contains(column) } ?? true }
        var problems: [(String, String)] = []
        for (column, cell) in row.pairs {
            if hasSurroundingWhitespace(cell) { problems.append((column, ": leading or trailing whitespace")) }
            if column != "evidence" && !evidenceLike.contains(column) && cell.contains("@") {
                problems.append((column, " contains @"))
            }
        }
        let result = row.value("result")
        if there("result") && !results.contains(result) { problems.append(("result", "")) }
        if there("when") && !formatOK("when", row.value("when"), project: project) { problems.append(("when", "")) }
        let issue = row.value("issue")
        if there("issue") && there("result") && result != "passed" && issue.isEmpty {
            problems.append(("issue", ""))
        } else if !issue.isEmpty && !formatOK("issue", issue, project: project) {
            problems.append(("issue", ""))
        }
        if result == "not run" {
            for column in notRunEmpty where !row.value(column).isEmpty {
                problems.append((column, " is filled in a not run row"))
            }
            return problems
        }
        let duration = row.value("duration_s")
        if !duration.isEmpty && !formatOK("duration_s", duration, project: project) { problems.append(("duration_s", "")) }
        for column in runFilled {
            let cell = row.value(column)
            if cell.isEmpty {
                if result != "unknown" && there(column) && there("result") { problems.append((column, "")) }
            } else if !formatOK(column, cell, project: project) {
                problems.append((column, ""))
            }
        }
        return problems
    }

    public static func rowProblems(_ row: LiveCheckRow, project: LiveCheckProject) -> [String] {
        rowProblemPairs(row, project: project).map { $0.0 + $0.1 }
    }

    // MARK: - Subjects

    /// The latest row of each subject, by instant, and the per-subject problems. Problems name the lines of
    /// the rows (by default 2, 3, … in order), never the subject's values.
    /// `latest` is in the order of each subject's first row; subjects compare by Unicode scalars.
    public static func subjectProblems(_ rows: [LiveCheckRow], keys: [String], lines: [Int]? = nil)
        -> (latest: [(subject: [String], row: LiveCheckRow)], problems: [String]) {
        let lines = lines ?? Array(2..<(2 + rows.count))
        var order: [[ExactKey]] = []
        var bySubject: [[ExactKey]: [(Int, LiveCheckRow)]] = [:]
        for (line, row) in zip(lines, rows) {
            let subject = keys.map { ExactKey(row.value($0)) }
            if bySubject[subject] == nil { order.append(subject) }
            bySubject[subject, default: []].append((line, row))
        }
        var latest: [(subject: [String], row: LiveCheckRow)] = []
        var problems: [String] = []
        for subject in order {
            let group = bySubject[subject]!
            if group.count > 1 && group.contains(where: { $0.1.value("result") == "not run" }) {
                problems.append("\(notOnlyRow): lines \(group.map { String($0.0) }.joined(separator: ", "))")
            }
            let timed = group.compactMap { entry in instant(entry.1.value("when")).map { ($0, entry.0, entry.1) } }
            var momentOrder: [Int64] = []
            var byMoment: [Int64: [Int]] = [:]
            for (moment, line, _) in timed {
                if byMoment[moment] == nil { momentOrder.append(moment) }
                byMoment[moment, default: []].append(line)
            }
            for moment in momentOrder where byMoment[moment]!.count > 1 {
                problems.append("\(tie): lines \(byMoment[moment]!.map(String.init).joined(separator: ", "))")
            }
            var best: (Int64, LiveCheckRow)?
            for (moment, _, row) in timed where best == nil || moment > best!.0 { best = (moment, row) }
            if let best { latest.append((subject.map(\.string), best.1)) }
        }
        return (latest, problems)
    }

    // MARK: - Record

    private static func named(line: Int, column: Int, name: String, rest: String, namesOK: Bool) -> String {
        if namesOK && !name.hasPrefix("\u{0}") { return "line \(line): \(name)\(rest)" }
        if rest.isEmpty || rest.hasPrefix(" is filled") { return "line \(line): column \(column): \(name)\(rest)" }
        return "line \(line): column \(column)\(rest)"
    }

    /// `trustHeader` false names every column by number even when the shared header checks pass (a project whose
    /// own header rules fail, #816 verify r2).
    public static func recordProblems(_ text: String, project: LiveCheckProject, trustHeader: Bool = true) -> [String] {
        let keys = project.subjectColumns
        let pathList = project.paths.contains { $0.contains(";") } ? ["the path list names a path holding ;"] : []
        if text.unicodeScalars.first == "\u{feff}" { return ["the file starts with a byte order mark"] + pathList }
        let split = LiveCheckCSV.split(text)
        guard let header = split.rows.first else { return ["the file has no header row"] + pathList }
        let body = Array(split.rows.dropFirst())
        let starts = split.starts
        let quoting = split.problems
        let head = headerProblems(header, subjectColumns: keys)
        // A header name names cells only when the whole header row is free of problems, quoting included.
        let namesOK = trustHeader && head.isEmpty && !quoting.contains { $0.row == 0 }
        func nameOf(_ column: Int) -> String {
            namesOK && column <= header.count ? header[column - 1] : "column \(column)"
        }
        func whereOf(_ row: Int, _ column: Int) -> String {
            row == 0 ? "the header name in column \(column)" : "line \(starts[row]): \(nameOf(column))"
        }
        var problems = quoting.map { "\(whereOf($0.row, $0.column)): \($0.text)" } + head + pathList
        let headerQuoting = Set(quoting.filter { $0.row == 0 }.map(\.column))
        let badColumns = headerQuoting.union(headerBadColumns(header))
        var repeated: [(column: Int, name: String)] = []
        for (index, name) in header.enumerated()
        where sharedColumns.contains(name) && count(name, in: header) > 1
            && !headerQuoting.contains(index + 1) && headerBadColumns([name]).isEmpty {
            repeated.append((index + 1, name))
        }
        var records: [LiveCheckRow] = []
        var recordLines: [Int] = []
        for (number, cells) in zip(starts.dropFirst(), body) {
            if namesOK && cells.count == header.count {
                let row = LiveCheckRow(pairs: Array(zip(header, cells)))
                records.append(row)
                recordLines.append(number)
                problems += rowProblems(row, project: project).map { "line \(number): \($0)" }
                continue
            }
            if cells.count != header.count {
                problems.append("line \(number): \(cells.count) cells, header has \(header.count)")
            }
            // Place every cell that has a header column; a cell beyond the header gets a column number of its own.
            var byName = LiveCheckRow()
            var numberOf: [ExactKey: Int] = [:]
            for (index, cell) in cells.enumerated() {
                let column = index + 1
                var name = column <= header.count && namesOK ? header[index] : "\u{0}\(column)"
                if column <= header.count && !namesOK && !badColumns.contains(column) {
                    let trusted = header[index]
                    if (sharedColumns + keys).contains(where: { ExactKey($0) == ExactKey(trusted) })
                        && numberOf[ExactKey(trusted)] == nil && count(trusted, in: header) == 1 {
                        name = trusted
                    }
                }
                if numberOf[ExactKey(name)] != nil { name = "\u{0}\(column)" }
                byName[name] = cell
                numberOf[ExactKey(name)] = column
            }
            // Every copy of a repeated result or when holding the same value gives the row that value.
            var agreed = Set<Int>()   // the copies whose value the row took, except the copy that carries it
            for shared in ["result", "when"] {
                let copies = repeated.filter { $0.name == shared }.map(\.column)
                // No value is inferred when any column whose header decodes to this name has a problem of its own
                // beyond the repeat (a quoting problem included): the header errors refuse the record (#816).
                let named = header.indices.filter { ExactKey(header[$0]) == ExactKey(shared) }.map { $0 + 1 }
                let malformed = named.contains { headerQuoting.contains($0) || !headerBadColumns([header[$0 - 1]]).isEmpty }
                if !malformed && !byName.has(shared) && !copies.isEmpty && copies.allSatisfy({ $0 <= cells.count })
                    && Set(copies.map { ExactKey(cells[$0 - 1]) }).count == 1 {
                    for c in copies {
                        byName["\u{0}\(c)"] = nil
                        numberOf[ExactKey("\u{0}\(c)")] = nil
                    }
                    byName[shared] = cells[copies[0] - 1]
                    numberOf[ExactKey(shared)] = copies[0]
                    agreed.insert(copies[0])   // the other copies keep their own checks (#816 verify r1)
                }
            }
            // When the row's result cannot be placed but repeated `result` copies exist, `issue` is required when no copy
            // is `passed` and the run cells when no copy is `not run` or `unknown`, each on its own (#816 verify r3, r4).
            // A misquoted copy counts here too, so it can keep a cell from being required; misquoted copies alone
            // require nothing (#838).
            let resultCopies = repeated.contains { $0.name == "result" && $0.column <= cells.count }
                ? zip(header, cells).filter { ExactKey($0.0) == ExactKey("result") }.map(\.1) : []
            let known = byName.has("result")
            let result = byName.value("result")
            let issueRequired = known ? result != "passed"
                : (!resultCopies.isEmpty && resultCopies.allSatisfy { $0 != "passed" })
            let runRequired = known ? (result != "not run" && result != "unknown")
                : (!resultCopies.isEmpty && resultCopies.allSatisfy { $0 != "not run" && $0 != "unknown" })
            let present = Set(byName.names.filter { sharedColumns.contains($0) })
            let evidenceLike = Set(repeated.filter { $0.name == "evidence" }.map { "\u{0}\($0.column)" })
            for (column, rest) in rowProblemPairs(byName, project: project, present: present, evidenceLike: evidenceLike) {
                if let at = numberOf[ExactKey(column)] {
                    problems.append(named(line: number, column: at, name: column, rest: rest, namesOK: namesOK))
                }
            }
            if !known {
                // rowProblemPairs judged the empty cells under a known result only.
                for name in ["issue"] + runFilled where byName.has(name) && byName.value(name).isEmpty {
                    if let at = numberOf[ExactKey(name)], name == "issue" ? issueRequired : runRequired {
                        problems.append(named(line: number, column: at, name: name, rest: "", namesOK: namesOK))
                    }
                }
            }
            let placed = Set(numberOf.values)   // the columns whose cell the row checks above
            for (column, name) in repeated {
                if agreed.contains(column) || column > cells.count { continue }
                let cell = cells[column - 1]
                if !placed.contains(column) {
                    // A copy whose value the row took from another copy: its own whitespace and `@` (#816 verify r2).
                    if hasSurroundingWhitespace(cell) { problems.append("line \(number): column \(column): leading or trailing whitespace") }
                    if name != "evidence" && cell.contains("@") { problems.append("line \(number): column \(column) contains @") }
                }
                if cell.isEmpty {
                    // Every row fills `when` and `result`; `issue` unless the result is `passed`; the run cells unless
                    // the result is `not run` or `unknown` (an invalid result is checked as a run) (#816 verify r1, r2).
                    if name == "when" || name == "result" || (runFilled.contains(name) && runRequired)
                        || (name == "issue" && issueRequired) {
                        problems.append("line \(number): column \(column): \(name)")
                    }
                    continue
                }
                if result == "not run" && notRunEmpty.contains(name) {
                    problems.append("line \(number): column \(column): \(name) is filled in a not run row")
                }
                // The format too, also for a copy filled in a not run row (#816 verify r3).
                if !formatOK(name, cell, project: project) {
                    problems.append("line \(number): column \(column): \(name)")
                }
            }
            // A row whose subject is known enters the subject checks with whatever of when and result it has.
            if keys.allSatisfy({ byName.has($0) }) {
                records.append(LiveCheckRow(pairs: (keys + ["when", "result"]).map { ($0, byName.value($0)) }))
                recordLines.append(number)
            }
        }
        problems += subjectProblems(records, keys: keys, lines: recordLines).problems
        return problems
    }

    // MARK: - Helpers

    /// How many names in `list` equal `name`, compared by Unicode scalars.
    static func count(_ name: String, in list: [String]) -> Int {
        let key = ExactKey(name)
        return list.filter { ExactKey($0) == key }.count
    }

    /// Python's `str.strip()` whitespace: Unicode White_Space plus the separators U+001C to U+001F.
    static func isStripped(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || (0x1C...0x1F).contains(scalar.value)
    }

    static func hasSurroundingWhitespace(_ s: String) -> Bool {
        guard let first = s.unicodeScalars.first, let last = s.unicodeScalars.last else { return false }
        return isStripped(first) || isStripped(last)
    }

    /// A character of the Unicode categories Cc, Zl or Zp.
    static func holdsControl(_ s: String) -> Bool {
        s.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: return true
            default: return false
            }
        }
    }

    static func regex(_ pattern: String, anchored: Bool = true) -> NSRegularExpression {
        // swiftlint:disable:next force_try — the patterns are constants of this file
        try! NSRegularExpression(pattern: anchored ? "\\A(?:\(pattern))\\z" : pattern)
    }

    /// The capture groups of a whole match (empty strings for groups that did not take part), or nil.
    static func wholeMatch(_ re: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<max(m.numberOfRanges, 1)).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }

    static func firstMatch(_ re: NSRegularExpression, _ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    static func daysIn(month: Int64, year: Int64) -> Int64 {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's days_from_civil).
    static func daysFromCivil(year: Int64, month: Int64, day: Int64) -> Int64 {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
