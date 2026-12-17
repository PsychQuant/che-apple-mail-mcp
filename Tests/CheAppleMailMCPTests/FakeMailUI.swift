import ApplicationServices
import Foundation
@testable import CheAppleMailMCP

/// add-smart-mailboxes (#763): a synthetic Mail interface for `SmartMailboxEditorDriver`.
/// It has viewer windows, a sidebar and the smart mailbox editor with the element structure
/// observed on macOS 27 / Mail V10, and a clock that moves only when the driver sleeps.
final class FakeNode: MailUINode {
    var attributes: [String: () -> Any?] = [:]
    var kids: () -> [FakeNode] = { [] }
    var actions: [String: () -> Void] = [:]
    var setters: [String: (Any) -> Void] = [:]
    /// A control removed from the interface answers nothing, like a stale `AXUIElement`.
    var alive = true
    /// False while reading this node's children fails (Mail busy), as distinct from no children.
    var childrenReadable: () -> Bool = { true }
    /// True for an attribute Mail does not answer for at the moment.
    var unreadable: (String) -> Bool = { _ in false }

    init(_ role: String, id: String = "", title: String = "", value: (() -> Any?)? = nil, at point: CGPoint = .zero) {
        attributes[kAXRoleAttribute] = { role }
        attributes["AXIdentifier"] = { id }
        attributes[kAXTitleAttribute] = { title }
        attributes[kAXPositionAttribute] = { point }
        if let value { attributes[kAXValueAttribute] = value }
    }

    private func read(_ attribute: String) -> Any? { alive && !unreadable(attribute) ? attributes[attribute]?() : nil }
    func string(_ attribute: String) -> String? { read(attribute) as? String }
    func int(_ attribute: String) -> Int? { read(attribute) as? Int }
    func bool(_ attribute: String) -> Bool? { read(attribute) as? Bool }
    func point(_ attribute: String) -> CGPoint? { read(attribute) as? CGPoint }
    func node(_ attribute: String) -> FakeNode? { read(attribute) as? FakeNode }
    func nodes(_ attribute: String) -> [FakeNode]? {
        guard alive else { return nil }
        if attribute == kAXChildrenAttribute { return childrenReadable() ? kids() : nil }
        return read(attribute) as? [FakeNode]
    }
    func isSame(_ other: FakeNode) -> Bool { self === other }
    func perform(_ action: String) -> Bool {
        guard alive, let run = actions[action] else { return false }
        run(); return true
    }
    func set(_ attribute: String, _ value: Any) -> Bool {
        guard alive, let run = setters[attribute] else { return false }
        run(value); return true
    }
}

final class FakeMailUI {
    typealias Item = SmartMailboxUIString

