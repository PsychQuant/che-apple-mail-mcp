import ReleaseTools

/// The installation commands of a README: `claude plugin marketplace add` and `claude plugin install`, each on a line of
/// its own in a shell fence. A line that looks like an installation command in any other form is refused.
struct Readme {
    static let maxBytes = 1_048_576
    static let maxLineBytes = 65_536

    struct Instruction: Equatable {
        enum Kind { case add, install }
        let kind: Kind
        let target: String
        let line: Int
    }

    let instructions: [Instruction]

    init(_ text: String) throws(Refusal) {
        guard text.utf8.count <= Self.maxBytes else { throw .invalid("README exceeds 1 MiB") }
        var scalars = Text()
        for scalar in text.unicodeScalars {
            if scalar == "\n", scalars.last == "\r" { scalars.removeLast() }
            scalars.append(scalar)
        }
        guard !scalars.contains(where: Self.hidesText) else {
            throw .invalid("README contains unsupported control or line-separator characters")
        }
        let lines = scalars.split(separator: "\n", omittingEmptySubsequences: false).map(Text.init)
        guard lines.allSatisfy({ $0.string.utf8.count <= Self.maxLineBytes }) else {
            throw .invalid("README line exceeds 64 KiB inspection limit")
        }
        try Self.refuseContinuedCommands(lines)
        instructions = try Self.instructions(in: lines)
        guard instructions.contains(where: { $0.kind == .add }), instructions.contains(where: { $0.kind == .install }) else {
            throw .invalid("README must contain fenced marketplace add and plugin install instructions")
        }
        guard Set(instructions.filter { $0.kind == .add }.map { $0.target.lowercased() }).count <= 8 else {
            throw .invalid("more than 8 marketplace sources; review checker budget")
        }
    }

    /// `owner/repository`, also written as an https://github.com/ address.
    static func repository(_ source: String) throws(Refusal) -> String {
        let prefix = "https://github.com/"
        var name = Text(source.unicodeScalars)
        if name.starts(with: prefix, at: 0) {
            name.removeFirst(prefix.unicodeScalars.count)
            if name.count >= 4, name.starts(with: ".git", at: name.count - 4) { name.removeLast(4) }
        }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ isName($0) && $0.string != "." && $0.string != ".." }) else {
            throw .invalid("unsupported marketplace source; use GitHub owner/repository or HTTPS repository URL")
        }
        return name.string
    }

    static func isName(_ text: some Collection<Unicode.Scalar>) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isWord || $0 == "." || $0 == "-") }
    }

    private static func hidesText(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A: false
        case 0..<0x20, 0x7F...0x9F, 0x2028, 0x2029: true
        default: false
        }
    }

    // MARK: Fences

    /// The state after each line, read from the top. A marker is never text and never a command.
    private struct Fences {
        private(set) var open: (mark: Unicode.Scalar, count: Int, language: String)?

        /// Whether the line is a fence marker.
        mutating func read(_ line: Text) -> Bool {
            let indent = line.prefix(while: \.isSpace).count
            guard indent <= 3, indent < line.count, line[indent] == "`" || line[indent] == "~" else { return false }
            let marks = line[indent...].prefix { $0 == line[indent] }
            let language = line[marks.endIndex...].prefix { $0.isWord || $0 == "-" }
            guard marks.count >= 3, line[language.endIndex...].allSatisfy(\.isSpace) else { return false }
            if let open {
                if marks.first == open.mark, marks.count >= open.count, language.isEmpty { self.open = nil }
            } else {
                open = (line[indent], marks.count, language.string)
            }
            return true
        }

        var isShell: Bool { ["", "bash", "sh", "shell", "zsh", "console", "shellsession"].contains(open?.language) }
    }

    /// A command that goes on over lines is found as one line, but not accepted: quotes may change what it means.
    private static func refuseContinuedCommands(_ lines: [Text]) throws(Refusal) {
        var fences = Fences(), pending = Text(), isContinued = false, isProse = false
        for (index, line) in lines.enumerated() {
            let isText = !fences.read(line) && fences.open == nil
            if !isContinued { isProse = isText }
            pending += line
            guard pending.string.utf8.count <= maxLineBytes else {
                throw .invalid("README continued line exceeds 64 KiB inspection limit")
            }
            if line.last == "\\" {
                pending.removeLast()
                isContinued = true
                if index < lines.count - 1 { continue }
            }
            if isContinued, try isProse ? InstallCommands.inMarkdown(pending) : InstallCommands.inShell(pending) {
                throw .invalid("unsupported continued installation command; use a single line")
            }
            (pending, isContinued) = ([], false)
        }
    }

    private static func instructions(in lines: [Text]) throws(Refusal) -> [Instruction] {
        var fences = Fences(), found: [Instruction] = []
        for (index, line) in lines.enumerated() where !fences.read(line) {
            let place = "README:\(index + 1)"
            guard fences.open != nil else {
                if try InstallCommands.inMarkdown(line) { throw .invalid("\(place): installation instruction outside a supported fence") }
                continue
            }
            let command = ShellWords.withoutComment(withoutPrompt(line).trimmed)
            guard try InstallCommands.inShell(command) else { continue }
            guard fences.isShell else { throw .invalid("\(place): installation instruction in unsupported fence language") }
            guard let words = try? ShellWords.split(command, operators: false) else { throw .invalid("\(place): malformed command") }
            found.append(try instruction(words.map(\.string), place, index + 1))
        }
        guard fences.open == nil else { throw .invalid("README has an unterminated fenced code block") }
        return found
    }

    /// Without the `$ ` of a shown prompt.
    private static func withoutPrompt(_ line: Text) -> Text {
        let rest = line.drop(while: \.isSpace)
        guard rest.first == "$", let next = rest.dropFirst().first, next.isSpace else { return line }
        return Text(rest.dropFirst())
    }

    private static func instruction(_ words: [String], _ place: String, _ line: Int) throws(Refusal) -> Instruction {
        let words = words.first == "/plugin" ? ["claude", "plugin"] + words.dropFirst() : words
        if words.count == 5, words.starts(with: ["claude", "plugin", "marketplace", "add"]) {
            return Instruction(kind: .add, target: try repository(words[4]), line: line)
        }
        guard words.count == 4, words.starts(with: ["claude", "plugin", "install"]) else {
            throw .invalid("\(place): unsupported plugin command; update the checker before changing syntax")
        }
        let parts = words[3].unicodeScalars.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy(isName) else { throw .invalid("\(place): install must name plugin@marketplace") }
        return Instruction(kind: .install, target: words[3], line: line)
    }
}
