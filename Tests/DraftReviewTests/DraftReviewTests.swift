import Foundation
import Testing
@testable import DraftReview

/// A mail as text; line ends become CR LF.
private func mail(_ text: String) -> [UInt8] { Array(text.replacing("\n", with: "\r\n").utf8) }

private func alternative(_ body: String = "original", boundary: String = "b1", encoding: String = "7bit", attachment: String? = nil) -> [UInt8] {
    func encoded(_ text: String) -> String { encoding == "base64" ? Data(text.utf8).base64EncodedString() : text }
    let attached = attachment.map { """
        --\(boundary)
        Content-Type: application/octet-stream
        Content-Disposition: attachment; filename="../secret"

        \($0)

        """ } ?? ""
    return mail("""
        From: sender@example.invalid
        To: test@example.invalid
        Subject: review fixture
        MIME-Version: 1.0
        Content-Type: multipart/alternative; boundary="\(boundary)"

        --\(boundary)
        Content-Type: text/plain; charset="utf-8"
        Content-Transfer-Encoding: \(encoding)

        \(encoded(body))
        --\(boundary)
        Content-Type: text/html; charset="utf-8"
        Content-Transfer-Encoding: \(encoding)

        \(encoded("<p>" + body + "</p>"))
        \(attached)--\(boundary)--

        """)
}

private func text(_ body: String, headers: String = "Content-Type: text/plain; charset=utf-8") -> [UInt8] { mail(headers + "\n\n") + Array(body.utf8) }
private func html(_ body: String) -> [UInt8] { text(body, headers: "Content-Type: text/html; charset=utf-8") }
private func content(_ mail: [UInt8]) throws -> String { try Report(mail: mail).contentSHA256 }

/// A directory that is removed after the test.
private final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "draft-review-\(UUID())")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func path(_ name: String) -> String { url.appending(path: name).path }
    func write(_ bytes: [UInt8], _ name: String) throws -> String {
        try Data(bytes).write(to: url.appending(path: name))
        return path(name)
    }
    func read(_ name: String) throws -> [UInt8] { Array(try Data(contentsOf: url.appending(path: name))) }
    func mode(_ name: String) throws -> Int { try #require(FileManager.default.attributesOfItem(atPath: path(name))[.posixPermissions] as? Int) }
}

struct FingerprintTests {
    // spectra-scenario: draft-render-review / Unchanged source and equivalent transport encoding
    @Test func `Boundary and transfer encoding do not count`() throws {
        #expect(try content(alternative()) == content(alternative(boundary: "other", encoding: "base64")))
        #expect(try content(alternative()) == content(alternative(encoding: "quoted-printable")))
        #expect(try content(alternative()) != content(alternative("modified")))
    }

    @Test func `Delivery headers do not count, those of an attached mail do`() throws {
        let plain = "Content-Type: text/plain; charset=utf-8"
        #expect(try content(text("x", headers: plain)) == content(text("x", headers: "Received: from a.invalid\n" + plain)))
        func attached(_ subject: String) -> [UInt8] {
            mail("Content-Type: message/rfc822\n\nSubject: \(subject)\nContent-Type: text/plain\n\nsame body")
        }
        #expect(try content(attached("one")) != content(attached("two")))
        #expect(try Report(mail: attached("one")).partCount == 2)
        #expect(try Report(mail: mail("Content-Type: message/news\n\nContent-Type: text/html\n\n<script>")).warnings == [.activeMarkup])
        // The disposition of the attached mail counts as read, not as written.
        func named(_ name: String) -> [UInt8] {
            mail("Content-Type: message/rfc822\n\nContent-Disposition: attachment; \(name)\n\nsame body")
        }
        #expect(try content(named("filename=a.txt")) == content(named("filename*=utf-8''a.txt")))
        #expect(try content(named("filename=a.txt")) != content(named("filename=b.txt")))
    }

    @Test func `Attachment bytes, names and identifiers count`() throws {
        #expect(try content(alternative(attachment: "one")) != content(alternative(attachment: "two")))
        for header in ["Content-Disposition: attachment; filename=a", "Content-ID: <a@example.invalid>", "Content-Location: a", "Content-Language: en",
                       "Content-Type: application/x; boundary=a"] {
            let other = header.replacing("filename=a", with: "filename=b").replacing("<a@", with: "<b@")
                .replacing("Location: a", with: "Location: b").replacing("Language: en", with: "Language: ja").replacing("boundary=a", with: "boundary=b")
            #expect(try content(text("x", headers: header)) != content(text("x", headers: other)), "\(header)")
        }
    }