    // MARK: What a test can change
    var smartMailboxes = ["Existing", "Other"]
    var hasViewer = true
    var sectionExpanded = true
    var selectedLabel: String? = "Inbox"
    var otherWindows: [String] = []
    /// The editor shows this name on opening; nil means the right one.
    var editorOpensOn: String?
    var existingRows = 3
    var ignoredMenuOpens = 0
    var ignoredEntryPresses = 0
    var ignoredAddPresses = 0
    var ignoredDefaultPress = false
    /// Mail answers nothing for this long after the default button is pressed.
    var silenceAfterDefault: TimeInterval = 0
    /// Every choice in this popup lands on the next entry instead.
    var misdirectedItem: Item?
    var closeDelay: TimeInterval = 0.2
    var answersWindows = true
    var windowsReordered = 0
    var language = "L"
    /// While false, reading the viewer's children fails.
    var viewerChildrenReadable = true
    /// After the default button is pressed, the viewer's children cannot be read for this long.
    var viewerChildrenUnreadableAfterDefault: TimeInterval = 0
    /// Reading the editor's default button takes this long (once).
    var defaultButtonReadTakes: TimeInterval = 0
    /// Toggling the include-sent checkbox closes the editor and opens another one with the
    /// same contents in its place.
    var replacePanelWhenSentToggles = false
    /// Mail stores this instead of the text a criterion value field is given.
    var fieldValueFilter: ((String) -> String)?
    /// While false, the editor panel does not answer for its identifier.
    var panelIdentifierReadable = true
    /// Pressing the default button makes the panel stop answering for its identifier.
    var panelIdentifierUnreadableAfterDefault = false
    /// Mail answers for its window list once, then no more.
    var windowsAnswerOnce = false
    /// The user opens a viewer of their own just as the tool's new-viewer press is handled.
    var userViewerOpensWithNewViewer = false
    /// How long Mail takes to show the viewer the tool asked for.
    var newViewerDelay: TimeInterval = 0.3
    /// While false, the controls of the criterion rows do not answer for their role.
    var rowRolesReadable = true
    /// While false, the Smart Mailboxes section does not tell whether it is expanded.
    var sectionDisclosureReadable = true
    /// Mail stores this instead of the name the name field is given.
    var nameValueFilter: ((String) -> String)?
    /// The name field shows this for a moment after it is set, then the name it was given.
    var nameTransientValue: String?
    /// After this many reads of the window list, a window in which a message is written appears.
    var composeWindowAppearsAfterReads: Int?
    /// While false, the menu items do not tell whether they are enabled.
    var menuEnabledReadable = true
    /// The smart mailbox row at this position does not tell its name.
    var unreadableSmartMailboxRow: Int?
    /// The entries of a popup menu stop answering once the menu is closed.
    var menuEntriesDieOnClose = false
    /// After this item is chosen, its popup shows the other item for a moment first.
    var transientChoice: (item: Item, shows: Item)?
    /// Expanding the section makes it stop telling whether it is expanded.
    var disclosureUnreadableAfterExpand = false
    /// A viewer of the user's appears while a menu item's state is read.
    var userViewerAppearsOnEnabledRead = false
    /// The name field takes the text it is given only at the read that ends the attempt.
    var nameAppliesOnEndingRead = false
    /// The popup buttons stop telling their value once one of them was pressed.
    var popupValueUnreadableAfterPress = false
    /// How often a popup button was pressed.
    var popupPresses = 0
    /// Every popup button already shows a menu that this run did not open.
    var menusStartOpen = false
    /// The second read of the editor's default button gives no button.
    var defaultButtonSecondReadFails = false
    /// Which control ignores what is done to it, keeps its old value while it is polled, and
    /// shows a third value at the first read of the next attempt.
    enum LateThird { case checkbox, name, popup }
    var lateThird: LateThird?
    /// Cancelling a popup menu leaves it open.
    var menuCancelIgnored = false
    /// A window in which a message is written appears while a menu item's state is read.
    var composeWindowAppearsOnEnabledRead = false
    /// While false, popup buttons do not tell their current value.
    var popupValuesReadable = true
    /// After this many reads of the window list, a viewer of the user's appears.
    var userViewerAppearsAfterReads: Int?
    /// The second read of the editor's default button takes this long.
    var defaultButtonSecondReadTakes: TimeInterval = 0
    /// The smart mailbox row at this position tells its name once per look, then no more.
    var smartMailboxRowAnswersOnce: Int?
    /// While false, the entries of popup menus do not tell whether they are enabled.
    var popupEntriesEnabledReadable = true
    /// The editor closes again a moment after it opened.
    var editorClosesRightAfterOpening = false
    /// A checkbox shows the mixed state for a moment after it is pressed.
    var checkboxTransientMixed = false
    /// A viewer window the user opened during the run.
    private(set) var userViewerOpen = false
    /// Changes the name the open editor shows, as a person typing into it would.
    func typeIntoNameField(_ name: String) { editor?.name = name }
    /// Closes the editor at once, as when Mail takes it away.
    func closeEditorNow() { close() }

    // MARK: What a test reads afterwards
    private(set) var log: [String] = []
    private(set) var saved: Editor?
    var editorOpen: Bool { editor != nil }
    private(set) var time = Date(timeIntervalSince1970: 1_800_000_000)

    struct Editor: Equatable {
        struct Row: Equatable { var items: [Item]; var text: String? }
        var name = ""
        var match = Item.matchAll
        var sent = false
        var trash = false
        var rows: [Row] = []
    }

