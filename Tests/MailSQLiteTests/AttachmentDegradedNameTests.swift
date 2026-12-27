import SQLite3
import XCTest
@testable import MailSQLite

/// #773 — a cached attachment whose name Mail damaged (`?` or U+FFFD for
/// characters, extra spaces) and that no Envelope Index row leads to: the row's
/// name is damaged too, so the caller has no part id. The file is found by its MIME
/// part number, and only when its name can be a rendition of that part's name alone.
/// All names here are invented; the shape of the damage is the one recorded in
/// #183, #518 and #773.
final class AttachmentDegradedNameTests: XCTestCase {

    private var tempRoot: URL!
    private let rowId = 262653  // hash path 2/6/2
    private let accountUUID = "00000000-0000-4000-8000-000000000773"
    private var hashDir: URL {
        tempRoot.appendingPathComponent(
            "Library/Mail/V10/\(accountUUID)/INBOX.mbox/00000000-0000-4000-8000-0000000000AA/Data/2/6/2")
    }
    private var messageFile: URL { hashDir.appendingPathComponent("Messages/\(rowId).partial.emlx") }
    private var mailboxURL: String { "imap://\(accountUUID)/INBOX" }

    private let docName = "活動報名表說明_1150507.docx"
    private let docOnDisk = "?????? 明_1150507.docx"
    private let pdfName = "課程進度表.pdf"
    private let pdfOnDisk = "???度?.pdf"

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("degraded-name-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        EnvelopeIndexReader.mailStoragePathOverride = nil
        if let tempRoot { try? FileManager.default.removeItem(at: tempRoot) }
    }

    private let textPart = "Content-Type: text/plain\r\n\r\nbody text\r\n"

    /// A part as Mail leaves it in a `.partial.emlx`: named, and without its body.
    private func stripped(_ name: String) -> String {
        "Content-Type: application/octet-stream; name=\"\(name)\"\r\n"
            + "Content-Disposition: attachment; filename=\"\(name)\"\r\n"
            + "Content-Transfer-Encoding: BASE64\r\n"
            + "X-Apple-Content-Length: 1234\r\n\r\n\r\n"
    }

    private func multipart(_ boundary: String, _ parts: [String]) -> String {
        parts.map { "--\(boundary)\r\n\($0)" }.joined() + "--\(boundary)--\r\n"
    }

    /// `files` maps a path below `Attachments/<rowId>/` to its content.
    private func install(_ parts: [String], files: [String: String]) throws {
        try installMessage(multipart("BB", parts), files: files)
    }

    private func installMessage(_ body: String, files: [String: String]) throws {
        let message = Data(("From: a@example.invalid\r\nSubject: t\r\nMime-Version: 1.0\r\n"
            + "Content-Type: multipart/mixed; boundary=\"BB\"\r\n\r\n" + body).utf8)
        let messages = hashDir.appendingPathComponent("Messages")
        try FileManager.default.createDirectory(at: messages, withIntermediateDirectories: true)
        try (Data("\(message.count)\n".utf8) + message)
            .write(to: messageFile)
        for (path, content) in files {
            let file = cache(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: file)
        }
        EnvelopeIndexReader.mailStoragePathOverride =
            tempRoot.appendingPathComponent("Library/Mail/V10").path
    }

    private func cache(_ path: String) -> URL {
        hashDir.appendingPathComponent("Attachments/\(rowId)").appendingPathComponent(path)
    }

    private func assertFound(
        _ name: String, _ content: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let detail = try EmlxParser.attachmentSavabilityDetail(
            rowId: rowId, mailboxURL: mailboxURL, partIds: indexIds())
        XCTAssertEqual(detail[name]?.savable, true, "list_attachments", file: file, line: line)
        XCTAssertNil(detail[name]?.reason, file: file, line: line)
        let batch = try EmlxParser.attachmentSavability(
            rowId: rowId, mailboxURL: mailboxURL, partIds: indexIds())
        XCTAssertEqual(batch[name], true, "list_attachments_batch", file: file, line: line)
        do {
            let data = try EmlxParser.attachmentData(
                rowId: rowId, mailboxURL: mailboxURL, attachmentName: name, partIds: indexIds())
            XCTAssertEqual(String(decoding: data, as: UTF8.self), content, file: file, line: line)
        } catch {
            XCTFail("save_attachment: \(error)", file: file, line: line)
        }
    }

