import XCTest

/// Which tests read the real Envelope Index of the machine they run on (#721). Their result depends on that
/// machine: they skip where the index is missing or not readable, and they can fail, with nothing wrong in the
/// code, when mail arrives or is deleted while they run. When one of them fails and passes alone, look at that
/// first. Every other test that reads mail from an index builds that index itself.
///
/// None of them compares the rows of two queries. `SearchIntegrationTests.testFieldAnyIsDefault` compares the
/// number of rows of two, which new mail changes only while fewer than ten messages match.
enum RealEnvelopeIndex {
    static let testFiles: Set<String> = [
        // every test
        "MailSQLiteTests/ListMailboxesScopeTests.swift",
        "MailSQLiteTests/SearchIntegrationTests.swift",
        "MailSQLiteTests/SearchTests.swift",
        // testBatchPartialFailurePattern
        "MailSQLiteTests/BatchPartialFailureTests.swift",
        // every test but testSchemaDriftIsReportedForAnUnknownStore; they work on a copy taken once
        "MailSQLiteTests/DraftStoreWriterTests.swift",
        // testReadEmailFromEmlx, testReadEmailSource
        "MailSQLiteTests/EmailContentTests.swift",
        // testResolveEmlxPathForRealMessage
        "MailSQLiteTests/EmlxPathTests.swift",
        // testReadHeadersReturnsHeaderText, testReadSourceReturnsFullMessage
        "MailSQLiteTests/EmlxReadersTests.swift",
        // testInitWithValidDatabasePath, testAccountNameWithMapping, testAccountNameFallsBackToUUID
        "MailSQLiteTests/EnvelopeIndexReaderTests.swift",
        // testMailboxURLForNonexistentMessageReturnsNil, testFallbackDecisionWhenEmlxUnavailable
        "MailSQLiteTests/FallbackTests.swift",
        // every test but the three on the VIP list's path
        "MailSQLiteTests/FilesystemQueryTests.swift",
        // testRealEmlxParsing
        "MailSQLiteTests/MIMEParserTests.swift",
        // testSearch_populatesAccountIdFromMailboxesJoin
        "MailSQLiteTests/SearchResultAccountIdTests.swift",
        // testRealEnvelopeIndexAcceptsEveryCriterionKind
        "MailSQLiteTests/SmartMailboxQueryTests.swift",
        // testReaderInitializesWithinOneSecond
        "MailSQLiteTests/StartupTests.swift",
        // testDefaultProbePathIsTheEnvelopeIndex: opens and closes the file, and accepts any answer
        "MailSQLiteTests/FDAStatusTests.swift",
        // opt-in by an environment variable
        "CheAppleMailMCPTests/Path0PilotTests.swift",
    ]
}

final class RealEnvelopeIndexListTests: XCTestCase {

    /// The list above names exactly the test files that ask for the real index: through the gate
    /// (`EnvelopeIndexTestGate.swift`), or by its default path.
    func testTheListNamesEveryTestFileThatAsksForTheRealIndex() throws {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let own: Set<String> = ["MailSQLiteTests/RealEnvelopeIndexListTests.swift", "MailSQLiteTests/EnvelopeIndexTestGate.swift"]
        var found = Set<String>()
        let paths = try FileManager.default.subpathsOfDirectory(atPath: tests.path)
        for path in paths where path.hasSuffix(".swift") && !own.contains(path) {
            let text = try String(contentsOf: tests.appendingPathComponent(path), encoding: .utf8)
            if text.contains("realEnvelopeIndexPathOrSkip()") || text.contains("EnvelopeIndexReader.defaultDatabasePath") {
                found.insert(path)
            }
        }
        XCTAssertEqual(found.subtracting(RealEnvelopeIndex.testFiles).sorted(), [], "not in the list")
        XCTAssertEqual(RealEnvelopeIndex.testFiles.subtracting(found).sorted(), [], "in the list, but no longer asks for it")
    }
}