    // MARK: Clock
    private var pending: [(at: Date, run: () -> Void)] = []
    func now() -> Date { time }
    func sleep(_ interval: TimeInterval) {
        time.addTimeInterval(interval)
        let due = pending.filter { $0.at <= time }
        pending.removeAll { $0.at <= time }
        due.forEach { $0.run() }
    }
    private func after(_ delay: TimeInterval, _ run: @escaping () -> Void) { pending.append((time.addingTimeInterval(delay), run)) }
    /// Runs `run` once the driver's sleeps have moved the clock by `delay`.
    func schedule(_ delay: TimeInterval, _ run: @escaping () -> Void) { after(delay, run) }
    func openUserViewer() { userViewerOpen = true }

    func name(_ item: Item) -> String { "\(language)-\(item)" }

    // MARK: Application
    private(set) lazy var app: FakeNode = {
        let app = FakeNode(kAXApplicationRole)
        app.attributes[kAXWindowsAttribute] = { [unowned self] in
            guard self.answersWindows else { return nil }
            if self.windowsAnswerOnce { self.answersWindows = false }
            if let after = self.userViewerAppearsAfterReads {
                if after == 0 { self.userViewerOpen = true; self.userViewerAppearsAfterReads = nil }
                else { self.userViewerAppearsAfterReads = after - 1 }
            }
            if let after = self.composeWindowAppearsAfterReads {
                if after == 0 { self.otherWindows = ["_NS:41"]; self.composeWindowAppearsAfterReads = nil }
                else { self.composeWindowAppearsAfterReads = after - 1 }
            }
            var windows = self.otherWindows.map { FakeNode(kAXWindowRole, id: $0) }
            if self.hasViewer { windows.append(self.viewer) }
            if self.userViewerOpen { windows.append(self.userViewer) }
            if !self.hasViewer, let panel = self.panel { windows.append(panel) }
            // The order changes at every look: nothing may depend on it.
            self.windowsReordered += 1
            return self.windowsReordered % 2 == 0 ? windows.reversed() : windows
        }
        func item(_ id: String, enabled: @escaping () -> Bool = { true }, _ run: @escaping () -> Void) -> FakeNode {
            let item = FakeNode(kAXMenuItemRole, id: id)
            item.attributes[kAXEnabledAttribute] = { [unowned self] in
                if self.composeWindowAppearsOnEnabledRead { self.composeWindowAppearsOnEnabledRead = false; self.otherWindows = ["_NS:41"] }
                if self.userViewerAppearsOnEnabledRead { self.userViewerAppearsOnEnabledRead = false; self.userViewerOpen = true }
                return enabled()
            }
            item.unreadable = { [unowned self] in $0 == kAXEnabledAttribute && !self.menuEnabledReadable }
            item.actions[kAXPressAction] = run
            return item
        }
        let items = [
            item("Mail.menuBar.fileMenu.newViewerWindow") { [unowned self] in
                self.log.append("new viewer"); self.after(self.newViewerDelay) { self.hasViewer = true }
                if self.userViewerOpensWithNewViewer { self.after(0.1) { self.userViewerOpen = true } }
            },
            item("Mail.menuBar.mailboxMenu.newSmartMailbox") { [unowned self] in self.open(Editor(name: "New", rows: [.init(items: [.fieldFrom, .qualifierContains], text: "x")])) },
            item("Mail.menuBar.mailboxMenu.editSmartMailbox",
                 enabled: { [unowned self] in self.smartMailboxes.contains(self.selectedLabel ?? "") }) { [unowned self] in
                self.open(Editor(name: self.editorOpensOn ?? self.selectedLabel ?? "", match: .matchAny, sent: true, trash: true,
                                 rows: Array(repeating: .init(items: [.fieldSubject, .qualifierContains], text: "old"), count: self.existingRows)))
            },
        ]
        let menu = FakeNode(kAXMenuRole); menu.kids = { items }
        let barItem = FakeNode(kAXMenuBarItemRole); barItem.kids = { [menu] }
        let bar = FakeNode(kAXMenuBarRole); bar.kids = { [barItem] }
        app.attributes[kAXMenuBarAttribute] = { bar }
        return app
    }()

