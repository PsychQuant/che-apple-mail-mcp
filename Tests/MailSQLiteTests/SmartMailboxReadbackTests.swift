import XCTest
@testable import MailSQLite

/// add-smart-mailboxes task 3.6 (#763): read back the plist after every write
/// (spec: Read back the plist after every write).
final class SmartMailboxReadbackTests: XCTestCase {

    private let requested = SmartMailboxDefinition(
        name: "測試-763-a", match: .all, includeSent: false, includeTrash: false,
        criteria: [.text(.from, .contains, "a@b.test"), .flagged(true), .hasAttachment])

    private func listed(_ id: String, _ definition: SmartMailboxDefinition, editable: Bool = true,
                        extra: [SmartMailboxListedCriterion] = []) -> SmartMailboxStore.Listed {
        let mailbox = SmartMailbox(id: id, name: definition.name, match: definition.match,
                                   includeSent: definition.includeSent, includeTrash: definition.includeTrash,
                                   criteria: definition.criteria.map { .editable($0) } + extra, editable: editable)
        return SmartMailboxStore.Listed(mailbox: mailbox, unreadCount: nil)
    }

    // MARK: - diff

    func testIdenticalDefinitionHasNoDiff() {
        XCTAssertEqual(SmartMailboxReadback.diff(requested: requested, stored: listed("A", requested).mailbox), [])
    }

    // spec-example: smart-mailboxes / read-back outcomes
    func testDiffNamesEachDifference() {
        var stored = requested
        stored.match = .any
        stored.includeTrash = true
        stored.criteria[1] = .flagged(false)
        let lines = SmartMailboxReadback.diff(requested: requested, stored: listed("A", stored).mailbox)
        XCTAssertEqual(lines, [
            "match: requested all, stored any",
            "include_trash: requested false, stored true",
            "criteria[1]: requested flagged true, stored flagged false",
        ])
    }

    // spec-example: smart-mailboxes / read-back outcomes
    func testANonStandardStoredDefinitionIsNeverVerified() {
        // For example the stored entry lost its junk exclusion: same fields, not the standard shape.
        let stored = listed("A", requested, editable: false)
        let lines = SmartMailboxReadback.diff(requested: requested, stored: stored.mailbox)
        XCTAssertEqual(lines, ["shape: the stored definition is not the standard shape this version writes"])
        let outcome = SmartMailboxReadback.poll(requested: requested, read: { [stored] }, locate: { $0.first }, sleep: { _ in })
        XCTAssertEqual(outcome, .mismatch(id: "A", diff: lines))
    }

    func testDiffReportsCountAndUnsupportedCriteria() {
        var shorter = requested
        shorter.criteria.removeLast()
        XCTAssertEqual(SmartMailboxReadback.diff(requested: requested, stored: listed("A", shorter).mailbox), [
            "criteria count: requested 3, stored 2",
            "criteria[2]: requested has_attachment, stored (none)",
        ])
        let withRaw = listed("A", shorter, editable: false, extra: [.raw(header: "SenderIsVIP", qualifier: nil, expression: nil)])
        XCTAssertEqual(SmartMailboxReadback.diff(requested: requested, stored: withRaw.mailbox), [
            "criteria[2]: requested has_attachment, stored unsupported header SenderIsVIP",
            "shape: the stored definition is not the standard shape this version writes",
        ])
    }

    func testDiffDescribesEveryCriterionKind() {
        let a = SmartMailboxDefinition(name: "n", match: .all, includeSent: true, includeTrash: true, criteria: [
            .text(.subject, .beginsWith, "x"), .inLast(.dateReceived, amount: 7, unit: .days), .readStatus(read: true)])
        let b = SmartMailboxDefinition(name: "m", match: .all, includeSent: true, includeTrash: true, criteria: [
            .text(.subject, .endsWith, "x"), .inLast(.dateReceived, amount: 2, unit: .weeks), .readStatus(read: false)])
        XCTAssertEqual(SmartMailboxReadback.diff(requested: a, stored: listed("A", b).mailbox), [
            "name: requested \"n\", stored \"m\"",
            "criteria[0]: requested subject begins_with \"x\", stored subject ends_with \"x\"",
            "criteria[1]: requested date_received in_last 7 days, stored date_received in_last 2 weeks",
            "criteria[2]: requested read_status read, stored read_status unread",
        ])
    }

