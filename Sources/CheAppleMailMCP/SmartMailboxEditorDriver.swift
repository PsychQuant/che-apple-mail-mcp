import ApplicationServices
import Foundation

/// add-smart-mailboxes (#763): fills Mail's smart mailbox editor through the Accessibility
/// API (Path 2a) and confirms it. In order:
///
/// 1. Refuse with `MAIL_BUSY`, before anything is pressed, when Mail has a window that is not
///    a plain viewer window.
/// 2. Update only: find or open a viewer window, record the one selected sidebar row, expand
///    the smart mailbox section if collapsed, select the row named `target.name`, and wait
///    until it is the one selected row and the edit menu item is enabled.
/// 3. Press the new or edit menu item and wait for the editor panel, a sheet of a viewer
///    window or, with no viewer open, a window of its own. Update: its name field has to
///    show the target's current name.
/// 4. Read the field menu of the first criterion row and pick the one language whose probe
///    names all appear; otherwise `LOCALIZATION_UNRESOLVED`.
/// 5. Bring the criterion rows to the requested number and fill them, the name, the all/any
///    popup and the two checkboxes, reading every control back after setting it.
/// 6. Read everything once more; only then press the default button, and wait for the panel
///    to close (`confirmed`).
/// 7. Always, also after a failure or a timeout: cancel an editor this run opened and did not
///    confirm, collapse the section if expanded here, reselect the recorded sidebar row, close
///    the viewer if opened here.
///
/// Mail is never brought to the front, no keyboard event is sent, the pointer is not moved
/// and the clipboard is not used. Live on 2026-12-17 (macOS 27, Mail V10): the menu item, the
/// panel and its popup menus all work with another application in front.
final class SmartMailboxEditorDriver<Node: MailUINode> {
    static var viewerWindowIdentifierPrefix: String { "Mail.messageViewer.window" }
    static var newViewerWindowMenuItem: String { "Mail.menuBar.fileMenu.newViewerWindow" }
    static var sidebarOutlineIdentifier: String { "MailboxesOutlineView" }
    static var editSmartMailboxMenuItem: String { "Mail.menuBar.mailboxMenu.editSmartMailbox" }
    static var newSmartMailboxMenuItem: String { "Mail.menuBar.mailboxMenu.newSmartMailbox" }
    static var editorPanelIdentifier: String { "Mail.smartMailboxPanel" }
    /// The add and remove buttons of a criterion row. Nib object ids: Mail's loctables carry
    /// no name for them. Every press is checked by the row count changing by exactly one.
    static var addRowButtonIdentifier: String { "_NS:22" }
    static var removeRowButtonIdentifier: String { "_NS:10" }

    private let app: Node
    private let plan: SmartMailboxEditorPlan
    private let timeout: TimeInterval
    private let now: () -> Date
    private let sleep: (TimeInterval) -> Void
    private let deadline: Date

    private var stage = "check Mail's windows"
    private var names: [[String]] = []
    private var expectedRows: Int?
    private var menuPressed = false
    private var confirmed = false
    private var defaultPressed = false
    private var openMenuOwner: Node?
    private var openedViewer = false
    private var expandedSection = false
    private var selectionChanged = false
    private var recordedRow: (index: Int, label: String)?

    init(app: Node, plan: SmartMailboxEditorPlan, timeout: TimeInterval,
         now: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.app = app
        self.plan = plan
        self.timeout = timeout
        self.now = now
        self.sleep = sleep
        deadline = now().addingTimeInterval(timeout)
    }

    func run() -> SmartMailboxEditorReport {
        var report = SmartMailboxEditorReport()
        do {
            try fill()
        } catch {
            report.error = error
        }
        report.stage = stage
        report.confirmed = confirmed
        report.defaultPressed = defaultPressed
        if menuPressed, !confirmed { report.panelLeftOpen = !cancelEditor() }
        if expandedSection, !collapseSection() { report.uiRestored = false }
        if selectionChanged, !openedViewer, !reselectRecordedRow() { report.selectionRestored = false }
        if openedViewer, !closeViewer() { report.uiRestored = false }
        return report
    }

    // MARK: - Failures and waiting

    private func notFound(_ detail: String) -> SmartMailboxToolError { .init(code: SmartMailboxToolError.uiNotFound, detail: detail) }
    private func mismatch(_ detail: String) -> SmartMailboxToolError { .init(code: SmartMailboxToolError.uiMismatch, detail: detail) }

