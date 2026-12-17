import XCTest
@testable import CheAppleMailMCP

final class AccountsScriptParserTests: XCTestCase {

    // Convenience constants for readability in test fixtures.
    private let RS = "\u{001E}"
    private let US = "\u{001F}"
    private let GS = "\u{001D}"

    // MARK: - parse

    func testParsesSingleImapAccount() {
        let raw = [
            "Gmail",
            "alice@example.com",
            "C38E0583-47F8-4468-BE70-43155C15549D",
            "alice@example.com",
            "true"
        ].joined(separator: US)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 1)
        let acc = accounts[0]
        XCTAssertEqual(acc.name, "Gmail")
        XCTAssertEqual(acc.userName, "alice@example.com")
        XCTAssertEqual(acc.id, "C38E0583-47F8-4468-BE70-43155C15549D")
        XCTAssertEqual(acc.emailAddresses, ["alice@example.com"])
        XCTAssertEqual(acc.displayName, "alice@example.com")
        XCTAssertTrue(acc.enabled)
    }

    func testParsesEwsAccountWithUrlName() {
        let ewsURL = "ews://AAMkAGE5MTZiZmU5LTAwOTMtNDM5NS1iMDY0LTJiMzRiMDMyYmVkNQ==/"
        let raw = [
            ewsURL,
            "bob@example.com",
            "ABCE3A85-06BE-43BC-9B84-2CA6F325612F",
            "bob@example.com",
            "true"
        ].joined(separator: US)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 1)
        let acc = accounts[0]
        // The raw `name` attribute is still the AccountURL (Mail.app returns it).
        XCTAssertEqual(acc.name, ewsURL)
        // But `display_name` should be the usable email, not the URL.
        XCTAssertEqual(acc.displayName, "bob@example.com")
        XCTAssertEqual(acc.userName, "bob@example.com")
        XCTAssertFalse(
            acc.displayName.hasPrefix("ews://"),
            "display_name must not leak the ews:// URL"
        )
    }

    func testParsesMultipleAccountsImapPlusEws() {
        let imapRecord = [
            "alice@example.com",   // name
            "alice@example.com",   // user_name
            "C38E0583-47F8-4468-BE70-43155C15549D",
            "alice@example.com",   // email_addresses (single)
            "true"
        ].joined(separator: US)

        let ewsRecord = [
            "ews://AAMkA.../",
            "bob@example.com",
            "ABCE3A85-06BE-43BC-9B84-2CA6F325612F",
            "bob@example.com",
            "true"
        ].joined(separator: US)

        let raw = [imapRecord, ewsRecord].joined(separator: RS)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(accounts[0].displayName, "alice@example.com")
        XCTAssertEqual(accounts[1].displayName, "bob@example.com")
        // Sanity: neither display_name should be a URL.
        for acc in accounts {
            XCTAssertFalse(acc.displayName.hasPrefix("ews://"))
            XCTAssertFalse(acc.displayName.hasPrefix("imap://"))
        }
    }

    func testMultipleEmailAddressesSplitByGroupSeparator() {
        let raw = [
            "Work",
            "primary@example.com",
            "UUID-123",
            "primary@example.com\(GS)alias1@example.com\(GS)alias2@example.com",
            "true"
        ].joined(separator: US)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].emailAddresses, [
            "primary@example.com",
            "alias1@example.com",
            "alias2@example.com"
        ])
    }

    // MARK: - display_name fallback rule

    func testDisplayNameFallsBackToEmailAddressesWhenUserNameMissing() {
        let raw = [
            "Gmail",
            "",  // empty user_name
            "UUID-1",
            "fallback@example.com",
            "true"
        ].joined(separator: US)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 1)
        XCTAssertNil(accounts[0].userName)
        XCTAssertEqual(accounts[0].displayName, "fallback@example.com")
    }

    func testDisplayNameFallsBackToNameWhenBothUserNameAndEmailsMissing() {
        let raw = [
            "Some Account",
            "",  // empty user_name
            "UUID-1",
            "",  // empty email_addresses
            "true"
        ].joined(separator: US)

        let accounts = AccountsScriptParser.parse(raw)

        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].displayName, "Some Account")
    }

    // MARK: - Malformed input

    func testEmptyInputReturnsEmptyArray() {
        XCTAssertEqual(AccountsScriptParser.parse("").count, 0)
        XCTAssertEqual(AccountsScriptParser.parse("   \n\t  ").count, 0)
    }

    func testRecordWithWrongFieldCountIsSkipped() {
        // Only 3 fields instead of 5
        let raw = ["Gmail", "user", "UUID"].joined(separator: US)
        XCTAssertEqual(AccountsScriptParser.parse(raw).count, 0)
    }

    func testRecordWithEmptyIdIsSkipped() {
        let raw = [
            "Gmail",
            "user",
            "",  // empty id
            "",
            "true"
        ].joined(separator: US)
        XCTAssertEqual(AccountsScriptParser.parse(raw).count, 0)
    }

    func testPartialFailureDoesNotDropValidRecords() {
        let validRecord = [
            "Gmail",
            "user@example.com",
            "UUID-1",
            "user@example.com",
            "true"
        ].joined(separator: US)

        let brokenRecord = "only-one-field"

        let anotherValid = [
            "Work",
            "work@example.com",
            "UUID-2",
            "work@example.com",
            "false"
        ].joined(separator: US)

        let raw = [validRecord, brokenRecord, anotherValid].joined(separator: RS)

        let accounts = AccountsScriptParser.parse(raw)
        XCTAssertEqual(accounts.count, 2)
        XCTAssertEqual(accounts[0].id, "UUID-1")
        XCTAssertEqual(accounts[0].enabled, true)
        XCTAssertEqual(accounts[1].id, "UUID-2")
        XCTAssertEqual(accounts[1].enabled, false)
    }

    // MARK: - asDictionary

    func testAsDictionaryExposesAllFields() {
        let acc = AccountInfo(
            name: "ews://AAMkA.../",
            userName: "bob@example.com",
            id: "UUID-EWS",
            emailAddresses: ["bob@example.com"],
            enabled: true
        )

        let dict = acc.asDictionary()

        XCTAssertEqual(dict["name"] as? String, "ews://AAMkA.../")
        XCTAssertEqual(dict["user_name"] as? String, "bob@example.com")
        XCTAssertEqual(dict["id"] as? String, "UUID-EWS")
        XCTAssertEqual(dict["email_addresses"] as? [String], ["bob@example.com"])
        XCTAssertEqual(dict["display_name"] as? String, "bob@example.com")
        XCTAssertEqual(dict["enabled"] as? Bool, true)
    }
}

