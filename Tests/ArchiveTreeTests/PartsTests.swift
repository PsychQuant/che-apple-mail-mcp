import Foundation
import Testing
@testable import ArchiveTree

struct PartsTests {
    @Test(arguments: [
        ("{}", "{}\n"), ("[]", "[]\n"), (#" {"b":[1,{}],"a":{"é":[]}} "#, "{\n  \"a\": {\n    \"é\": []\n  },\n  \"b\": [\n    1,\n    {}\n  ]\n}\n"),
        (#""\u0000\u001f\b\f\n\r\t\"\\\/\u007f\u2028😀\ud83d\ude00""#, "\"\\u0000\\u001f\\b\\f\\n\\r\\t\\\"\\\\/\u{7F}\u{2028}😀😀\"\n"),
        ("[-0, 1.50, 1E5, 12345678901234567890123]", "[\n  -0,\n  1.50,\n  1E5,\n  12345678901234567890123\n]\n"), (#""a\ud800""#, "\"a\\ud800\"\n"),
        (#""\ud83d\u0041""#, "\"\\ud83d\\u0041\"\n"),
        (#"{"\ue000":1,"😀":2,"z":3}"#, "{\n  \"z\": 3,\n  \"\u{E000}\": 1,\n  \"😀\": 2\n}\n"),
    ])
    func `JSON is written as Python writes it`(text: String, expected: String) throws {
        #expect(String(decoding: try JSONParser.parse(Array(text.utf8)).encoded(sorted: true), as: UTF8.self) == expected)
    }

    @Test(arguments: [
        "", " ", "{", "[1,]", "[1 2]", "{\"a\":1,}", "{\"a\" 1}", "{a:1}", "01", "1.", ".5", "+1", "1e", "-", "NaN", "Infinity", "tru", "\"", "\"\\x\"", "\"\\u12g4\"", "\"\u{1}\"",
        "[] []", "'a'", #"{"a":1,"\u0061":2}"#, String(repeating: "[", count: JSONParser.maxDepth + 1) + String(repeating: "]", count: JSONParser.maxDepth + 1),
    ])
    func `Text that is not JSON is refused`(text: String) {
        #expect(throws: JSONParser.Problem.self) { try JSONParser.parse(Array(text.utf8)) }
    }

    @Test func `Values that a program wrote are read`() throws {
        #expect(try JSONParser.parse([0xEF, 0xBB, 0xBF] + Array("[true,false,null]".utf8)) == [.bool(true), .bool(false), nil])
        #expect(throws: JSONParser.Problem.self) { try JSONParser.parse([0x22, 0xFF, 0x22]) }
        #expect(try JSONParser.parse(Array(#"{"<a\ud800>":1,"b":1,"b":2}"#.utf8), lenient: true) == ["b": 2])
        _ = try JSONParser.parse(Array((String(repeating: "[", count: JSONParser.maxDepth) + String(repeating: "]", count: JSONParser.maxDepth)).utf8))
    }

    @Test(arguments: [("/a/b", "/a/b/c/d", "c/d"), ("/a/b", "/a/x", "../x"), ("/a/b/c", "/d", "../../../d"), ("/a", "/a", "."), ("/", "/a", "a"), ("/a/b", "/a", "..")])
    func `The way between two paths`(from: Text, to: Text, way: Text) {
        #expect(Path.way(from: from, to: to) == way)
    }

    @Test func `A path is resolved like the file system does it`() throws {
        let tree = try Tree(["root": nil], output: "mail")
        try tree.link("one", to: "two/../root")
        try tree.folder("two")
        try tree.link("three", to: "one")
        #expect(Path.resolved(tree.path("three/mail")) == tree.path("root/mail"))
        try tree.link("loop", to: "loop")
        #expect(Path.resolved(tree.path("one/mail")) == tree.path("root/mail"))
        #expect(Path.resolved(Text(tree.base.string + "/one/../missing/./x")) == tree.path("missing/x"))
        #expect(Path.resolved(tree.path("loop/x")).string.hasSuffix("loop/x"))   // it ends
        #expect(Path.resolved("/") == "/")
    }

    @Test(arguments: [("a b/報.csv", "a%20b/%E5%A0%B1.csv"), ("A-z_0.9~/x", "A-z_0.9~/x"), ("(1)&+#?%", "%281%29%26%2B%23%3F%25")])
    func `A path in a link`(path: Text, encoded: String) {
        #expect(URLPath.encoded(path) == encoded)
        #expect(URLPath.decoded(Array(encoded.utf8)[...]) == path.string)
    }
    @Test func `A percent sign without two digits stays`() { #expect(URLPath.decoded(Array("%4%zz%41%".utf8)[...]) == "%4%zzA%") }

    @Test(arguments: [("<a@b>", true), ("<>", false), ("<a b>", false), ("a@b", false), ("<a\u{3000}b>", false), ("<é>", true), ("<\u{1}>", false), ("", false)] as [(Text, Bool)])
    func `A Message-ID`(text: Text, isID: Bool) { #expect(text.isMessageID == isID) }

    @Test func `Texts are compared by their bytes`() {
        #expect(Text("caf\u{E9}") != Text("cafe\u{301}"))
        #expect(Set<Text>(["\u{E9}", "e\u{301}"]).count == 2)
        #expect(Text("\u{E000}") < Text("\u{10000}"))
    }

    @Test func `The markers are the ones that the plugin looks for`() {
        #expect(String(decoding: ArchiveCommands.registry(["--help"]).standardOutput, as: UTF8.self).contains("(che-apple-mail-mcp/archive-registry/1)"))
        #expect(String(decoding: ArchiveCommands.distribution(["--help"]).standardOutput, as: UTF8.self).contains("(che-apple-mail-mcp/archive-distribution/1)"))
    }
}