    /// Polls until `probe` answers, at most `seconds`. nil when it never did. The limits are
    /// for a Mac under heavy load (live, 2026-12-17: at a load average above 400 the editor
    /// took more than 5 s to close); a step that works returns as soon as it has.
    private func wait<T>(_ seconds: TimeInterval, _ probe: () -> T?) -> T? {
        let end = now().addingTimeInterval(seconds)
        while true {
            if let found = probe() { return found }
            if now() >= end { return nil }
            sleep(0.03)
        }
    }

    private func checkDeadline() throws {
        guard now() < deadline else {
            throw mismatch("the editor was not filled within \(Int(timeout)) seconds")
        }
    }

    // MARK: - Main

    private func fill() throws {
        guard let windows = wait(5, { app.nodes(kAXWindowsAttribute) }) else {
            throw notFound("Mail did not answer when asked for its windows")
        }
        let busy = windows.filter { !isViewer($0) || !sheets(of: $0).isEmpty }.count
        guard busy == 0 else {
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.mailBusy,
                detail: "Mail has \(busy) open window(s) that are not plain viewer windows (a message being written, a message "
                    + "window, settings, or a sheet), so nothing was opened or changed. Finish or close them and try again.")
        }
        if let target = plan.target {
            stage = "select the smart mailbox in the sidebar"
            try select(target)
        }
        stage = "open the editor"
        let menuItem = plan.target == nil ? Self.newSmartMailboxMenuItem : Self.editSmartMailboxMenuItem
        guard let item = wait(5, { self.menuItem(menuItem) }) else { throw notFound("the menu item \(menuItem)") }
        guard item.bool(kAXEnabledAttribute) != false else { throw notFound("the menu item \(menuItem) is disabled") }
        menuPressed = true
        item.press()
        guard wait(10, { self.panel }) != nil else {
            throw notFound("the smart mailbox editor did not open within 10 seconds of pressing \(menuItem)")
        }
        guard wait(10, { (try? self.rows())?.isEmpty == false ? true : nil }) != nil else {
            throw mismatch("the editor shows no criterion row")
        }
        // The edit menu item can act on an earlier selection, so the editor has to show the
        // target's current name before anything in it is changed.
        if let target = plan.target, wait(5, { (try? self.nameField())?.text == target.name ? true : nil }) == nil {
            throw mismatch("the editor opened on \"\(try nameField().text ?? "")\", not on the smart mailbox to edit")
        }

        stage = "recognise the interface language"
        try detectLanguage()

        stage = "set the criterion rows"
        while try rows().count > 1 { try changeRowCount(Self.removeRowButtonIdentifier, by: -1) }
        while try rows().count < plan.rows.count { try changeRowCount(Self.addRowButtonIdentifier, by: 1) }
        expectedRows = plan.rows.count
        for (index, row) in plan.rows.enumerated() {
            stage = "fill criterion \(index + 1)"
            try fillRow(index, row)
        }

        stage = "set the name and the options"
        try setText(plan.name, "the name field") { try self.nameField() }
        try choose(plan.matchItem, "the all/any popup") { try self.matchPopup() }
        try setCheckbox(plan.includeSentItem, plan.includeSent, "the include-sent checkbox")
        try setCheckbox(plan.includeTrashItem, plan.includeTrash, "the include-trash checkbox")

        stage = "read everything back"
        try verifyAll()

