import Foundation
import MailSQLite

/// add-smart-mailboxes (#763): the `list_smart_mailboxes` output shape, as
/// `JSONSerialization` objects. Absent values are `NSNull` so they serialize as JSON
/// null rather than disappearing; keys that a criterion kind does not have
/// (`qualifier` for flagged/read_status, both for has_attachment) are omitted.
enum SmartMailboxJSON {
    static func listed(_ entry: SmartMailboxStore.Listed) -> [String: Any] {
        let mailbox = entry.mailbox
        return [
            "id": mailbox.id,
            "name": mailbox.name,
            "match": mailbox.match.rawValue,
            "include_sent": mailbox.includeSent,
            "include_trash": mailbox.includeTrash,
            "evaluable": SmartMailboxQuery.plan(for: mailbox, exclusions: nil) == .exclusionsUnresolved,
            "unread_count": entry.unreadCount.map { $0 as Any } ?? NSNull(),
            "in_folder": entry.inFolder,
            "criteria": mailbox.criteria.map(criterion),
        ]
    }

    static func criterion(_ listed: SmartMailboxListedCriterion) -> [String: Any] {
        switch listed {
        case .mapped(let criterion):
            var object = mapped(criterion)
            object["evaluable"] = criterion.field != .entireMessage
            return object
        case .raw(let header, let qualifier, let expression):
            return [
                "field": NSNull(),
                "header": header.map { $0 as Any } ?? NSNull(),
                "qualifier_raw": qualifier.map { $0 as Any } ?? NSNull(),
                "expression_raw": expression.map { $0 as Any } ?? NSNull(),
                "evaluable": false,
            ]
        }
    }

    private static func mapped(_ criterion: SmartMailboxCriterion) -> [String: Any] {
        let field = criterion.field.rawValue
        switch criterion {
        case .text(_, let qualifier, let value):
            return ["field": field, "qualifier": qualifier.rawValue, "value": value]
        case .inLast(_, let amount, let unit):
            return ["field": field, "qualifier": "in_last", "value": ["amount": amount, "unit": unit.rawValue]]
        case .flagged(let flagged):
            return ["field": field, "value": flagged]
        case .readStatus(let read):
            return ["field": field, "value": read ? "read" : "unread"]
        case .hasAttachment:
            return ["field": field]
        }
    }
}