    @Test func `A parameter is the same in every way of writing it`() throws {
        func name(_ parameters: String) throws -> String { try content(text("x", headers: "Content-Disposition: attachment; " + parameters)) }
        let expected = try name("filename*=UTF-8''r%C3%A9sum%C3%A9%20a.txt")
        #expect(try name("filename*0*=utf-8''r%C3%A9sum; filename*1*=%C3%A9%20; filename*2=\"a.txt\"") == expected)
        #expect(try name("FILENAME*=iso-8859-1'fr'r%E9sum%E9%20a.txt;") == expected)
        #expect(try name("filename=\"a \\\"b\\\".txt\"") == name("filename*=''a%20%22b%22.txt"))
        #expect(try name("filename=\"a  b\"") == name("filename*=''a%20%20b"))
        #expect(try name("filename=\"a  b\"") != name("filename=\"a b\""))
        #expect(try name("filename=\"a\n b\"") == name("filename=\"a b\""))
    }

    @Test func `Text that no client shows around the parts is left out`() throws {
        let plain = "Content-Type: multipart/mixed; boundary=b\n\n--b\n\nx\n--b--\n"
        let padded = "Content-Type: multipart/mixed; boundary=b\n\nbefore\n--b \t\n\nx\n--b--  \nafter\n--b\nmore"
        #expect(try content(mail(plain)) == content(mail(padded)))
        #expect(try Report(mail: mail(plain)).partCount == 2)
    }

    @Test func `Names are read without regard to case`() throws {
        #expect(try content(text("x", headers: "CONTENT-TYPE: Text/Plain; CharSet=utf-8")) == content(text("x")))
        #expect(try content(text("eA==", headers: "Content-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: Base64 \t")) == content(text("x")))
    }

    @Test func `A part of a digest is a mail when it does not say what it is`() throws {
        func container(_ subtype: String) -> [UInt8] {
            mail("Content-Type: multipart/\(subtype); boundary=b\n\n--b\n\nSubject: inner\n\nx\n--b--")
        }
        #expect(try Report(mail: container("digest")).partCount == 3)
        #expect(try Report(mail: container("mixed")).partCount == 2)
    }
}

struct RefusalTests {
    // spectra-scenario: draft-render-review / Unsafe or unsupported input
    @Test(arguments: [
        "", "Subject: a", "Subject: a\n",
        "not a mail",
        " continued: first",
        "Subject: a\nno header\n\nx",
        "Subject: \u{e9}\n\nx",
        "Content-Type: multipart/mixed; boundary=x\n\nmissing",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n\nno end",
        "Content-Type: multipart/mixed; boundary=x\n\n--x--\n",
        "Content-Type: multipart/mixed\n\n--x\n\na\n--x--",
        "Content-Type: multipart/mixed; boundary=\"\"\n\n--\n\na\n----",
        "Content-Type: multipart/mixed; boundary=x\nContent-Transfer-Encoding: base64\n\n--x\n\na\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\rSubject: shown by some clients\n\na\n--x\n\na\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\nbefore\r--x\n\nshown by some clients\n--x\n\na\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n\na\n--x--\r",
        "Content-Type: message/rfc822\n\nSubject: a\n\nb\rc",
        "Content-Type: multipart/mixed; boundary=\"x \"\n\n--x \n\na\n--x --",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n--x\n\na\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n\na\n--x--tail\nb\n--x--",
        "Content-Type: multipart/mixed; boundary=x\n\n--x\n\n--xy\n--x--",
        "Content-Transfer-Encoding: 7bit\n\na\0b",
        "Content-Transfer-Encoding: 8bit\n\na\0b",
        "Content-Language: en\nContent-Language: ja\n\nx",
        "Content-Disposition: attachment; filename*=utf-8''a; filename*1=b\n\nx",
        "Content-Disposition: attachment; filename*=utf-8''a; filename*0=b\n\nx",
        "Content-Disposition: attachment/extra\n\nx",
        "Content-Disposition: attachment; filename*00=a\n\nx",
        "Content-Type: text\n\nx",
        "Content-Type: text/plain; charset\n\nx",
        "Content-Type: text/plain; charset=a; charset=b\n\nx",
        "Content-Type: text/plain charset=a\n\nx",
        "Content-Type: text/plain; name=\"open\n\nx",
        "Content-Type: text/plain\nContent-Type: text/html\n\nx",
        "Content-Disposition: attachment; filename*=x\n\nx",
        "Content-Disposition: attachment; filename*=utf-8''%4\n\nx",
        "Content-Disposition: attachment; filename*=utf-8''%FF\n\nx",
        "Content-Disposition: attachment; filename*=none-such''a\n\nx",
        "Content-Disposition: attachment; filename*0=a; filename*2=b\n\nx",
        "Content-Disposition: attachment; filename*0=a; filename=b\n\nx",
        "Content-Disposition: attachment; filename*x=a\n\nx",
        "Content-Transfer-Encoding: unknown\n\nx",
        "Content-Transfer-Encoding: 7bit\n\n\u{e9}",
        "Content-Transfer-Encoding: base64\n\n@@@",
        "Content-Transfer-Encoding: base64\n\nYQ",
        "Content-Transfer-Encoding: base64\n\nYWFh==",
        "Content-Transfer-Encoding: base64\n\nYQ==YQ==",
        "Content-Transfer-Encoding: base64\n\nYQ = =",
        "Content-Type: text/html; charset=none-such\n\nx",
        "Content-Type: text/html\nContent-Transfer-Encoding: 8bit\n\n\u{e9}",
    ])
    func `Input that is not understood is refused`(_ message: String) {
        #expect(throws: Unavailable.self) { try Report(mail: mail(message)) }
    }

