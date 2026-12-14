import XCTest
@testable import MailSQLite

/// add-smart-mailboxes task 1.2 (#763): the criterion model, its validation, and the
/// plist → model mapping. Expected values come from the spec's example table and from
/// the plist Mail wrote during the task 1.1 live calibration (#763 comment 7098730378),
/// never from the code under test.
final class SmartMailboxCriterionTests: XCTestCase {

    // MARK: - plist → model (spec: Map criteria to the plist representation)

    /// The `測試-763-calib-a` entry Mail wrote during the task 1.1 calibration,
    /// with CriterionUniqueIds shortened.
    private var calibA: [String: Any] {
        [
            "MailboxID": "DEC19EF1-4BEE-40C0-8D83-E83922A8D20B",
            "MailboxName": "測試-763-calib-a",
            "MailboxType": 7,
            "IMAPMailboxAttributes": 17,
            "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxChildren": [Any](),
            "MailboxCriteria": [
                ["CriterionUniqueId": "1", "Header": "NotInJunkMailbox", "Name": "omit junk"],
                ["CriterionUniqueId": "2", "Header": "NotInTrashMailbox", "Name": "omit trash"],
                ["CriterionUniqueId": "3", "Header": "NotInASpecialMailbox", "Name": "omit sent", "SpecialMailboxType": 3],
                [
                    "CriterionUniqueId": "4", "Header": "Compound", "Name": "user criteria",
                    "AllCriteriaMustBeSatisfied": false,
                    "Criteria": [
                        ["CriterionUniqueId": "a", "Expression": "calib-from", "Header": "from"],
                        ["CriterionUniqueId": "b", "Expression": "calib-rcpt", "Header": "AnyRecipient", "Qualifier": "DoesNotContain"],
                        ["CriterionUniqueId": "c", "Expression": "calib-subj", "Header": "subject", "Qualifier": "BeginsWith"],
                        ["CriterionUniqueId": "d", "Expression": "calib-body", "Header": "Body", "Qualifier": "EndsWith"],
                        ["CriterionUniqueId": "e", "Expression": "calib-eq", "Header": "subject", "Qualifier": "IsEqualTo"],
                        ["CriterionUniqueId": "f", "DateIsRelative": true, "DateUnitType": 1, "Expression": "7", "Header": "DateReceived", "Qualifier": "IsLessThan"],
                        ["CriterionUniqueId": "g", "DateIsRelative": true, "DateUnitType": 2, "Expression": "1", "Header": "DateLastViewed", "Qualifier": "IsGreaterThan"],
                        [
                            "CriterionUniqueId": "h", "Header": "Compound", "Name": "today", "AllCriteriaMustBeSatisfied": true,
                            "Criteria": [
                                ["CriterionUniqueId": "h1", "DateIsRelative": true, "DateUnitType": 1, "Expression": "-1", "Header": "DateReceived", "Qualifier": "IsGreaterThan"],
                                ["CriterionUniqueId": "h2", "DateIsRelative": true, "DateUnitType": 1, "Expression": "1", "Header": "DateReceived", "Qualifier": "IsLessThan"],
                            ],
                        ],
                        ["CriterionUniqueId": "i", "Expression": "MessageIsFlagged", "Header": "Flag", "Qualifier": "IsEqualTo"],
                        ["CriterionUniqueId": "j", "Expression": "MessageIsFlagged", "Header": "Flag", "Qualifier": "IsNotEqualTo"],
                        ["CriterionUniqueId": "k", "Expression": "MessageIsRead", "Header": "Flag", "Qualifier": "IsEqualTo"],
                        ["CriterionUniqueId": "l", "Expression": "MessageIsRead", "Header": "Flag", "Qualifier": "IsNotEqualTo"],
                        ["CriterionUniqueId": "m", "Header": "ContainsAttachments"],
                    ],
                ],
            ],
        ]
    }