    /// The answer without the lookup: listed as not downloaded, and no bytes.
    private func assertRefused(
        _ name: String, _ partIds: AttachmentPartIds = indexIds(), file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let detail = try EmlxParser.attachmentSavabilityDetail(
            rowId: rowId, mailboxURL: mailboxURL, partIds: partIds)
        XCTAssertEqual(detail[name]?.savable, false, file: file, line: line)
        XCTAssertEqual(detail[name]?.reason, .notDownloaded, file: file, line: line)
        let batch = try EmlxParser.attachmentSavability(
            rowId: rowId, mailboxURL: mailboxURL, partIds: partIds)
        XCTAssertEqual(batch[name], false, file: file, line: line)
        XCTAssertThrowsError(try EmlxParser.attachmentData(
            rowId: rowId, mailboxURL: mailboxURL, attachmentName: name, partIds: partIds),
            file: file, line: line) { error in
            guard case MailSQLiteError.attachmentNotDownloaded = error else {
                return XCTFail("unexpected error \(error)", file: file, line: line)
            }
        }
    }

    // MARK: Found

    func testDamagedDiskNamesAreFoundWithoutAnIndexRow() throws {
        try install([textPart, stripped(docName), stripped(pdfName), stripped("plain.pdf")],
                    files: ["2/\(docOnDisk)": "DOC", "3/\(pdfOnDisk)": "PDF", "4/plain.pdf": "PLAIN"])
        try assertFound(docName, "DOC")
        try assertFound(pdfName, "PDF")
        try assertFound("plain.pdf", "PLAIN")
    }

    func testReplacementCharactersAreDamageToo() throws {
        try install([textPart, stripped(docName)],
                    files: ["2/\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}說明_1150507.docx": "DOC"])
        try assertFound(docName, "DOC")
    }

    /// The listed name comes from the part header in the `.partial.emlx`; Mail can
    /// damage that one as well, in other places than the file name.
    func testBothNamesDamagedInDifferentPlaces() throws {
        let listed = "活??????_1150507.docx"
        try install([textPart, stripped(listed)], files: ["2/\(docOnDisk)": "DOC"])
        try assertFound(listed, "DOC")
    }