        stage = "confirm"
        guard let button = try openPanel().node(kAXDefaultButtonAttribute) else { throw notFound("the editor's default button") }
        guard button.bool(kAXEnabledAttribute) == true else { throw mismatch("the editor's default button is disabled") }
        defaultPressed = true
        button.press()
        guard wait(20, { self.panelIsClosed ? true : nil }) != nil else {
            throw mismatch("the editor stayed open after its default button was pressed")
        }
        confirmed = true
    }

    // MARK: - Windows, menus and the panel

    private func isViewer(_ window: Node) -> Bool { window.identifier.hasPrefix(Self.viewerWindowIdentifierPrefix) }
    private func sheets(of window: Node) -> [Node] { window.children.filter { $0.role == kAXSheetRole } }
    private var viewer: Node? { app.nodes(kAXWindowsAttribute)?.first(where: isViewer) }

    private func menuItem(_ identifier: String) -> Node? {
        for barItem in app.node(kAXMenuBarAttribute)?.children ?? [] {
            for menu in barItem.children {
                if let item = menu.children.first(where: { $0.identifier == identifier }) { return item }
            }
        }
        return nil
    }

    private func panel(in windows: [Node]) -> Node? {
        for window in windows {
            if window.identifier == Self.editorPanelIdentifier { return window }
            if let sheet = sheets(of: window).first(where: { $0.identifier == Self.editorPanelIdentifier }) { return sheet }
        }
        return nil
    }

    private var panel: Node? { app.nodes(kAXWindowsAttribute).flatMap(panel(in:)) }

    /// Only a window list that was read and holds no panel says the panel is closed; Mail not
    /// answering does not.
    private var panelIsClosed: Bool {
        guard let windows = app.nodes(kAXWindowsAttribute) else { return false }
        return panel(in: windows) == nil
    }

    private func openPanel() throws -> Node {
        guard let panel = wait(5, { self.panel }) else { throw notFound("the smart mailbox editor is no longer open") }
        return panel
    }

    // MARK: - The panel's controls

    /// The controls of one criterion row, each list left to right.
    private struct Row {
        var popups: [Node] = []
        var fields: [Node] = []
        var buttons: [Node] = []
    }

    /// Mail gives the controls of all rows as siblings in one scroll area, in an order that
    /// changes with a row's field. Controls of one row differ by a point or two in y
    /// (observed) and rows are further apart, so rows are the clusters of popup tops.
    private func rows() throws -> [Row] {
        guard let area = try openPanel().children.first(where: { $0.role == kAXScrollAreaRole }) else {
            throw mismatch("the editor shows no criterion area")
        }
        var controls: [(node: Node, role: String, at: CGPoint)] = []
        for node in area.children {
            let role = node.role
            guard [kAXPopUpButtonRole, kAXTextFieldRole, kAXButtonRole].contains(role) else { continue }
            guard let position = node.point(kAXPositionAttribute) else {
                throw mismatch("the criterion rows changed while they were read")
            }
            controls.append((node, role, position))
        }
        var tops: [CGFloat] = []
        for y in controls.filter({ $0.role == kAXPopUpButtonRole }).map(\.at.y).sorted() where tops.last.map({ y - $0 > 10 }) ?? true {
            tops.append(y)
        }
        return tops.map { top in
            let inRow = controls.filter { abs($0.at.y - top) <= 6 }.sorted { $0.at.x < $1.at.x }
            func all(_ role: String) -> [Node] { inRow.filter { $0.role == role }.map(\.node) }
            return Row(popups: all(kAXPopUpButtonRole), fields: all(kAXTextFieldRole), buttons: all(kAXButtonRole))
        }
    }

    /// A control of a row that is rebuilt after its field changes: waits for it to appear.
    /// While a row has no controls the rows after it would take its place, so nothing is
    /// answered until the editor shows as many rows as were set up.
    private func control(_ index: Int, _ ordinal: Int, _ list: KeyPath<Row, [Node]>, _ what: String) throws -> Node {
        let found = wait(5) { () -> Node? in
            guard let rows = try? self.rows(), rows.indices.contains(index), rows.count == expectedRows ?? rows.count else { return nil }
            let nodes = rows[index][keyPath: list]
            return nodes.indices.contains(ordinal) ? nodes[ordinal] : nil
        }
        guard let found else { throw mismatch("\(what) is not in the criterion row") }
        return found
    }

    private func nameField() throws -> Node {
        let fields = try openPanel().children.filter { $0.role == kAXTextFieldRole }
        guard fields.count == 1 else {
            throw mismatch("the editor shows \(fields.count) text fields outside the criterion rows where one name field was expected")
        }
        return fields[0]
    }

    private func matchPopup() throws -> Node {
        let popups = try openPanel().children.filter { $0.role == kAXPopUpButtonRole }
        guard popups.count == 1 else {
            throw mismatch("the editor shows \(popups.count) popups outside the criterion rows where the all/any popup was expected")
        }
        return popups[0]
    }

    private func checkbox(_ item: Int, _ what: String) throws -> Node {
        let hits = try openPanel().children.filter { $0.role == kAXCheckBoxRole && names[item - 1].contains($0.title) }
        guard hits.count == 1 else {
            throw SmartMailboxLocalizationError(detail: "\(what): \(hits.count) checkboxes carry the title Mail's tables give")
        }
        return hits[0]
    }

    // MARK: - Popups

    private func menu(of popup: Node) -> Node? { popup.children.first { $0.role == kAXMenuRole } }

    /// Opens the popup's menu and answers its entries. Mail can ignore a press made while the
    /// panel is still sliding open, so it is pressed again, only while no menu is open.
    private func openMenu(_ popup: Node, _ what: String) throws -> [Node] {
        openMenuOwner = popup
        for _ in 1...3 {
            try checkDeadline()
            popup.press()
            if let entries = wait(4, { self.menu(of: popup).map(\.children).flatMap { $0.isEmpty ? nil : $0 } }) {
                return entries
            }
        }
        throw notFound("\(what): its menu did not open")
    }

    /// Closes the menu this driver opened, by the menu's own cancel action.
    private func closeMenu() {
        guard let popup = openMenuOwner else { return }
        openMenuOwner = nil
        if wait(0.15, { self.menu(of: popup) == nil ? true : nil }) != nil { return }
        menu(of: popup)?.perform(kAXCancelAction)
        _ = wait(3) { self.menu(of: popup) == nil ? true : nil }
    }

    /// Picks the one menu entry named by `item` and waits until the popup shows it. `popup` is
    /// asked for again at every look: choosing a field rebuilds the row. While the popup keeps
    /// its old value (Mail ignored the press) or its menu does not list the entry yet (the row
    /// is being rebuilt), the choice is made again, up to 3 times.
    private func choose(_ item: Int, _ what: String, _ popup: () throws -> Node) throws {
        let wanted = names[item - 1]
        var failure: Error = mismatch(what)
        for _ in 1...3 {
            let current = try popup()
            let shown = current.text
            let entries = try openMenu(current, what)
            let hits = entries.filter { wanted.contains($0.title) }
            guard hits.count == 1 else {
                closeMenu()
                failure = SmartMailboxLocalizationError(
                    detail: "\(what): \(hits.count) menu entries match the name Mail's tables give")
                if hits.count > 1 { throw failure }
                sleep(0.3)
                continue
            }
            let chosen = hits[0].title
            hits[0].press()
            if wait(4, { (try? popup())?.text == chosen ? true : nil }) != nil { return closeMenu() }
            closeMenu()
            let readBack = try popup().text
            failure = mismatch("\(what) reads back \"\(readBack ?? "")\" after \"\(chosen)\" was chosen")
            guard readBack == shown else { throw failure }
        }
        throw failure
    }

    /// The interface language: the one group whose probe names all appear in the field menu.
    private func detectLanguage() throws {
        let popup = try control(0, 0, \.popups, "the field popup of the first criterion")
        let titles = Set(try openMenu(popup, "the field popup of the first criterion").map(\.title))
        closeMenu()
        let qualifying = plan.languages.filter { $0.probes.allSatisfy { !titles.isDisjoint(with: $0) } }
        guard qualifying.count == 1 else {
            throw SmartMailboxLocalizationError(
                detail: "the field menu matches \(qualifying.count) of the \(plan.languages.count) interface languages in Mail's tables")
        }
        names = qualifying[0].items
    }

    // MARK: - Setting and checking

    private func setText(_ text: String, _ what: String, _ field: () throws -> Node) throws {
        for _ in 1...3 {
            try checkDeadline()
            let node = try field()
            node.set(kAXFocusedAttribute, true)
            node.set(kAXValueAttribute, text)
            if wait(3, { (try? field())?.text == text ? true : nil }) != nil { return }
        }
        throw mismatch("\(what) reads back \"\(try field().text ?? "")\"")
    }

    private func setCheckbox(_ item: Int, _ on: Bool, _ what: String) throws {
        for _ in 1...3 {
            let box = try checkbox(item, what)
            guard let state = box.int(kAXValueAttribute) else { throw mismatch("\(what) does not tell its state") }
            if (state == 1) == on { return }
            box.press()
            _ = wait(3) { (try? self.checkbox(item, what))?.int(kAXValueAttribute) == (on ? 1 : 0) ? true : nil }
        }
        guard try checkbox(item, what).int(kAXValueAttribute) == (on ? 1 : 0) else {
            throw mismatch("\(what) did not take the requested state")
        }
    }

    private func changeRowCount(_ button: String, by step: Int) throws {
        let before = try rows().count
        for _ in 1...3 {
            try checkDeadline()
            let buttons = try rows().last?.buttons.filter { $0.identifier == button } ?? []
            guard buttons.count == 1 else { throw notFound("the criterion row button \(button) (\(buttons.count) in the last row)") }
            buttons[0].press()
            _ = wait(4) { (try? self.rows().count).flatMap { $0 != before ? $0 : nil } }
            let after = try rows().count
            if after == before + step { return }
            guard after == before else {
                throw mismatch("the editor shows \(after) criterion rows after pressing \(button) where \(before + step) were expected")
            }
        }
        throw mismatch("the editor still shows \(before) criterion rows after pressing \(button)")
    }

    private func fillRow(_ index: Int, _ row: SmartMailboxEditorPlan.Row) throws {
        let number = index + 1
        func popup(_ ordinal: Int, _ what: String) -> () throws -> Node {
            { try self.control(index, ordinal, \.popups, what) }
        }
        try choose(row.fieldItem, "the field of criterion \(number)", popup(0, "the field of criterion \(number)"))
        if row.qualifierItem != 0 {
            try choose(row.qualifierItem, "the comparison of criterion \(number)", popup(1, "the comparison of criterion \(number)"))
        }
        if let text = row.text {
            let what = "the value of criterion \(number)"
            try setText(text, what) { try self.control(index, 0, \.fields, what) }
        }
        if row.unitItem != 0 {
            try choose(row.unitItem, "the unit of criterion \(number)", popup(2, "the unit of criterion \(number)"))
        }
    }

    private func verifyAll() throws {
        try checkDeadline()
        let name = try nameField().text
        guard name == plan.name else { throw mismatch("the name field reads \"\(name ?? "")\"") }
        let match = try matchPopup().text ?? ""
        guard names[plan.matchItem - 1].contains(match) else { throw mismatch("the all/any popup reads \"\(match)\"") }
        for (item, on, what) in [(plan.includeSentItem, plan.includeSent, "the include-sent checkbox"),
                                 (plan.includeTrashItem, plan.includeTrash, "the include-trash checkbox")] {
            guard try checkbox(item, what).int(kAXValueAttribute) == (on ? 1 : 0) else { throw mismatch("\(what) reads the other state") }
        }
        let shown = try rows()
        guard shown.count == plan.rows.count else {
            throw mismatch("the editor shows \(shown.count) criterion rows where \(plan.rows.count) were set")
        }
        for (index, row) in plan.rows.enumerated() {
            let popups = shown[index].popups.map { $0.text ?? "" }, fields = shown[index].fields.map { $0.text ?? "" }
            let expected = row.popupItems
            guard popups.count == expected.count, zip(popups, expected).allSatisfy({ names[$1 - 1].contains($0) }) else {
                throw mismatch("the popups of criterion \(index + 1) read \(popups)")
            }
            guard fields == (row.text.map { [$0] } ?? []) else {
                throw mismatch("the value of criterion \(index + 1) reads \(fields)")
            }
        }
    }

    // MARK: - Sidebar

    private func descendant(of node: Node, depth: Int, where matches: (Node) -> Bool) -> Node? {
        guard depth > 0 else { return nil }
        for child in node.children {
            if matches(child) { return child }
            if let found = descendant(of: child, depth: depth - 1, where: matches) { return found }
        }
        return nil
    }

    private func sidebarRows() -> [Node]? {
        guard let viewer else { return nil }
        // Observed: outline of scroll area of splitter group of the window.
        for group in viewer.children where group.role == kAXSplitGroupRole {
            for area in group.children where area.role == kAXScrollAreaRole {
                if let outline = area.children.first(where: { $0.identifier == Self.sidebarOutlineIdentifier }) {
                    return outline.nodes(kAXRowsAttribute)
                }
            }
        }
        return nil
    }

    /// A section row carries a static text, a mailbox row a text field (observed).
    private func label(_ row: Node, _ roles: [String] = [kAXStaticTextRole, kAXTextFieldRole]) -> String? {
        descendant(of: row, depth: 3) { roles.contains($0.role) && $0.text != nil }?.text
    }

    private func level(_ row: Node) -> Int? { row.int(kAXDisclosureLevelAttribute) }

    private func sectionIndex(in rows: [Node], titles: [String]) throws -> Int {
        let hits = rows.indices.filter { level(rows[$0]) == 0 && label(rows[$0]).map(titles.contains) == true }
        guard hits.count == 1 else {
            throw notFound("the Smart Mailboxes section of the sidebar (\(hits.count) matching rows of \(rows.count))")
        }
        return hits[0]
    }

    private func select(_ target: SmartMailboxEditorPlan.Target) throws {
        if viewer == nil {
            guard let item = menuItem(Self.newViewerWindowMenuItem) else { throw notFound("the menu item \(Self.newViewerWindowMenuItem)") }
            openedViewer = true
            item.press()
            guard wait(10, { self.viewer }) != nil else {
                throw notFound("no viewer appeared within 10 seconds of pressing \(Self.newViewerWindowMenuItem)")
            }
        }
        guard var rows = wait(10, { self.sidebarRows().flatMap { $0.isEmpty ? nil : $0 } }) else {
            throw notFound("the sidebar outline \(Self.sidebarOutlineIdentifier)")
        }
        let selected = rows.indices.filter { rows[$0].bool(kAXSelectedAttribute) == true }
        if selected.count == 1, let label = label(rows[selected[0]]) { recordedRow = (selected[0], label) }

        var section = try sectionIndex(in: rows, titles: target.sectionTitles)
        if rows[section].bool(kAXDisclosingAttribute) != true {
            expandedSection = true
            rows[section].set(kAXDisclosingAttribute, true)
            let collapsed = rows.count
            guard let expanded = wait(5, { self.sidebarRows().flatMap { $0.count > collapsed ? $0 : nil } }) else {
                throw notFound("the smart mailbox row in the sidebar (the section did not expand)")
            }
            rows = expanded
            section = try sectionIndex(in: rows, titles: target.sectionTitles)
        }
        let inSection = rows[(section + 1)...].prefix { (level($0) ?? 0) > 0 }
        let hits = inSection.filter { level($0) == 1 && label($0, [kAXTextFieldRole]) == target.name }
        guard hits.count == 1 else {
            throw notFound("the smart mailbox row in the sidebar (\(hits.count) rows named the target under the section)")
        }
        selectionChanged = true
        hits[0].set(kAXSelectedAttribute, true)
        // That the editor then opens on this smart mailbox is checked by its name field.
        let ready = wait(8) { () -> Bool? in
            let selected = self.sidebarRows()?.filter { $0.bool(kAXSelectedAttribute) == true } ?? []
            guard selected.count == 1, self.label(selected[0], [kAXTextFieldRole]) == target.name else { return nil }
            return self.menuItem(Self.editSmartMailboxMenuItem)?.bool(kAXEnabledAttribute) == true ? true : nil
        }
        guard ready != nil else {
            throw mismatch("the smart mailbox did not become the one selected sidebar row, or "
                + "\(Self.editSmartMailboxMenuItem) stayed disabled")
        }
    }

    // MARK: - Cleanup

    /// Whether no editor this run opened is left.
    private func cancelEditor() -> Bool {
        // A panel that had not appeared yet when the run gave up can still appear.
        _ = wait(2) { self.panel }
        for _ in 1...5 {
            closeMenu()
            if panelIsClosed { return true }
            panel?.node(kAXCancelButtonAttribute)?.press()
            if wait(5, { self.panelIsClosed ? true : nil }) != nil { return true }
        }
        return panelIsClosed
    }

    private func collapseSection() -> Bool {
        guard let target = plan.target else { return true }
        return wait(5) { () -> Bool? in
            guard let rows = self.sidebarRows(), let index = try? self.sectionIndex(in: rows, titles: target.sectionTitles) else { return nil }
            if rows[index].bool(kAXDisclosingAttribute) == false { return true }
            rows[index].set(kAXDisclosingAttribute, false)
            return nil
        } != nil
    }

    /// Reselects the row that was selected, when the row at that position still carries its
    /// label (or, when the edited smart mailbox itself was selected, its new name).
    private func reselectRecordedRow() -> Bool {
        guard let recordedRow else { return false }
        let labels = recordedRow.label == plan.target?.name ? [recordedRow.label, plan.name] : [recordedRow.label]
        return wait(5) { () -> Bool? in
            guard let rows = self.sidebarRows(), rows.indices.contains(recordedRow.index),
                  let label = self.label(rows[recordedRow.index]), labels.contains(label) else { return nil }
            if rows[recordedRow.index].bool(kAXSelectedAttribute) == true { return true }
            rows[recordedRow.index].set(kAXSelectedAttribute, true)
            return nil
        } != nil
    }

    private func closeViewer() -> Bool {
        for _ in 1...4 {
            guard let windows = app.nodes(kAXWindowsAttribute) else { sleep(0.2); continue }
            guard let viewer = windows.first(where: isViewer) else { return true }
            viewer.node(kAXCloseButtonAttribute)?.press()
            if wait(4, { self.app.nodes(kAXWindowsAttribute).flatMap { $0.contains(where: self.isViewer) ? nil : true } }) != nil { return true }
        }
        return false
    }
}
