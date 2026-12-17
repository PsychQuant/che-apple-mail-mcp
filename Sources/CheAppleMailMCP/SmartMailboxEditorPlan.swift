import Foundation

/// add-smart-mailboxes (#763): what to put in Mail's smart mailbox editor. Names are not
/// here: every menu entry and checkbox is an index into `Language.items`, and the driver picks
/// the language from what Mail's field menu lists (design: Resolve criterion names at runtime
/// from Mail's own loctable).
struct SmartMailboxEditorPlan: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        /// 1-based index into `Language.items`.
        var fieldItem: Int
        /// 1-based index, or 0 when the row has no comparison popup.
        var qualifierItem: Int = 0
        /// The text field's content, or nil when the row has no text field.
        var text: String? = nil
        /// 1-based index, or 0 when the row has no unit popup.
        var unitItem: Int = 0

        /// The popups a filled row shows, left to right.
        var popupItems: [Int] { [fieldItem, qualifierItem, unitItem].filter { $0 != 0 } }
    }

    /// One interface language, or several that name every item identically.
    struct Language: Equatable, Sendable {
        /// Per probe item, the names it can have. All must appear in the field menu.
        var probes: [[String]]
        /// Per item, the names it can have, in the order the plan's indices refer to.
        var items: [[String]]
        /// How many items this capability uses (the section title included) the language has
        /// no name for. Such a language is offered so that it can be recognised, never used.
        var missing = 0
    }

    /// Selecting the existing smart mailbox to edit; nil for a create.
    struct Target: Equatable, Sendable {
        var name: String
        var sectionTitles: [String]
    }

    var name: String
    var matchItem: Int
    var includeSentItem: Int
    var includeTrashItem: Int
    var includeSent: Bool
    var includeTrash: Bool
    var rows: [Row]
    var languages: [Language]
    var target: Target?
}
