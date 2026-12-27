/// Finds the lines that hold an installation command. It looks for more than the forms that `Readme` accepts, so that a
/// command in another form is refused and never passes unread.
enum InstallCommands {
    /// How many words after an option may be its value.
    private static let optionValues = 8

    // MARK: In a fence

    /// Whether a line of shell holds an installation command, also inside a quoted argument (`sh -c "claude plugin …"`).
    static func inShell(_ line: Text, depth: Int = 0) throws(Refusal) -> Bool {
        let text = ShellWords.withoutComment(line)
        let hasDollarQuote = opensDollarQuote(text)
        if hasDollarQuote, namesACommand(text) { throw .invalid("Dollar-quoted installation-looking commands are unsupported") }
        guard let words = try? ShellWords.split(text, operators: true) else { return try inBrokenShell(text) }
        if depth < 6 {
            for word in words where word != text && word.contains(where: { " \t\n\"'(".unicodeScalars.contains($0) }) {
                if try inShell(word, depth: depth + 1) { return true }
            }
        } else if words.contains(where: { $0 != text && ($0.holds("claude") || $0.holds("/plugin")) }) {
            throw .invalid("nested installation command exceeds inspection depth")
        }
        // Quotes can split a keyword (plu"gin") or hold all of it, so the words are compared after the split.
        let plain = words.map { Text($0.trimming("`").drop { $0 == "$" }) }
        guard plain.contains(where: isCommandLineTool) else { return false }   // prose, as "the plugin install step"
        if hasDollarQuote { throw .invalid("Dollar-quoted CLI arguments are unsupported") }
        // A redirection may stand between any two words of a command.
        if plain.contains(where: isPlugin), words.contains(where: { $0.contains(where: \.isArrow) }) { throw .redirected }
        return haveInstallWords(plain) || words.contains { holdsPluginCommand($0, asWord: true) }
    }

    /// Quotes that do not pair must not hide a command.
    private static func inBrokenShell(_ text: Text) throws(Refusal) -> Bool {
        let text = text.filter { !$0.isQuote && $0 != "`" }
        let pieces = pieces(text)
        guard pieces.contains(where: isCommandLineTool) else { return false }
        if pieces.contains(where: isPlugin), text.contains(where: \.isArrow) { throw .redirected }
        return haveInstallWords(pieces)
    }

    private static func haveInstallWords(_ words: [Text]) -> Bool {
        var plugin = false, marketplace = false
        for word in words {
            switch word.folded.string {
            case "plugin", "/plugin": plugin = true
            case "marketplace": marketplace = marketplace || plugin
            case "install": if plugin { return true }
            case "add": if marketplace { return true }
            default: break
            }
        }
        return false
    }

    // MARK: Outside a fence

    /// Whether a line outside a code fence holds an installation command (#827).
    ///
    /// Such a line is Markdown, not shell: an apostrophe in it is usually punctuation. Lexing it as shell made the
    /// answer depend on how many apostrophes it had. The rule instead:
    ///
    /// 1. The command words must follow each other the way a command writes them: the CLI word, `plugin`, then `install`
    ///    or `marketplace add`, with only options and their values, expansions or redirections between them. The same
    ///    words spread over a sentence are prose.
    /// 2. The line is read as one sequence of words. Backticks do not end a command: `claude plugin` install x is one.
    /// 3. Quote characters in the text are dropped, never paired. In a code span they pair within the span, and a quoted
    ///    string is one word. A span whose quotes do not pair is read as text.
    ///    Not covered: a span that starts inside one quoted value and ends inside another, with a quoted word between.
    /// 4. After an option, up to `optionValues` words may be its value. Such a value may hold a command word
    ///    (`--plugin-dir plugin`), so there a command word adds to what may come next and takes nothing away. The end of
    ///    a code span ends that part: what follows may still be the value of an option in the span, but from there on
    ///    `plugin` and `install` must stand together, or `claude --help` before a sentence would make it a command.
    /// 5. A span behind a command word may be a command substitution, so the word behind it may go on with the command.
    ///    Not covered: a substitution inside a longer span.
    /// 6. A span is also read as shell by itself, as in a fence. In the text a `#` starts no comment.
    static func inMarkdown(_ line: Text) throws(Refusal) -> Bool {
        if opensDollarQuote(withoutQuotedDollars(line)),
           namesACommand(line) || pieces(line.filter { !isMarkup($0) }).contains(where: isCommandLineTool) {
            throw .invalid("Dollar-quoted installation-looking commands are unsupported")
        }
        // What may come next once a CLI word was seen, with the number of other words that may still stand before it.
        var expected: [String: Int] = [:]
        var values = 0   // what is left of the value of the last option (4)
        func step() {
            values = max(values - 1, 0)
            expected = expected.filter { $0.value > 0 }.mapValues { $0 - 1 }
        }
        for (part, isSpan) in parts(line) {
            let shell = isSpan ? withQuotedValuesAsWords(part) : nil
            let before = expected
            if isSpan, try inShell(part) { return true }
            for written in commandWords(shell ?? part) {
                let word = Text(written.drop { $0 == "$" }), name = word.string
                let following: [String]
                if isCommandLineTool(word) {
                    if expected.isEmpty { values = 0 }   // what stands before the command (`env -u X`) is not its option
                    following = name == "/plugin" ? ["install", "marketplace"] : ["plugin"]
                } else if expected[name] != nil {
                    if name == "install" || name == "add" { return true }
                    following = name == "plugin" ? ["install", "marketplace"] : ["add"]
                } else {
                    if written.contains("$") || isOption(word) {
                        values = optionValues
                        expected = expected.mapValues { _ in optionValues }
                    } else if !word.isEmpty, word.allSatisfy(\.isOperator) {
                        expected = expected.filter { $0.value > 0 }   // costs no word: it may stand in a quoted value
                    } else {
                        step()
                    }
                    continue
                }
                step()
                for next in following { expected[next] = max(expected[next] ?? 0, values) }
            }
            if shell != nil {
                values = 0
                expected.merge(before) { max($0, $1) }
            }
        }
        return false
    }

