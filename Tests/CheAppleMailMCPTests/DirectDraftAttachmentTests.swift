import CheMCPKit
import XCTest
import SQLite3
@testable import CheAppleMailMCP
@testable import MailSQLite

/// #479 — attachments on the direct write: the observed layout, the names, the files that are refused,
/// and the whole attempt on a synthetic store. Only Mail is a stand-in.
final class DirectDraftAttachmentTests: XCTestCase {

    private let allOctets = Data((0...255).map { UInt8($0) })

    /// Outside the refused directories and without a symbolic link in its path, as the check demands (#820).
    private func directory() throws -> URL {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = caches.appendingPathComponent("che-apple-mail-mcp-direct-attachment-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func file(_ name: String, _ bytes: Data, in directory: URL) throws -> String {
        let path = directory.path + "/" + name
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: bytes), name)
        return path
    }

    // MARK: - Message

    private func attachment(_ name: String, _ bytes: Data = Data("x".utf8)) -> DirectDraftAttachment {
        DirectDraftAttachment(name: name, bytes: bytes)
    }

    private func message(_ files: [DirectDraftAttachment], rendered: DirectDraft.RenderedBody) -> Data {
        DirectDraft.buildMessage(fromName: nil, fromAddress: "me@example.org", to: ["a@example.org"], subject: "S",
                                 rendered: rendered, attachments: files, date: Date(timeIntervalSince1970: 1_797_661_620), documentUUID: UUID(),
                                 messageIdLocalPart: UUID(), boundary: UUID(), mailVersion: "16.0 (1)").mime
    }

    private func split(_ mime: Data) throws -> (header: String, body: Data) {
        let end = try XCTUnwrap(mime.range(of: Data("\n\n".utf8)))
        return (String(decoding: mime[..<end.lowerBound], as: UTF8.self), Data(mime[end.upperBound...]))
    }

    private func parts(_ mime: Data) throws -> [MIMEPart] {
        let (header, body) = try split(mime)
        let unfolded = header.replacingOccurrences(of: "\n\t", with: " ").replacingOccurrences(of: "\n ", with: " ")
        let type = try XCTUnwrap(unfolded.components(separatedBy: "\n").first { $0.hasPrefix("Content-Type: ") }).dropFirst("Content-Type: ".count)
        return MIMEParser.parseAllParts(body, headers: ["content-type": String(type)])
    }

    private func withFiles(_ files: [DirectDraftAttachment], body: String = "See files") throws -> Data {
        message(files, rendered: try DirectDraftAttachment.addReferences(to: DirectDraft.plainRendering(body), files: files, quote: nil, format: .plain))
    }

    // spec-example: message-composition / one ASCII file and one Chinese file
    func testOneASCIIFileAndOneChineseFile() throws {
        let files = [attachment("probe.txt", Data("hello\n".utf8)), attachment("申請書（最終版）.pdf", allOctets)]
        let mime = try withFiles(files)
        let source = String(decoding: mime, as: UTF8.self)
        XCTAssertTrue(try split(mime).header.contains("Content-Type: multipart/alternative;"))
        XCTAssertEqual(source.components(separatedBy: "Content-Type: multipart/related;\n\ttype=\"text/html\";").count - 1, 1)
        XCTAssertTrue(source.contains("filename=probe.txt\n"), source)
        XCTAssertTrue(source.contains("filename*=utf-8''%E7%94%B3%E8%AB%8B%E6%9B%B8%EF%BC%88"), source)
        XCTAssertTrue(source.contains("Content-Disposition: attachment;"))

        let all = try parts(mime)
        XCTAssertEqual(all.map(\.contentType), ["text/plain", "text/html", "text/plain", "application/pdf"])
        XCTAssertEqual(all[0].decodedData.filter { $0 != 10 }, Data(), "an empty plain part")
        XCTAssertEqual(all[2].decodedData, Data("hello\n".utf8))
        XCTAssertEqual(all[3].decodedData, allOctets)
        XCTAssertEqual(all[2...].map { Array(($0.filename ?? "").utf8) }, files.map { Array($0.name.utf8) })

        let html = String(decoding: all[1].decodedData, as: UTF8.self)
        let after = try XCTUnwrap(html.range(of: "See files").map { String(html[$0.upperBound...]) })
        let expected = files.map { "<span class=\"Apple-string-attachment\"><object type=\"application/x-apple-msg-attachment\" width=\"64\" data=\"cid:\($0.contentID)\"></object></span>" }
        XCTAssertTrue(after.contains(expected.joined()), after)
        XCTAssertEqual(all[2...].map { $0.headers["content-id"] }, files.map { "<\($0.contentID)>" })
        for line in source.components(separatedBy: "\n") { XCTAssertLessThanOrEqual(line.utf8.count, 998) }

        // The nesting, boundary by boundary.
        func boundary(after type: String) throws -> String {
            let start = try XCTUnwrap(source.range(of: "Content-Type: \(type);")), open = try XCTUnwrap(source.range(of: "boundary=\"", range: start.upperBound..<source.endIndex))
            return String(source[open.upperBound...].prefix { $0 != "\"" })
        }
        let outer = try boundary(after: "multipart/alternative"), inner = try boundary(after: "multipart/related")
        XCTAssertNotEqual(outer, inner)
        let top = source.components(separatedBy: "\n--\(outer)")
        XCTAssertEqual(top.count, 4, "two parts and the end")
        XCTAssertTrue(top[1].contains("Content-Type: text/plain;") && !top[1].contains(inner))
        XCTAssertTrue(top[2].contains("Content-Type: multipart/related;"))
        XCTAssertEqual(top[3], "--\n")
        let related = top[2].components(separatedBy: "\n--\(inner)")
        XCTAssertEqual(related.count, 5, "the HTML, two files and the end")
        XCTAssertTrue(related[1].contains("Content-Type: text/html;"))
        for (part, file) in zip(related[2...3], files) {
            XCTAssertTrue(part.contains("Content-Disposition: attachment;\n\tfilename") && part.contains("Content-Id: <\(file.contentID)>"), part)
        }
        XCTAssertEqual(related[4], "--\n")
    }

    // spec-example: message-composition / file names
    func testFileNames() throws {
        let names = ["a b.txt", "a;b\"c.txt", "a%b'c*.txt", " lead.txt", "報告.pdf", "\u{E9}.txt", "e\u{301}.txt", String(repeating: "名", count: 85)]
        XCTAssertEqual(names.last?.utf8.count, 255)
        let mime = try withFiles(names.map { attachment($0) })
        let read = try parts(mime).dropFirst(2)
        XCTAssertEqual(read.map { Array(($0.filename ?? "").utf8) }, names.map { Array($0.utf8) }, "octet for octet, no normalization")
        let source = String(decoding: mime, as: UTF8.self)
        XCTAssertEqual(source.components(separatedBy: "filename=\"").count - 1, 1)
        for name in names where name != "a b.txt" {
            XCTAssertTrue(source.contains("\tname=\"\(DirectDraft.encodedWords(name))\"\n"), "RFC 2047 in name=: \(name)")
        }
        XCTAssertTrue(source.contains("\tname=\"a b.txt\"\n"))
        XCTAssertTrue(source.contains("filename=\"a b.txt\""))
        XCTAssertEqual(source.components(separatedBy: "filename*=utf-8''").count - 1, names.count - 1)
        for line in source.components(separatedBy: "\n") { XCTAssertLessThanOrEqual(line.utf8.count, 998) }
    }

    // spec-example: message-composition / media types
    func testMediaTypes() throws {
        for (name, type) in [("x.pdf", "application/pdf"), ("x.PNG", "image/png"), ("x.png", "image/png"), ("x.eml", "application/octet-stream"),
                             ("x", "application/octet-stream"), ("x.unknownext", "application/octet-stream")] {
            XCTAssertEqual(attachment(name).contentType, type, name)
        }
        let names = ["x.pdf", "x.png", "x.eml", "x", "x.unknownext"]
        XCTAssertEqual(try parts(withFiles(names.map { attachment($0) })).dropFirst(2).map(\.contentType),
                       ["application/pdf", "image/png"] + Array(repeating: "application/octet-stream", count: 3), "as written")
    }

    func testBase64LinesAndAMessageWithoutFiles() throws {
        let source = String(decoding: try withFiles([attachment("a.bin", Data(repeating: 7, count: 10_000))]), as: UTF8.self)
        let encoded = try XCTUnwrap(source.components(separatedBy: "Content-Id: <").last?.components(separatedBy: "\n\n").dropFirst().first)
        XCTAssertEqual(encoded.components(separatedBy: "\n").map(\.utf8.count).max(), 76)
        let plain = DirectDraft.plainRendering("x")
        let none = String(decoding: message([], rendered: try DirectDraftAttachment.addReferences(to: plain, files: [], quote: nil, format: .plain)), as: UTF8.self)
        XCTAssertFalse(none.contains("multipart/related") || none.contains("Apple-string-attachment"))
        XCTAssertEqual(try DirectDraftAttachment.addReferences(to: plain, files: [], quote: nil, format: .plain), plain)
    }

    // spec-example: message-composition / Markdown and HTML bodies with an attachment
    func testMarkdownAndHTMLBodiesWithAnAttachment() async throws {
        let path = try file("申請書.pdf", allOctets, in: directory())
        for (body, format) in [("**Yes**", BodyFormat.markdown), ("<html><body><p>Yes</p></body></html>", .html)] {
            let (_, refused, outcomes) = try await create([path], body: body, format: format)
            XCTAssertNil(refused)
            XCTAssertEqual(outcomes, ["created"])
            let row = try saved(), first = try XCTUnwrap(row.emlx.firstIndex(of: 10))
            let all = try parts(Data(row.emlx[(first + 1)...].prefix(row.size)))
            XCTAssertEqual(all.map(\.contentType), ["text/plain", "text/html", "application/pdf"])
            XCTAssertEqual(String(decoding: all[0].decodedData, as: UTF8.self).trimmingCharacters(in: .newlines), "Yes")
            XCTAssertEqual(all[2].decodedData, allOctets)
            let html = String(decoding: all[1].decodedData, as: UTF8.self)
            let id = try XCTUnwrap(all[2].headers["content-id"]).trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
            let yes = try XCTUnwrap(html.range(of: "Yes")), end = try XCTUnwrap(html.range(of: "</body>"))
            let reference = try XCTUnwrap(html.range(of: "data=\"cid:\(id)\""))
            XCTAssertTrue(yes.upperBound < reference.lowerBound && reference.upperBound < end.lowerBound, html)
        }
    }

    // MARK: - Files

    private func refusal(_ paths: [String], denyRoots: [String] = []) async -> String? {
        do { _ = try await IMAPMIMEDraftAttachment.validate(paths, alsoRefusing: denyRoots); return nil }
        catch MailError.invalidParameter(let why) { return why }
        catch { return "\(error)" }
    }

    /// The early check of the allowed directories must not refuse a path that the check of every composing tool
    /// accepts (#479 verify round 8), and a refused directory is refused in every spelling.
    func testEverySpellingThatTheSharedCheckAccepts() async throws {
        let dir = try directory(), nfc = "caf\u{E9}", nfd = "cafe\u{301}"
        for name in ["in", nfc] { try FileManager.default.createDirectory(atPath: dir.path + "/" + name, withIntermediateDirectories: false) }
        let root = dir.path + "/in", accented = dir.path + "/" + nfc
        for path in [root + "/a.txt", root + "/\u{301}a.txt", accented + "/a.txt"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data("x".utf8)), path)
        }
        var cases: [(name: String, root: String, path: String)] = [
            ("as it is", root, root + "/a.txt"),
            ("two slashes before the directory", root, dir.path + "//in/a.txt"),
            ("two slashes before the name", root, root + "//a.txt"),
            ("two slashes at the start", root, "/" + root + "/a.txt"),
            ("a root that ends in a slash", root + "/", root + "/a.txt"),
            ("a root with two slashes", dir.path + "//in", root + "/a.txt"),
            ("the root of the volume", "/", root + "/a.txt"),
            ("a name that starts with a combining mark", root, root + "/\u{301}a.txt"),
            ("a composed root, a decomposed path", accented, dir.path + "/" + nfd + "/a.txt"),
            ("a decomposed root, a composed path", dir.path + "/" + nfd, accented + "/a.txt"),
        ]
        if FileManager.default.fileExists(atPath: dir.path + "/IN/a.txt") {   // a volume that ignores case
            cases.append(("another case", root, dir.path + "/IN/a.txt"))
        }
        let previous = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        defer { if let previous { setenv("MAIL_MCP_ATTACHMENT_ROOTS", previous, 1) } else { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") } }
        for c in cases {
            setenv("MAIL_MCP_ATTACHMENT_ROOTS", c.root, 1)
            var shared = true
            do { try await MailController.shared.validateAttachmentPaths([c.path]) } catch { shared = false }
            let imap = await refusal([c.path])
            let (text, refused, _) = try await create([c.path])
            if c.name == "another case" {
                // The shared check compares the allowed directories by spelling too; whatever it says, both say it.
                XCTAssertEqual(imap == nil, shared, c.name)
                XCTAssertEqual(text != nil, shared, c.name)
            } else {
                XCTAssertTrue(shared, "\(c.name): the shared check")
                XCTAssertNil(imap, "\(c.name): transport imap")
                XCTAssertNotNil(text, "\(c.name): direct write: \(refused ?? "")")
            }
            unsetenv("MAIL_MCP_ATTACHMENT_ROOTS")
            let denied = await refusal([c.path], denyRoots: [c.root])
            XCTAssertTrue(denied?.contains("stands under the sensitive directory") == true, "\(c.name): \(denied ?? "accepted")")
        }
    }

    /// An allowed directory in another spelling is asked again when the file is read (#479 verify round 15).
    func testAnAllowedDirectoryThatIsRenamedBeforeTheRead() async throws {
        let dir = try directory(), inner = dir.path + "/in"
        try FileManager.default.createDirectory(atPath: inner, withIntermediateDirectories: false)
        XCTAssertTrue(FileManager.default.createFile(atPath: inner + "/a.txt", contents: Data("x".utf8)))
        try XCTSkipUnless(FileManager.default.fileExists(atPath: dir.path + "/IN"), "a volume that tells the cases apart")
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", inner, 1)
        defer { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") }
        let other = try await IMAPMIMEDraftAttachment.validate([dir.path + "/IN/a.txt"])[0]
        let written = try await IMAPMIMEDraftAttachment.validate([inner + "/a.txt"])[0]
        XCTAssertEqual(try other.read(), Data("x".utf8))
        let rename = { XCTAssertEqual(Darwin.rename(inner, dir.path + "/In"), 0) }
        XCTAssertThrowsError(try other.read(afterReading: rename), "after the last octet")
        XCTAssertTrue(other.isUnchanged, "the file itself and its times are as before")
        XCTAssertThrowsError(try other.read(), "before the file is opened")
        XCTAssertEqual(try written.read(), Data("x".utf8), "the path is written under the allowed directory")
    }

    /// Where a composed and a decomposed name are two directories, only the configured one is allowed (#479 verify
    /// round 13). No volume of a Mac keeps them apart, so what a path stands for is given here.
    func testAnotherSpellingOfAnAllowedDirectoryMustBeThatDirectory() {
        let nfc = "/x/caf\u{E9}", nfd = "/x/cafe\u{301}"
        func isAllowed(_ path: String, _ root: String, _ ids: [String: UInt64]) -> Bool {
            MailController.isAllowed(path, by: [root]) { asked in ids[Data(asked.utf8).base64EncodedString()].map { .init(device: 1, inode: $0) } }
        }
        func key(_ path: String) -> String { Data(path.utf8).base64EncodedString() }
        let apart = [key(nfc): UInt64(1), key(nfd): 2], one = [key(nfc): UInt64(1), key(nfd): 1]
        for slash in ["", "/"] {
            XCTAssertTrue(isAllowed(nfd + "/a.txt", nfc + slash, [nfc + slash, nfd].reduce(into: [:]) { $0[key($1)] = 1 }), "one directory")
            XCTAssertFalse(isAllowed(nfd + "/a.txt", nfc + slash, [key(nfc + slash): 1, key(nfd): 2]), "two directories")
            XCTAssertFalse(isAllowed(nfd + "/a.txt", nfc + slash, [:]), "neither can be examined")
            XCTAssertTrue(isAllowed(nfc + "/a.txt", nfc + slash, [:]), "the same octets need no look")
        }
        XCTAssertFalse(isAllowed("/x/other/a.txt", nfc, one))
        XCTAssertFalse(isAllowed(nfd, nfc, apart))
    }

    /// What is wrong with a file in an allowed directory is told, also when the directory is written in another
    /// letter case (#479 verify round 10).
    func testAMissingFileInAnAllowedDirectoryInAnotherCase() async throws {
        let dir = try directory()
        try FileManager.default.createDirectory(atPath: dir.path + "/in", withIntermediateDirectories: false)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: dir.path + "/IN"), "a volume that tells the cases apart")
        let previous = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", dir.path + "/in", 1)
        defer { if let previous { setenv("MAIL_MCP_ATTACHMENT_ROOTS", previous, 1) } else { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") } }
        let why = await refusal([dir.path + "/IN/none.txt"])
        XCTAssertEqual(why, "'none.txt' not found")
    }

    /// create_draft refuses its extra directories without being told to. The file need not exist.
    func testTheExtraRefusedDirectoriesAreTheDefault() async throws {
        let before = try snapshot()
        let path = NSHomeDirectory() + "/Library/Messages/che-mail-mcp-none-\(UUID().uuidString).txt"
        let (_, refused, outcomes) = try await create([path], body: "**x**", format: .markdown,
                                                      mail: FakeDirectDraftMail { _ in XCTFail("no upload") }, denyRoots: nil)
        XCTAssertTrue(refused?.contains("sensitive directory '\(NSHomeDirectory())/Library/Messages'") == true, refused ?? "accepted")
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        XCTAssertEqual(try snapshot(), before)
    }

    /// A path outside the allowed directories is not followed through a link to find out whether it leads into
    /// one (#479 verify round 9): the reason is the same whatever the link leads to.
    func testAPathOutsideTheAllowedDirectoriesIsNotResolved() async throws {
        let dir = try directory(), root = dir.path + "/in"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false)
        XCTAssertTrue(FileManager.default.createFile(atPath: root + "/a.txt", contents: Data("x".utf8)))
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/way", withDestinationPath: root)
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/broken", withDestinationPath: root + "/none")
        let previous = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", root, 1)
        defer { if let previous { setenv("MAIL_MCP_ATTACHMENT_ROOTS", previous, 1) } else { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") } }
        for path in ["/way/a.txt", "/way/none.txt", "/broken/a.txt", "/none/a.txt"] {
            let why = await refusal([dir.path + path])
            XCTAssertEqual(why, "attachment 1 is outside the directories that MAIL_MCP_ATTACHMENT_ROOTS allows", path)
        }
    }

    func testTheExtraRefusedDirectories() async throws {
        let dir = try directory(), inside = dir.appendingPathComponent("Messages")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: false)
        let path = try file("chat.db", Data("x".utf8), in: inside)
        let allowed = await refusal([path]), refused = await refusal([path], denyRoots: [inside.path])
        XCTAssertNil(allowed)
        XCTAssertTrue(refused?.contains("sensitive directory") == true, refused ?? "accepted")
        let home = NSHomeDirectory()
        XCTAssertEqual(DirectDraftAttachment.refusedDirectories, [
            "Mail", "Containers/com.apple.mail", "Messages", "Safari", "Containers/com.apple.Safari", "Application Support/AddressBook", "Calendars",
            "Group Containers/group.com.apple.calendar",
        ].map { "\(home)/Library/\($0)" })
    }

    // MARK: - The whole attempt

    private var store: FixtureDraftStore!
    private var originalOverride: String?
    private var hostAllowRoots: String?

    override func setUpWithError() throws {
        // The fixtures stand in the caches directory, whatever this computer allows.
        hostAllowRoots = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        unsetenv("MAIL_MCP_ATTACHMENT_ROOTS")
        AttachmentHomeRule.homeOverride = "/no-home"   // and that is in Library
        store = try FixtureDraftStore()
        originalOverride = EnvelopeIndexReader.mailStoragePathOverride
        EnvelopeIndexReader.mailStoragePathOverride = store.mailRoot.path
    }

    override func tearDown() {
        EnvelopeIndexReader.mailStoragePathOverride = originalOverride
        AttachmentHomeRule.homeOverride = nil
        if let hostAllowRoots { setenv("MAIL_MCP_ATTACHMENT_ROOTS", hostAllowRoots, 1) }
        store?.remove()
        store = nil
        super.tearDown()
    }

    private func create(_ paths: [String], body: String = "See files", format: BodyFormat = .plain, mail: FakeDirectDraftMail? = nil,
                        reply: DirectDraftReply.Request? = nil, bcc: [String]? = nil, denyRoots: [String]? = [], gui: (() throws -> String)? = nil,
                        configure: (inout DirectDraftPath) -> Void = { _ in }) async throws -> (text: String?, refusal: String?, outcomes: Set<String>) {
        var path = DirectDraftPath(
            controller: mail ?? FakeDirectDraftMail { [store] rowId in try store!.markUploaded(rowId) },
            reader: try EnvelopeIndexReader(databasePath: store.databasePath, accountMapping: [FixtureDraftStore.account: FixtureDraftStore.sender]),
            enabled: true, databasePath: store.databasePath, mailInfoPlist: store.mailInfoPlist.path)
        path.macOSMajorVersion = 27
        path.accountUUIDs = { _ in [FixtureDraftStore.account] }
        path.accountSignatureIDs = { _ in [] }
        path.prefersTraditionalChinese = { false }
        if let denyRoots { path.refusedAttachmentDirectories = denyRoots }
        configure(&path)
        let ready = path, csv = store.root.appendingPathComponent("timing-\(UUID().uuidString).csv").path
        var text: String?, refused: String?
        do {
            text = try await DirectDraftPath.createDraft(
                csvPath: csv, directEnabled: true, format: format, isReply: reply != nil,
                direct: {
                    await ready.attempt(to: ["ann@example.invalid"], subject: "S", body: body, cc: nil, bcc: bcc, attachments: paths,
                                        format: format, fromAddress: FixtureDraftStore.sender, reply: reply)
                },
                gui: { if let gui { return try gui() }; XCTFail("no GUI call"); return "GUI" })
        } catch MailError.invalidParameter(let why) { refused = why } catch let error as MailError { refused = error.localizedDescription } catch is CancellationError { refused = "cancelled" }
        return (text, refused, Set(try TimingRow.read(csv).direct.map { $0.outcome }))
    }

    /// The flags and size columns of the newest message, and its file.
    private func saved() throws -> (flags: Int64, size: Int, emlx: Data) {
        var db: OpaquePointer?, st: OpaquePointer?
        defer { sqlite3_finalize(st); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(store.databasePath, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT ROWID, flags, size FROM messages ORDER BY ROWID DESC LIMIT 1", -1, &st, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_step(st), SQLITE_ROW)
        let name = "/\(sqlite3_column_int64(st, 0)).emlx"
        let file = try XCTUnwrap(store.emlxFiles().first { $0.hasSuffix(name) })
        return (sqlite3_column_int64(st, 1), Int(sqlite3_column_int64(st, 2)), try Data(contentsOf: store.mailRoot.appendingPathComponent(file)))
    }

    // spec-example: message-composition / flag and size
    func testFlagAndSize() async throws {
        let dir = try directory()
        let one = try file("a.txt", Data("hello\n".utf8), in: dir), two = try file("申請書.pdf", allOctets, in: dir)
        try store.exec("CREATE TABLE attachments (ROWID INTEGER PRIMARY KEY, message, attachment_id, name); INSERT INTO attachments VALUES (1, 1, '2', 'old.pdf');")
        let table = try contents(["attachments"])
        for paths in [[], [one], [one, two]] {
            let (text, refused, outcomes) = try await create(paths)
            XCTAssertNil(refused)
            XCTAssertEqual(outcomes, ["created"], text ?? "")
            let row = try saved()
            XCTAssertEqual(row.flags, DirectDraft.draftFlags | (paths.isEmpty ? 0 : 0x400))
            XCTAssertEqual(row.flags & 0x400, paths.isEmpty ? 0 : 0x400, "the bit itself, whatever the base value")
            let plist = try XCTUnwrap(row.emlx.range(of: Data("<?xml".utf8), options: .backwards)).lowerBound
            let keys = try PropertyListSerialization.propertyList(from: Data(row.emlx[plist...]), format: nil) as? [String: Any]
            XCTAssertEqual((keys?["flags"] as? NSNumber)?.int64Value, row.flags, "the plist carries the same flags")
            let first = try XCTUnwrap(row.emlx.firstIndex(of: 10))
            XCTAssertEqual(plist - (first + 1), row.size, "the octets between the first line and the plist")
            XCTAssertEqual(Int(String(decoding: row.emlx[..<first], as: UTF8.self).trimmingCharacters(in: .whitespaces)), row.size)
            let mime = Data(row.emlx[(first + 1)...].prefix(row.size))
            XCTAssertEqual(try parts(mime).dropFirst(2).map(\.decodedData), try paths.map { try Data(contentsOf: URL(fileURLWithPath: $0)) })
        }
        let all = FileManager.default.enumerator(atPath: store.mailRoot.path)?.allObjects as? [String] ?? []
        XCTAssertFalse(all.contains { $0.contains("Attachments") })
        XCTAssertEqual(try contents(["attachments"]), table)
    }

    // spec-example: message-composition / the attachment caveat of create_draft
    func testTheAttachmentCaveatOfCreateDraft() async throws {
        let tool = try XCTUnwrap(CheAppleMailMCPServer.defineTools().first { $0.name == "create_draft" })
        let text = try XCTUnwrap(tool.description)
        let start = try XCTUnwrap(text.range(of: "The opt-in direct write also writes attachments")).lowerBound
        let caveat = text[start...].prefix(1_900)
        for part in ["#479", "#480", "10 MiB", "15 MiB", "NOT YET RUN AGAINST A REAL MAIL STORE", "without a restart", "editable",
                     "draft=1", "headers", "quote wrapper", "integrity check", "sending it from Mail", "copy of each file", "strict form"] {
            XCTAssertTrue(caveat.contains(part), "missing \(part): \(caveat)")
        }
        for statement in ["with its headers, body and files unchanged", "without a quote wrapper (type=cite) other than the quote of a reply",
                          "Mail's own copy of each file under its Attachments folder, which is not written"] {
            XCTAssertTrue(caveat.contains(statement), statement)
        }
        let dir = try directory()
        let result = try await create([file("a.txt", Data("hello\n".utf8), in: dir), file("b.bin", allOctets, in: dir)]).text
        XCTAssertTrue(result?.contains("2 attachments") == true && result?.contains("262 octets") == true, result ?? "")
    }

    /// Every row of the tables, cell by cell with its type and octets.
    private func contents(_ tables: [String]) throws -> [String: [[String]]] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open_v2(store.databasePath, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        var all: [String: [[String]]] = [:]
        for table in tables {
            var st: OpaquePointer?
            defer { sqlite3_finalize(st) }
            XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT * FROM \(table) ORDER BY rowid", -1, &st, nil), SQLITE_OK, table)
            var rows: [[String]] = []
            while sqlite3_step(st) == SQLITE_ROW {
                rows.append((0..<sqlite3_column_count(st)).map { column in
                    let type = sqlite3_column_type(st, column)
                    let bytes = sqlite3_column_blob(st, column).map { Data(bytes: $0, count: Int(sqlite3_column_bytes(st, column))) } ?? Data()
                    return "\(type):\(bytes.base64EncodedString())"
                })
            }
            all[table] = rows
        }
        return all
    }

    /// What reversing a write restores (#628 names the rest), and the octets of every message file.
    private func snapshot() throws -> [String: [[String]]] {
        var all = try contents(try Array(store.rowCounts().keys))
        all["files"] = try store.emlxFiles().sorted().map { [$0, try Data(contentsOf: store.mailRoot.appendingPathComponent($0)).base64EncodedString()] }
        return all
    }

    // spec-example: message-composition / a failed upload request removes a draft with attachments
    func testAFailedUploadRequestRemovesADraftWithAttachments() async throws {
        let path = try file("申請書.pdf", allOctets, in: directory())
        _ = try await create([])   // a draft that was there before
        let before = try snapshot(), files = store.emlxFiles()
        var calls = 0
        let mail = FakeDirectDraftMail { _ in throw MailError.scriptFailed(message: "fixture", code: -1) }
        let (text, refused, outcomes) = try await create([path], mail: mail, gui: { calls += 1; return "GUI" })
        XCTAssertNil(refused)
        XCTAssertTrue(text?.hasPrefix("GUI") == true)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(outcomes, ["fell_back:trigger"])
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(store.emlxFiles(), files)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), allOctets)
    }

    /// A home directory with a file `f.txt` in each of these directories, and `.netrc`.
    private func home() throws -> String {
        let home = try directory().path
        for name in ["Documents", "Documents/.git", "Library", "Library/Preferences", "Library/Messages", "Library/CloudStorage/Dropbox/.x",
                     "Library/Mobile Documents/com~apple~CloudDocs/a", "Library/Mobile Documents/iCloud~x/Documents", ".config/x"] {
            try FileManager.default.createDirectory(atPath: home + "/" + name, withIntermediateDirectories: true)
            _ = try file(name + "/f.txt", Data("x".utf8), in: URL(fileURLWithPath: home))
        }
        _ = try file(".netrc", Data("x".utf8), in: URL(fileURLWithPath: home))
        for (link, target) in [("Documents/dir", ".config"), ("Documents/file.txt", "Library/Preferences/f.txt"), ("Documents/gone", ".none/f.txt"),
                               ("Documents/missing", ".config/none"), ("Documents/chain", "Documents/missing"), (".config/open.txt", "Documents/f.txt")] {
            try FileManager.default.createSymbolicLink(atPath: home + "/" + link, withDestinationPath: home + "/" + target)
        }
        try FileManager.default.createSymbolicLink(atPath: home + "/Documents/relative", withDestinationPath: "../.none/f.txt")
        AttachmentHomeRule.homeOverride = home
        return home
    }

    // spec-example: message-composition / files of the home directory
    func testFilesOfTheHomeDirectory() async throws {
        let home = try home(), why = "stands in the Library folder or in a hidden folder of the home directory"
        for open in ["Documents/f.txt", "Documents/.git/f.txt", "Library/CloudStorage/Dropbox/.x/f.txt", "Library/Mobile Documents/com~apple~CloudDocs/a/f.txt"] {
            let (_, refused, outcomes) = try await create([home + "/" + open])
            XCTAssertNil(refused, open)
            XCTAssertEqual(outcomes, ["created"], open)
            let imap = await refusal([home + "/" + open])
            XCTAssertNil(imap, open)
        }
        let before = try snapshot()
        var closed = ["Library/f.txt", "Library/Preferences/f.txt", "Library/Messages/f.txt", "Library/Mobile Documents/iCloud~x/Documents/f.txt", ".config/x/f.txt",
                      ".netrc", ".none/f.txt", "Library/none.txt", "Documents/dir/x/f.txt", "Documents/file.txt", "Documents/../.netrc",
                      "Documents/gone", "Documents/missing", "Documents/chain", "Documents/relative", ".netrc/none", "Library/" + String(repeating: "a", count: 300)]
        // By number: the file system has another name for each file and directory.
        for name in [".netrc", "Library/Messages/f.txt", ".config"] {
            var info = stat()
            XCTAssertEqual(stat(home + "/" + name, &info), 0)
            closed.append("/.vol/\(info.st_dev)/\(info.st_ino)" + (name == ".config" ? "/x/f.txt" : ""))
        }
        if FileManager.default.fileExists(atPath: home + "/LIBRARY") { closed += ["LIBRARY/Preferences/f.txt", ".CONFIG/x/f.txt"] }
        for path in closed.map({ $0.hasPrefix("/") ? $0 : home + "/" + $0 }) {
            for (format, bcc) in [(BodyFormat.plain, nil), (.plain, ["b@example.invalid"]), (.markdown, nil)] as [(BodyFormat, [String]?)] {
                let (_, refused, outcomes) = try await create([home + "/Documents/f.txt", path], format: format, mail: FakeDirectDraftMail { _ in XCTFail("no upload") },
                                                              bcc: bcc, gui: { XCTFail("the GUI path would attach \(path)"); return "GUI" })
                XCTAssertTrue(refused?.contains("attachment 2 \(why)") == true, "\(path): \(refused ?? "accepted")")
                for told in ["imap", "GUI", "f.txt", "netrc", home] { XCTAssertFalse(refused?.contains(told) == true, "\(path): \(refused ?? "")") }
                XCTAssertEqual(outcomes, ["not_attempted:attachments"], path)
            }
            let imap = await refusal([home + "/Documents/f.txt", path])
            XCTAssertTrue(imap?.contains("attachment 2 \(why)") == true, "\(path): \(imap ?? "accepted")")
        }
        // No name leads there: refused, whatever stands behind it.
        for path in ["/dev/fd/0", "/.nofollow" + home + "/.netrc", "/.nofollow" + home + "/Documents/f.txt"] {
            let (_, refused, _) = try await create([path], gui: { XCTFail("no GUI path for \(path)"); return "GUI" })
            XCTAssertTrue(refused?.contains("the place of attachment 1 could not be examined") == true, "\(path): \(refused ?? "accepted")")
        }
        XCTAssertEqual(try snapshot(), before)
        // Refused for what they are, and a plain call goes on: nothing closed is behind them.
        for (path, says) in [(".config/open.txt", "'open.txt' is reached through a symbolic link"), ("Documents/none.txt", "'none.txt' not found"),
                             ("Documents/" + String(repeating: "a", count: 300), "must have 1 to 255 octets")] {
            let (text, _, _) = try await create([home + "/" + path], gui: { "GUI" })
            XCTAssertTrue(text?.hasPrefix("GUI") == true && text?.contains(says) == true, "\(path): \(text ?? "refused")")
        }
    }

    // spec-example: message-composition / a directory that becomes a link into a closed one
    func testADirectoryThatBecomesALinkIntoAClosedOne() async throws {
        for gate in ["during the check", "during the check, markdown", "after it", "after the write"] {
            let home = try home(), moved = home + "/Documents/mv"
            try FileManager.default.createDirectory(atPath: moved, withIntermediateDirectories: false)
            _ = try file("Documents/mv/f.txt", Data("x".utf8), in: URL(fileURLWithPath: home))
            let move: @Sendable () -> Void = {
                guard rename(moved, home + "/.config/mv") == 0 else { return }
                XCTAssertEqual(symlink(home + "/.config/mv", moved), 0)
            }
            let before = try snapshot()
            let mail = FakeDirectDraftMail { _ in move(); throw MailError.scriptFailed(message: "fixture", code: -1) }
            let (_, refused, _) = try await create([moved + "/f.txt"], format: gate.hasSuffix("markdown") ? .markdown : .plain, mail: mail, gui: { XCTFail("\(gate): the GUI path would attach it"); return "GUI" }, configure: {
                if gate.hasPrefix("during the check") { $0.isOnLocalVolume = { move(); return IMAPMIMEDraftAttachment.isOnLocalVolume($0) } }
                if gate == "after it" { $0.attachmentsAccepted = move; $0.macOSMajorVersion = 26 }
            })
            XCTAssertTrue(refused?.contains("stands in the Library folder or in a hidden folder") == true, "\(gate): \(refused ?? "accepted")")
            XCTAssertFalse(refused?.contains("transport") == true, "no other way is named: \(refused ?? "")")
            XCTAssertEqual(refused?.contains("an upload Mail may already have begun"), gate == "after the write", refused ?? "")
            XCTAssertEqual(try snapshot(), before, gate)
        }
    }

    // spec-example: message-composition / an allowed directory inside a closed one
    func testAnAllowedDirectoryInsideAClosedOne() async throws {
        let home = try home()
        for (root, path, isOpen) in [
            (".config", ".config/x/f.txt", true), ("Library/Preferences", "Library/Preferences/f.txt", true), ("Library", "Library/Preferences/f.txt", true),
            ("Library", "Library/Messages/f.txt", false), ("Library/Messages", "Library/Messages/f.txt", false), ("", "Library/Preferences/f.txt", false),
            ("", ".netrc", false), ("", "Documents/f.txt", true), (".config", "Documents/f.txt", false), (".none", ".config/x/f.txt", false),
        ] {
            setenv("MAIL_MCP_ATTACHMENT_ROOTS", home + "/" + root, 1)
            defer { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") }
            let refused = await refusal([home + "/" + path])
            XCTAssertEqual(refused == nil, isOpen, "\(root) and \(path): \(refused ?? "accepted")")
        }
    }

    // spec-example: message-composition / a directory that moves into a closed one
    func testADirectoryThatMovesIntoAClosedOne() async throws {
        let home = try home(), before = try snapshot()
        let (_, refused, outcomes) = try await create([home + "/Documents/.git/f.txt"], mail: FakeDirectDraftMail { _ in XCTFail("no upload") },
                                                      gui: { XCTFail("no GUI path"); return "GUI" }, configure: {
            // The path stays what it was; the place it names is now another one.
            $0.attachmentRead = { AttachmentHomeRule.homeOverride = home + "/Documents" }
        })
        XCTAssertTrue(refused?.contains("changed or became unreadable") == true, refused ?? "accepted")
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        XCTAssertEqual(try snapshot(), before)
    }

    // spec-example: message-composition / files that are refused
    func testFilesThatAreRefused() async throws {
        let dir = try directory(), x = Data("x".utf8)
        let good = try file("good.txt", x, in: dir)
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/link.txt", withDestinationPath: good)
        let hard = try file("hard.txt", x, in: dir)
        try FileManager.default.linkItem(atPath: hard, toPath: dir.path + "/hard2.txt")
        let big = try file("big.bin", Data(count: 10 * 1_048_576 + 1), in: dir)
        let eight = try ["e1.bin", "e2.bin"].map { try file($0, Data(count: 8 * 1_048_576), in: dir) }
        let denied = dir.appendingPathComponent("denied")
        try FileManager.default.createDirectory(at: denied, withIntermediateDirectories: false)
        let secret = try file("s.txt", x, in: denied)
        _ = try file("big.bin", Data(count: 10 * 1_048_576 + 1), in: denied)
        try FileManager.default.createDirectory(at: denied.appendingPathComponent("sub"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/way", withDestinationPath: denied.path)
        try FileManager.default.createDirectory(atPath: dir.path + "/target", withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/linked", withDestinationPath: dir.path + "/target")
        let before = try snapshot(), files = store.emlxFiles()
        let cases: [(name: String, paths: [String], says: String)] = [
            ("relative", [good, "good.txt"], "attachment 2 has no absolute path"), ("missing", [dir.path + "/none.txt"], "none.txt' not found"), ("directory", [dir.path], "not a regular file"),
            ("symbolic link", [dir.path + "/link.txt"], "'link.txt' is reached through a symbolic link"), ("hard link", [hard], "'hard.txt' has more than one hard link"),
            ("too big", [big], "'big.bin' is larger than 10 MiB"), ("together too big", eight, "larger than 15 MiB together"),
            ("refused directory", [good, secret], "sensitive directory"), ("a colon under a refused directory", [denied.path + "/a:b"], "attachment 1 stands under the sensitive directory"),
            ("a line separator under a refused directory", [denied.path + "/a\u{2028}b"], "attachment 1 stands under the sensitive directory"),
            ("missing, then one written under a refused link", [dir.path + "/none.txt", dir.path + "/linked/s.txt"], "attachment 2 stands under the sensitive directory"),
            ("a line separator in a usable directory", [dir.path + "/a\u{2028}b"], "the name of attachment 1 holds a control character or a line separator"),
            ("a slash at the end of a refused directory", [dir.path + "//denied/"], "attachment 1 stands under the sensitive directory"),
            ("too long", ["/" + String(repeating: "a/", count: 100_000) + "x"], "the path of attachment 1 is too long"), ("relative, then one under a refused directory", ["s.txt", secret], "attachment 2 stands under the sensitive directory"),
            ("too big under a refused directory", [denied.path + "/big.bin"], "sensitive directory"),
            ("missing under a refused directory", [denied.path + "/none.txt"], "sensitive directory"),
            ("directory under a refused directory", [denied.path + "/sub"], "sensitive directory"),
            ("through a link into a refused directory", [dir.path + "/way/s.txt"], "symbolic link"), ("dot components", [dir.path + "/x/../denied/s.txt"], "'..' component"),
            ("missing, then one under a refused directory", [dir.path + "/none.txt", denied.path + "/none.txt"], "sensitive directory"),
            ("51 paths", Array(repeating: good, count: 51), "at most 50"), ("a name with a colon", [dir.path + "/a:b"], "colon"), ("a backslash", [dir.path + "/a\\b"], "backslash"),
            ("a bidirectional control", [dir.path + "/a\u{202E}b"], "bidirectional control"), ("an encoded word", [dir.path + "/=?utf-8?q?a?="], "both =? and ?="),
        ]
        let otherCase = denied.path.replacingOccurrences(of: "denied", with: "DENIED")
        let sameDirectory = FileManager.default.fileExists(atPath: otherCase)   // only on a volume that ignores case
        for c in cases + (sameDirectory ? [("refused directory, other case", [otherCase + "/s.txt"], "sensitive directory")] : []) {
            let mail = FakeDirectDraftMail { _ in XCTFail("\(c.name): no upload") }
            let (_, refused, outcomes) = try await create(c.paths, body: "**x**", format: .markdown, mail: mail, denyRoots: [denied.path, dir.path + "/linked"])
            XCTAssertTrue(refused?.contains(c.says) == true, "\(c.name): \(refused ?? "accepted")")
            XCTAssertTrue(refused?.contains("attachment") == true && refused?.contains("IMAP attachment") == false, refused ?? "")
            XCTAssertEqual(outcomes, ["not_attempted:attachments"], c.name)
            if c.name.contains("under a refused") { for told in ["MiB", "not found", "not a regular"] { XCTAssertFalse(refused?.contains(told) == true, refused ?? "") } }
        }
        // A volume that is not of this computer, through the tool's own path.
        let (_, network, outcomes) = try await create([good], body: "**x**", format: .markdown, mail: FakeDirectDraftMail { _ in XCTFail("no upload") }, configure: {
            $0.isOnLocalVolume = { _ in false }
        })
        XCTAssertTrue(network?.contains("'good.txt' is not on a volume of this computer") == true, network ?? "accepted")
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        // A missing file here before one on another volume.
        let far = dir.appendingPathComponent("far")
        try FileManager.default.createDirectory(at: far, withIntermediateDirectories: false)
        let inode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: far.path)[.systemFileNumber] as? UInt64)
        for paths in [[dir.path + "/none.txt", far.path + "/x.txt"], [far.path + "/x.txt", dir.path + "/none.txt"], [far.path + "/no/such/x.txt"]] {
            do {
                _ = try await IMAPMIMEDraftAttachment.validate(paths, localVolumesOnly: true) { descriptor in
                    var info = stat()
                    return fstat(descriptor, &info) == 0 && UInt64(info.st_ino) != inode
                }
                XCTFail("accepted")
            } catch MailError.invalidParameter(let why) { XCTAssertEqual(why, "'x.txt' is not on a volume of this computer") }
        }
        // transport imap stops at the first path it refuses, as it did: the second one is not looked at.
        let first = await refusal([dir.path + "/none.txt", secret], denyRoots: [denied.path])
        XCTAssertEqual(first, "'none.txt' not found")
        // The root itself can be a refused directory, under another name.
        try FileManager.default.createSymbolicLink(atPath: dir.path + "/root", withDestinationPath: "/")
        let underRoot = await refusal([good], denyRoots: [dir.path + "/root"])
        XCTAssertEqual(underRoot, "attachment 1 stands under the sensitive directory '\(dir.path)/root'")
        for (path, root, isUnder) in [("/a/b", "/a", true), ("/a/b", "/a/", true), ("/a/b", "/a//", true), ("/a", "/a/", true), ("/a/b", "/", true),
                                      ("/ab", "/a", false), ("/ab", "/a/", false), ("/a", "", false), ("/a//b", "/a", true), ("//a/b", "/a", true), ("/a/\u{301}b", "/a", true), ("/docs/x", "docs", false)] {
            XCTAssertEqual(MailController.path(path, isUnder: root), isUnder, "\(path) under \(root)")
        }
        // Outside the allowed directories, a missing file and an existing one are told the same.
        let allowed = dir.appendingPathComponent("allowed").path
        let previous = getenv("MAIL_MCP_ATTACHMENT_ROOTS").map { String(cString: $0) }
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", allowed, 1)
        defer { if let previous { setenv("MAIL_MCP_ATTACHMENT_ROOTS", previous, 1) } else { unsetenv("MAIL_MCP_ATTACHMENT_ROOTS") } }
        for root in [dir.path, dir.path + "/", "/"] {
            setenv("MAIL_MCP_ATTACHMENT_ROOTS", root, 1)
            let why = await refusal([good]), denies = await refusal([secret], denyRoots: [denied.path])
            XCTAssertNil(why, root)
            XCTAssertTrue(denies?.contains("sensitive directory") == true, "an allowed root does not lift a refused one")
        }
        setenv("MAIL_MCP_ATTACHMENT_ROOTS", allowed, 1)
        for path in [good, dir.path + "/none.txt", dir.path + "/sub-none/none.txt", hard] {
            let why = await refusal([path])
            XCTAssertEqual(why, "attachment 1 is outside the directories that MAIL_MCP_ATTACHMENT_ROOTS allows")
            let (_, refused, codes) = try await create([path], body: "**x**", format: .markdown, mail: FakeDirectDraftMail { _ in XCTFail("no upload") })
            XCTAssertTrue(refused?.contains("attachment 1 is outside") == true, refused ?? "accepted")
            XCTAssertEqual(codes, ["not_attempted:attachments"])
        }
        XCTAssertEqual(try snapshot(), before)
        XCTAssertEqual(store.emlxFiles(), files)
    }

    // spec-example: message-composition / a call that is cancelled while its files are read
    func testACallThatIsCancelledWhileItsFilesAreRead() async throws {
        let dir = try directory()
        let path = try file("a.txt", Data("hello".utf8), in: dir), empty = try file("empty.txt", Data(), in: dir)
        let before = try snapshot()
        let cancel: @Sendable () -> Void = { withUnsafeCurrentTask { $0?.cancel() } }
        for (name, paths, when) in [("before", [path], 0), ("before, and replaced", [path], 3), ("empty", [empty], 0), ("after the last octet", [path], 1), ("after an empty file", [empty], 1), ("before the write", [path], 2)] {
            nonisolated(unsafe) let test = self   // This test does nothing else with it until the call has ended.
            let call = Task { try await test.create(paths, mail: FakeDirectDraftMail { _ in XCTFail("\(name): no upload") }, configure: { direct in
                switch when {
                case 0: direct.prepareWriter = { _ in cancel() }
                case 1: direct.attachmentRead = cancel
                case 3: direct.prepareWriter = { _ in try? Data("other".utf8).write(to: URL(fileURLWithPath: path), options: .atomic); cancel() }
                default: direct.beforeInsert = cancel
                }
            }) }
            let (text, refused, outcomes) = try await call.value
            XCTAssertNil(text, name)
            XCTAssertTrue(refused?.contains("cancelled") == true && refused?.contains("Nothing was written") == true, "\(name): \(refused ?? "")")
            XCTAssertFalse(refused?.contains("changed") == true, "\(name): \(refused ?? "")")
            XCTAssertEqual(outcomes, ["not_attempted:attachments"], name)
            XCTAssertEqual(try snapshot(), before, name)
        }
        let (text, _, _) = try await create([empty])
        XCTAssertTrue(text?.contains("1 attachment written into the draft, 0 octets") == true, text ?? "an empty file is a file")
    }

    // spec-example: message-composition / a Bcc call with an attachment names the attachment reason
    func testABccCallWithAnAttachmentNamesTheAttachmentReason() async throws {
        let none = FakeDirectDraftMail { _ in XCTFail("no upload") }
        let (text, _, outcomes) = try await create(["/nonexistent/none.txt"], mail: none, bcc: ["b@example.invalid"], gui: { "GUI" })
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        XCTAssertTrue(text?.contains("attachments cannot be written directly") == true, text ?? "")
        let good = try file("good.txt", Data("x".utf8), in: directory())
        let usable = try await create([good], mail: none, bcc: ["b@example.invalid"], gui: { "GUI" })
        XCTAssertEqual(usable.outcomes, ["not_attempted:bcc"], "a usable attachment does not hide the Bcc reason")
    }

    // spec-example: message-composition / a file that changes before it is read
    func testAFileThatChangesBeforeItIsRead() async throws {
        let path = try file("a.txt", Data("hello".utf8), in: directory())
        let before = try snapshot()
        for format in [BodyFormat.plain, .markdown] {
            let (text, refused, outcomes) = try await create([path], body: "**x**", format: format, mail: FakeDirectDraftMail { _ in XCTFail("no upload") }, configure: { direct in
                direct.prepareWriter = { _ in try? Data("other".utf8).write(to: URL(fileURLWithPath: path), options: .atomic) }
            })
            XCTAssertNil(text)
            XCTAssertTrue(refused?.contains("changed") == true && refused?.contains("Nothing was written") == true, refused ?? "accepted")
            XCTAssertFalse(refused?.contains("GUI path]") == true, refused ?? "")
            XCTAssertEqual(outcomes, ["not_attempted:attachments"])
            XCTAssertEqual(try snapshot(), before)
        }
    }

    /// The file is looked at once more in the directory that was reached, and another file is not opened.
    func testAReplacedFileIsNotOpened() async throws {
        let path = try file("a.txt", Data("hello".utf8), in: directory())
        let checked = try await IMAPMIMEDraftAttachment.validate([path], localVolumesOnly: true)[0]
        var asked: [mode_t] = []
        XCTAssertThrowsError(try checked.read(isLocal: { descriptor in
            var info = stat()
            XCTAssertEqual(fstat(descriptor, &info), 0)
            asked.append(info.st_mode & S_IFMT)
            if asked.count == 1 { try? Data("other".utf8).write(to: URL(fileURLWithPath: path), options: .atomic) }
            return true
        }))
        XCTAssertEqual(asked, [S_IFDIR], "the volume of an opened file was not asked, so none was opened")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("other".utf8))
    }

    // spec-example: message-composition / a file name that the GUI path refuses after an upload request
    func testAFileNameThatTheGUIPathRefusesAfterAnUploadRequest() async throws {
        let path = try file("申請書.pdf", Data("%PDF".utf8), in: directory())
        let errors: [(Error, String)] = [(CancellationError(), "the GUI path was cancelled"),
                                         (MailError.invalidParameter("fixture: the attachment path is not ASCII"), "the attachment path is not ASCII"),
                                         (MailError.scriptFailed(message: "fixture: no window", code: -1719), "AppleScript error (-1719): fixture: no window")]
        for ((error, says), requested) in errors.flatMap({ e in [(e, true), (e, false)] }) {
            let mail = FakeDirectDraftMail { _ in
                XCTAssertTrue(requested)
                throw MailError.scriptFailed(message: "fixture", code: -1)
            }
            let (text, refused, outcomes) = try await create([path], mail: mail, gui: { throw error }, configure: { direct in
                if !requested { direct.macOSMajorVersion = 26 }
            })
            XCTAssertNil(text)
            if requested || error is MailError { XCTAssertTrue(refused?.contains(says) == true, refused ?? "") }
            for told in ["The local write was reversed", "an upload Mail may already have begun is not ruled out"] {
                XCTAssertEqual(refused?.contains(told), requested, refused ?? "")
            }
            XCTAssertEqual(refused?.contains("check the Drafts mailbox"), requested, refused ?? "")
            XCTAssertEqual(outcomes, [requested ? "fell_back:trigger" : "not_attempted:version"])
        }
    }

    // spec-example: message-composition / a refused directory that takes the place of a checked one
    func testARefusedDirectoryThatTakesThePlaceOfACheckedOne() async throws {
        let dir = try directory(), inner = dir.appendingPathComponent("inner"), refused = dir.path + "/refused"
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        let path = try file("a.txt", Data("hello".utf8), in: inner)
        let checked = try await IMAPMIMEDraftAttachment.validate([path], alsoRefusing: [refused])[0]
        XCTAssertEqual(try checked.read(), Data("hello".utf8))
        // The refused name now means the directory of the file. The file itself, its path and its times are as before.
        try FileManager.default.createSymbolicLink(atPath: refused, withDestinationPath: inner.path)
        XCTAssertTrue(checked.isUnchanged)
        XCTAssertThrowsError(try checked.read()) { XCTAssertTrue("\($0)".contains("a.txt"), "\($0)") }
        try FileManager.default.removeItem(atPath: refused)
        // The same change, only after the last octet was read.
        XCTAssertThrowsError(try checked.read(afterReading: {
            try? FileManager.default.createSymbolicLink(atPath: refused, withDestinationPath: inner.path)
        }))
        XCTAssertTrue(FileManager.default.fileExists(atPath: refused), "the link was made after the last octet")
        try FileManager.default.removeItem(atPath: refused)
        XCTAssertEqual(try checked.read(), Data("hello".utf8))
        // A link in place of a directory on the way.
        try FileManager.default.moveItem(atPath: inner.path, toPath: dir.path + "/moved")
        try FileManager.default.createSymbolicLink(atPath: inner.path, withDestinationPath: dir.path + "/moved")
        XCTAssertFalse(checked.isUnchanged)
        XCTAssertThrowsError(try checked.read())
    }

    func testTheVolumeIsCheckedOnTheDescriptor() async throws {
        let path = try file("a.txt", Data("hello".utf8), in: directory())
        let checked = try await IMAPMIMEDraftAttachment.validate([path], localVolumesOnly: true)[0]
        XCTAssertEqual(try checked.read(), Data("hello".utf8))
        func kind(_ descriptor: Int32) -> mode_t {
            var info = stat()
            XCTAssertEqual(fstat(descriptor, &info), 0)
            return info.st_mode & S_IFMT
        }
        var asked: [mode_t] = []
        XCTAssertThrowsError(try checked.read(isLocal: { asked.append(kind($0)); return asked.count == 1 }))
        XCTAssertEqual(asked, [S_IFDIR, S_IFREG], "the directory that was reached, then the opened file")
        asked = []
        XCTAssertThrowsError(try checked.read(isLocal: { asked.append(kind($0)); return false }))
        XCTAssertEqual(asked, [S_IFDIR], "nothing is opened in a directory on another volume")
        do {
            _ = try await IMAPMIMEDraftAttachment.validate([path], localVolumesOnly: true, isLocal: { _ in false })
            XCTFail("a network volume is refused before any gate")
        } catch MailError.invalidParameter(let why) { XCTAssertEqual(why, "'a.txt' is not on a volume of this computer") }
        let missing = path + ".none"
        do {
            _ = try await IMAPMIMEDraftAttachment.validate([missing], localVolumesOnly: true, isLocal: { _ in false })
            XCTFail("accepted")
        } catch MailError.invalidParameter(let why) { XCTAssertEqual(why, "'a.txt.none' is not on a volume of this computer", "whether or not the file exists") }
        let anyVolume = try await IMAPMIMEDraftAttachment.validate([path], isLocal: { _ in XCTFail("not asked"); return false })[0]
        XCTAssertNoThrow(try anyVolume.read(isLocal: { _ in false }), "the IMAP path has no such rule")
    }

    // spec-example: message-composition / a file that becomes shorter while it is read
    func testAFileThatBecomesShorterWhileItIsRead() async throws {
        let path = try file("a.txt", Data(repeating: 7, count: 100_000), in: directory())
        let before = try snapshot()
        let (text, refused, outcomes) = try await create([path], mail: FakeDirectDraftMail { _ in XCTFail("no upload") }, configure: { direct in
            direct.isOnLocalVolume = { descriptor in
                var info = stat()
                if fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG { XCTAssertEqual(truncate(path, 10), 0) }   // just opened
                return true
            }
        })
        XCTAssertNil(text)
        XCTAssertTrue(refused?.contains("'a.txt' changed or became unreadable") == true, refused ?? "accepted")
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        XCTAssertEqual(try snapshot(), before)
    }

    // spec-example: message-composition / a file that changes before the GUI path
    func testAFileThatChangesBeforeTheGUIPath() async throws {
        for changes in [false, true] {
            for (name, bcc, version, fails) in [("bcc", ["b@example.invalid"], 27, false), ("gate", nil, 26, false), ("rollback", nil, 27, false), ("upload", nil, 27, true)] as [(String, [String]?, Int, Bool)] {
                let path = try file("a.txt", Data("hello".utf8), in: directory())
                let replace: @Sendable () -> Void = { if changes { try? Data("other".utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } }
                let before = try snapshot()
                var calls = 0
                let mail = FakeDirectDraftMail { _ in
                    XCTAssertTrue(fails, name)
                    replace()
                    throw MailError.scriptFailed(message: "fixture", code: -1)
                }
                let (text, refused, outcomes) = try await create([path], mail: mail, bcc: bcc, gui: { calls += 1; return "GUI" }, configure: { direct in
                    direct.macOSMajorVersion = version
                    if name == "rollback" {
                        direct.prepareWriter = { $0.placementHook = { step in
                            guard case .filePlaced = step else { return }
                            replace()
                            throw MailError.operationFailed("fixture")
                        } }
                    } else if !fails { direct.attachmentsAccepted = replace }
                })
                XCTAssertEqual(calls, changes ? 0 : 1, "\(name), changes \(changes)")
                XCTAssertEqual(text == nil, changes, name)
                if changes {
                    XCTAssertTrue(refused?.contains("'a.txt' changed") == true, "\(name): \(refused ?? "")")
                    XCTAssertEqual(refused?.contains("call again"), !fails, "\(name): \(refused ?? "")")
                    XCTAssertEqual(refused?.contains("check the Drafts mailbox"), fails, "\(name): \(refused ?? "")")
                    // Absence from Drafts does not show that the upload stopped, so nothing says what to do then.
                    XCTAssertEqual(refused?.contains("an upload Mail may already have begun is not ruled out"), fails, "\(name): \(refused ?? "")")
                    if fails { for told in ["draft again", "no draft was", "did not create"] { XCTAssertFalse(refused?.lowercased().contains(told) == true, refused ?? "") } }
                    XCTAssertEqual(refused?.contains("Nothing was written"), ["bcc", "gate"].contains(name), "\(name): \(refused ?? "")")
                    XCTAssertEqual(refused?.contains("was rolled back"), ["rollback", "upload"].contains(name), "\(name): \(refused ?? "")")
                    XCTAssertEqual(refused?.contains("No upload was requested"), name == "rollback", "\(name): \(refused ?? "")")
                }
                XCTAssertEqual(outcomes, [["bcc": "not_attempted:bcc", "gate": "not_attempted:version", "rollback": "not_attempted:insert",
                                           "upload": "fell_back:trigger"][name]], "how the direct attempt ended, whether or not the file changed")
                XCTAssertEqual(try snapshot(), before, name)
            }
        }
    }

    // spec-example: message-composition / an html body without a place for the references
    func testAnHTMLBodyWithoutAPlaceForTheReferences() async throws {
        let path = try file("a.txt", Data("hello".utf8), in: directory())
        let before = try snapshot()
        let (_, refused, outcomes) = try await create([path], body: "<div>Yes", format: .html, mail: FakeDirectDraftMail { _ in XCTFail("no upload") })
        XCTAssertTrue(refused?.contains("strict form") == true && refused?.contains("attachments") == true, refused ?? "accepted")
        XCTAssertEqual(outcomes, ["not_attempted:attachments"])
        XCTAssertEqual(try snapshot(), before)
    }

    // spec-example: message-composition / a reply with an attachment
    func testAReplyWithAnAttachment() async throws {
        try store.exec("""
            CREATE TABLE message_references (ROWID INTEGER PRIMARY KEY, message, reference, is_originator);
            INSERT INTO mailboxes (ROWID, url) VALUES (2, 'imap://\(FixtureDraftStore.account)/INBOX');
            INSERT INTO mailboxes (ROWID, url) VALUES (5, 'imap://\(FixtureDraftStore.account)/Junk');
            INSERT INTO mailboxes (ROWID, url) VALUES (6, 'imap://\(FixtureDraftStore.account)/Trash');
            INSERT INTO messages (ROWID, message_id, sender, subject, mailbox, read, deleted, date_sent) VALUES (10, \(DirectDraft.messageIdHash("p@x")), 1, 0, 2, 1, 0, 1797661620);
            """)
        let dir = store.mailRoot.appendingPathComponent("\(FixtureDraftStore.account)/INBOX.mbox/6FCC6F13-2CE3-48B1-907D-686244C0229A/Data/Messages")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let original = "From: Ann Lee <ann@example.invalid>\nSubject: S\nMessage-Id: <p@x>\nContent-Type: text/plain\n\nTheir question\n"
        try DirectDraft.emlx(mime: Data(original.utf8), flags: 0, date: Date()).write(to: dir.appendingPathComponent("10.emlx"))

        let path = try file("申請書.pdf", allOctets, in: directory())
        let (text, refused, _) = try await create([path], body: "My answer", reply: .init(parentID: "p@x", includeOriginal: true))
        XCTAssertNil(refused)
        XCTAssertTrue(text?.contains("message 10") == true && text?.contains("1 attachment") == true, text ?? "")
        let row = try saved()
        XCTAssertEqual(row.flags & 0x400, 0x400)
        let source = String(decoding: row.emlx, as: UTF8.self)
        XCTAssertTrue(source.contains("\nIn-Reply-To: <p@x>\n"))
        let first = try XCTUnwrap(row.emlx.firstIndex(of: 10))
        let all = try parts(Data(row.emlx[(first + 1)...].prefix(row.size)))
        XCTAssertEqual(all.last?.decodedData, allOctets)
        let html = String(decoding: all[1].decodedData, as: UTF8.self)
        let places = try ["My answer", "Apple-string-attachment", "<blockquote type=\"cite\">", "Their question"].map { try XCTUnwrap(html.range(of: $0)).lowerBound }
        XCTAssertEqual(places, places.sorted(), html)
    }

    /// The size limit is chosen with this in view: the write lock is held while the file is placed (#479).
    func testTheWriteAtTheSizeLimitIsMeasured() async throws {
        let dir = try directory()
        let paths = try (0..<3).map { try file("f\($0).bin", Data(repeating: UInt8($0), count: 5 * 1_048_576), in: dir) }
        let writer = try DraftStoreWriter(databasePath: store.databasePath)
        let files = try await IMAPMIMEDraftAttachment.validate(paths).map { DirectDraftAttachment(name: $0.filename, bytes: try $0.read()) }
        let mime = try withFiles(files), flags = DirectDraft.draftFlags | 0x400, now = Date()
        let emlx = DirectDraft.emlx(mime: mime, flags: flags, date: now)
        let start = Date()
        _ = try writer.insert(.init(mailboxRowId: 1, mailboxURL: "imap://\(FixtureDraftStore.account)/Drafts", senderAddressRowId: 1,
                                    recipients: [.init(address: "a@example.invalid", displayName: "", kind: .to)], subject: "S", messageIdHash: 479,
                                    messageIdHeader: "<479@x>", documentUUID: UUID(), size: mime.count, flags: flags, date: now), emlx: emlx)
        print("direct write of \(emlx.count) octets: \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        XCTAssertGreaterThan(emlx.count, 20_000_000)
    }
}