    func testAnIndexRowThatNamesTheSameDirectoryAgrees() throws {
        try install([textPart, stripped(docName)], files: ["2/\(docOnDisk)": "DOC"])
        let data = try EmlxParser.attachmentData(
            rowId: rowId, mailboxURL: mailboxURL, attachmentName: docName,
            partIds: indexIds([docName: "2"]))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "DOC")
    }

    func testAPartOfANestedMultipartIsLookedUpByItsDottedNumber() throws {
        let nested = "Content-Type: multipart/related; boundary=CC\r\n\r\n"
            + multipart("CC", [textPart, stripped(docName)])
        try install([nested, stripped(pdfName)],
                    files: ["1.2/\(docOnDisk)": "DOC", "2/\(pdfOnDisk)": "PDF"])
        try assertFound(docName, "DOC")
        try assertFound(pdfName, "PDF")
    }

    // MARK: Refused — never the bytes of another attachment

    func testAFileUnderAnotherNumberIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["3/\(docOnDisk)": "DOC"])
        try assertRefused(docName)
    }

    /// If Mail counted differently from us, directory 2 would hold the PDF.
    func testAFileOfAnotherPartInTheDirectoryIsRefused() throws {
        try install([textPart, stripped(docName), stripped(pdfName)],
                    files: ["2/\(pdfOnDisk)": "PDF"])
        try assertRefused(docName)
        try assertRefused(pdfName)
    }

    func testANameThatFitsTwoPartsIsRefused() throws {
        try install([textPart, stripped("附件甲.pdf"), stripped("附件乙.pdf")],
                    files: ["2/附件?.pdf": "ONE", "3/???.pdf": "TWO"])
        try assertRefused("附件甲.pdf")
        try assertRefused("附件乙.pdf")
    }

    func testAFileThatFitsTwoPartsIsRefusedWhenItIsTheOnlyOne() throws {
        try install([textPart, stripped("附件甲.pdf"), stripped("附件乙.pdf")],
                    files: ["2/附件?.pdf": "ONE"])
        try assertRefused("附件甲.pdf")
        try assertRefused("附件乙.pdf")
    }

    func testAnUndamagedOtherNameIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["2/別的檔案_1150507.docx": "OTHER"])
        try assertRefused(docName)
    }

    /// Nothing is damaged here, so this lookup has no reason to answer.
    func testANameThatOnlyDiffersInSpacesIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["2/活動報名表 說明_1150507.docx": "OTHER"])
        try assertRefused(docName)
    }

    func testASecondDirectoryWithAFittingFileIsRefused() throws {
        try install([textPart, stripped(docName)],
                    files: ["2/\(docOnDisk)": "DOC", "5/活動?????_1150507.docx": "OTHER"])
        try assertRefused(docName)
    }

    func testTwoFilesInTheDirectoryAreRefused() throws {
        try install([textPart, stripped(docName)],
                    files: ["2/\(docOnDisk)": "DOC", "2/other.docx": "OTHER"])
        try assertRefused(docName)
    }

    func testTwoPartsWithTheRequestedNameAreRefused() throws {
        try install([textPart, stripped(docName), stripped(docName)],
                    files: ["2/\(docOnDisk)": "ONE"])
        try assertRefused(docName)
    }

    func testAnIndexRowThatNamesAnotherDirectoryIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["2/\(docOnDisk)": "DOC"])
        try assertRefused(docName, indexIds([docName: "3"]))
        // One of two rows is enough, whichever comes first.
        try install([textPart, stripped(docName)], files: ["2/\(docOnDisk)": "DOC"])
        try assertRefused(docName, indexIds([docName: "3", docName: "2"]))
    }

    /// No answer is not agreement: the row that would speak against `2` may be there.
    func testAnIndexThatCouldNotBeReadIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["2/\(docOnDisk)": "DOC"])
        try assertRefused(docName, .unreadable)
    }

    /// Part 3 has exactly the name of the file under the number of part 2.
    func testAFileWithTheNameOfAnotherPartIsRefused() throws {
        try install([textPart, stripped("???.pdf"), stripped("報告書.pdf")],
                    files: ["2/報告書.pdf": "THREE"])
        try assertRefused("???.pdf")
    }

    func testAFileWithTheNameOfAnotherPartButForSpacesIsRefused() throws {
        try install([textPart, stripped("???.pdf"), stripped("報告 書.pdf")],
                    files: ["2/報告書.pdf": "THREE"])
        try assertRefused("???.pdf")
    }

    /// The other directory holds the second name that the part declares, undamaged.
    func testASecondDirectoryWithTheOtherNameOfThePartIsRefused() throws {
        let part = "Content-Type: application/octet-stream; name=\"課程表.pdf\"\r\n"
            + "Content-Disposition: attachment; filename=\"活動表.pdf\"\r\n"
            + "X-Apple-Content-Length: 1234\r\n\r\n\r\n"
        try install([textPart, part], files: ["2/活??.pdf": "ONE", "5/課程表.pdf": "OTHER"])
        try assertRefused("活動表.pdf")
    }

    /// The sender chooses how many parts there are; beyond the limit nothing is compared.
    func testMoreNamesThanTheLimitAreRefused() throws {
        let limit = EmlxParser.DegradedNameLookup.maxCount
        let others = (0..<limit).map { stripped("n\($0).pdf") }
        try install([textPart, stripped(docName)] + others.dropLast(), files: ["2/\(docOnDisk)": "DOC"])
        try assertFound(docName, "DOC")
        try install([textPart, stripped(docName)] + others, files: [:])
        try assertRefused(docName)
    }

    func testAnEmptyFileIsRefused() throws {
        try install([textPart, stripped(docName)], files: ["2/\(docOnDisk)": ""])
        try assertRefused(docName)
    }

    func testSymlinksAreRefused() throws {
        try install([textPart, stripped(docName), stripped(pdfName)],
                    files: ["9/keep.txt": "x"])
        let outside = tempRoot.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("SECRET".utf8).write(to: outside.appendingPathComponent(docOnDisk))
        try FileManager.default.createSymbolicLink(at: cache("2"), withDestinationURL: outside)
        try FileManager.default.createDirectory(at: cache("3"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: cache("3").appendingPathComponent(pdfOnDisk),
            withDestinationURL: outside.appendingPathComponent(docOnDisk))
        try assertRefused(docName)
        try assertRefused(pdfName)
    }

    /// `save_attachment` does not accept the decoded `Content-Type` name when the part
    /// has another file name, so the list must not call it savable.
    func testANameThatSaveDoesNotAcceptIsNotListedAsSavable() throws {
        let encoded = "=?utf-8?B?\(Data(docName.utf8).base64EncodedString())?="
        let part = "Content-Type: application/octet-stream; name=\"\(encoded)\"\r\n"
            + "Content-Disposition: attachment; filename=\"other.docx\"\r\n"
            + "X-Apple-Content-Length: 1234\r\n\r\n\r\n"
        try install([textPart, part], files: ["2/\(docOnDisk)": "DOC"])
        XCTAssertEqual(
            try EmlxParser.attachmentSavability(
                rowId: rowId, mailboxURL: mailboxURL, partIds: indexIds())[docName], false)
        XCTAssertThrowsError(try EmlxParser.attachmentData(
            rowId: rowId, mailboxURL: mailboxURL, attachmentName: docName, partIds: indexIds()))
        try assertFound("other.docx", "DOC")
    }

    func testASymlinkInPlaceOfTheMessageDirectoryIsRefused() throws {
        try install([textPart, stripped(docName)], files: [:])
        let outside = tempRoot.appendingPathComponent("outside")
        try FileManager.default.createDirectory(
            at: outside.appendingPathComponent("2"), withIntermediateDirectories: true)
        try Data("SECRET".utf8).write(to: outside.appendingPathComponent("2/\(docOnDisk)"))
        try FileManager.default.createDirectory(
            at: hashDir.appendingPathComponent("Attachments"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: hashDir.appendingPathComponent("Attachments/\(rowId)"), withDestinationURL: outside)
        try assertRefused(docName)
    }

    /// The parser skips a child it cannot read, which would shift every number after it.
    func testUncertainPartNumbersAreRefused() throws {
        try installMessage("--BB\r\nno header block\r\n" + multipart("BB", [textPart, stripped(docName)]),
                           files: ["3/\(docOnDisk)": "DOC"])
        try assertRefused(docName)
    }

    /// Every name against all others is unavoidable here, and each comparison must stay
    /// linear: with a table of all pairs of characters these need 20,000,000 steps.
    func testTheWorkForAWholeMessageIsBounded() throws {
        let count = 40, length = 80
        let ends = (0..<count).map { "\(UnicodeScalar(0x5000 + $0)!)\(UnicodeScalar(0x6000 + $0)!)" }
        let start = String(repeating: "活", count: length / 2)
        let names = ends.map { start + start + $0 }
        try install([textPart] + names.map(stripped), files: Dictionary(uniqueKeysWithValues: ends.enumerated().map {
            ("\($0.offset + 2)/" + String(repeating: "?", count: length / 2) + start + $0.element, "FILE \($0.offset)")
        }))
        let message = try EmlxFormat.extractMessageData(from: Data(contentsOf: messageFile))
        let split = try XCTUnwrap(RFC822Parser.headerBodySplitOffset(in: message))
        let lookup = EmlxParser.DegradedNameLookup(
            emlxPath: messageFile.path, rowId: rowId, body: Data(message[split...]),
            headers: RFC822Parser.parseHeaders(from: message))
        for name in names { XCTAssertNotNil(lookup.url(attachmentName: name, partIds: indexIds())) }
        XCTAssertGreaterThan(lookup.matcher.steps, 0)
        XCTAssertLessThan(lookup.matcher.steps, 2 * count * count * 8 * length)
        try assertFound(names[count - 1], "FILE \(count - 1)")
    }

    // MARK: One answer for list, batch list, save and export

    /// `list_attachments` and its batch build the ids from the rows they show,
    /// `save_attachment` and the export read them for the message. The four must agree.
    func testEveryEntryPointGivesTheSameAnswer() throws {
        let undamagedAt3 = ["2/\(docOnDisk)": "TWO", "3/其他.docx": "THREE"]
        let layouts: [(rows: [(String, String?)]?, files: [String: String], expected: String?)] = [
            ([], ["2/\(docOnDisk)": "TWO"], "TWO"),
            ([(docName, "2")], ["2/\(docOnDisk)": "TWO"], "TWO"),
            ([(docName, "3")], ["2/\(docOnDisk)": "TWO"], nil),
            ([(docName, "3")], undamagedAt3, "THREE"),
            ([(docName, "2"), (docName, "3")], undamagedAt3, "TWO"),
            ([(docName, "3"), (docName, "2")], undamagedAt3, "THREE"),
            ([(docName, "3"), (docName, "2")], ["2/\(docOnDisk)": "TWO"], nil),
            ([(docName, nil)], ["2/\(docOnDisk)": "TWO"], "TWO"),
            ([(docName, nil), (docName, "3")], ["3/其他.docx": "THREE"], nil),
            ([("another.pdf", "3")], ["2/\(docOnDisk)": "TWO"], "TWO"),
            ([(docName, "3")], ["7/\(docName)": "SEVEN"], "SEVEN"),
            (nil, ["2/\(docOnDisk)": "TWO"], nil),
            (nil, ["2/\(docName)": "TWO"], "TWO"),
        ]
        for (number, layout) in layouts.enumerated() {
            try? FileManager.default.removeItem(at: hashDir)
            try install([textPart, stripped(docName)], files: layout.files)
            let reader = try indexReader(rows: layout.rows, number: number)
            var failures = 0
            let read = AttachmentPartIds.read(from: reader, messageId: rowId) { _ in failures += 1 }
            XCTAssertEqual(failures, layout.rows == nil ? 1 : 0, "layout \(number)")
            // Without the table there are no rows to list, and the list stops there.
            let listed = layout.rows == nil
                ? read : AttachmentPartIds(rows: try reader.listAttachments(messageId: rowId))

            let detail = try EmlxParser.attachmentSavabilityDetail(
                rowId: rowId, mailboxURL: mailboxURL, partIds: listed)
            let batch = try EmlxParser.attachmentSavability(
                rowId: rowId, mailboxURL: mailboxURL, partIds: listed)
            let saved = try? EmlxParser.attachmentData(
                rowId: rowId, mailboxURL: mailboxURL, attachmentName: docName, partIds: read)
            XCTAssertEqual(saved.map { String(decoding: $0, as: UTF8.self) }, layout.expected, "layout \(number)")
            XCTAssertEqual(detail[docName]?.savable, layout.expected != nil, "list, layout \(number)")
            XCTAssertEqual(batch[docName], layout.expected != nil, "batch, layout \(number)")
        }
    }

    /// `rows` nil: an index whose `attachments` table cannot be read.
    private func indexReader(rows: [(String, String?)]?, number: Int) throws -> EnvelopeIndexReader {
        let path = tempRoot.appendingPathComponent("index-\(number)").path
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = "CREATE TABLE messages (ROWID INTEGER PRIMARY KEY);"
            + "CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT);"
        if let rows {
            sql += "CREATE TABLE attachments (message INTEGER, name TEXT, attachment_id TEXT);"
            for (name, id) in rows {
                sql += "INSERT INTO attachments VALUES (\(rowId), '\(name)', \(id.map { "'\($0)'" } ?? "NULL"));"
            }
        }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return try EnvelopeIndexReader(databasePath: path, accountMapping: [:])
    }
}