    // MARK: Viewer and sidebar
    private lazy var viewer: FakeNode = {
        let window = FakeNode(kAXWindowRole, id: "Mail.messageViewer.window.1")
        let close = FakeNode(kAXButtonRole)
        close.actions[kAXPressAction] = { [unowned self] in self.log.append("close viewer"); self.after(0.2) { self.hasViewer = false } }
        window.attributes[kAXCloseButtonAttribute] = { close }
        let outline = FakeNode(kAXOutlineRole, id: "MailboxesOutlineView")
        outline.attributes[kAXRowsAttribute] = { [unowned self] in self.sidebarRows() }
        let area = FakeNode(kAXScrollAreaRole); area.kids = { [outline] }
        let group = FakeNode(kAXSplitGroupRole); group.kids = { [area] }
        window.kids = { [unowned self] in self.panel.map { [group, $0] } ?? [group] }
        window.childrenReadable = { [unowned self] in self.viewerChildrenReadable }
        return window
    }()

    private lazy var userViewer: FakeNode = {
        let window = FakeNode(kAXWindowRole, id: "Mail.messageViewer.window.2")
        let close = FakeNode(kAXButtonRole)
        close.actions[kAXPressAction] = { [unowned self] in self.log.append("close user viewer"); self.after(0.2) { self.userViewerOpen = false } }
        window.attributes[kAXCloseButtonAttribute] = { close }
        // A viewer like any other: it has the sidebar, so it can be used for an update.
        let outline = FakeNode(kAXOutlineRole, id: "MailboxesOutlineView")
        outline.attributes[kAXRowsAttribute] = { [unowned self] in self.sidebarRows() }
        let area = FakeNode(kAXScrollAreaRole); area.kids = { [outline] }
        let group = FakeNode(kAXSplitGroupRole); group.kids = { [area] }
        window.kids = { [group] }
        return window
    }()

    private func sidebarRows() -> [FakeNode] {
        func row(_ label: String, level: Int, role: String, selectable: Bool = true) -> FakeNode {
            let text = FakeNode(role, value: { label })
            let cell = FakeNode(kAXCellRole); cell.kids = { [text] }
            let row = FakeNode(kAXRowRole); row.kids = { [cell] }
            row.attributes[kAXDisclosureLevelAttribute] = { level }
            row.attributes[kAXSelectedAttribute] = { [unowned self] in selectable && self.selectedLabel == label }
            row.setters[kAXSelectedAttribute] = { [unowned self] _ in self.log.append("select \(label)"); self.selectedLabel = label }
            return row
        }
        let section = row(name(.sectionTitle), level: 0, role: kAXStaticTextRole)
        section.attributes[kAXDisclosingAttribute] = { [unowned self] in self.sectionExpanded }
        section.unreadable = { [unowned self] in $0 == kAXDisclosingAttribute && !self.sectionDisclosureReadable }
        section.setters[kAXDisclosingAttribute] = { [unowned self] value in
            self.sectionExpanded = value as? Bool == true
            self.log.append(self.sectionExpanded ? "expand" : "collapse")
            if self.sectionExpanded, self.disclosureUnreadableAfterExpand { self.sectionDisclosureReadable = false }
            if !self.sectionExpanded, self.smartMailboxes.contains(self.selectedLabel ?? "") { self.selectedLabel = nil }
        }
        var rows = [row("Favourites", level: 0, role: kAXStaticTextRole), row("Inbox", level: 1, role: kAXTextFieldRole), section]
        if sectionExpanded {
            rows += smartMailboxes.enumerated().map { index, name in
                let node = row(name, level: 1, role: kAXTextFieldRole)
                if index == unreadableSmartMailboxRow { node.kids()[0].kids()[0].unreadable = { $0 == kAXValueAttribute } }
                if index == smartMailboxRowAnswersOnce {
                    var reads = 0
                    node.kids()[0].kids()[0].unreadable = { attribute in
                        guard attribute == kAXValueAttribute else { return false }
                        reads += 1
                        return reads > 1
                    }
                }
                return node
            }
        }
        // An ordinary mailbox with a smart mailbox's name, outside the section.
        return rows + [row("Account", level: 0, role: kAXStaticTextRole), row("Existing", level: 2, role: kAXTextFieldRole, selectable: false)]
    }

    // MARK: Editor
    private var editor: Editor?
    private var panel: FakeNode?
    private var rowNodes: [[FakeNode]] = []