    /// A Markdown line as text and code spans. A span runs from a run of backticks to the next run of the same length; a
    /// run without a partner is text.
    private static func parts(_ line: Text) -> [(Text, isSpan: Bool)] {
        var runs: [Range<Int>] = []
        for index in line.indices where line[index] == "`" {
            if let last = runs.last, last.upperBound == index { runs[runs.count - 1] = last.lowerBound..<(index + 1) }
            else { runs.append(index..<(index + 1)) }
        }
        var following: [Int: Int] = [:], closes = [Int?](repeating: nil, count: runs.count)
        for index in runs.indices.reversed() {
            closes[index] = following[runs[index].count]
            following[runs[index].count] = index
        }
        var parts: [(Text, isSpan: Bool)] = [], position = 0, index = 0
        while index < runs.count {
            guard let close = closes[index] else { index += 1; continue }
            parts.append((Text(line[position..<runs[index].lowerBound]), false))
            parts.append((Text(line[runs[index].upperBound..<runs[close].lowerBound]), true))
            (position, index) = (runs[close].upperBound, close + 1)
        }
        return parts + [(Text(line[position...]), false)]
    }

    /// A code span with every quoted string that has more than a word in it written as one word. Nil when the quotes do
    /// not pair within the span: one is left over, or a string would start with a space, as between the end of one quoted
    /// value and the start of the next (`now" plugin -p "do`).
    private static func withQuotedValuesAsWords(_ span: Text) -> Text? {
        var result = Text(), index = 0
        while index < span.count {
            let quote = span[index]
            guard quote.isQuote else { result.append(quote); index += 1; continue }
            var end = index + 1
            while end < span.count, span[end] != quote { end += quote == "\"" && span[end] == "\\" ? 2 : 1 }
            guard end < span.count else { return nil }
            let inner = span[(index + 1)..<end]
            if let first = inner.first, first.isSpace, !inner.allSatisfy(\.isSpace) { return nil }
            if !inner.contains(where: isSeparator) { result += inner.filter { !$0.isQuote } }
            else { result += (inner.contains("$") ? "$value" : inner.first == "-" ? "--value" : "value").unicodeScalars }
            index = end + 1
        }
        return result
    }

    /// The words of a piece of a line, with quote characters dropped and redirections and operators set apart.
    private static func commandWords(_ part: Text) -> [Text] {
        let text = CharacterReferences.decoded(part).filter { !isMarkup($0) }.folded
        var spaced = Text(), index = 0
        while index < text.count {
            if text[index] == "[", index + 1 < text.count, text[index + 1] == "-" {   // usage: claude [--scope user] plugin
                spaced.append(" ")
                index += 1
            } else if let end = redirection(in: text, at: index) {
                // It stands with its target between any two words. Or it is Markdown or HTML (a quote mark, a tag, an
                // arrow), and the next word is the command itself. Reading it as an option covers both.
                spaced += " -r ".unicodeScalars
                index = end
            } else {
                let isOperator = text[index].isOperator   // an operator ends a command
                if isOperator, index == 0 || !text[index - 1].isOperator { spaced.append(" ") }
                spaced.append(text[index])
                index += 1
                if isOperator, index < text.count, !text[index].isOperator { spaced.append(" ") }
            }
        }
        return spaced.words(separatedBy: \.isSpace)
    }