    /// The stored text decides which messages match, and SQLite compares it scalar by scalar: the
    /// same text in another Unicode spelling is a difference, and the line shows both spellings.
    // spec-example: smart-mailboxes / text in another Unicode spelling
    func testAnotherUnicodeSpellingIsADifference() {
        func definition(_ name: String, _ value: String) -> SmartMailboxDefinition {
            SmartMailboxDefinition(name: name, match: .all, includeSent: false, includeTrash: false,
                                   criteria: [.flagged(true), .text(.subject, .contains, value)])
        }
        func lines(_ requested: SmartMailboxDefinition, _ stored: SmartMailboxDefinition) -> [String] {
            SmartMailboxReadback.diff(requested: requested, stored: listed("A", stored).mailbox)
        }
        let composed = definition("測試", "測試 Caf\u{E9}"), decomposed = definition("測試", "測試 Cafe\u{301}")
        let note = " (the same text in two Unicode spellings)"
        XCTAssertEqual(lines(composed, composed), [])
        XCTAssertEqual(lines(decomposed, decomposed), [])
        XCTAssertEqual(lines(composed, decomposed), [
            #"criteria[1]: requested subject contains "測試 Caf\u{E9}", stored subject contains "測試 Cafe\u{301}""# + note])
        XCTAssertEqual(lines(decomposed, composed), [
            #"criteria[1]: requested subject contains "測試 Cafe\u{301}", stored subject contains "測試 Caf\u{E9}""# + note])
        XCTAssertEqual(lines(definition("\u{212B}", "x"), definition("\u{C5}", "x")), [
            #"name: requested "\u{212B}", stored "\u{C5}""# + note])
        // Texts that differ in more than their spelling are shown as they are.
        XCTAssertEqual(lines(composed, definition("測試", "Cafe\u{301}")), [
            "criteria[1]: requested subject contains \"測試 Caf\u{E9}\", stored subject contains \"Cafe\u{301}\""])
    }

    // MARK: - locating the written mailbox

    func testLocateCreatedNeedsANewIdWithTheName() {
        let before: Set<String> = ["OLD"]
        let old = listed("OLD", requested)
        let fresh = listed("NEW", requested)
        XCTAssertEqual(SmartMailboxReadback.locateCreated(before: before, name: requested.name, in: [old, fresh])?.mailbox.id, "NEW")
        XCTAssertNil(SmartMailboxReadback.locateCreated(before: before, name: requested.name, in: [old]),
                     "a pre-existing mailbox with the same name is not the new one")
        var other = requested
        other.name = "other"
        XCTAssertNil(SmartMailboxReadback.locateCreated(before: before, name: requested.name, in: [listed("NEW", other)]))
        XCTAssertNil(SmartMailboxReadback.locateCreated(before: before, name: requested.name,
                                                        in: [listed("N1", requested), listed("N2", requested)]),
                     "two new mailboxes with the name are ambiguous, not guessed")
    }

    /// A new mailbox whose name Mail stored in another Unicode spelling is found, so that the
    /// caller gets its id and the difference, not `pending`.
    // spec-example: smart-mailboxes / text in another Unicode spelling
    func testACreateStoredWithTheNameInAnotherSpellingIsAMismatchNotPending() {
        var wanted = requested, stored = requested
        wanted.name = "Caf\u{E9}"
        stored.name = "Cafe\u{301}"
        var clock = Date(timeIntervalSince1970: 0)
        let result = SmartMailboxReadback.poll(
            requested: wanted, read: { [self.listed("NEW", stored)] },
            locate: { SmartMailboxReadback.locateCreated(before: [], name: wanted.name, in: $0) },
            now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(result, .mismatch(id: "NEW", diff: [
            #"name: requested "Caf\u{E9}", stored "Cafe\u{301}" (the same text in two Unicode spellings)"#]))
    }

    // MARK: - polling

    // spec-example: smart-mailboxes / read-back outcomes
    func testVerifiedAfterThePlistCatchesUp() {
        var reads = 0
        var clock = Date(timeIntervalSince1970: 0)
        let result = SmartMailboxReadback.poll(
            requested: requested,
            read: { reads += 1; return reads < 3 ? [] : [self.listed("NEW", self.requested)] },
            locate: { SmartMailboxReadback.locateCreated(before: [], name: self.requested.name, in: $0) },
            now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(result, .verified(id: "NEW"))
        XCTAssertEqual(reads, 3)
    }

    // spec-example: smart-mailboxes / read-back outcomes
    func testMismatchCarriesTheDiff() {
        var stored = requested
        stored.criteria[0] = .text(.from, .contains, "other")
        var clock = Date(timeIntervalSince1970: 0)
        let result = SmartMailboxReadback.poll(
            requested: requested, read: { [self.listed("A", stored)] },
            locate: { $0.first { $0.mailbox.id == "A" } },
            now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(result, .mismatch(id: "A", diff: [
            "criteria[0]: requested from contains \"a@b.test\", stored from contains \"other\""]))
    }

    // spec-example: smart-mailboxes / read-back outcomes
    func testPendingAfterFiveSecondsAtQuarterSecondSteps() {
        var reads = 0
        var slept: [Double] = []
        var clock = Date(timeIntervalSince1970: 0)
        let result = SmartMailboxReadback.poll(
            requested: requested, read: { reads += 1; return [] }, locate: { _ in nil },
            now: { clock }, sleep: { slept.append($0); clock.addTimeInterval($0) })
        XCTAssertEqual(result, .pending)
        XCTAssertEqual(reads, 21, "one read at 0 s, then one every 0.25 s up to 5 s")
        XCTAssertTrue(slept.allSatisfy { $0 == 0.25 })
    }

    func testUnreadableStoreKeepsPolling() {
        var reads = 0
        var clock = Date(timeIntervalSince1970: 0)
        let result = SmartMailboxReadback.poll(
            requested: requested,
            read: {
                reads += 1
                if reads == 1 { throw SmartMailboxError.storeUnreadable("being rewritten") }
                return [self.listed("A", self.requested)]
            },
            locate: { $0.first }, now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(result, .verified(id: "A"), "a read that fails mid-rewrite is retried, not reported")
    }

    /// A read that comes back after the limit does not decide the outcome.
    // spec-example: smart-mailboxes / read-back outcomes
    func testAReadThatReturnsAfterTheLimitIsPending() throws {
        let definition = try SmartMailboxDefinition.parse([
            "name": "n", "match": "all", "criteria": [["field": "subject", "qualifier": "contains", "value": "x"]]])
        let stored = try XCTUnwrap(SmartMailbox.fromPlist([
            "MailboxID": "A", "MailboxName": "n", "MailboxAllCriteriaMustBeSatisfied": true,
            "MailboxCriteria": [["Header": "NotInJunkMailbox"], ["Header": "NotInTrashMailbox"],
                                ["Header": "NotInASpecialMailbox", "SpecialMailboxType": 3],
                                ["Header": "Compound", "Name": "user criteria", "AllCriteriaMustBeSatisfied": true,
                                 "Criteria": [["Header": "subject", "Expression": "x"]]]]]))
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let slow = SmartMailboxReadback.poll(
            requested: definition,
            read: { clock.addTimeInterval(6); return [SmartMailboxStore.Listed(mailbox: stored, unreadCount: nil, inFolder: false)] },
            locate: { $0.first }, now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(slow, .pending)
        let prompt = SmartMailboxReadback.poll(
            requested: definition,
            read: { clock.addTimeInterval(1); return [SmartMailboxStore.Listed(mailbox: stored, unreadCount: nil, inFolder: false)] },
            locate: { $0.first }, now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(prompt, .verified(id: "A"))
    }

    /// No read is started once the limit has passed.
    // spec-example: smart-mailboxes / read-back outcomes
    func testNoReadIsStartedAfterTheLimit() throws {
        let definition = try SmartMailboxDefinition.parse([
            "name": "n", "match": "all", "criteria": [["field": "subject", "qualifier": "contains", "value": "x"]]])
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        var reads = 0
        let outcome = SmartMailboxReadback.poll(
            requested: definition,
            read: { reads += 1; clock.addTimeInterval(4.9); return [] },
            locate: { $0.first }, now: { clock }, sleep: { clock.addTimeInterval($0) })
        XCTAssertEqual(outcome, .pending)
        XCTAssertEqual(reads, 1, "the second read would start at 5.15 seconds")
    }
}
