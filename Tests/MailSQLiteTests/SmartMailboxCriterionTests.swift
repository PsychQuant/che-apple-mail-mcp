import XCTest
@testable import MailSQLite

/// add-smart-mailboxes task 1.2 (#763): the criterion model, its validation, and the
/// plist → model mapping. Expected values come from the spec's example table and from
/// the plist Mail wrote during the task 1.1 live calibration (#763 comment 7098730378),
/// never from the code under test.
final class SmartMailboxCriterionTests: XCTestCase {

    // MARK: - Validation (spec: Closed list of editable criterion fields)

    private func code(_ dict: [String: Any]) -> String {
        do {
            _ = try SmartMailboxCriterion.parse(dict)
            return "accepted"
        } catch let error as SmartMailboxError {
            return error.code
        } catch {
            return "unexpected: \(error)"
        }
    }

    func testFieldAndQualifierValidationTable() {
        let cases: [([String: Any], String)] = [
            (["field": "from", "qualifier": "contains", "value": "example.test"], "accepted"),
            (["field": "subject", "qualifier": "ends_with", "value": "report"], "accepted"),
            (["field": "from", "qualifier": "is_greater_than", "value": "x"], "UNSUPPORTED_CRITERION"),
            (["field": "subject", "qualifier": "contains", "value": ""], "INVALID_DEFINITION"),
            (["field": "account", "qualifier": "is_equal_to", "value": "iCloud"], "UNSUPPORTED_CRITERION"),
            (["field": "date_received", "qualifier": "in_last", "value": ["amount": 7, "unit": "days"]], "accepted"),
            (["field": "date_received", "qualifier": "in_last", "value": ["amount": 3, "unit": "months"]], "UNSUPPORTED_CRITERION"),
            (["field": "date_last_viewed", "qualifier": "not_in_last", "value": ["amount": 2, "unit": "weeks"]], "UNSUPPORTED_CRITERION"),
            (["field": "date_received", "qualifier": "in_last", "value": ["amount": 0, "unit": "days"]], "INVALID_DEFINITION"),
            (["field": "flagged", "value": true], "accepted"),
            (["field": "read_status", "value": "seen"], "INVALID_DEFINITION"),
            (["field": "has_attachment"], "accepted"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(code(input), expected, "input: \(input)")
        }
    }

    func testBoundaryAndTypeErrors() {
        // A missing or non-string field is malformed input, not an unsupported field.
        XCTAssertEqual(code([:]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": 3]), "INVALID_DEFINITION")
        // Text value must be a string; whitespace-only is empty.
        XCTAssertEqual(code(["field": "from", "qualifier": "contains", "value": 5]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "from", "qualifier": "contains", "value": "   "]), "INVALID_DEFINITION")
        // Text needs a qualifier; dates need in_last.
        XCTAssertEqual(code(["field": "from", "value": "x"]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "date_received", "value": ["amount": 1, "unit": "days"]]), "INVALID_DEFINITION")
        // Amount range 1...9999, integers only.
        XCTAssertEqual(code(["field": "date_received", "qualifier": "in_last", "value": ["amount": 9999, "unit": "weeks"]]), "accepted")
        XCTAssertEqual(code(["field": "date_received", "qualifier": "in_last", "value": ["amount": 10000, "unit": "days"]]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "date_received", "qualifier": "in_last", "value": ["amount": 1.5, "unit": "days"]]), "INVALID_DEFINITION")
        // Fields without a qualifier refuse one rather than ignoring it.
        XCTAssertEqual(code(["field": "flagged", "qualifier": "is_equal_to", "value": true]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "flagged", "value": "yes"]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "has_attachment", "value": true]), "INVALID_DEFINITION")
        XCTAssertEqual(code(["field": "read_status", "value": "unread"]), "accepted")
    }

    func testParsedValues() throws {
        XCTAssertEqual(
            try SmartMailboxCriterion.parse(["field": "any_recipient", "qualifier": "does_not_contain", "value": "a@b.test"]),
            .text(.anyRecipient, .doesNotContain, "a@b.test"))
        XCTAssertEqual(
            try SmartMailboxCriterion.parse(["field": "date_last_viewed", "qualifier": "in_last", "value": ["amount": 2, "unit": "weeks"]]),
            .inLast(.dateLastViewed, amount: 2, unit: .weeks))
        XCTAssertEqual(try SmartMailboxCriterion.parse(["field": "flagged", "value": false]), .flagged(false))
        XCTAssertEqual(try SmartMailboxCriterion.parse(["field": "read_status", "value": "read"]), .readStatus(read: true))
        XCTAssertEqual(try SmartMailboxCriterion.parse(["field": "has_attachment"]), .hasAttachment)
    }

    // MARK: - Control characters (the editor's text fields cannot hold one)

    private func definitionMessage(_ dict: [String: Any]) -> String {
        do {
            _ = try SmartMailboxDefinition.parse(dict)
            return "accepted"
        } catch {
            return error.localizedDescription
        }
    }

    // spec-example: smart-mailboxes / Control character in a value
    func testControlCharactersAreRefusedNamingTheField() {
        let fine: [String: Any] = ["field": "from", "qualifier": "contains", "value": "a"]
        let newline: [String: Any] = ["field": "subject", "qualifier": "contains", "value": "line one\nline two"]
        let message = definitionMessage(["name": "x", "match": "all", "criteria": [fine, newline]])
        XCTAssertTrue(message.hasPrefix("INVALID_DEFINITION: criteria[1]: "), message)
        XCTAssertTrue(message.contains("subject"), message)
        XCTAssertTrue(message.contains("control character"), message)

        for bad in ["a\tb", "a\rb", "a\u{0}b", "a\u{7F}b", "a\u{85}b", "a\u{1B}b"] {
            let value: [String: Any] = ["field": "entire_message", "qualifier": "is_equal_to", "value": bad]
            XCTAssertTrue(definitionMessage(["name": "x", "match": "all", "criteria": [value]])
                .hasPrefix("INVALID_DEFINITION: criteria[0]: the entire_message value"), bad.debugDescription)
            let named = definitionMessage(["name": "n" + bad, "match": "all", "criteria": [fine]])
            XCTAssertEqual(named, "INVALID_DEFINITION: name must not contain a control character (newline and tab included)")
        }
        // Checked before trimming: a trailing newline is refused, not silently dropped.
        XCTAssertTrue(definitionMessage(["name": "x\n", "match": "all", "criteria": [fine]]).contains("control character"))
        // Not control characters: spaces (including U+00A0 and U+3000), CJK, emoji, combining marks.
        let ok: [String: Any] = ["field": "subject", "qualifier": "contains", "value": "a b\u{A0}c\u{3000}測試 🙂 e\u{301}"]
        XCTAssertEqual(definitionMessage(["name": "測試 763 🙂", "match": "all", "criteria": [ok]]), "accepted")
    }

    func testCriterionErrorsNameThePosition() {
        let fine: [String: Any] = ["field": "has_attachment"]
        let bad: [String: Any] = ["field": "account", "qualifier": "is_equal_to", "value": "iCloud"]
        XCTAssertEqual(definitionMessage(["name": "x", "match": "all", "criteria": [fine, fine, bad]]),
                       "UNSUPPORTED_CRITERION: criteria[2]: field \"account\" is not supported")
    }

    // MARK: - Definition validation (spec: Validate a smart mailbox definition before any GUI action)

    private func definitionCode(_ dict: [String: Any]) -> String {
        do {
            _ = try SmartMailboxDefinition.parse(dict)
            return "accepted"
        } catch let error as SmartMailboxError {
            return error.code
        } catch {
            return "unexpected: \(error)"
        }
    }

    private let oneCriterion: [[String: Any]] = [["field": "has_attachment"]]

    func testDefinitionValidation() throws {
        XCTAssertEqual(definitionCode(["name": "測試", "match": "all", "criteria": oneCriterion]), "accepted")
        XCTAssertEqual(definitionCode(["name": "  ", "match": "all", "criteria": oneCriterion]), "INVALID_DEFINITION")
        XCTAssertEqual(definitionCode(["match": "all", "criteria": oneCriterion]), "INVALID_DEFINITION")
        XCTAssertEqual(definitionCode(["name": "x", "match": "some", "criteria": oneCriterion]), "INVALID_DEFINITION")
        XCTAssertEqual(definitionCode(["name": "x", "match": "all", "criteria": []]), "INVALID_DEFINITION")
        let twentyOne = Array(repeating: ["field": "has_attachment"] as [String: Any], count: 21)
        XCTAssertEqual(definitionCode(["name": "x", "match": "all", "criteria": twentyOne]), "INVALID_DEFINITION")
        let twenty = Array(repeating: ["field": "has_attachment"] as [String: Any], count: 20)
        XCTAssertEqual(definitionCode(["name": "x", "match": "any", "criteria": twenty]), "accepted")
        // A malformed element is refused, never dropped (create_rule's compactMap drops them).
        XCTAssertEqual(definitionCode(["name": "x", "match": "all", "criteria": [["field": "has_attachment"], "oops"]]), "INVALID_DEFINITION")
        // One unsupported criterion fails the whole definition.
        XCTAssertEqual(definitionCode(["name": "x", "match": "all", "criteria": [["field": "account", "value": "a"]]]), "UNSUPPORTED_CRITERION")
        XCTAssertEqual(definitionCode(["name": "x", "match": "all", "criteria": oneCriterion, "include_sent": "yes"]), "INVALID_DEFINITION")

        let parsed = try SmartMailboxDefinition.parse(["name": " 測試-763 ", "match": "any", "criteria": oneCriterion])
        XCTAssertEqual(parsed.name, "測試-763", "name is trimmed")
        XCTAssertEqual(parsed.match, .any)
        XCTAssertFalse(parsed.includeSent, "include_sent defaults to false")
        XCTAssertFalse(parsed.includeTrash, "include_trash defaults to false")
        XCTAssertEqual(parsed.criteria, [.hasAttachment])
    }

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
            .editable(.text(.from, .contains, "calib-from")),
            .editable(.text(.anyRecipient, .doesNotContain, "calib-rcpt")),
            .editable(.text(.subject, .beginsWith, "calib-subj")),
            .editable(.text(.entireMessage, .endsWith, "calib-body")),
            .editable(.text(.subject, .isEqualTo, "calib-eq")),
            .editable(.inLast(.dateReceived, amount: 7, unit: .days)),
            // "not in the last 2 weeks" was stored as "1"; the rule is unknown, so read-only.
            .raw(header: "DateLastViewed", qualifier: "IsGreaterThan", expression: "1"),
            // "is today" is a nested compound.
            .raw(header: "Compound", qualifier: nil, expression: "today"),
            .editable(.flagged(true)),
            .editable(.flagged(false)),
            .editable(.readStatus(read: true)),
            .editable(.readStatus(read: false)),
            .editable(.hasAttachment),
        ])
        XCTAssertFalse(box.editable, "two raw criteria make the mailbox read-only")
    }

    func testCalibratedMailboxBReadBack() throws {
        let box = try XCTUnwrap(SmartMailbox.fromPlist(calibB))
        XCTAssertEqual(box.match, .all)
        XCTAssertTrue(box.includeTrash)
        XCTAssertTrue(box.includeSent)
        XCTAssertEqual(box.criteria, [.editable(.text(.from, .contains, "calib-b"))])
        XCTAssertTrue(box.editable)
        XCTAssertEqual(box.definition, SmartMailboxDefinition(
            name: "測試-763-calib-b", match: .all, includeSent: true, includeTrash: true,
            criteria: [.text(.from, .contains, "calib-b")]))
    }

    // spec-example: smart-mailboxes / calibrated mailbox
    // spec-example: smart-mailboxes / Calibrated mailbox read back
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
        XCTAssertEqual(box.definition, SmartMailboxDefinition(
            name: "n", match: .any, includeSent: true, includeTrash: false,
            criteria: [.text(.subject, .beginsWith, "calib-subj")]))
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
        XCTAssertEqual(a.criteria, [.raw(header: "SenderIsVIP", qualifier: nil, expression: nil), .editable(.text(.from, .contains, "x"))])
        XCTAssertFalse(a.editable)

        // Months (DateUnitType 3) is not calibrated.
        let months: [String: Any] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "3", "DateIsRelative": true, "DateUnitType": 3]
        XCTAssertNil(SmartMailboxCriterion.fromPlist(months))
        // An absolute date (DateIsRelative false) is not editable.
        let absolute: [String: Any] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "7", "DateIsRelative": false, "DateUnitType": 1]
        XCTAssertNil(SmartMailboxCriterion.fromPlist(absolute))
        // An unknown text qualifier is not guessed as contains.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Qualifier": "IsGreaterThan", "Expression": "x"]))
        // An empty text expression is not editable.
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
        XCTAssertEqual(b.criteria, [.editable(.text(.from, .contains, "x"))])
        XCTAssertFalse(b.editable, "the shape Mail writes was not found")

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
        XCTAssertFalse(c.editable)
    }

    // spec-example: smart-mailboxes / malformed plist entries
    func testMalformedEntriesStayListedAsRawAndMakeTheMailboxReadOnly() throws {
        func entry(outer extra: [Any] = [], user: [Any]) -> [String: Any] {
            [
                "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
                "MailboxCriteria": [["Header": "NotInJunkMailbox"] as [String: Any]] + extra + [
                    ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true, "Criteria": user]
                        as [String: Any],
                ],
            ]
        }
        let valid: [String: Any] = ["Header": "from", "Expression": "x"]

        // A user criterion that is not a dictionary is listed raw, not dropped.
        let a = try XCTUnwrap(SmartMailbox.fromPlist(entry(user: [valid, "oops"])))
        XCTAssertEqual(a.criteria, [.editable(.text(.from, .contains, "x")), .raw(header: nil, qualifier: nil, expression: nil)])
        XCTAssertFalse(a.editable)
        XCTAssertNil(a.definition)

        // A Qualifier that is present but not a string is not read as an absent one (contains).
        let b = try XCTUnwrap(SmartMailbox.fromPlist(entry(user: [["Header": "subject", "Qualifier": 5, "Expression": "x"]])))
        XCTAssertEqual(b.criteria, [.raw(header: "subject", qualifier: nil, expression: "x")])
        XCTAssertFalse(b.editable)
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Qualifier": NSNull(), "Expression": "x"]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "ContainsAttachments", "Expression": 1]))

        // A stored text value Mail's editor could not hold (NUL, newline) is not editable.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "subject", "Expression": "\u{0}x"]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Qualifier": "BeginsWith", "Expression": "a\nb"]))

        // An outer entry that is not a dictionary breaks the standard shape and is listed.
        let c = try XCTUnwrap(SmartMailbox.fromPlist(entry(outer: [42], user: [valid])))
        XCTAssertFalse(c.editable)
        XCTAssertTrue(c.criteria.contains(.raw(header: nil, qualifier: nil, expression: nil)), "\(c.criteria)")

        // An extra outer predicate next to the wrapper is listed, not hidden.
        let d = try XCTUnwrap(SmartMailbox.fromPlist(entry(outer: [["Header": "SenderIsVIP"]], user: [valid])))
        XCTAssertFalse(d.editable)
        XCTAssertEqual(d.criteria, [.editable(.text(.from, .contains, "x")), .raw(header: "SenderIsVIP", qualifier: nil, expression: nil)])
    }

    func testEntryWithoutIdOrNameIsSkipped() {
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxName": "n"]))
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxID": "X"]))
        XCTAssertNil(SmartMailbox.fromPlist(["MailboxID": "", "MailboxName": "n"]))
    }

    // MARK: - Strict plist shapes (#763 fix round 2)

    /// A value as Mail's plist gives it: numbers and booleans come back as NSNumber.
    private func fromDisk(_ value: [String: Any]) throws -> [String: Any] {
        let data = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func stored(outer: [[String: Any]], user: [[String: Any]], wrapper extra: [String: Any] = [:]) throws -> SmartMailbox {
        var wrapper: [String: Any] = ["Header": "Compound", "Name": "user criteria",
                                      "AllCriteriaMustBeSatisfied": true, "Criteria": user]
        for (key, value) in extra { wrapper[key] = value }
        return try XCTUnwrap(SmartMailbox.fromPlist(try fromDisk([
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": outer + [wrapper],
        ])))
    }

    // spec-example: smart-mailboxes / exclusion and wrapper shapes
    func testAnExclusionOrWrapperOutsideTheShapeMailWritesIsNotStandard() throws {
        let from: [String: Any] = ["Header": "from", "Expression": "x", "CriterionUniqueId": "C-1"]
        let junk: [String: Any] = ["Header": "NotInJunkMailbox", "CriterionUniqueId": "J-1", "Name": "junk"]

        // The shape Mail writes, ids and names included, is standard.
        let real = try stored(outer: [junk, ["Header": "NotInTrashMailbox", "CriterionUniqueId": "T-1", "Name": "trash"],
                                      ["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3, "Name": "sent"]], user: [from])
        XCTAssertTrue(real.editable)
        XCTAssertTrue(real.standardShape)
        XCTAssertEqual(real.criteria, [.editable(.text(.from, .contains, "x"))])
        XCTAssertFalse(real.includeTrash)
        XCTAssertFalse(real.includeSent)

        // A junk exclusion carrying a field Mail does not write is listed, not consumed.
        var odd = junk; odd["Qualifier"] = 5
        let a = try stored(outer: [odd], user: [from])
        XCTAssertFalse(a.editable)
        XCTAssertFalse(a.standardShape)
        XCTAssertEqual(a.criteria, [.editable(.text(.from, .contains, "x")),
                                    .raw(header: "NotInJunkMailbox", qualifier: nil, expression: nil)])

        // So is a trash exclusion with an expression: it does not switch include_trash off.
        let b = try stored(outer: [junk, ["Header": "NotInTrashMailbox", "Expression": "x"]], user: [from])
        XCTAssertFalse(b.editable)
        XCTAssertTrue(b.includeTrash)
        XCTAssertTrue(b.criteria.contains(.raw(header: "NotInTrashMailbox", qualifier: nil, expression: "x")), "\(b.criteria)")

        // A wrapper flag that is a number, not a boolean: the wrapper is listed raw, not opened.
        let c = try stored(outer: [junk], user: [from], wrapper: ["AllCriteriaMustBeSatisfied": 1])
        XCTAssertFalse(c.editable)
        XCTAssertFalse(c.standardShape)
        XCTAssertEqual(c.criteria, [.raw(header: "Compound", qualifier: nil, expression: "user criteria")])

        // A second junk exclusion is not part of the shape Mail writes: listed, not folded in.
        let twice = try stored(outer: [junk, ["Header": "NotInJunkMailbox"], ["Header": "NotInTrashMailbox"],
                                       ["Header": "NotInTrashMailbox"]], user: [from])
        XCTAssertFalse(twice.editable)
        XCTAssertFalse(twice.standardShape)
        XCTAssertEqual(twice.criteria, [.editable(.text(.from, .contains, "x")),
                                        .raw(header: "NotInJunkMailbox", qualifier: nil, expression: nil),
                                        .raw(header: "NotInTrashMailbox", qualifier: nil, expression: nil)])

        // A wrapper with a field Mail does not write is listed as an outer entry.
        let d = try stored(outer: [junk], user: [from], wrapper: ["Expression": "x"])
        XCTAssertFalse(d.editable)
    }

    // spec-example: smart-mailboxes / exclusion and wrapper shapes
    func testTwoWrappersOrCriteriaThatAreNotAListAreListedRaw() throws {
        let junk: [String: Any] = ["Header": "NotInJunkMailbox"]
        func wrapper(_ all: Bool, _ value: String) -> [String: Any] {
            ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": all,
             "Criteria": [["Header": "from", "Expression": value]]]
        }
        // Two wrappers, one "all" and one "any": neither is opened, both are listed.
        let two = try XCTUnwrap(SmartMailbox.fromPlist(try fromDisk([
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [junk, wrapper(true, "a"), wrapper(false, "b")]])))
        XCTAssertFalse(two.editable)
        XCTAssertEqual(two.criteria, [.raw(header: "Compound", qualifier: nil, expression: "user criteria"),
                                      .raw(header: "Compound", qualifier: nil, expression: "user criteria")])

        // A well-formed wrapper beside a namesake with a mistyped flag is not opened either.
        var mistyped = wrapper(true, "b"); mistyped["AllCriteriaMustBeSatisfied"] = 1
        let beside = try XCTUnwrap(SmartMailbox.fromPlist(try fromDisk([
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [junk, wrapper(true, "a"), mistyped]])))
        XCTAssertFalse(beside.editable)
        XCTAssertEqual(beside.criteria, [.raw(header: "Compound", qualifier: nil, expression: "user criteria"),
                                         .raw(header: "Compound", qualifier: nil, expression: "user criteria")])

        // Criteria that are not a list are one entry that cannot be read, not "no criteria".
        let odd = try XCTUnwrap(SmartMailbox.fromPlist(["MailboxID": "X", "MailboxName": "n", "MailboxCriteria": "oops"]))
        XCTAssertFalse(odd.editable)
        XCTAssertFalse(odd.standardShape)
        XCTAssertEqual(odd.criteria, [.raw(header: nil, qualifier: nil, expression: nil)])
    }

    // spec-example: smart-mailboxes / plist scalar types
    func testANumberIsNotABooleanAndABooleanIsNotANumber() throws {
        let days: [String: Any] = ["Header": "DateReceived", "Qualifier": "IsLessThan", "Expression": "7",
                                   "DateIsRelative": true, "DateUnitType": 1]
        XCTAssertEqual(SmartMailboxCriterion.fromPlist(try fromDisk(days)), .inLast(.dateReceived, amount: 7, unit: .days))

        var booleanUnit = days; booleanUnit["DateUnitType"] = true
        XCTAssertNil(SmartMailboxCriterion.fromPlist(try fromDisk(booleanUnit)), "true is not unit 1")
        var numericFlag = days; numericFlag["DateIsRelative"] = 1
        XCTAssertNil(SmartMailboxCriterion.fromPlist(try fromDisk(numericFlag)), "1 is not true")
        var realUnit = days; realUnit["DateUnitType"] = 1.5
        XCTAssertNil(SmartMailboxCriterion.fromPlist(try fromDisk(realUnit)))

        // A criterion with a field outside its calibrated shape is not editable.
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Expression": "x", "DateUnitType": 1]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "ContainsAttachments", "Other": "x"]))
        XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "from", "Expression": "x", "CriterionUniqueId": 7]))
        XCTAssertEqual(SmartMailboxCriterion.fromPlist(["Header": "from", "Expression": "x", "CriterionUniqueId": "C"]),
                       .text(.from, .contains, "x"))

        // The outer all-must-match flag: a number is not the boolean the standard shape has.
        let box = try XCTUnwrap(SmartMailbox.fromPlist(try fromDisk([
            "MailboxID": "X", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": 1,
            "MailboxCriteria": [["Header": "NotInJunkMailbox"],
                                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                                 "Criteria": [["Header": "from", "Expression": "x"]]]],
        ])))
        XCTAssertFalse(box.editable)
    }

    // spec-example: smart-mailboxes / criterion text of spaces
    func testATextValueOfSpacesIsRefusedOnInputAndNotEditableWhenStored() throws {
        for blank in ["", " ", "\u{3000} "] {
            XCTAssertThrowsError(try SmartMailboxDefinition.parse([
                "name": "n", "match": "all", "criteria": [["field": "subject", "qualifier": "contains", "value": blank]],
            ]), "input \"\(blank)\"")
            XCTAssertNil(SmartMailboxCriterion.fromPlist(["Header": "subject", "Expression": blank]), "stored \"\(blank)\"")
        }
        XCTAssertEqual(SmartMailboxCriterion.fromPlist(["Header": "subject", "Expression": " x "]), .text(.subject, .contains, " x "))
    }
}
