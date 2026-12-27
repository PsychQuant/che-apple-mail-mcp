/// Splits a line into words as a POSIX shell does, without expanding anything. The rules are those of Python's shlex,
/// which this check used before (#900).
enum ShellWords {
    /// A quote without its end, or a backslash with nothing after it.
    struct Malformed: Error {}

    private enum State { case between, word, operators, quoted(Unicode.Scalar), escaped(in: Unicode.Scalar?) }

    /// - Parameter operators: whether a run of `();&|<>` is a word of its own.
    static func split(_ line: some Sequence<Unicode.Scalar>, operators: Bool) throws(Malformed) -> [Text] {
        var words: [Text] = [], word = Text(), wasQuoted = false, state = State.between
        func isOperator(_ scalar: Unicode.Scalar) -> Bool { operators && (scalar.isOperator || scalar.isArrow) }
        func end() {
            if !word.isEmpty || wasQuoted { words.append(word) }
            (word, wasQuoted, state) = ([], false, .between)
        }
        for scalar in line {
            switch state {
            case .quoted(let quote):
                if scalar == quote { state = .word }
                else if scalar == "\\", quote == "\"" { state = .escaped(in: quote) }
                else { word.append(scalar) }
            case .escaped(let quote):
                // Within quotes only the quote and the backslash can be escaped; before anything else it is itself.
                if let quote, scalar != "\\", scalar != quote { word.append("\\") }
                word.append(scalar)
                state = quote.map { .quoted($0) } ?? .word
            case .between, .word, .operators:
                if scalar == " " || scalar == "\t" || scalar == "\r" || scalar == "\n" { end(); continue }
                if case .operators = state, !isOperator(scalar) { end() }
                if case .word = state, isOperator(scalar) { end() }
                if isOperator(scalar) { word.append(scalar); state = .operators }
                else if scalar == "\\" { state = .escaped(in: nil) }
                else if scalar.isQuote { wasQuoted = true; state = .quoted(scalar) }
                else { word.append(scalar); state = .word }
            }
        }
        switch state {
        case .quoted, .escaped: throw Malformed()
        case .between, .word, .operators: end()
        }
        return words
    }

    /// The line up to a comment: a `#` outside quotes at the start of a word.
    static func withoutComment(_ line: Text) -> Text {
        var quote: Unicode.Scalar?, escaped = false
        for (index, scalar) in line.enumerated() {
            if escaped { escaped = false }
            else if scalar == "\\", quote != "'" { escaped = true }
            else if quote != nil { if scalar == quote { quote = nil } }
            else if scalar.isQuote { quote = scalar }
            else if scalar == "#", index == 0 || line[index - 1].isSpace { return Text(line[..<index]) }
        }
        return line
    }
}
