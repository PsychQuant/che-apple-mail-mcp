import Foundation

/// add-smart-mailboxes (#763): after Mail's editor is confirmed, read the plist back
/// and compare it with the request.
///
/// The outcome never deletes or reverts anything: a mismatch keeps the smart mailbox
/// and reports the difference, and a timeout reports `pending` because the mailbox may
/// already exist (Mail can write the plist after the editor closes).
public enum SmartMailboxReadback {
    public enum Outcome: Equatable, Sendable {
        case verified(id: String)
        case mismatch(id: String, diff: [String])
        case pending
    }

    public static let interval: TimeInterval = 0.25
    public static let timeout: TimeInterval = 5

    /// The smart mailbox a create wrote: an id absent before the write with the requested
    /// name. Two such mailboxes are ambiguous and give nil rather than a guess.
    ///
    /// The name is matched with Swift's `==`, so another Unicode spelling of it is found too:
    /// that entry is the one the create wrote, and `diff` reports the spelling (#805).
    public static func locateCreated(before: Set<String>, name: String,
                                     in listed: [SmartMailboxStore.Listed]) -> SmartMailboxStore.Listed? {
        let fresh = listed.filter { !before.contains($0.mailbox.id) && $0.mailbox.name == name }
        return fresh.count == 1 ? fresh.first : nil
    }

    /// Reads, locates and compares until the mailbox appears or `timeout` passes.
    /// A read that throws (the file can be mid-rewrite) counts as "not yet".
    public static func poll(requested: SmartMailboxDefinition,
                            read: () throws -> [SmartMailboxStore.Listed],
                            locate: ([SmartMailboxStore.Listed]) -> SmartMailboxStore.Listed?,
                            now: () -> Date = Date.init,
                            sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Outcome {
        let deadline = now().addingTimeInterval(timeout)
        while true {
            // The limit is checked after the read as well: a read that comes back after it does
            // not decide the outcome.
            if let listed = try? read(), now() <= deadline, let found = locate(listed) {
                let lines = diff(requested: requested, stored: found.mailbox)
                return lines.isEmpty ? .verified(id: found.mailbox.id) : .mismatch(id: found.mailbox.id, diff: lines)
            }
            if now() >= deadline { return .pending }
            sleep(interval)
            // No read is started after the limit: its result could not be used.
            if now() > deadline { return .pending }
        }
    }

    /// One line per difference, in a fixed order: name, match, include flags, then criteria.
    ///
    /// Text is compared by Unicode scalars, as the SQLite evaluation compares it: Swift's `==`
    /// would call `é` and `e` + U+0301 equal although they match different messages (#805).
    public static func diff(requested: SmartMailboxDefinition, stored: SmartMailbox) -> [String] {
        var lines: [String] = []
        if !sameScalars(requested.name, stored.name) {
            lines.append(line("name", quoted(requested.name), quoted(stored.name)))
        }
        if requested.match != stored.match {
            lines.append("match: requested \(requested.match.rawValue), stored \(stored.match.rawValue)")
        }
        if requested.includeSent != stored.includeSent {
            lines.append("include_sent: requested \(requested.includeSent), stored \(stored.includeSent)")
        }
        if requested.includeTrash != stored.includeTrash {
            lines.append("include_trash: requested \(requested.includeTrash), stored \(stored.includeTrash)")
        }
        if requested.criteria.count != stored.criteria.count {
            lines.append("criteria count: requested \(requested.criteria.count), stored \(stored.criteria.count)")
        }
        for index in 0..<max(requested.criteria.count, stored.criteria.count) {
            let want = index < requested.criteria.count ? describe(requested.criteria[index]) : "(none)"
            let have: String
            if index < stored.criteria.count {
                switch stored.criteria[index] {
                case .editable(let criterion): have = describe(criterion)
                case .raw(let header, _, _): have = "unsupported header \(header ?? "(none)")"
                }
            } else {
                have = "(none)"
            }
            if !sameScalars(want, have) { lines.append(line("criteria[\(index)]", want, have)) }
        }
        // The fields can agree while the stored entry is not the shape Mail writes (a missing
        // junk exclusion, an extra outer predicate): that entry is not the requested definition.
        if !stored.editable {
            lines.append("shape: the stored definition is not the standard shape this version writes")
        }
        return lines
    }

    private static func sameScalars(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.elementsEqual(b.unicodeScalars)
    }

    /// Two spellings of the same text look alike, so the characters that differ are written as
    /// `\u{…}` and the line says why it is there.
    private static func line(_ label: String, _ want: String, _ have: String) -> String {
        guard want == have else { return "\(label): requested \(want), stored \(have)" }
        return "\(label): requested \(spelled(want, against: have)), stored \(spelled(have, against: want))"
            + " (the same text in two Unicode spellings)"
    }

    /// `text` with the non-ASCII scalars of each character that `other` spells differently escaped.
    private static func spelled(_ text: String, against other: String) -> String {
        func escaped(_ part: String) -> String {
            part.unicodeScalars.map {
                $0.isASCII ? String($0) : "\\u{" + String($0.value, radix: 16, uppercase: true) + "}"
            }.joined()
        }
        guard text.count == other.count else { return escaped(text) }
        return zip(text, other).map { sameScalars(String($0), String($1)) ? String($0) : escaped(String($0)) }.joined()
    }

    static func describe(_ criterion: SmartMailboxCriterion) -> String {
        switch criterion {
        case .text(let field, let qualifier, let value):
            return "\(field.rawValue) \(qualifier.rawValue) \(quoted(value))"
        case .inLast(let field, let amount, let unit):
            return "\(field.rawValue) in_last \(amount) \(unit.rawValue)"
        case .flagged(let flag):
            return "flagged \(flag)"
        case .readStatus(let read):
            return "read_status \(read ? "read" : "unread")"
        case .hasAttachment:
            return "has_attachment"
        }
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