/// #763 fix round 3: the strict parser refuses a record it cannot read, an empty one included.
final class AccountsScriptParserCompleteTests: XCTestCase {
    private let rs = String(AccountsScriptParser.recordSeparator), us = String(AccountsScriptParser.unitSeparator)
    private func record(_ name: String) -> String { [name, "\(name)@example.com", "UUID-\(name)", "\(name)@example.com", "true"].joined(separator: us) }

    // spec-example: smart-mailboxes / accounts Mail no longer lists
    func testAnEmptyRecordBetweenTwoRecordsIsNotSkipped() {
        XCTAssertEqual(AccountsScriptParser.parseComplete(record("a") + rs + record("b"))?.count, 2)
        XCTAssertEqual(AccountsScriptParser.parseComplete(record("a") + rs + record("b") + rs)?.count, 2, "one trailing separator ends the list")
        XCTAssertNil(AccountsScriptParser.parseComplete(record("a") + rs + rs + record("b")), "an empty record in the middle")
        XCTAssertNil(AccountsScriptParser.parseComplete(rs + record("a")), "an empty first record")
        XCTAssertNil(AccountsScriptParser.parseComplete(record("a") + rs + rs), "two trailing separators")
        XCTAssertNil(AccountsScriptParser.parseComplete(record("a") + rs + "  "), "a last record of spaces is not the end of the list")
        XCTAssertEqual(AccountsScriptParser.parseComplete(record("a") + rs + "\n")?.count, 1, "the line ending osascript adds")
    }
}