    /// The end of a redirection that starts here: `2>&`, `&>`, `<`, or `{name}>`, the descriptor variable of bash and zsh.
    private static func redirection(in text: Text, at start: Int) -> Int? {
        func arrow(_ start: Int) -> Int? {
            let first = start < text.count && text[start] == "&" ? start + 1 : start
            let arrows = text[min(first, text.count)...].prefix(while: \.isArrow)
            guard !arrows.isEmpty else { return nil }
            return arrows.endIndex < text.count && text[arrows.endIndex] == "&" ? arrows.endIndex + 1 : arrows.endIndex
        }
        if text[start].isDigit {
            guard start == 0 || !text[start - 1].isWord else { return nil }
            return arrow(text[start...].prefix(while: \.isDigit).endIndex)
        }
        if text[start] == "{" {
            let name = text[(start + 1)...].prefix(while: \.isWord)
            guard !name.isEmpty, name.endIndex < text.count, text[name.endIndex] == "}" else { return nil }
            return arrow(name.endIndex + 1)
        }
        return arrow(start)
    }

    // MARK: Words

    private static func isCommandLineTool(_ word: Text) -> Bool {
        let name = word.folded
        return name.string == "/plugin" || Text(name.suffix { $0 != "/" }).string == "claude"
    }

    private static func isPlugin(_ word: Text) -> Bool { word.string == "plugin" || word.string == "/plugin" }

    private static func isOption(_ word: Text) -> Bool {
        let name = word.drop { $0 == "-" }
        switch word.count - name.count {
        case 1: return name.first?.isWord ?? false
        case 2: return name.first?.isWord ?? true
        default: return false
        }
    }

    private static func isMarkup(_ scalar: Unicode.Scalar) -> Bool { scalar.isQuote || scalar == "`" || scalar == "\\" }

    private static func isSeparator(_ scalar: Unicode.Scalar) -> Bool { scalar.isSpace || scalar.isOperator || scalar.isArrow }

    private static func pieces(_ text: Text) -> [Text] { text.words(separatedBy: isSeparator) }

    private static func opensDollarQuote(_ text: Text) -> Bool {
        text.indices.dropFirst().contains { text[$0].isQuote && text[$0 - 1] == "$" }
    }

    /// Without a dollar sign alone in quotes, `'$'`, which names the prompt. Any other `$'` or `$"` may open a shell
    /// string whose escapes are not decoded here.
    private static func withoutQuotedDollars(_ line: Text) -> Text {
        func touches(_ index: Int) -> Bool {
            line.indices.contains(index) && (line[index].isWord || line[index] == "$" || line[index].isQuote)
        }
        var result = Text(), index = 0
        while index < line.count {
            if line[index].isQuote, index + 2 < line.count, line[index + 1] == "$", line[index + 2] == line[index],
               !touches(index - 1), !touches(index + 3) {
                result.append(" ")
                index += 3
            } else {
                result.append(line[index])
                index += 1
            }
        }
        return result
    }

    private static func namesACommand(_ text: Text) -> Bool {
        text.holds("claude") || text.holds("/plugin") || holdsPluginCommand(text, asWord: false)
    }

    /// `plugin install` or `plugin marketplace add`; as a word, nothing may join either end of it.
    private static func holdsPluginCommand(_ text: Text, asWord: Bool) -> Bool {
        func after(_ word: String, _ start: Int) -> Int? {
            text.starts(with: word, at: start) ? start + word.unicodeScalars.count : nil
        }
        func space(_ start: Int?) -> Int? {
            guard let start, start < text.count, text[start].isSpace else { return nil }
            return text[start...].prefix(while: \.isSpace).endIndex
        }
        func joins(_ index: Int) -> Bool { text.indices.contains(index) && (text[index].isWord || text[index] == "-") }
        return text.indices.contains { start in
            guard let next = space(after("plugin", start)) else { return false }
            guard let end = after("install", next) ?? space(after("marketplace", next)).flatMap({ after("add", $0) }) else { return false }
            guard asWord else { return true }
            return !joins(start - 1) && (end == text.count || !text[end].isWord)
        }
    }
}

private extension RandomAccessCollection where Element == Unicode.Scalar, Index == Int {
    func trimming(_ scalar: Unicode.Scalar) -> SubSequence {
        let rest = drop { $0 == scalar }
        guard let last = rest.lastIndex(where: { $0 != scalar }) else { return rest[rest.endIndex...] }
        return rest[...last]
    }

    func suffix(while matches: (Unicode.Scalar) -> Bool) -> SubSequence {
        self[(lastIndex { !matches($0) }.map { $0 + 1 } ?? startIndex)...]
    }
}