    private func open(_ contents: Editor) {
        log.append("open editor")
        after(0.4) { [unowned self] in
            self.editor = contents
            self.rowNodes = contents.rows.indices.map { self.makeRow($0) }
            self.panel = self.makePanel()
            // The panel is there, its criterion rows not yet, and it goes before they show.
            if self.editorClosesRightAfterOpening { self.rowNodes = []; self.after(0.05) { self.close() } }
        }
    }

    private func close() {
        panel?.alive = false
        rowNodes.joined().forEach { $0.alive = false }
        panel = nil; editor = nil; rowNodes = []
    }

    private func makePanel() -> FakeNode {
        let panel = FakeNode(hasViewer ? kAXSheetRole : kAXWindowRole, id: "Mail.smartMailboxPanel")
        panel.unreadable = { [unowned self] in $0 == "AXIdentifier" && !self.panelIdentifierReadable }
        var nameSetAt: Date?, nameLateReads = 0
        var pendingName: String?
        let name = FakeNode(kAXTextFieldRole, value: { [unowned self] in
            // The second read from 3 seconds after the set is the one that ends the attempt.
            if let pending = pendingName, let at = nameSetAt, self.time >= at.addingTimeInterval(3) {
                nameLateReads += 1
                if nameLateReads >= 2 { self.editor?.name = pending; pendingName = nil; nameSetAt = nil }
                return self.editor?.name
            }
            // The reads from 3 seconds after the set: the last of the poll, the one that ends the
            // attempt, then the first of the next attempt.
            if let at = nameSetAt, self.time >= at.addingTimeInterval(3) {
                nameLateReads += 1
                if nameLateReads >= 3 { return "third" }
            }
            return self.editor?.name
        })
        name.setters[kAXValueAttribute] = { [unowned self] in
            self.log.append("set name")
            if self.lateThird == .name { nameSetAt = self.time; nameLateReads = 0; return }
            if self.nameAppliesOnEndingRead { pendingName = ($0 as! String); nameSetAt = self.time; nameLateReads = 0; return }
            let text = $0 as! String
            if let transient = self.nameTransientValue {
                self.editor?.name = transient
                self.after(0.2) { self.editor?.name = text }
            } else {
                self.editor?.name = self.nameValueFilter?(text) ?? text
            }
        }
        let match = popup([.matchAll, .matchAny], get: { [unowned self] in self.editor?.match ?? .matchAll }) { [unowned self] in self.editor?.match = $0 }
        func box(_ item: Item, _ path: WritableKeyPath<Editor, Bool>) -> FakeNode {
            var mixedUntil: Date?
            var pressedAt: Date?, lateReads = 0
            let box = FakeNode(kAXCheckBoxRole, title: self.name(item), value: { [unowned self] in
                if let until = mixedUntil, self.time < until { return 2 }
                // From 3 seconds after the press: the last read of the poll, then the next attempt's.
                if let at = pressedAt, self.time >= at.addingTimeInterval(3) {
                    lateReads += 1
                    if lateReads >= 2 { return 2 }
                }
                return self.editor?[keyPath: path] == true ? 1 : 0
            })
            box.actions[kAXPressAction] = { [unowned self] in
                if self.lateThird == .checkbox { self.log.append("press checkbox"); pressedAt = self.time; lateReads = 0; return }
                self.editor?[keyPath: path].toggle()
                if self.checkboxTransientMixed { mixedUntil = self.time.addingTimeInterval(0.2) }
                if item == .includeSent, self.replacePanelWhenSentToggles {
                    self.replacePanelWhenSentToggles = false
                    self.log.append("replace editor")
                    self.panel?.alive = false
                    self.panel = self.makePanel()
                }
            }
            return box
        }
        let area = FakeNode(kAXScrollAreaRole)
        area.kids = { [unowned self] in Array(self.rowNodes.joined().reversed()) }
        let ok = FakeNode(kAXButtonRole), cancel = FakeNode(kAXButtonRole)
        ok.attributes[kAXEnabledAttribute] = { true }
        ok.actions[kAXPressAction] = { [unowned self] in
            self.log.append("default")
            if self.panelIdentifierUnreadableAfterDefault { self.panelIdentifierReadable = false }
            if self.viewerChildrenUnreadableAfterDefault > 0 {
                self.viewerChildrenReadable = false
                self.after(self.viewerChildrenUnreadableAfterDefault) { self.viewerChildrenReadable = true }
            }
            if self.silenceAfterDefault > 0 {
                self.answersWindows = false
                self.after(self.silenceAfterDefault) { self.answersWindows = true }
            }
            if self.ignoredDefaultPress { return }
            self.saved = self.editor
            self.after(self.closeDelay) { self.close() }
        }
        cancel.actions[kAXPressAction] = { [unowned self] in self.log.append("cancel"); self.after(0.1) { self.close() } }
        var buttonReads = 0
        panel.attributes[kAXDefaultButtonAttribute] = { [unowned self] in
            buttonReads += 1
            self.time.addTimeInterval(self.defaultButtonReadTakes)
            self.defaultButtonReadTakes = 0
            if buttonReads == 2 { self.time.addTimeInterval(self.defaultButtonSecondReadTakes) }
            if buttonReads == 2, self.defaultButtonSecondReadFails { return nil }
            return ok
        }
        panel.attributes[kAXCancelButtonAttribute] = { cancel }
        let parts = [box(.includeSent, \.sent), box(.includeTrash, \.trash), name, match, area]
        panel.kids = { parts }
        return panel
    }

