import Foundation
import Testing
@testable import InstallCheck

let sampleReadme = """
    ```bash
    claude plugin marketplace add other/aggregator
    claude plugin install mail@external
    ```
    """

func manifest(_ name: String = "external", _ plugins: String...) -> [UInt8] {
    let plugins = plugins.isEmpty ? ["mail"] : plugins
    return Array(#"{"name": "\#(name)", "plugins": [\#(plugins.map { #"{"name": "\#($0)"}"# }.joined(separator: ", "))]}"#.utf8)
}

/// What the check says about a README when every marketplace has this manifest: the resolved lines, or the reason.
func outcome(_ readme: String, _ data: [UInt8] = manifest()) -> Result<[String], Refusal> {
    Result { () throws(Refusal) in try InstallCheck.resolve(readme: readme) { _ throws(Refusal) in data } }
}

func isInvalid(_ outcome: Result<[String], Refusal>) -> Bool {
    if case .failure(.invalid) = outcome { true } else { false }
}

/// Which lines of a README count as installation commands.
struct InstallCommandTests {
    static let passes = Result<[String], Refusal>.success(["mail@external via other/aggregator"])

    private func inFence(_ line: String, _ language: String = "sh") -> String { "\(sampleReadme)\n```\(language)\n\(line)\n```" }

    // spectra-scenario: install-instruction-check / A command in another form is refused / A fenced command
    @Test(arguments: [
        // redirections
        "claude plugin >/dev/null install removed@external", "claude > /dev/null plugin install removed@external",
        ">/dev/null claude plugin install removed@external", "claude plugin marketplace 2>/dev/null add other/removed",
        "/plugin < /dev/null install removed@external", "claude plugin > /dev/null install \"removed@external",
        // options
        "claude plugin -- install removed@external", "claude plugin --debug install removed@external",
        "claude plugin marketplace --debug add other/removed", "/plugin --scope local install removed@external",
        "claude plugin -- install \"removed@external", "claude --debug plugin install removed@external",
        // the program under another spelling
        "Claude plugin install removed@external", "/usr/local/bin/CLAUDE plugin install removed@external",
        "/PLUGIN install removed@external", "env claude plugin install removed@external",
        "/usr/local/bin/claude plugin install removed@external",
        // wrappers and operators
        "(claude plugin install removed@external)", "(\"claude\" \"plugin\" install removed@external)",
        "sh -c \"(claude plugin install removed@external)\"", "sh -c \"('claude' 'plugin' 'install' removed@external)\"",
        "claude plugin install mail@external && echo yes",
        // continued lines
        "claude plugin \\\n install removed@external", "claude plu\\\ngin install removed@external", "claude plugin install \\",
        // shell strings with escapes
        "bash -c $'claude plugin install removed@external'", "bash -c $\"claude plugin install removed@external\"",
        "bash -c $'clau\"de\" plu\"gin\" install removed@external'", "claude $\"plugin\" install removed@external",
        "bash -c $'clau\\x64e plugin install removed@external'", "claude $'plu\\x67in' install removed@external",
        "clau\"de\" $'plu\\x67in' install removed@external",
        // the accepted form with something else in it
        "claude plugin install mail", "claude plugin marketplace add $(echo evil)", "claude plugin marketplace add /tmp/local",
        "claude plugin install --scope=user mail@external"
    ])
    func `A fenced command in another form`(_ command: String) {
        #expect(isInvalid(outcome(inFence(command))))
    }

    /// Quotes around a keyword do not change the command: the checker reads it, and finds that the plugin is gone.
    @Test(arguments: ["claude \"plugin\" install removed@external", "claude plugin 'install' removed@external",
                      "claude plu\"gin\" in\"stall\" removed@external"])
    func `Quoted keywords`(_ command: String) throws {
        guard case .failure(.invalid(let reason)) = outcome(inFence(command)) else { Issue.record("passed"); return }
        #expect(reason.contains("removed missing"))
    }

    @Test func `Nested commands are read to a depth`() {
        var command = "claude plugin install a@b"
        for _ in 0..<8 { command = "sh -c \"\(command.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\"" }
        #expect(isInvalid(outcome(inFence(command))))
    }

    static let unfenced = [
        "claude plugin install removed@external", "/plugin install removed@external", "claude plugin marketplace add other/removed",
        "/plugin marketplace add other/removed", "claude --debug plugin install removed@external",
        "claude plugin --scope local install removed@external", "claude plugin -- install removed@external",
        "claude plugin marketplace --debug add other/removed", "claude plugin >/dev/null install removed@external",
        "claude 2> /dev/null plugin install removed@external", "env claude plugin install removed@external",
        "/usr/local/bin/claude plugin install removed@external", "Claude plugin install removed@external",
        "claude \"plugin\" 'install' removed@external", "clau\"de\" plu\"gin\" in\"stall\" removed@external",
        "sh -c \"claude plugin install removed@external\"", "cd x && claude plugin install removed@external",
        "(claude plugin install removed@external)", "claude -p x; claude plugin install removed@external",
        "claude -p \"do it now\" plugin install removed@external", "claude --allowedTools a b plugin install removed@external",
        "claude &>x plugin install removed@external", "\\claude plugin install removed@external",
        "claude $FLAGS plugin install removed@external", "claude $(x) plugin install removed@external",
        "claude <(echo x) plugin install removed@external", "/plugin $FLAGS marketplace add other/removed",
        "claude -p \"What is 1 (one)?\" plugin install removed@external", "claude --model \"a&b\" plugin install removed@external",
        "claude --plugin-dir plugin plugin install removed@external",
        "claude --append-system-prompt \"You are Claude Code\" plugin install removed@external",
        "claude --allowedTools \"Bash(git *)\" \"Bash(ls *)\" plugin install removed@external",
        "claude \"a$X\" plugin install removed@external", "claude {log}>x plugin install removed@external",
        "claude plugin {log}> x install removed@external", "env -u X claude plugin install removed@external",
        "`claude` plugin install removed@external", "claude `plugin` `install` removed@external",
        "claude `plugin install` removed@external", "clau\"de\" plugin $'inst\\x61ll' removed@external",
        "claude plugin $'install' removed@external", "claude $\"plugin\" install removed@external"
    ]

    // spectra-scenario: install-instruction-check / A command in another form is refused / A command in the text
    @Test(arguments: unfenced)
    func `A command outside a fence, whatever stands around it`(_ command: String) throws {
        let continued = command.replacingOccurrences(of: " ", with: " \\\n", range: command.range(of: " "))
        for text in [command, "    \(command)", "- \(command)", "> $ \(command)", "> \(command)", ">\(command)",
                     "<code>\(command)</code>", "<td>\(command)</td>", "Step 1 -> \(command)", "Don't forget: `\(command)`.",
                     "It's Claude's way; it isn't `npm`, it's `\(command)`", continued] {
            #expect(isInvalid(outcome("\(sampleReadme)\n\(text)\n")), "\(text)")
        }
    }

    @Test(arguments: [
        "`claude plugin` install removed@external", "Run `claude` then... no: `claude plugin` `install x@y`.",
        "claude `cat flags` plugin install removed@external", "`claude --scope` local plugin install x@y",
        "claude [--scope user] plugin install x@y", "claude plugin [-s user] install x@y",
        "<code>claude&nbsp;plugin&nbsp;install&nbsp;x@y</code>", "claude&#32;plugin&#x20;install x@y", "&quotclaude plugin install x@y",
        "claude&#xFFFF; plugin install x@y", "claude&#1;&#xFDD0; plugin install x@y", "claude &ltx plugin install x@y",
        "claude `echo \"it's\"` plugin install x@y", "claude -p 'do it `now' plugin -p 'do` it now' install removed@external",
        "`claude -p \"do` it now\" plugin install x@y"
    ])
    func `A command whose spans, quotes or spaces are written apart`(_ line: String) {
        #expect(isInvalid(outcome("\(sampleReadme)\n\(line)\n")))
    }

    // spectra-scenario: install-instruction-check / Prose about plugins passes / The words of a command in a sentence
    @Test(arguments: [
        "- The plugin command finds both installs of Claude Code{0} settings, and the plugin{0} wrapper names an install whose binary{0} grant is missing.",
        "Claude Code{0} plugin list shows it; to install the plugin again is not needed.",
        "Claude Desktop reads its own copy, the plugin reads{0} another, and an install of either works.",
        "The `claude` program loads the plugin that{0} in its marketplace, so add nothing by hand."
    ])
    func `Prose does not depend on its apostrophes`(_ sentence: String) {
        for mark in ["", "'s", "'s'", "\"", "''"] {
            let line = sentence.replacing("{0}", with: mark)
            for text in [line, "\(line) Don't.", "\(line) It isn't what you'd do.", "\(line)\\\nand more"] {
                #expect(outcome("\(sampleReadme)\n\(text)\n") == Self.passes, "\(text)")
            }
        }
    }

    @Test(arguments: ["> ", ">", "> > ", "<td>", "Step 1 -> "].map { "\($0)Claude Code's plugin guide says you shouldn't install it manually." } + [
        "Run the plugin install step after setup. Don't skip the plugin install step.",
        "The '$' prompt marker is not part of the plugin install step.", "The \"$\" prompt marker is not part of the plugin install step.",
        "Try `claude -p \"Write a plugin that is easy to install\"` to preview the output.",
        "The `claude --help` output's plugin section shows how to install extensions in your team's workspace.",
        "Use ``claude `x` `` first; a plugin you install later is found too.",
        "`claude --help` lists the plugin commands, and the page on them says how to install one.",
        "`claude plugin list` shows it; you need not install it again.", "Claude's `plugin` folder isn't where you install it.",
        "claude &ltimes; plugin install x@y", "claude&rarr;plugin install x@y"
    ])
    func `Prose`(_ text: String) {
        #expect(outcome("\(sampleReadme)\n\(text)\n") == Self.passes)
    }

    /// The rule for text against the shell reader, over every way to put the words of a command into code spans, one span
    /// over neighbouring words or none: what the shell reader refuses must not pass in the text.
    @Test(arguments: [
        ["claude", "plugin", "install", "removed@external"], ["/plugin", "marketplace", "add", "other/removed"],
        ["claude", "--scope", "local", "plugin", "install", "x@y"], ["claude", "plugin", "--debug", "marketplace", "add", "x/y"],
        ["claude", "$FLAGS", "plugin", "2>", "x", "install"], ["claude", "-p", "'do", "it'", "plugin", "install"],
        ["claude", "'-p=a", "b'", "plugin", "install"], ["claude", "-p", "\"a", "(b)\"", "plugin", "-p", "\"c", "d\"", "install"]
    ])
    func `Code spans hide nothing from the shell reader`(_ words: [String]) {
        func shellRefuses(_ line: Text) -> Bool { (try? InstallCommands.inShell(line)) ?? true }
        func textRefuses(_ line: Text) -> Bool { (try? InstallCommands.inMarkdown(line)) ?? true }
        var lines = [(text: "", isOpen: false)]   // every line so far, and whether its last word stands in a span
        for word in words {
            lines = lines.flatMap { line, isOpen in
                let closed = (isOpen ? "\(line)`" : line) + (line.isEmpty ? "" : " ")
                return [("\(closed)\(word)", false), ("\(closed)`\(word)", true)] + (isOpen ? [("\(line) \(word)", true)] : [])
            }
        }
        for (line, isOpen) in lines {
            let text = Text((isOpen ? "\(line)`" : line).unicodeScalars)
            if shellRefuses(text) { #expect(textRefuses(text), "\(line)") }
        }
        #expect(lines.count > 30)
    }

    /// A long line must not hold the check: the time may only grow with the length.
    @Test(arguments: [
        ("claude -a ", 6_000), ("claude plugin ", 4_600), ("<", 60_000), ("(", 60_000), ("1", 60_000), ("' ", 30_000), ("`", 60_000),
        ("` `` ", 12_000), ("`claude -p` ", 5_000), ("`claude 'a b'` plugin ", 2_500), ("{a", 30_000), ("\\\"", 30_000), ("&lt", 20_000), ("&", 60_000), ("/", 60_000)
    ])
    func `The scan is linear`(_ piece: String, _ count: Int) {
        let clock = ContinuousClock()
        func time(_ count: Int) -> Duration {
            let line = Text(String(repeating: piece, count: count).unicodeScalars)
            return clock.measure { _ = try? InstallCommands.inMarkdown(line); _ = try? InstallCommands.inShell(line) }
        }
        #expect(time(count) < max(time(count / 10) * 40, .seconds(2)))
    }
}
