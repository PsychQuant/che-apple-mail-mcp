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
/// 6. Read everything once more, check the deadline again, and only then press the default
///    button of the panel this run opened; wait for that panel to close (`confirmed`).
///
/// The viewer and the panel this run uses are kept as Accessibility references: selecting,
/// confirming, cancelling and closing act on those elements only, never on "the first viewer"
/// or "a panel" found again later. A list of children that cannot be read is unknown, never
/// "none": it does not prove that a window has no sheet or that the editor closed.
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
    private let beforeConfirm: () -> String?

    private var stage = "check Mail's windows"
    private var names: [[String]] = []
    private var expectedRows: Int?
    private var menuPressed = false
    private var confirmed = false
    private var defaultPressed = false
    private var openMenuOwner: Node?
    private var openedViewer = false
    /// The viewer window and the editor panel this run uses.
    private var viewerNode: Node?
    private var panelNode: Node?
    private var expandedSection = false
    private var selectionChanged = false
    private var recordedRow: (index: Int, label: String)?
    private var recordedRowIsTarget = false

    init(app: Node, plan: SmartMailboxEditorPlan, timeout: TimeInterval,
         now: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
         beforeConfirm: @escaping () -> String? = { nil }) {
        self.app = app
        self.beforeConfirm = beforeConfirm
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

    /// Mail's viewer windows, when every window is a plain viewer without a sheet. A window
    /// whose identifier or children cannot be read is not counted as one: Mail is asked again,
    /// and if it never answers this throws and nothing is pressed. Called before every press
    /// that opens something, because the state can change between the first look and the press.
    @discardableResult private func plainViewers() throws -> [Node] {
        guard let state = wait(5, { () -> (busy: Int, viewers: [Node])? in
            guard let windows = self.app.nodes(kAXWindowsAttribute) else { return nil }
            var busy = 0
            var viewers: [Node] = []
            for window in windows {
                guard let identifier = window.string("AXIdentifier") else { return nil }
                guard identifier.hasPrefix(Self.viewerWindowIdentifierPrefix) else { busy += 1; continue }
                guard let sheets = self.sheets(of: window) else { return nil }
                if sheets.isEmpty { viewers.append(window) } else { busy += 1 }
            }
            return (busy, viewers)
        }) else {
            throw notFound("Mail did not answer when asked for its windows and their sheets")
        }
        guard state.busy == 0 else {
            // Said only when it is so: an update may already have opened a viewer or moved the selection.
            let touched = openedViewer || menuPressed || expandedSection || selectionChanged
            throw SmartMailboxToolError(
                code: SmartMailboxToolError.mailBusy,
                detail: "Mail has \(state.busy) open window(s) that are not plain viewer windows (a message being written, a message "
                    + "window, settings, or a sheet), so "
                    + (touched ? "the editor was not opened and no smart mailbox was changed" : "nothing was opened or changed")
                    + ". Finish or close them and try again.")
        }
        return state.viewers
    }

    /// The menu item, once Mail says it is enabled; a state that cannot be read is not "enabled".
    /// Finding the item and waiting for its state can take seconds, so this comes first: the
    /// caller then looks at Mail's windows and presses, with nothing read in between.
    private func enabledMenuItem(_ identifier: String) throws -> Node {
        guard let item = wait(5, { self.menuItem(identifier) }) else { throw notFound("the menu item \(identifier)") }
        guard wait(5, { item.bool(kAXEnabledAttribute) }) == true else {
            throw notFound("the menu item \(identifier) is disabled or did not tell whether it is enabled")
        }
        return item
    }

    private func fill() throws {
        try plainViewers()
        if let target = plan.target {
            stage = "select the smart mailbox in the sidebar"
            try select(target)
        }
        stage = "open the editor"
        let menuItem = plan.target == nil ? Self.newSmartMailboxMenuItem : Self.editSmartMailboxMenuItem
        // The item is found and seen enabled first. The windows are then looked at once more and
        // the item is pressed, nothing else read in between: a window can have opened since the
        // first look, or while the item was looked for.
        let item = try enabledMenuItem(menuItem)
        try plainViewers()
        menuPressed = true
        item.press()
        // No panel existed before the press (the busy check), so the one that appears is this run's.
        guard wait(10, { self.bindPanel() }) != nil else {
            throw notFound("the smart mailbox editor did not open within 10 seconds of pressing \(menuItem)")
        }
        guard wait(10, { (try? self.rows())?.isEmpty == false ? true : nil }) != nil else {
            _ = try openPanel()   // a panel that is gone is that, not an editor without rows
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
        // What the editor was opened on can change meanwhile (an iCloud sync); checked last.
        if let reason = beforeConfirm() { throw mismatch("\(reason), so the editor was cancelled before confirming") }
        // The store check can take long: the limit is checked here and again after the last read.
        try checkDeadline()
        // The editor's contents are read back once more, after the store check: what is
        // confirmed is what was last read, not what the editor showed before that check ran.
        stage = "read everything back"
        try verifyAll()
        stage = "confirm"
        // The button is read again from the bound panel, so a panel that closed meanwhile is
        // "no longer open", not a press that seems to have closed it. A read that ran past the
        // limit reports the limit.
        guard let current = panel, let pressable = current.node(kAXDefaultButtonAttribute), pressable.isSame(button) else {
            try checkDeadline()
            throw notFound("the smart mailbox editor is no longer open")
        }
        // Every read above can take long when Mail is busy; the limit is checked after the last
        // of them, with nothing but the press left to do.
        try checkDeadline()
        defaultPressed = true
        let accepted = pressable.press()
        guard wait(20, { self.panelIsClosed ? true : nil }) != nil else {
            throw mismatch("the editor stayed open after its default button was pressed")
        }
        // A press Mail did not accept is not what closed the editor: the store decides.
        guard accepted else {
            throw mismatch("the editor closed, but its default button did not accept the press")
        }
        confirmed = true
    }

    // MARK: - Windows, menus and the panel

    /// The sheets of a window; nil when its children, or the role of one of them, cannot be read.
    private func sheets(of window: Node) -> [Node]? {
        guard let children = window.nodes(kAXChildrenAttribute) else { return nil }
        var sheets: [Node] = []
        for child in children {
            guard let role = child.string(kAXRoleAttribute) else { return nil }
            if role == kAXSheetRole { sheets.append(child) }
        }
        return sheets
    }

    /// The viewer this run uses, while it is still one of Mail's windows.
    private var viewer: Node? {
        guard let viewerNode else { return nil }
        return app.nodes(kAXWindowsAttribute)?.first { $0.isSame(viewerNode) }
    }

    private func menuItem(_ identifier: String) -> Node? {
        for barItem in app.node(kAXMenuBarAttribute)?.children ?? [] {
            for menu in barItem.children {
                if let item = menu.children.first(where: { $0.identifier == identifier }) { return item }
            }
        }
        return nil
    }

    /// Every editor panel Mail shows, as a window or as a sheet of a window; nil when a window,
    /// its children or the identifier of a window or sheet cannot be read, because a panel could
    /// then be missed. Used to find the panel before it is bound; afterwards see `shownPanel`.
    private func panels() -> [Node]? {
        guard let windows = app.nodes(kAXWindowsAttribute) else { return nil }
        var found: [Node] = []
        for window in windows {
            guard let identifier = window.string("AXIdentifier") else { return nil }
            if identifier == Self.editorPanelIdentifier { found.append(window); continue }
            guard let sheets = sheets(of: window) else { return nil }
            for sheet in sheets {
                guard let identifier = sheet.string("AXIdentifier") else { return nil }
                if identifier == Self.editorPanelIdentifier { found.append(sheet) }
            }
        }
        return found
    }

    /// Whether Mail still shows the bound panel, looked for by element identity among the
    /// windows and their sheets: `.some(node)` shown, `.some(nil)` not shown, nil when the
    /// windows or a window's children cannot be read. No identifier is read, so a panel that
    /// stops answering for its identifier is still found.
    private func shownPanel(_ bound: Node) -> Node?? {
        guard let windows = app.nodes(kAXWindowsAttribute) else { return nil }
        for window in windows {
            if window.isSame(bound) { return .some(window) }
            guard let sheets = sheets(of: window) else { return nil }
            if let sheet = sheets.first(where: { $0.isSame(bound) }) { return .some(sheet) }
        }
        return .some(nil)
    }

    /// Keeps the one panel that appeared after this run pressed the menu item.
    private func bindPanel() -> Node? {
        if let panelNode { return panel ?? panelNode }
        guard let found = panels(), found.count == 1 else { return nil }
        panelNode = found[0]
        return found[0]
    }

    /// This run's panel, while Mail still shows it.
    private var panel: Node? {
        guard let panelNode, let shown = shownPanel(panelNode) else { return nil }
        return shown
    }

    /// Only a complete read that no longer holds this run's panel says it closed; Mail not
    /// answering, or a window whose children cannot be read, does not.
    private var panelIsClosed: Bool {
        guard let panelNode else { return panels()?.isEmpty == true }
        guard let shown = shownPanel(panelNode) else { return false }
        return shown == nil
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
        guard let area = try panelChildren().first(where: { $0.role == kAXScrollAreaRole })?.node else {
            throw mismatch("the editor shows no criterion area")
        }
        var controls: [(node: Node, role: String, at: CGPoint)] = []
        for (node, role) in try readChildren(of: area, "the criterion area") {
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
        guard let found else {
            _ = try openPanel()   // a panel that is gone is that, not a missing control
            throw mismatch("\(what) is not in the criterion row")
        }
        return found
    }

    /// The children of `node` with their roles. A child list or a role that cannot be read
    /// fails: skipping such a control would let a row that is still there go uncounted.
    private func readChildren(of node: Node, _ what: String) throws -> [(node: Node, role: String)] {
        guard let children = node.nodes(kAXChildrenAttribute) else { throw mismatch("\(what) could not be read") }
        return try children.map { child in
            guard let role = child.string(kAXRoleAttribute) else { throw mismatch("a control of \(what) did not tell its role") }
            return (child, role)
        }
    }

    private func panelChildren() throws -> [(node: Node, role: String)] {
        try readChildren(of: try openPanel(), "the editor")
    }

    private func nameField() throws -> Node {
        let fields = try panelChildren().filter { $0.role == kAXTextFieldRole }.map(\.node)
        guard fields.count == 1 else {
            throw mismatch("the editor shows \(fields.count) text fields outside the criterion rows where one name field was expected")
        }
        return fields[0]
    }

    private func matchPopup() throws -> Node {
        let popups = try panelChildren().filter { $0.role == kAXPopUpButtonRole }.map(\.node)
        guard popups.count == 1 else {
            throw mismatch("the editor shows \(popups.count) popups outside the criterion rows where the all/any popup was expected")
        }
        return popups[0]
    }

    private func checkbox(_ item: Int, _ what: String) throws -> Node {
        let boxes = try panelChildren().filter { $0.role == kAXCheckBoxRole }.map(\.node)
        let hits = try boxes.filter { box in
            guard let title = box.string(kAXTitleAttribute) else { throw mismatch("\(what): a checkbox did not tell its title") }
            return names[item - 1].contains(title)
        }
        guard hits.count == 1 else {
            throw SmartMailboxLocalizationError(detail: "\(what): \(hits.count) checkboxes carry the title Mail's tables give")
        }
        return hits[0]
    }

    // MARK: - Popups

    /// The popup's open menu: `.some(menu)` open, `.some(nil)` read and there is none, nil when
    /// the popup's children or the role of one of them cannot be read.
    private func menuState(of popup: Node) -> Node?? {
        guard let children = popup.nodes(kAXChildrenAttribute) else { return nil }
        for child in children {
            guard let role = child.string(kAXRoleAttribute) else { return nil }
            if role == kAXMenuRole { return .some(child) }
        }
        return .some(nil)
    }

    /// True only when the popup was read and has no menu.
    private func menuIsClosed(_ popup: Node) -> Bool {
        if case .some(.none) = menuState(of: popup) { return true }
        return false
    }

    /// True when every popup of the editor was read and `popup` is not one of them. Choosing a
    /// field makes Mail rebuild the row; the popup it removed no longer answers, and it has no
    /// menu left. A reading that fails says nothing, so it is not "gone".
    private func popupIsGone(_ popup: Node) -> Bool {
        guard let panel = try? panelChildren(),
              let area = panel.first(where: { $0.role == kAXScrollAreaRole })?.node,
              let inArea = try? readChildren(of: area, "the criterion area") else { return false }
        // Every popup, also one that the grouping into rows would leave out.
        return !(panel + inArea).contains { $0.role == kAXPopUpButtonRole && $0.node.isSame(popup) }
    }

    /// The menu this run opened on `popup` is over: the popup was read and shows none, or it
    /// does not answer and Mail has removed it. A popup that shows a menu is never "gone".
    private func menuIsOver(_ popup: Node) -> Bool {
        switch menuState(of: popup) {
        case .some(.none): return true
        case .some(.some): return false
        case .none: return popupIsGone(popup)
        }
    }

    /// Opens the popup's menu and answers its entries. Mail can ignore a press made while the
    /// panel is still sliding open, so it is pressed again, only while no menu is open.
    private func openMenu(_ popup: Node, _ what: String) throws -> [Node] {
        // A menu this run opened earlier has to be known closed before any popup is pressed:
        // pressing over an open menu could shut it, or act on another control.
        closeMenu()
        guard openMenuOwner == nil else { throw notFound("\(what): a popup menu opened earlier could not be closed") }
        for attempt in 1...3 {
            try checkDeadline()
            // Pressed only when the popup was read and shows no menu, on the first attempt as on
            // the later ones: a menu that is open but does not list its entries yet is waited
            // for, not pressed shut. Before the first press the popup gets a moment to answer.
            let closed = attempt == 1 ? wait(1, { self.menuIsClosed(popup) ? true : nil }) != nil : menuIsClosed(popup)
            guard closed else { break }
            // Like any operation on the popup, a press needs its current value to be readable.
            guard popup.text != nil else { throw notFound("\(what) did not tell its value") }
            // The run owns the menu from this press on, not before: a menu that was already
            // open is not this run's to cancel.
            openMenuOwner = popup
            popup.press()
            let entries = wait(4) { () -> [Node]? in
                guard case .some(.some(let menu)) = self.menuState(of: popup),
                      let entries = menu.nodes(kAXChildrenAttribute), !entries.isEmpty else { return nil }
                return entries
            }
            if let entries { return entries }
        }
        throw notFound("\(what): its menu did not open, or did not list its entries")
    }

    /// Closes the menu this driver opened, by the menu's own cancel action.
    private func closeMenu() {
        guard let popup = openMenuOwner else { return }
        // The popup is let go only once it was read without a menu; a popup that does not
        // answer keeps its place, so that a later cleanup can still cancel its menu.
        if wait(0.15, { self.menuIsOver(popup) ? true : nil }) != nil { openMenuOwner = nil; return }
        if case .some(.some(let menu)) = menuState(of: popup) { menu.perform(kAXCancelAction) }
        if wait(3, { self.menuIsOver(popup) ? true : nil }) != nil { openMenuOwner = nil }
    }

    /// Picks the one menu entry named by `item` and waits until the popup shows it. `popup` is
    /// asked for again at every look: choosing a field rebuilds the row. While the popup keeps
    /// its old value (Mail ignored the press) or its menu does not list the entry yet (the row
    /// is being rebuilt), the choice is made again, up to 3 times.
    private func choose(_ item: Int, _ what: String, _ popup: () throws -> Node) throws {
        let wanted = names[item - 1]
        var failure: Error = mismatch(what)
        // What the popup showed before this run touched it. It is chosen again only while it
        // still shows that; any other value that is not the wanted one is a third value.
        var original: String?
        for _ in 1...3 {
            let current = try popup()
            // Without the value shown now, "still the old value" could not be told later.
            guard let shown = current.text else { throw notFound("\(what) did not tell its value") }
            if let original, shown != original {
                if wanted.contains(shown) { return }
                throw mismatch("\(what) reads back \"\(shown)\" where it showed \"\(original)\" before it was set")
            }
            original = shown
            let entries = try openMenu(current, what)
            // Every title is read once, here; the match and the press both use this reading. An
            // entry that does not tell its title could be the wanted one: not counted as absent.
            let titles = entries.map { $0.string(kAXTitleAttribute) }
            guard !titles.contains(nil) else {
                closeMenu()
                failure = notFound("\(what): a menu entry did not tell its title")
                sleep(0.3)
                continue
            }
            let hits = entries.indices.filter { wanted.contains(titles[$0] ?? "") }
            guard hits.count == 1 else {
                closeMenu()
                failure = SmartMailboxLocalizationError(
                    detail: "\(what): \(hits.count) menu entries match the name Mail's tables give")
                if hits.count > 1 { throw failure }
                sleep(0.3)
                continue
            }
            let chosen = titles[hits[0]] ?? ""
            guard entries[hits[0]].bool(kAXEnabledAttribute) == true else {
                closeMenu()
                throw notFound("\(what): the menu entry \"\(chosen)\" is disabled or did not tell whether it is enabled")
            }
            try checkDeadline()
            entries[hits[0]].press()
            // Every look counts, as for a text field: a value that is neither the old one nor
            // the chosen one ends the wait, even if the popup would show the chosen one later.
            var third: String?
            let settled = wait(4) { () -> Bool? in
                guard let value = (try? popup())?.text else { return nil }
                if value == chosen { return true }
                if value != shown { third = value; return false }
                return nil
            }
            closeMenu()
            if settled == true { return }
            let readBack = try third ?? popup().text
            // The read that ends the attempt counts like any other: the chosen value is the result.
            if third == nil, readBack == chosen { return }
            failure = mismatch("\(what) reads back \"\(readBack ?? "")\" after \"\(chosen)\" was chosen")
            guard readBack == shown else { throw failure }
        }
        throw failure
    }

    /// The interface language: the one group whose probe names all appear in the field menu.
    private func detectLanguage() throws {
        let popup = try control(0, 0, \.popups, "the field popup of the first criterion")
        // Like every popup this run opens, it has to tell its current value first.
        guard popup.text != nil else { throw notFound("the field popup of the first criterion did not tell its value") }
        // The titles are read while the menu is open: Mail may drop the entries when it closes.
        let read = try openMenu(popup, "the field popup of the first criterion").map { $0.string(kAXTitleAttribute) }
        closeMenu()
        guard !read.contains(nil) else {
            throw SmartMailboxLocalizationError(detail: "an entry of the field menu did not tell its title")
        }
        let titles = Set(read.compactMap { $0 })
        let qualifying = plan.languages.filter { $0.probes.allSatisfy { !titles.isDisjoint(with: $0) } }
        guard qualifying.count == 1 else {
            throw SmartMailboxLocalizationError(
                detail: "the field menu matches \(qualifying.count) of the \(plan.languages.count) interface languages in Mail's tables")
        }
        guard qualifying[0].missing == 0 else {
            throw SmartMailboxLocalizationError(
                detail: "the interface language the field menu matches has no name for \(qualifying[0].missing) item(s) in Mail's tables")
        }
        names = qualifying[0].items
    }

    // MARK: - Setting and checking

    /// Sets a text field and waits until it reads back. Set again, up to 3 times, only while it
    /// still shows its old value (Mail ignored the set); a third value cancels, like a popup.
    private func setText(_ text: String, _ what: String, _ field: () throws -> Node) throws {
        var original: String?
        for _ in 1...3 {
            try checkDeadline()
            let node = try field()
            guard let before = node.text else { throw notFound("\(what) did not tell its value") }
            // As for a popup: set again only while the field still shows what it showed at first.
            if let original, before != original {
                if before == text { return }
                throw mismatch("\(what) reads back \"\(before)\" where it showed \"\(original)\" before \"\(text)\" was set")
            }
            original = before
            node.set(kAXFocusedAttribute, true)
            node.set(kAXValueAttribute, text)
            // Every look counts: a value that is neither the old one nor the requested one ends
            // the wait at once, even if the field would show the requested value a moment later.
            var third: String?
            let settled = wait(3) { () -> Bool? in
                guard let shown = (try? field())?.text else { return nil }
                if shown == text { return true }
                if shown != before { third = shown; return false }
                return nil
            }
            if settled == true { return }
            let readBack = try third ?? field().text
            if third == nil, readBack == text { return }
            guard readBack == before else {
                throw mismatch("\(what) reads back \"\(readBack ?? "")\" after \"\(text)\" was set")
            }
        }
        throw mismatch("\(what) reads back \"\(try field().text ?? "")\"")
    }

    private func setCheckbox(_ item: Int, _ on: Bool, _ what: String) throws {
        let wanted = on ? 1 : 0
        // The state the box had before this run pressed it. A retry is allowed only while it
        // still shows that; the mixed state, or any other, is a third one and cancels.
        var original: Int?
        for _ in 1...3 {
            let box = try checkbox(item, what)
            guard let state = box.int(kAXValueAttribute) else { throw mismatch("\(what) does not tell its state") }
            if state == wanted { return }
            if let original, state != original { throw mismatch("\(what) shows the state \(state) after it was pressed") }
            guard state == 0 || state == 1 else { throw mismatch("\(what) shows the state \(state)") }
            original = state
            try checkDeadline()
            box.press()
            var third: Int?
            _ = wait(3) { () -> Bool? in
                guard let value = (try? self.checkbox(item, what))?.int(kAXValueAttribute) else { return nil }
                if value == wanted { return true }
                if value != state { third = value; return false }
                return nil
            }
            if let third { throw mismatch("\(what) shows the state \(third) after it was pressed") }
        }
        guard try checkbox(item, what).int(kAXValueAttribute) == wanted else {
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
        do { try compareAll() } catch {
            // Controls of an editor that closed answer nothing: that is "no longer open", not
            // a value that differs.
            _ = try openPanel()
            throw error
        }
    }

    private func compareAll() throws {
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
        var found: String?
        _ = descendant(of: row, depth: 3) { node in
            guard roles.contains(node.role), let text = node.text else { return false }
            found = text
            return true
        }
        return found
    }

    private func level(_ row: Node) -> Int? { row.int(kAXDisclosureLevelAttribute) }

    private func sectionIndex(in rows: [Node], titles: [String]) throws -> Int {
        let hits = rows.indices.filter { level(rows[$0]) == 0 && label(rows[$0]).map(titles.contains) == true }
        guard hits.count == 1 else {
            throw notFound("the Smart Mailboxes section of the sidebar (\(hits.count) matching rows of \(rows.count))")
        }
        return hits[0]
    }

    /// Mail's viewer windows; nil when the window list or a window's identifier cannot be read.
    private func viewers() -> [Node]? {
        guard let windows = app.nodes(kAXWindowsAttribute) else { return nil }
        var found: [Node] = []
        for window in windows {
            guard let identifier = window.string("AXIdentifier") else { return nil }
            if identifier.hasPrefix(Self.viewerWindowIdentifierPrefix) { found.append(window) }
        }
        return found
    }

    /// One look at the sidebar: every row with its level and, where it tells one, its name. The
    /// section and the target are found on this reading and on nothing read afterwards, so a row
    /// that answered for the check cannot drop out before the choice.
    private struct Sidebar {
        var rows: [Node]
        var levels: [Int]
        var names: [String?]
        /// Whether each row is selected; nil where the row does not tell.
        var selected: [Bool?]
        /// The Smart Mailboxes section row.
        var section: Int
        /// The rows inside that section, up to the next section row.
        var inside: Range<Int>
    }

    /// Every row has to tell its level, and every section row and every row directly inside the
    /// Smart Mailboxes section its name: a row that does not answer could be the section's end
    /// or the target's namesake, and skipping it would make the target look like the only one.
    private func readSidebar(_ rows: [Node], titles: [String]) throws -> Sidebar {
        var levels: [Int] = []
        var names: [String?] = []
        for row in rows {
            guard let level = level(row) else { throw notFound("a sidebar row did not tell its level") }
            levels.append(level)
            names.append(level == 0 ? label(row) : label(row, [kAXTextFieldRole]))
        }
        for index in rows.indices where levels[index] == 0 {
            guard names[index] != nil else { throw notFound("a sidebar section did not tell its title") }
        }
        let sections = rows.indices.filter { levels[$0] == 0 && titles.contains(names[$0] ?? "") }
        guard sections.count == 1 else {
            throw notFound("the Smart Mailboxes section of the sidebar (\(sections.count) matching rows of \(rows.count))")
        }
        let section = sections[0]
        let end = rows.indices.first { $0 > section && levels[$0] == 0 } ?? rows.endIndex
        for index in (section + 1)..<end where levels[index] == 1 {
            guard names[index] != nil else { throw notFound("a smart mailbox row in the sidebar did not tell its name") }
        }
        return Sidebar(rows: rows, levels: levels, names: names, selected: rows.map { $0.bool(kAXSelectedAttribute) },
                       section: section, inside: (section + 1)..<end)
    }

    private func select(_ target: SmartMailboxEditorPlan.Target) throws {
        // "No viewer" has to be read, not assumed, and so does "nothing else is open": a list Mail
        // does not answer for, or one with a window that is not a plain viewer, presses nothing.
        var present = try plainViewers()
        var newViewerItem: Node?
        if present.isEmpty {
            // The item is found and seen enabled first; the windows are then looked at again, and
            // that look is the last thing before the press. Its answer is the one that is used.
            let item = try enabledMenuItem(Self.newViewerWindowMenuItem)
            present = try plainViewers()
            if present.isEmpty { newViewerItem = item }
        }
        if let existing = present.first {
            viewerNode = existing
        } else if let item = newViewerItem {
            openedViewer = true
            item.press()
            // The viewer this run opened is the one that appears. Element identity cannot say who
            // opened a window, so the list is read again a moment later: with more than one new
            // viewer none is taken, none is closed, and the result says a window may be left.
            guard wait(10, { self.viewers().flatMap { $0.isEmpty ? nil : true } }) != nil else {
                throw notFound("no viewer appeared within 10 seconds of pressing \(Self.newViewerWindowMenuItem)")
            }
            sleep(0.5)
            guard let appeared = wait(5, { self.viewers() }) else {
                throw notFound("Mail did not answer when asked for the viewer window it opened")
            }
            guard appeared.count == 1 else {
                throw notFound("\(appeared.count) viewer windows appeared after pressing \(Self.newViewerWindowMenuItem), "
                    + "so which one this call opened is not known; none was closed")
            }
            viewerNode = appeared[0]
        }
        guard let rows = wait(10, { self.sidebarRows().flatMap { $0.isEmpty ? nil : $0 } }) else {
            throw notFound("the sidebar outline \(Self.sidebarOutlineIdentifier)")
        }
        var sidebar = try readSidebar(rows, titles: target.sectionTitles)
        // Whether the section is expanded has to be read: taking "no answer" for collapsed would
        // end with this run collapsing a section the user had open.
        guard let disclosing = wait(5, { () -> Bool? in
            guard let rows = self.sidebarRows(), let look = try? self.readSidebar(rows, titles: target.sectionTitles) else { return nil }
            sidebar = look
            return look.rows[look.section].bool(kAXDisclosingAttribute)
        }) else {
            throw notFound("the Smart Mailboxes section of the sidebar did not tell whether it is expanded")
        }
        // The selection is recorded from that one reading: position, label and "is it the
        // target" together, with no further read of the row. It is the reading the target is
        // found on, or, when the section has to be expanded first, the last one before that:
        // the position is compared again only after the section is collapsed. A row that does
        // not tell whether it is selected, or its name, leaves the selection unrecorded.
        let selected = sidebar.rows.indices.filter { sidebar.selected[$0] == true }
        if !sidebar.selected.contains(nil), selected.count == 1, let label = sidebar.names[selected[0]] {
            recordedRow = (selected[0], label)
            // The new name is accepted at this position afterwards only if the row that was
            // selected is the target: a row directly inside the section with the target's name
            // (with the section collapsed it cannot be).
            recordedRowIsTarget = sidebar.inside.contains(selected[0]) && sidebar.levels[selected[0]] == 1
                && sidebar.names[selected[0]] == target.name
        }
        if !disclosing {
            expandedSection = true
            sidebar.rows[sidebar.section].set(kAXDisclosingAttribute, true)
            let collapsed = sidebar.rows.count
            guard let expanded = wait(5, { self.sidebarRows().flatMap { $0.count > collapsed ? $0 : nil } }) else {
                throw notFound("the smart mailbox row in the sidebar (the section did not expand)")
            }
            sidebar = try readSidebar(expanded, titles: target.sectionTitles)
        }
        let hits = sidebar.inside.filter { sidebar.levels[$0] == 1 && sidebar.names[$0] == target.name }
        guard hits.count == 1 else {
            throw notFound("the smart mailbox row in the sidebar (\(hits.count) rows named the target under the section)")
        }
        selectionChanged = true
        sidebar.rows[hits[0]].set(kAXSelectedAttribute, true)
        // That the editor then opens on this smart mailbox is checked by its name field.
        // The one selected row has to be a top-level row of the smart mailbox section with the
        // target's name, not a namesake elsewhere in the sidebar or inside a folder.
        let ready = wait(8) { () -> Bool? in
            guard let rows = self.sidebarRows(), let look = try? self.readSidebar(rows, titles: target.sectionTitles) else { return nil }
            let states = rows.map { $0.bool(kAXSelectedAttribute) }
            guard !states.contains(nil) else { return nil }
            let selected = rows.indices.filter { states[$0] == true }
            guard selected.count == 1, let index = selected.first, look.inside.contains(index),
                  look.levels[index] == 1, look.names[index] == target.name else { return nil }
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
        _ = wait(2) { self.bindPanel() }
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
            // Written only when the section says it is expanded; no answer is not "expanded".
            guard let disclosing = rows[index].bool(kAXDisclosingAttribute) else { return nil }
            if !disclosing { return true }
            rows[index].set(kAXDisclosingAttribute, false)
            return nil
        } != nil
    }

    /// Reselects the row that was selected, when the row at that position still carries its
    /// label (or, when the edited smart mailbox itself was selected, its new name).
    private func reselectRecordedRow() -> Bool {
        guard let recordedRow else { return false }
        let labels = recordedRowIsTarget ? [recordedRow.label, plan.name] : [recordedRow.label]
        return wait(5) { () -> Bool? in
            guard let rows = self.sidebarRows(), rows.indices.contains(recordedRow.index),
                  let label = self.label(rows[recordedRow.index]), labels.contains(label) else { return nil }
            if rows[recordedRow.index].bool(kAXSelectedAttribute) == true { return true }
            rows[recordedRow.index].set(kAXSelectedAttribute, true)
            return nil
        } != nil
    }

    /// Closes the viewer this run opened, and only that one.
    private func closeViewer() -> Bool {
        // Opened, but never identified (it showed late, or two appeared): nothing is closed,
        // and the caller is told a window may be left.
        guard let viewerNode else { return !openedViewer }
        for _ in 1...4 {
            guard let windows = app.nodes(kAXWindowsAttribute) else { sleep(0.2); continue }
            guard let mine = windows.first(where: { $0.isSame(viewerNode) }) else { return true }
            mine.node(kAXCloseButtonAttribute)?.press()
            if wait(4, { self.app.nodes(kAXWindowsAttribute).flatMap { $0.contains { $0.isSame(viewerNode) } ? nil : true } }) != nil {
                return true
            }
        }
        return false
    }
}