    /// The `測試-763-calib-b` entry: match all, both include boxes ticked.
    private var calibB: [String: Any] {
        [
            "MailboxID": "60BF0A8E-4805-4643-A322-B85FED6520C1",
            "MailboxName": "測試-763-calib-b",
            "MailboxType": 7,
            "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["CriterionUniqueId": "1", "Header": "NotInJunkMailbox", "Name": "omit junk"],
                [
                    "CriterionUniqueId": "2", "Header": "Compound", "Name": "user criteria",
                    "AllCriteriaMustBeSatisfied": true,
                    "Criteria": [["CriterionUniqueId": "a", "Expression": "calib-b", "Header": "from"]],
                ],
            ],
        ]
    }

    func testCalibratedMailboxAReadBack() throws {
        let box = try XCTUnwrap(SmartMailbox.fromPlist(calibA))
        XCTAssertEqual(box.id, "DEC19EF1-4BEE-40C0-8D83-E83922A8D20B")
        XCTAssertEqual(box.name, "測試-763-calib-a")
        XCTAssertEqual(box.match, .any)
        XCTAssertFalse(box.includeTrash)
        XCTAssertFalse(box.includeSent)
        XCTAssertEqual(box.criteria, [
            .mapped(.text(.from, .contains, "calib-from")),
            .mapped(.text(.anyRecipient, .doesNotContain, "calib-rcpt")),
            .mapped(.text(.subject, .beginsWith, "calib-subj")),
            .mapped(.text(.entireMessage, .endsWith, "calib-body")),
            .mapped(.text(.subject, .isEqualTo, "calib-eq")),
            .mapped(.inLast(.dateReceived, amount: 7, unit: .days)),
            // "not in the last 2 weeks" was stored as "1"; the rule is unknown, so read-only.
            .raw(header: "DateLastViewed", qualifier: "IsGreaterThan", expression: "1"),
            // "is today" is a nested compound.
            .raw(header: "Compound", qualifier: nil, expression: "today"),
            .mapped(.flagged(true)),
            .mapped(.flagged(false)),
            .mapped(.readStatus(read: true)),
            .mapped(.readStatus(read: false)),
            .mapped(.hasAttachment),
        ])
        XCTAssertFalse(box.mapped, "two raw criteria make the mailbox read-only")
    }

    func testCalibratedMailboxBReadBack() throws {
        let box = try XCTUnwrap(SmartMailbox.fromPlist(calibB))
        XCTAssertEqual(box.match, .all)
        XCTAssertTrue(box.includeTrash)
        XCTAssertTrue(box.includeSent)
        XCTAssertEqual(box.criteria, [.mapped(.text(.from, .contains, "calib-b"))])
        XCTAssertTrue(box.mapped)
    }

    func testMalformedPartsDoNotDegradeIntoLessRestrictiveCriteria() throws {
        var definition = calibB
        var outer = try XCTUnwrap(definition["MailboxCriteria"] as? [[String: Any]])
        outer[1]["AllCriteriaMustBeSatisfied"] = 1
        definition["MailboxCriteria"] = outer
        XCTAssertFalse(try XCTUnwrap(SmartMailbox.fromPlist(definition)).mapped)
        definition["MailboxCriteria"] = (try XCTUnwrap(calibB["MailboxCriteria"] as? [Any])) + ["bad item"]
        XCTAssertFalse(try XCTUnwrap(SmartMailbox.fromPlist(definition)).mapped)
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Expression": "a\0b"]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "subject", "Expression": "a", "Qualifier": 1]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "ContainsAttachments", "Expression": false]))
    }

    func testSpecScenarioCalibratedMailboxReadBack() throws {
        // spec scenario "Calibrated mailbox read back".
        let entry: [String: Any] = [
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "NotInTrashMailbox"],
                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": false,
                 "Criteria": [["Header": "subject", "Qualifier": "BeginsWith", "Expression": "calib-subj"]]],
            ],
        ]
        let box = try XCTUnwrap(SmartMailbox.fromPlist(entry))
        XCTAssertEqual(box.match, .any)
        XCTAssertTrue(box.includeSent)
        XCTAssertFalse(box.includeTrash)
        XCTAssertEqual(box.criteria, [.mapped(.text(.subject, .beginsWith, "calib-subj"))])
    }

    func testUnknownShapesAreReadOnly() throws {
        // Unknown header inside user criteria.
        let unknownHeader: [String: Any] = [
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                 "Criteria": [["Header": "SenderIsVIP"], ["Header": "from", "Expression": "x"]]],
            ],
        ]
        let a = try XCTUnwrap(SmartMailbox.fromPlist(unknownHeader))
        XCTAssertEqual(a.criteria, [.raw(header: "SenderIsVIP", qualifier: nil, expression: nil), .mapped(.text(.from, .contains, "x"))])
        XCTAssertFalse(a.mapped)

        // Months (DateUnitType 3) is not calibrated.
        let months: [String: Any] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "3", "DateIsRelative": true, "DateUnitType": 3]
        XCTAssertNil(SmartMailboxCriterion.fromPlist(months))
        // An absolute date (DateIsRelative false) is not mapped.
        let absolute: [String: Any] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "7", "DateIsRelative": false, "DateUnitType": 1]
        XCTAssertNil(SmartMailboxCriterion.fromPlist(absolute))
        // An unknown text qualifier is not guessed as contains.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Qualifier": "IsGreaterThan", "Expression": "x"]))
        // An empty text expression is not mapped.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "subject"]))
        // ContainsAttachments carrying a qualifier is not the calibrated shape.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "ContainsAttachments", "Qualifier": "IsNotEqualTo"]))

        // No "user criteria" wrapper: listed, but read-only.
        let noWrapper: [String: Any] = [
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": false,
            "MailboxCriteria": [["Header": "from", "Expression": "x"]],
        ]
        let b = try XCTUnwrap(SmartMailbox.fromPlist(noWrapper))
        XCTAssertEqual(b.match, .any)
        XCTAssertEqual(b.criteria, [.mapped(.text(.from, .contains, "x"))])
        XCTAssertFalse(b.mapped, "the shape Mail writes was not found")

        // An outer criterion that is neither an exclusion nor the wrapper.
        let strayOuter: [String: Any] = [
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [
                ["Header": "NotInJunkMailbox"],
                ["Header": "NotInASpecialMailbox", "SpecialMailboxType": 5],
                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                 "Criteria": [["Header": "from", "Expression": "x"]]],
            ],
        ]
        let c = try XCTUnwrap(SmartMailbox.fromPlist(strayOuter))
        XCTAssertTrue(c.includeSent, "type 5 is not the sent exclusion")
        XCTAssertFalse(c.mapped)
    }

    func testEntryWithoutIdOrNameIsSkipped() {
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxName": "n"]))
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxID": "X"]))
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxID": "", "MailboxName": "n"]))
    }
}