    private static let fieldItems: [Item] = [.fieldEntireMessage, .fieldFrom, .fieldAnyRecipient, .fieldSubject, .fieldDateReceived,
                                             .fieldDateLastViewed, .fieldFlagged, .fieldUnflagged, .fieldRead, .fieldUnread, .fieldHasAttachment]
    private static let textItems: [Item] = [.qualifierContains, .qualifierDoesNotContain, .qualifierBeginsWith, .qualifierEndsWith, .qualifierIsEqualTo]
    private static func isText(_ item: Item) -> Bool { [.fieldEntireMessage, .fieldFrom, .fieldAnyRecipient, .fieldSubject].contains(item) }
    private static func isDate(_ item: Item) -> Bool { [.fieldDateReceived, .fieldDateLastViewed].contains(item) }

    /// Choosing a field or a date comparison replaces the row's controls, as Mail does.
    private func rebuild(_ index: Int, _ row: Editor.Row) {
        editor?.rows[index] = row
        rowNodes[index].forEach { $0.alive = false }
        rowNodes[index] = []
        after(0.1) { [unowned self] in if self.editor != nil { self.rowNodes[index] = self.makeRow(index) } }
    }

    private func makeRow(_ index: Int) -> [FakeNode] {
        guard let row = editor?.rows[index] else { return [] }
        let y = CGFloat(100 + 30 * index)
        var nodes = [popup(Self.fieldItems, at: CGPoint(x: 10, y: y), get: { [unowned self] in self.editor!.rows[index].items[0] }) { [unowned self] item in
            if Self.isText(item) { self.rebuild(index, .init(items: [item, .qualifierContains], text: "")) }
            else if Self.isDate(item) { self.rebuild(index, .init(items: [item, .sectionTitle], text: nil)) }  // "is today"
            else { self.rebuild(index, .init(items: [item], text: nil)) }
        }]
        if row.items.count > 1 {
            let date = Self.isDate(row.items[0])
            nodes.append(popup(date ? [.sectionTitle, .qualifierInLast] : Self.textItems, at: CGPoint(x: 100, y: y + 1),
                               get: { [unowned self] in self.editor!.rows[index].items[1] }) { [unowned self] item in
                if date, item == .qualifierInLast { self.rebuild(index, .init(items: [row.items[0], item, .unitDays], text: "1")) }
                else { self.editor?.rows[index].items[1] = item }
            })
        }
        if row.items.count > 2 {
            nodes.append(popup([.unitDays, .unitWeeks], at: CGPoint(x: 300, y: y), get: { [unowned self] in self.editor!.rows[index].items[2] }) { [unowned self] in
                self.editor?.rows[index].items[2] = $0
            })
        }
        if row.text != nil {
            let field = FakeNode(kAXTextFieldRole, value: { [unowned self] in self.editor?.rows[index].text }, at: CGPoint(x: 200, y: y - 2))
            field.setters[kAXValueAttribute] = { [unowned self] in
                self.log.append("set value \(index)")
                let text = $0 as? String
                self.editor?.rows[index].text = text.map { self.fieldValueFilter?($0) ?? $0 }
            }
            nodes.append(field)
        }
        let add = FakeNode(kAXButtonRole, id: "_NS:22", at: CGPoint(x: 400, y: y)), remove = FakeNode(kAXButtonRole, id: "_NS:10", at: CGPoint(x: 420, y: y))
        add.actions[kAXPressAction] = { [unowned self] in
            if self.ignoredAddPresses > 0 { self.ignoredAddPresses -= 1; return }
            self.editor?.rows.append(.init(items: [.fieldFrom, .qualifierContains], text: ""))
            self.rowNodes.append(self.makeRow(self.rowNodes.count))
        }
        remove.actions[kAXPressAction] = { [unowned self] in
            self.editor?.rows.removeLast(); self.rowNodes.removeLast().forEach { $0.alive = false }
        }
        let all = nodes + [add, remove]
        all.forEach { node in
            let before = node.unreadable
            node.unreadable = { [unowned self] in before($0) || ($0 == kAXRoleAttribute && !self.rowRolesReadable) }
        }
        return all
    }

