import Foundation
import XCTest
@testable import MailSQLite

/// #797: a file that changes while it is read is refused, also when its size stays the same.
final class LocalMailFileTests: XCTestCase {
    // Resolved: `LocalMailFile` follows no symbolic link, and a temporary directory may lie behind one.
    private let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appendingPathComponent("local-mail-file-\(UUID().uuidString)")
    private var file: URL { root.appendingPathComponent("settings.plist") }
    private let old = Data("old contents".utf8)
    private let new = Data("new contents".utf8)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try old.write(to: file)
        // A time of its own, so the rewrites below cannot fall in the same tick as this write.
        try setModificationDate(Date(timeIntervalSince1970: 1_000_000))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func setModificationDate(_ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    /// Same file, same length, no new directory entry.
    private func rewriteInPlace() throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.write(contentsOf: new)
    }

    private func expectRefusal(_ what: String, line: UInt = #line, _ change: () throws -> Void) {
        XCTAssertThrowsError(try LocalMailFile.read(file, limit: 100, duringRead: change), what, line: line) {
            XCTAssertEqual($0 as? LocalMailFile.Failure, .unavailable, "\(what): \($0)", line: line)
        }
    }

    func testAnUnchangedFileIsReadAndAnAbsentOneIsNil() throws {
        XCTAssertEqual(try LocalMailFile.read(file), old)
        XCTAssertEqual(try LocalMailFile.read(file, limit: 100, duringRead: {}), old)
        // Reading it from elsewhere at the same time is not a change.
        XCTAssertEqual(try LocalMailFile.read(file, limit: 100) { _ = try Data(contentsOf: self.file) }, old)
        XCTAssertNil(try LocalMailFile.read(root.appendingPathComponent("absent.plist")))
    }

    // spec-example: local-mail-readers / a rewrite in place of the same size is refused
    func testARewriteInPlaceOfTheSameSizeIsRefused() throws {
        XCTAssertEqual(old.count, new.count)
        expectRefusal("rewritten in place") { try self.rewriteInPlace() }
        XCTAssertEqual(try LocalMailFile.read(file), new, "the next read is of a file at rest")
    }

    /// The modification time can be set back, the change time cannot.
    func testARewriteWithTheModificationTimeSetBackIsRefused() throws {
        // The change time of the fixture and of the rewrite must not fall in one tick.
        Thread.sleep(forTimeInterval: 0.05)
        expectRefusal("rewritten, time set back") {
            try self.rewriteInPlace()
            try self.setModificationDate(Date(timeIntervalSince1970: 1_000_000))
        }
    }

    // spec-example: local-mail-readers / a file replaced during the read is refused
    func testAReplacedOrRemovedFileIsRefused() throws {
        expectRefusal("replaced") { try self.new.write(to: self.file, options: .atomic) }
        XCTAssertEqual(try LocalMailFile.read(file), new)
        expectRefusal("removed") { try FileManager.default.removeItem(at: self.file) }
    }
}