    // spectra-scenario: draft-render-review / Unsafe or unsupported input
    @Test(arguments: ["abc=GG", "abc=", "abc=\rX", "abc=\t\n", "abc \r\n", "abc ", "a\u{e9}", "a\u{1}", "a\rb", "a=4"])
    func `Doubtful quoted-printable is refused`(_ body: String) {
        #expect(throws: Unavailable.self) { try Report(mail: text(body, headers: "Content-Transfer-Encoding: quoted-printable")) }
    }

    @Test func `Quoted-printable is decoded`() throws {
        let body = Array("ab=\r\nc=\nd=3D=c3=A9 e\n".utf8)
        #expect(try TransferEncoding.decode(body[...], "quoted-printable") == Array("abcd=\u{e9} e\n".utf8))
    }

    // spectra-scenario: draft-render-review / Unsafe or unsupported input
    @Test func `Depth, parts and size are limited`() throws {
        func nested(_ levels: Int) -> [UInt8] {
            mail((0..<levels).reversed().reduce("\nleaf") { "Content-Type: multipart/mixed; boundary=b\($1)x\n\n--b\($1)x\n\($0)\n--b\($1)x--" })
        }
        func many(_ count: Int) -> [UInt8] {
            mail("Content-Type: multipart/mixed; boundary=b\n\n" + String(repeating: "--b\n\nx\n", count: count) + "--b--")
        }
        #expect(try Report(mail: nested(16)).partCount == 17)
        #expect(throws: Unavailable.self) { try Report(mail: nested(17)) }
        #expect(try Report(mail: many(255)).partCount == 256)
        #expect(throws: Unavailable.self) { try Report(mail: many(256)) }
        #expect(throws: Unavailable.self) { try Report(mail: many(100_000)) }
        func headers(_ count: Int) -> [UInt8] { mail(String(repeating: "X:\n", count: count) + "\nx") }
        #expect(try Report(mail: headers(10_000)).partCount == 1)
        #expect(throws: Unavailable.self) { try Report(mail: headers(10_001)) }
        let mebibytes16 = text(String(repeating: "x", count: 16 << 20), headers: "Subject: a")
        #expect(throws: Unavailable("source exceeds 16 MiB")) { try Report(mail: mebibytes16) }
    }
}