    private func popup(_ items: [Item], at point: CGPoint = .zero, get: @escaping () -> Item, choose: @escaping (Item) -> Void) -> FakeNode {
        var menu: FakeNode?
        if menusStartOpen {
            let foreign = FakeNode(kAXMenuRole)
            foreign.actions[kAXCancelAction] = { [unowned self] in self.log.append("cancel menu") }
            menu = foreign
        }
        var pressed = false
        var transient: (item: Item, until: Date)?
        var chosenAt: (item: Item, at: Date)?, lateReads = 0
        let popup = FakeNode(kAXPopUpButtonRole, value: { [unowned self] in
            if self.editor == nil { return nil }
            // From 4 seconds after an ignored choice: the last read of the poll, the one that
            // ends the attempt, then the first of the next attempt, which shows a third entry.
            if let chosen = chosenAt, self.time >= chosen.at.addingTimeInterval(4),
               let other = items.first(where: { $0 != get() && $0 != chosen.item }) {
                lateReads += 1
                if lateReads >= 3 { return self.name(other) }
            }
            if let shown = transient, self.time < shown.until { return self.name(shown.item) }
            return self.name(get())
        }, at: point)
        popup.unreadable = { [unowned self] in
            $0 == kAXValueAttribute && (!self.popupValuesReadable || (pressed && self.popupValueUnreadableAfterPress))
        }
        popup.kids = { menu.map { [$0] } ?? [] }
        popup.actions[kAXPressAction] = { [unowned self] in
            if menu != nil { self.log.append("press over open menu") }
            self.popupPresses += 1; pressed = true
            if self.ignoredMenuOpens > 0 { self.ignoredMenuOpens -= 1; return }
            let opened = FakeNode(kAXMenuRole)
            let entries = items.enumerated().map { index, item -> FakeNode in
                let entry = FakeNode(kAXMenuItemRole, title: self.name(item))
                entry.attributes[kAXEnabledAttribute] = { true }
                entry.unreadable = { [unowned self] in $0 == kAXEnabledAttribute && !self.popupEntriesEnabledReadable }
                entry.actions[kAXPressAction] = {
                    if self.menuEntriesDieOnClose { menu?.kids().forEach { $0.alive = false } }
                    menu = nil
                    self.log.append("choose \(item)")
                    if self.lateThird == .popup, items.count > 2 { chosenAt = (item, self.time); lateReads = 0; return }
                    if let choice = self.transientChoice, choice.item == item {
                        transient = (choice.shows, self.time.addingTimeInterval(0.2))
                    }
                    if self.ignoredEntryPresses > 0 { self.ignoredEntryPresses -= 1; return }
                    choose(item == self.misdirectedItem ? items[(index + 1) % items.count] : item)
                }
                return entry
            }
            opened.kids = { entries }
            opened.actions[kAXCancelAction] = {
                self.log.append("cancel menu")
                if self.menuCancelIgnored { return }
                if self.menuEntriesDieOnClose { entries.forEach { $0.alive = false } }
                menu = nil
            }
            self.after(0.1) { menu = opened }
        }
        return popup
    }
}