struct WarningTests {
    @Test(arguments: [
        ("<script>alert(1)</script>", [.activeMarkup]), ("<P OnClick=x>", [.activeMarkup]), ("<svg/onload=x>", [.activeMarkup]),
        ("<iframe>", [.activeMarkup]), ("<object>", [.activeMarkup]), ("<embed/>", [.activeMarkup]), ("<form>", [.activeMarkup]),
        ("<blockquote type=\"cite\">x</blockquote>", [.citeQuote]), ("<blockquote\ntype = CITE >", [.citeQuote]),
        ("<div class='a Apple-Mail-URLShare b'>", [.appleWrapper]),
        ("<p style=\"\">", [.clientDependentCSS]), ("<style>a</style>", [.clientDependentCSS]),
        ("<img src=\"https://example.invalid/pixel\">", [.remoteResource]), ("<img src=' HTTP&#58;//example.invalid'>", [.remoteResource]),
        ("<img src='ht\ntps:&sol;&#x2F;example.invalid'>", [.remoteResource]), ("<img src=//example.invalid>", [.remoteResource]), ("<img src='&#x2f;&#X2F;example.invalid'>", [.remoteResource]),
        ("<img srcset='cid:a 1x, https://example.invalid 2x'>", [.remoteResource]), ("<td background=http://example.invalid>", [.remoteResource]),
        ("<!-- <script> --><p>a < b, <3 and </script></p>", []), ("<img src=cid:a><a href=https://example.invalid>", []),
        ("<style>\"<script>\"</STYLE><blockquote type=cite>", [.citeQuote, .clientDependentCSS]), ("<!-- <script>", []), ("<", []), ("<img src='&sol&sol;example.invalid'>", []), ("<img src=https>", []),
        ("<img src=\"&#000000000104;ttps://example.invalid\">", [.remoteResource]), ("<img src=http&#x00000003A;//example.invalid>", [.remoteResource]),
        ("<style>a { content: \"</stylex><div title='\"; }</style ><img src=//example.invalid>", [.clientDependentCSS, .remoteResource]),
        ("<svg><style/></svg><img src=//example.invalid>", [.clientDependentCSS, .remoteResource]),
    ] as [(String, [HTMLRisks])])
    func `Markup is reported`(_ markup: String, _ expected: [HTMLRisks]) throws {
        let report = try Report(mail: html(markup))
        #expect(report.warnings == expected)
        #expect(!report.clientRenderVerified)
    }

    @Test func `HTML is read with its charset`() throws {
        let mail = Array("Content-Type: text/html; charset=utf-16\r\nContent-Transfer-Encoding: base64\r\n\r\n".utf8)
        let markup = try #require("<script>".data(using: .utf16)).base64EncodedString()
        #expect(try Report(mail: mail + Array(markup.utf8)).warnings == [.activeMarkup])
    }
}

struct ReviewTests {
    private let folder: Folder
    private let source: String
    private let bundle: String

    init() throws {
        folder = try Folder()
        source = try folder.write(alternative(attachment: "one"), "source.eml")
        bundle = folder.path("review")
    }

    // spectra-scenario: draft-render-review / Prepare a multipart message
    @Test func `Prepare keeps the bytes in a private bundle and claims no rendering`() throws {
        let report = try Review.prepare(source: source, output: bundle)
        #expect(try folder.read("review/source.eml") == folder.read("source.eml"))
        #expect(!report.clientRenderVerified && report.status == "pending_client_review")
        #expect(try JSONDecoder().decode(Report.self, from: Data(folder.read("review/review.json"))) == report)
        #expect(try FileManager.default.contentsOfDirectory(atPath: bundle).sorted() == ["review.json", "source.eml"])
        #expect(try (folder.mode("review"), folder.mode("review/source.eml"), folder.mode("review/review.json")) == (0o700, 0o600, 0o600))
    }

    @Test func `An access list of the folder above does not reach the bundle`() throws {
        func list(_ arguments: [String]) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: arguments[0])
            process.arguments = Array(arguments.dropFirst())
            process.standardOutput = pipe
            try process.run()
            let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            return String(decoding: output, as: UTF8.self)
        }
        _ = try list(["/bin/chmod", "+a", "everyone allow list,search,read,file_inherit,directory_inherit", folder.url.path])
        try FileManager.default.createDirectory(atPath: folder.path("other"), withIntermediateDirectories: false)
        #expect(try list(["/bin/ls", "-lde", folder.path("other")]).contains("everyone"))
        _ = try Review.prepare(source: source, output: bundle)
        #expect(try !(list(["/bin/ls", "-lde", bundle]) + list(["/bin/ls", "-lAe", bundle])).contains("everyone"))
    }

    // spectra-scenario: draft-render-review / Unsafe or unsupported input
    @Test func `An existing output is left alone`() throws {
        try FileManager.default.createDirectory(atPath: bundle, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        _ = try folder.write(Array("user data".utf8), "review/kept")
        #expect(throws: Unavailable.self) { try Review.prepare(source: source, output: bundle) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: bundle) == ["kept"])
    }

    // spectra-scenario: draft-render-review / Source or received content differs
    @Test func `Compare names what differs`() throws {
        _ = try Review.prepare(source: source, output: bundle)
        let same = try folder.write(alternative(boundary: "z", encoding: "base64", attachment: "one"), "same.eml")
        let other = try folder.write(alternative("modified"), "other.eml")
        func status(_ current: String, _ received: String) throws -> Comparison.Status {
            try Review.compare(bundle: bundle, current: current, received: received).status
        }
        #expect(try status(source, source) == .ready)
        #expect(try status(source, other) == .contentDiffers)
        #expect(try status(other, source) == .sourceChanged)
        #expect(try status(other, other) == .sourceChanged)
        // The attachment of `same.eml` is not in base64, so only its two texts were encoded again.
        #expect(try status(source, same) == .ready)
    }

    @Test func `A changed bundle is refused`() throws {
        _ = try Review.prepare(source: source, output: bundle)
        let review = try folder.read("review/review.json")
        func isRefused() -> Bool { (try? Review.compare(bundle: bundle, current: source, received: source)) == nil }
        #expect(!isRefused())
        let text = String(decoding: review, as: UTF8.self)
        for changed in [text.replacing("\"schema_version\":2", with: "\"schema_version\":true"),
                        text.replacing("}\n", with: ",\"schema_version\":2}\n"), text.replacing("false", with: "true"), ""] {
            #expect(changed != text)
            _ = try folder.write(Array(changed.utf8), "review/review.json")
            #expect(isRefused())
        }
        _ = try folder.write(review, "review/review.json")
        _ = try folder.write(alternative("tampered"), "review/source.eml")
        #expect(isRefused())
    }

    @Test func `Only regular files are read`() throws {
        try FileManager.default.createSymbolicLink(atPath: folder.path("link"), withDestinationPath: source)
        #expect(mkfifo(folder.path("pipe"), 0o600) == 0)
        for name in ["link", "pipe", "missing", "."] {
            #expect(throws: Unavailable.self) { try Review.prepare(source: folder.path(name), output: bundle) }
        }
        #expect(!FileManager.default.fileExists(atPath: bundle))
    }

    @Test func `The command line answers with its status`() throws {
        let other = try folder.write(alternative("other"), "other.eml"), bad = try folder.write(Array("broken".utf8), "bad.eml")
        let prepared = DraftReviewCommand.run(["prepare", "--output", bundle, "--source", source])
        #expect(prepared.status == 0 && prepared.output.contains("\"client_render_verified\":false") && prepared.error.isEmpty)
        let compared = DraftReviewCommand.run(["compare", "--review", bundle, "--current-source", source, "--received", other])
        #expect(compared.status == 2 && compared.output.contains("\"status\":\"content_differs\""))
        let ready = DraftReviewCommand.run(["compare", "--review", bundle, "--current-source", source, "--received", source])
        #expect(ready.status == 0 && ready.output.contains("\"status\":\"ready_for_client_review\""))
        let refused = DraftReviewCommand.run(["prepare", "--source", bad, "--output", folder.path("bad")])
        #expect(refused.status == 1 && refused.output.isEmpty && refused.error.hasPrefix("RENDER_REVIEW_UNAVAILABLE: "))
        #expect(!FileManager.default.fileExists(atPath: folder.path("bad")))
        let odd = DraftReviewCommand.run(["prepare", "--source", folder.path("a\nb"), "--output", bundle])
        #expect(odd.error.filter(\.isNewline).count == 1)
    }

    @Test(arguments: [[], ["prepare"], ["prepare", "--source", "a"], ["prepare", "--source", "a", "--source", "b"], ["prepare", "--source", "a", "--output", ""],
                      ["prepare", "--source", "a", "--output", "b", "c"],
                      ["prepare", "--source", "a", "--output", "b", "--other", "c"], ["compare", "--source", "a", "--output", "b"], ["send"]])
    func `Other arguments are refused`(_ arguments: [String]) {
        let answer = DraftReviewCommand.run(arguments)
        #expect(answer.status == 64 && answer.output.isEmpty && answer.error.contains("usage:"))
    }
}
