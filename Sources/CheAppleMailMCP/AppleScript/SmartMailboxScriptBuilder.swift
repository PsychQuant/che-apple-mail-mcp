import Foundation

/// add-smart-mailboxes (#763): GUI scripts for smart mailboxes.
///
/// Mail's AppleScript dictionary has no smart mailboxes, so everything here drives Mail's
/// window through System Events, locating each element by its AXIdentifier.
///
/// **No UI element is ever stored in a variable.** When System Events hands back an element
/// it names the window by its title (`window "所有收件匣" of application process "Mail"`),
/// and a viewer retitles itself after it opens and whenever the sidebar selection changes,
/// so a stored window, outline or row reference goes stale and every later read fails with
/// -1728 (live, macOS 27 / Mail V10, 2026-11-23). The scripts keep only indices (the viewer
/// window's index, found by AXIdentifier prefix; the splitter group / scroll area / outline
/// indices of the sidebar; row numbers) and rebuild each specifier from `window <index>` at
/// the point of use, through handlers that take those indices. The viewer's index is found
/// again after anything that can reorder windows (opening a viewer, raising one).
///
/// Sections of this file:
/// - Shared identifiers.
/// - Shared handlers (menu items, the viewer window, the sidebar outline and its rows).
/// - Panel handlers (the editor panel and the controls of its criterion rows).
/// - `editorScript`: fills Mail's smart mailbox editor for `create_smart_mailbox` and
///   `update_smart_mailbox` (tasks 3.3 to 3.5).
enum SmartMailboxScriptBuilder {

    // MARK: - Shared identifiers (task 1.1 calibration, macOS 27 / Mail V10)

    static let viewerWindowIdentifierPrefix = "Mail.messageViewer.window"
    static let newViewerWindowMenuItem = "Mail.menuBar.fileMenu.newViewerWindow"
    static let sidebarOutlineIdentifier = "MailboxesOutlineView"
    static let editSmartMailboxMenuItem = "Mail.menuBar.mailboxMenu.editSmartMailbox"
    static let newSmartMailboxMenuItem = "Mail.menuBar.mailboxMenu.newSmartMailbox"
    static let editorPanelIdentifier = "Mail.smartMailboxPanel"
    /// The add and remove buttons of a criterion row. Nib object ids: Mail's loctables carry
    /// no name for them. Every press is checked by the row count changing by exactly one.
    static let addRowButtonIdentifier = "_NS:22"
    static let removeRowButtonIdentifier = "_NS:10"

    /// Marks the start of the main `try` and the end of its handler; tests use them to check
    /// that the restore block sits after both.
    static let mainTryMarker = "-- main: everything that can change Mail's window"
    static let mainEndMarker = "-- end main; restore runs on success and on error"

    // MARK: - Shared handlers

    /// The sidebar outline of viewer window `wi`, rebuilt from indices: `p` is
    /// `{splitter group, scroll area, outline}` as returned by `sidebarPath(wi)`.
    private static let outline =
        "outline (item 3 of p) of scroll area (item 2 of p) of splitter group (item 1 of p) of window wi"

    /// One System Events handler whose body is a single statement on the element.
    private static func elementHandler(_ signature: String, _ statement: String) -> String {
        let name = signature.prefix { $0 != "(" }
        return """
        on \(signature)
        	tell application "System Events"
        		tell process "Mail"
        			\(statement)
        		end tell
        	end tell
        end \(name)
        """
    }

    /// Handlers shared by every smart mailbox GUI script. Lookup loops read each element in
    /// its own `try` (an element can vanish while the AX tree settles, #295); the row
    /// searches count the rows they could not read instead of treating them as non-matches.
    static let locatorHandlers: String = [
        """
        -- {menu bar item, menu item} indices of the menu item with this AXIdentifier.
        on menuItemPath(theId)
        	tell application "System Events"
        		tell process "Mail"
        			set barCount to 0
        			try
        				set barCount to count of menu bar items of menu bar 1
        			end try
        			repeat with b from 1 to barCount
        				set itemCount to 0
        				try
        					set itemCount to count of menu items of menu 1 of menu bar item b of menu bar 1
        				end try
        				repeat with i from 1 to itemCount
        					try
        						if (value of attribute "AXIdentifier" of menu item i of menu 1 of menu bar item b of menu bar 1) is theId then return {b, i}
        					end try
        				end repeat
        			end repeat
        		end tell
        	end tell
        	return missing value
        end menuItemPath

        on pressMenuItem(theId)
        	set mp to my menuItemPath(theId)
        	if mp is missing value then return false
        	tell application "System Events"
        		tell process "Mail"
        			perform action "AXPress" of menu item (item 2 of mp) of menu 1 of menu bar item (item 1 of mp) of menu bar 1
        		end tell
        	end tell
        	return true
        end pressMenuItem

        on menuItemEnabled(theId)
        	set mp to my menuItemPath(theId)
        	if mp is missing value then return false
        	tell application "System Events"
        		tell process "Mail"
        			return (enabled of menu item (item 2 of mp) of menu 1 of menu bar item (item 1 of mp) of menu bar 1) is true
        		end tell
        	end tell
        end menuItemEnabled

        -- The index of the frontmost viewer window (AXIdentifier prefix), or 0.
        on viewerIndex()
        	tell application "System Events"
        		tell process "Mail"
        			set windowCount to 0
        			try
        				set windowCount to count of windows
        			end try
        			repeat with i from 1 to windowCount
        				try
        					if (value of attribute "AXIdentifier" of window i) starts with "\(viewerWindowIdentifierPrefix)" then return i
        				end try
        			end repeat
        		end tell
        	end tell
        	return 0
        end viewerIndex

        -- {splitter group, scroll area, outline} indices of the sidebar outline of window wi.
        -- Observed: outline 1 of scroll area 1 of splitter group 1.
        on sidebarPath(wi)
        	if wi is 0 then return missing value
        	tell application "System Events"
        		tell process "Mail"
        			set groupCount to 0
        			try
        				set groupCount to count of splitter groups of window wi
        			end try
        			repeat with g from 1 to groupCount
        				set areaCount to 0
        				try
        					set areaCount to count of scroll areas of splitter group g of window wi
        				end try
        				repeat with s from 1 to areaCount
        					set outlineCount to 0
        					try
        						set outlineCount to count of outlines of scroll area s of splitter group g of window wi
        					end try
        					repeat with o from 1 to outlineCount
        						try
        							if (value of attribute "AXIdentifier" of outline o of scroll area s of splitter group g of window wi) is "\(sidebarOutlineIdentifier)" then return {g, s, o}
        						end try
        					end repeat
        				end repeat
        			end repeat
        		end tell
        	end tell
        	return missing value
        end sidebarPath
        """,
        elementHandler("rowCount(wi, p)", "return count of rows of \(outline)"),
        // One Apple Event for the whole outline; the per-row readers below cost one each.
        elementHandler("rowLevels(wi, p)", "return value of attribute \"AXDisclosureLevel\" of rows of \(outline)"),
        elementHandler("rowSelections(wi, p)", "return selected of rows of \(outline)"),
        elementHandler("rowLevel(wi, p, r)",
                       "return (value of attribute \"AXDisclosureLevel\" of row r of \(outline)) as integer"),
        // Section rows carry a static text, smart mailbox rows a text field (observed).
        elementHandler("rowTitle(wi, p, r)", "return (value of static text 1 of UI element 1 of row r of \(outline)) as text"),
        elementHandler("rowName(wi, p, r)", "return (value of text field 1 of UI element 1 of row r of \(outline)) as text"),
        elementHandler("rowDisclosing(wi, p, r)",
                       "return (value of attribute \"AXDisclosing\" of row r of \(outline)) is true"),
        elementHandler("setRowDisclosing(wi, p, r, flag)",
                       "set value of attribute \"AXDisclosing\" of row r of \(outline) to flag"),
        elementHandler("selectRow(wi, p, r)", "set selected of row r of \(outline) to true"),
        elementHandler("raiseWindow(wi)", "perform action \"AXRaise\" of window wi"),
        elementHandler("closeWindow(wi)", "click (first button of window wi whose subrole is \"AXCloseButton\")"),
        #"""
        -- AXDisclosureLevel of every row: one Apple Event, or row by row when Mail refuses that.
        on allRowLevels(wi, p)
        	try
        		set bulk to my rowLevels(wi, p)
        		if (count of bulk) is (my rowCount(wi, p)) then return bulk
        	end try
        	set collected to {}
        	repeat with r from 1 to (my rowCount(wi, p))
        		set theLevel to -1
        		try
        			set theLevel to my rowLevel(wi, p, r)
        		end try
        		set end of collected to theLevel
        	end repeat
        	return collected
        end allRowLevels

        -- The row number of the one level-0 row titled with a smart mailbox section title.
        on sectionRowIndex(wi, p, levels)
        	set found to {}
        	set unreadable to 0
        	set lastProblem to ""
        	repeat with r from 1 to count of levels
        		if (item r of levels) is 0 then
        			try
        				set rowTitleText to my rowTitle(wi, p, r)
        				considering case
        					if sectionTitles contains rowTitleText then set end of found to r
        				end considering
        			on error problem
        				set unreadable to unreadable + 1
        				set lastProblem to problem
        			end try
        		end if
        	end repeat
        	if (count of found) is 1 then return item 1 of found
        	if unreadable > 0 then error "UI_NOT_FOUND: the Smart Mailboxes section of the sidebar (" & (count of found) & " matching rows; " & unreadable & " section rows could not be read: " & lastProblem & ")"
        	error "UI_NOT_FOUND: the Smart Mailboxes section of the sidebar (" & (count of found) & " matching rows of " & (count of levels) & ")"
        end sectionRowIndex

        -- The row number of the one level-1 row under the section whose name is the target.
        on targetRowIndex(wi, p, sectionIndex, levels)
        	set found to {}
        	set unreadable to 0
        	set lastProblem to ""
        	repeat with r from (sectionIndex + 1) to count of levels
        		set theLevel to item r of levels
        		if theLevel is 0 then exit repeat
        		if theLevel is 1 then
        			try
        				set rowNameText to my rowName(wi, p, r)
        				considering case
        					if rowNameText is targetName then set end of found to r
        				end considering
        			on error problem
        				set unreadable to unreadable + 1
        				set lastProblem to problem
        			end try
        		end if
        	end repeat
        	if (count of found) is 1 then return item 1 of found
        	if unreadable > 0 then error "UI_NOT_FOUND: the smart mailbox row in the sidebar (" & (count of found) & " rows named the target under the section; " & unreadable & " rows could not be read: " & lastProblem & ")"
        	error "UI_NOT_FOUND: the smart mailbox row in the sidebar (" & (count of found) & " rows named the target under the section)"
        end targetRowIndex

        -- The label of a sidebar row: a section's static text or a mailbox's text field.
        on rowLabel(wi, p, r)
        	try
        		return my rowTitle(wi, p, r)
        	end try
        	return my rowName(wi, p, r)
        end rowLabel

        on viewerTitle()
        	set wi to my viewerIndex()
        	if wi is 0 then return ""
        	tell application "System Events"
        		tell process "Mail"
        			set theTitle to name of window wi
        		end tell
        	end tell
        	if theTitle is missing value then return ""
        	return theTitle as text
        end viewerTitle

        on titleShowsTarget(theTitle)
        	considering case
        		return (theTitle is targetName) or (theTitle starts with (targetName & " "))
        	end considering
        end titleShowsTarget
        """#,
    ].joined(separator: "\n\n")

    // MARK: - Panel handlers

    /// One handler whose body is a single statement on the editor panel. `pp` is the panel's
    /// path from `panelPath()`: `{window, sheet}`, with sheet 0 when the panel is the window
    /// itself (Mail opens it as a window when no viewer window exists).
    ///
    /// With `relocates`, a statement that failed because a reference did not resolve (-1719,
    /// -1728) is done again, up to 3 times, after finding the panel again (live, 2026-12-17:
    /// "sheet 1 of window 1" was an invalid index during one of nine updates, with a single
    /// Mail window open; why is not known). Such a failure normally means the statement did
    /// not run. Should one have run after all, the read-back of every control and the row
    /// count check see it and cancel. The default and cancel buttons do not relocate:
    /// pressing them makes the panel go away, so its absence does not show they were missed.
    private static func panelHandler(_ signature: String, _ statement: String, relocates: Bool = true) -> String {
        let name = signature.prefix { $0 != "(" }
        let body = """
        tell application "System Events"
        	tell process "Mail"
        		if (item 2 of pp) is 0 then
        			tell window (item 1 of pp)
        				\(statement)
        			end tell
        		else
        			tell sheet (item 2 of pp) of window (item 1 of pp)
        				\(statement)
        			end tell
        		end if
        	end tell
        end tell
        """
        func indented(_ tabs: Int) -> String {
            body.split(separator: "\n").map { String(repeating: "\t", count: tabs) + $0 }.joined(separator: "\n")
        }
        guard relocates else {
            return "on \(signature)\n\(indented(1))\nend \(name)"
        }
        return """
        on \(signature)
        	repeat with attempt from 1 to 3
        		try
        \(indented(3))
        			return
        		on error problem number problemNumber
        			if attempt is 3 or (problemNumber is not -1719 and problemNumber is not -1728) then error problem number problemNumber
        		end try
        		set panelRetries to panelRetries + 1
        		delay 0.2
        		set pp to my currentPanel()
        	end repeat
        end \(name)
        """
    }

    /// The criterion rows live in the panel's one scroll area, flat: Mail gives the controls
    /// of all rows as siblings, in an order that changes when a row's field changes, so a
    /// control is addressed as `UI element k` with `k` computed from positions each time.
    private static let area = "scroll area 1"

    static let panelHandlers: String = [
        #"""
        -- {window, sheet} indices of the editor panel, sheet 0 when it is a window; or missing value.
        on panelPath()
        	tell application "System Events"
        		tell process "Mail"
        			set windowCount to 0
        			try
        				set windowCount to count of windows
        			end try
        			repeat with w from 1 to windowCount
        				try
        					if (value of attribute "AXIdentifier" of window w) is "\#(editorPanelIdentifier)" then return {w, 0}
        				end try
        				set sheetCount to 0
        				try
        					set sheetCount to count of sheets of window w
        				end try
        				repeat with s from 1 to sheetCount
        					try
        						if (value of attribute "AXIdentifier" of sheet s of window w) is "\#(editorPanelIdentifier)" then return {w, s}
        					end try
        				end repeat
        			end repeat
        		end tell
        	end tell
        	return missing value
        end panelPath

        -- The remembered path while it still names the panel, else a fresh search.
        -- The panel can be missing from the window list for a moment, so search for up to 2 s.
        on currentPanel()
        	if my panelIsAt(panelCache) then return panelCache
        	repeat 10 times
        		set panelCache to my panelPath()
        		if panelCache is not missing value then return panelCache
        		delay 0.2
        	end repeat
        	error "UI_NOT_FOUND: the smart mailbox editor is no longer open"
        end currentPanel

        on panelIsAt(pp)
        	if pp is missing value then return false
        	try
        		return (my panelIdentifier(pp)) is "\#(editorPanelIdentifier)"
        	end try
        	return false
        end panelIsAt
        """#,
        panelHandler("panelIdentifier(pp)", "return value of attribute \"AXIdentifier\"", relocates: false),
        panelHandler("nameFieldCount(pp)", "return count of text fields"),
        panelHandler("nameValue(pp)", "return (value of text field 1) as text"),
        panelHandler("focusName(pp)", "set focused of text field 1 to true"),
        panelHandler("setNameValue(pp, newValue)", "set value of text field 1 to newValue"),
        panelHandler("matchPopupCount(pp)", "return count of pop up buttons"),
        panelHandler("matchValue(pp)", "return (value of pop up button 1) as text"),
        panelHandler("clickMatch(pp)", "click pop up button 1"),
        panelHandler("matchMenuNames(pp)", "return name of menu items of menu 1 of pop up button 1"),
        panelHandler("clickMatchItem(pp, m)", "click menu item m of menu 1 of pop up button 1"),
        panelHandler("checkboxTitles(pp)", "return title of checkboxes"),
        panelHandler("checkboxValue(pp, k)", "return value of checkbox k"),
        panelHandler("clickCheckbox(pp, k)", "click checkbox k"),
        panelHandler("areaRoles(pp)", "return role of UI elements of \(area)"),
        panelHandler("areaPositions(pp)", "return position of UI elements of \(area)"),
        panelHandler("elIdentifier(pp, k)", "return value of attribute \"AXIdentifier\" of UI element k of \(area)"),
        panelHandler("elValue(pp, k)", "return (value of UI element k of \(area)) as text"),
        panelHandler("clickEl(pp, k)", "click UI element k of \(area)"),
        panelHandler("cancelElMenu(pp, k)", "perform action \"AXCancel\" of menu 1 of UI element k of \(area)"),
        panelHandler("cancelMatchMenu(pp)", "perform action \"AXCancel\" of menu 1 of pop up button 1"),
        panelHandler("elMenuCount(pp, k)", "return count of menus of UI element k of \(area)"),
        panelHandler("matchMenuCount(pp)", "return count of menus of pop up button 1"),
        panelHandler("elMenuNames(pp, k)", "return name of menu items of menu 1 of UI element k of \(area)"),
        panelHandler("clickElMenuItem(pp, k, m)", "click menu item m of menu 1 of UI element k of \(area)"),
        panelHandler("focusEl(pp, k)", "set focused of UI element k of \(area) to true"),
        panelHandler("setElValue(pp, k, newValue)", "set value of UI element k of \(area) to newValue"),
        panelHandler("defaultEnabled(pp)", "return (enabled of (value of attribute \"AXDefaultButton\")) is true"),
        panelHandler("pressDefault(pp)", "click (value of attribute \"AXDefaultButton\")", relocates: false),
        panelHandler("pressCancel(pp)", "click (value of attribute \"AXCancelButton\")", relocates: false),
        #"""
        on sortedNumbers(theNumbers)
        	set remaining to theNumbers
        	set ordered to {}
        	repeat while (count of remaining) > 0
        		set best to 1
        		repeat with j from 2 to count of remaining
        			if (item j of remaining) < (item best of remaining) then set best to j
        		end repeat
        		set end of ordered to item best of remaining
        		set others to {}
        		repeat with j from 1 to count of remaining
        			if j is not best then set end of others to item j of remaining
        		end repeat
        		set remaining to others
        	end repeat
        	return ordered
        end sortedNumbers

        -- {rowTops, roles, positions}: one criterion row per cluster of pop up button tops.
        -- Controls of one row differ by a point or two in y (observed); rows are further apart.
        on areaLayout()
        	set pp to my currentPanel()
        	set theRoles to my areaRoles(pp)
        	set thePositions to my areaPositions(pp)
        	if (count of theRoles) is not (count of thePositions) then error "UI_MISMATCH: the criterion rows changed while they were read"
        	set tops to {}
        	repeat with k from 1 to count of theRoles
        		if (item k of theRoles) is "AXPopUpButton" then set end of tops to (item 2 of (item k of thePositions))
        	end repeat
        	set tops to my sortedNumbers(tops)
        	set rowTops to {}
        	repeat with t in tops
        		set v to contents of t
        		if (count of rowTops) is 0 then
        			set end of rowTops to v
        		else if (v - (item -1 of rowTops)) > 10 then
        			set end of rowTops to v
        		end if
        	end repeat
        	return {rowTops, theRoles, thePositions}
        end areaLayout

        on criterionRowCount()
        	return count of (item 1 of (my areaLayout()))
        end criterionRowCount

        -- The element indices of criterion row i that have the role, left to right.
        on rowElements(layout, i, theRole)
        	set rowTops to item 1 of layout
        	if i > (count of rowTops) then error "UI_MISMATCH: the editor shows " & (count of rowTops) & " criterion rows where row " & i & " was expected"
        	set rowTop to item i of rowTops
        	set lefts to {}
        	set indices to {}
        	repeat with k from 1 to count of (item 2 of layout)
        		if (item k of (item 2 of layout)) is theRole then
        			set pos to item k of (item 3 of layout)
        			set dy to (item 2 of pos) - rowTop
        			if dy < 0 then set dy to -dy
        			if dy ≤ 6 then
        				set end of lefts to item 1 of pos
        				set end of indices to k
        			end if
        		end if
        	end repeat
        	set ordered to {}
        	set orderedLefts to my sortedNumbers(lefts)
        	repeat with leftEdge in orderedLefts
        		repeat with j from 1 to count of lefts
        			if (item j of lefts) is (contents of leftEdge) and ordered does not contain (item j of indices) then
        				set end of ordered to item j of indices
        				exit repeat
        			end if
        		end repeat
        	end repeat
        	return ordered
        end rowElements

        -- The indices of the entries whose name is one of the wanted names (case-sensitive).
        on menuHits(menuNames, wanted)
        	set hits to {}
        	repeat with m from 1 to count of menuNames
        		set entry to item m of menuNames
        		if entry is not missing value then
        			considering case
        				if wanted contains (entry as text) then set end of hits to m
        			end considering
        		end if
        	end repeat
        	return hits
        end menuHits

        -- The entry of an open menu that the popup already shows, so picking it changes nothing; 0 when unclear.
        on shownEntry(menuNames, shown)
        	set hits to my menuHits(menuNames, {shown})
        	if (count of hits) is 1 then return item 1 of hits
        	return 0
        end shownEntry

        -- Closes a popup menu this script opened and could not pick from, by the menu's own
        -- AXCancel action. No keyboard event is ever sent: a key goes to whatever window has
        -- the focus, which need not be the editor.
        on dismissMenu()
        	if openMenu is 0 then return
        	try
        		set pp to my currentPanel()
        		if openMenu < 0 then
        			if (my matchMenuCount(pp)) > 0 then my cancelMatchMenu(pp)
        		else
        			if (my elMenuCount(pp, openMenu)) > 0 then my cancelElMenu(pp, openMenu)
        		end if
        	end try
        	set openMenu to 0
        end dismissMenu

        -- Mail windows that are not plain viewer windows: any window without the viewer
        -- identifier (a message being written, a message window, settings), and any viewer
        -- window that carries a sheet.
        on busyWindowCount()
        	set busy to 0
        	tell application "System Events"
        		tell process "Mail"
        			set windowCount to count of windows
        			repeat with i from 1 to windowCount
        				set theId to ""
        				try
        					set theId to (value of attribute "AXIdentifier" of window i) as text
        				end try
        				if theId does not start with "\#(viewerWindowIdentifierPrefix)" then
        					set busy to busy + 1
        				else if (count of sheets of window i) > 0 then
        					set busy to busy + 1
        				end if
        			end repeat
        		end tell
        	end tell
        	return busy
        end busyWindowCount

        -- Clicks the popup and waits for its menu. The menu is not there at once, and Mail
        -- ignores a click made while the sheet is still sliding open (live: one run in three),
        -- so the click is repeated, up to 3 times, only while no menu is open.
        on openElMenu(pp, k, what)
        	set openMenu to k
        	repeat 3 times
        		my clickEl(pp, k)
        		repeat 15 times
        			delay 0.1
        			try
        				if (my elMenuCount(pp, k)) > 0 then return my elMenuNames(pp, k)
        			end try
        		end repeat
        	end repeat
        	error "UI_NOT_FOUND: " & what & ": its menu did not open (3 clicks, 1.5 seconds each)"
        end openElMenu

        on openMatchMenu(pp)
        	set openMenu to -1
        	repeat 3 times
        		my clickMatch(pp)
        		repeat 15 times
        			delay 0.1
        			try
        				if (my matchMenuCount(pp)) > 0 then return my matchMenuNames(pp)
        			end try
        		end repeat
        	end repeat
        	error "UI_NOT_FOUND: the all/any popup: its menu did not open (3 clicks, 1.5 seconds each)"
        end openMatchMenu

        on popupValueInRow(i, ordinal)
        	set layout to my areaLayout()
        	set rowPopups to my rowElements(layout, i, "AXPopUpButton")
        	if ordinal > (count of rowPopups) then error "UI_MISMATCH: criterion " & i & " shows " & (count of rowPopups) & " popups where popup " & ordinal & " was expected"
        	return my elValue(my currentPanel(), item ordinal of rowPopups)
        end popupValueInRow

        on textValueInRow(i)
        	set layout to my areaLayout()
        	set rowFields to my rowElements(layout, i, "AXTextField")
        	if (count of rowFields) is not 1 then error "UI_MISMATCH: criterion " & i & " shows " & (count of rowFields) & " text fields where one was expected"
        	return my elValue(my currentPanel(), item 1 of rowFields)
        end textValueInRow

        -- Chooses, in popup number `ordinal` (left to right) of criterion row i, the one menu
        -- entry named by `wanted`, then reads the popup back. Mail sometimes ignores the click
        -- on the entry (live: one of nine updates), so while the popup still shows its old
        -- value the choice is made again, up to 3 times. Any other value is a mismatch.
        on chooseInRow(i, ordinal, wanted, what)
        	repeat with attempt from 1 to 3
        		set outcome to my chooseOnceInRow(i, ordinal, wanted, what)
        		if (item 1 of outcome) is "chosen" then return
        		if (item 1 of outcome) is "other" or attempt is 3 then error "UI_MISMATCH: " & what & " reads back \"" & (item 3 of outcome) & "\" after \"" & (item 2 of outcome) & "\" was chosen"
        		my dismissMenu()
        		delay 0.3
        	end repeat
        end chooseInRow

        -- {"chosen", "unchanged" or "other", the chosen name, the name read back}
        on chooseOnceInRow(i, ordinal, wanted, what)
        	set layout to my areaLayout()
        	set rowPopups to my rowElements(layout, i, "AXPopUpButton")
        	if ordinal > (count of rowPopups) then error "UI_MISMATCH: " & what & ": the row shows " & (count of rowPopups) & " popups where popup " & ordinal & " was expected"
        	set k to item ordinal of rowPopups
        	set pp to my currentPanel()
        	set shown to my elValue(pp, k)
        	set menuNames to my openElMenu(pp, k, what)
        	set hits to my menuHits(menuNames, wanted)
        	if (count of hits) is not 1 then
        		set keep to my shownEntry(menuNames, shown)
        		if keep is 0 then
        			my dismissMenu()
        		else
        			my clickElMenuItem(pp, k, keep)
        		end if
        		error "LOCALIZATION_UNRESOLVED: " & what & ": " & (count of hits) & " menu entries match the name Mail's tables give"
        	end if
        	set chosen to (item (item 1 of hits) of menuNames) as text
        	my clickElMenuItem(pp, k, item 1 of hits)
        	delay 0.35
        	set readBack to ""
        	repeat 5 times
        		set readBack to my popupValueInRow(i, ordinal)
        		considering case
        			if readBack is chosen then return {"chosen", chosen, readBack}
        			if readBack is not shown then return {"other", chosen, readBack}
        		end considering
        		delay 0.2
        	end repeat
        	return {"unchanged", chosen, readBack}
        end chooseOnceInRow

        on putTextInRow(i, wantedText, what)
        	set layout to my areaLayout()
        	set rowFields to my rowElements(layout, i, "AXTextField")
        	if (count of rowFields) is not 1 then error "UI_MISMATCH: " & what & ": the row shows " & (count of rowFields) & " text fields where one was expected"
        	set pp to my currentPanel()
        	my focusEl(pp, item 1 of rowFields)
        	-- See setName: the panel's window can be renumbered by the focus change.
        	delay 0.1
        	my setElValue(my currentPanel(), item 1 of rowFields, wantedText)
        	delay 0.2
        	set readBack to my textValueInRow(i)
        	considering case
        		if readBack is not wantedText then error "UI_MISMATCH: " & what & " reads back \"" & readBack & "\""
        	end considering
        end putTextInRow

        -- spec: {field item, comparison item or 0, has text, text, unit item or 0}
        on verifyRow(i, spec)
        	set layout to my areaLayout()
        	set rowPopups to my rowElements(layout, i, "AXPopUpButton")
        	set rowFields to my rowElements(layout, i, "AXTextField")
        	set expectedPopups to 1
        	if (item 2 of spec) is not 0 then set expectedPopups to expectedPopups + 1
        	if (item 5 of spec) is not 0 then set expectedPopups to expectedPopups + 1
        	set expectedFields to 0
        	if (item 3 of spec) then set expectedFields to 1
        	if (count of rowPopups) is not expectedPopups then error "UI_MISMATCH: criterion " & i & " shows " & (count of rowPopups) & " popups where " & expectedPopups & " were expected"
        	if (count of rowFields) is not expectedFields then error "UI_MISMATCH: criterion " & i & " shows " & (count of rowFields) & " text fields where " & expectedFields & " were expected"
        	set pp to my currentPanel()
        	set wantedItems to {item 1 of spec}
        	if (item 2 of spec) is not 0 then set end of wantedItems to item 2 of spec
        	if (item 5 of spec) is not 0 then set end of wantedItems to item 5 of spec
        	repeat with n from 1 to count of wantedItems
        		set readBack to my elValue(pp, item n of rowPopups)
        		if (count of (my menuHits({readBack}, item (item n of wantedItems) of itemNames))) is not 1 then error "UI_MISMATCH: popup " & n & " of criterion " & i & " reads \"" & readBack & "\""
        	end repeat
        	if (item 3 of spec) then
        		set readBack to my elValue(pp, item 1 of rowFields)
        		considering case
        			if readBack is not (item 4 of spec) then error "UI_MISMATCH: the value of criterion " & i & " reads \"" & readBack & "\""
        		end considering
        	end if
        end verifyRow

        on fillRow(i, spec)
        	my chooseInRow(i, 1, item (item 1 of spec) of itemNames, "the field of criterion " & i)
        	if (item 2 of spec) is not 0 then my chooseInRow(i, 2, item (item 2 of spec) of itemNames, "the comparison of criterion " & i)
        	if (item 3 of spec) then my putTextInRow(i, item 4 of spec, "the value of criterion " & i)
        	if (item 5 of spec) is not 0 then my chooseInRow(i, 3, item (item 5 of spec) of itemNames, "the unit of criterion " & i)
        	my verifyRow(i, spec)
        end fillRow

        -- Presses the add or remove button of criterion row i and waits for the row count.
        on changeRowCount(i, buttonId, expected)
        	set layout to my areaLayout()
        	set rowButtons to my rowElements(layout, i, "AXButton")
        	set pp to my currentPanel()
        	set found to {}
        	repeat with k in rowButtons
        		try
        			if (my elIdentifier(pp, contents of k)) is buttonId then set end of found to (contents of k)
        		end try
        	end repeat
        	if (count of found) is not 1 then error "UI_NOT_FOUND: the criterion row button " & buttonId & " (" & (count of found) & " in row " & i & " among " & (count of rowButtons) & " buttons)"
        	my clickEl(pp, item 1 of found)
        	set seen to -1
        	repeat 15 times
        		delay 0.1
        		set seen to my criterionRowCount()
        		if seen is expected then return
        	end repeat
        	error "UI_MISMATCH: the editor shows " & seen & " criterion rows after pressing " & buttonId & " where " & expected & " were expected"
        end changeRowCount

        -- The interface language: the one group whose probe names all appear in the field menu.
        on detectLanguage()
        	set layout to my areaLayout()
        	set rowPopups to my rowElements(layout, 1, "AXPopUpButton")
        	if (count of rowPopups) is 0 then error "UI_MISMATCH: the first criterion row shows no field popup"
        	set k to item 1 of rowPopups
        	set pp to my currentPanel()
        	set shown to my elValue(pp, k)
        	set menuNames to my openElMenu(pp, k, "the field popup of the first criterion")
        	set keep to my shownEntry(menuNames, shown)
        	if keep is 0 then
        		my dismissMenu()
        	else
        		my clickElMenuItem(pp, k, keep)
        	end if
        	delay 0.3
        	set qualifying to {}
        	repeat with g from 1 to count of languageGroups
        		set allFound to true
        		repeat with probe in (item 1 of (item g of languageGroups))
        			if (count of (my menuHits(menuNames, contents of probe))) is 0 then
        				set allFound to false
        				exit repeat
        			end if
        		end repeat
        		if allFound then set end of qualifying to g
        	end repeat
        	if (count of qualifying) is not 1 then error "LOCALIZATION_UNRESOLVED: the field menu matches " & (count of qualifying) & " of the " & (count of languageGroups) & " interface languages in Mail's tables"
        	set itemNames to item 2 of (item (item 1 of qualifying) of languageGroups)
        end detectLanguage

        on checkName()
        	set readBack to my nameValue(my currentPanel())
        	considering case
        		if readBack is not mailboxName then error "UI_MISMATCH: the name field reads back \"" & readBack & "\""
        	end considering
        end checkName

        on setName()
        	set pp to my currentPanel()
        	if (my nameFieldCount(pp)) is not 1 then error "UI_MISMATCH: the editor shows " & (my nameFieldCount(pp)) & " text fields outside the criterion rows where one name field was expected"
        	my focusName(pp)
        	-- Focusing a field can bring the panel's window forward and so renumber the
        	-- windows (live, with a second Mail window open): find the panel again.
        	delay 0.1
        	my setNameValue(my currentPanel(), mailboxName)
        	delay 0.2
        	my checkName()
        end setName

        on checkMatch()
        	set readBack to my matchValue(my currentPanel())
        	if (count of (my menuHits({readBack}, item matchItem of itemNames))) is not 1 then error "UI_MISMATCH: the all/any popup reads \"" & readBack & "\""
        end checkMatch

        on setMatch()
        	set pp to my currentPanel()
        	if (my matchPopupCount(pp)) is not 1 then error "UI_MISMATCH: the editor shows " & (my matchPopupCount(pp)) & " popups outside the criterion rows where the all/any popup was expected"
        	-- As in chooseInRow: choose again while Mail has ignored the click.
        	repeat with attempt from 1 to 3
        		my chooseMatchOnce()
        		repeat 5 times
        			if (count of (my menuHits({my matchValue(my currentPanel())}, item matchItem of itemNames))) is 1 then return
        			delay 0.2
        		end repeat
        		my dismissMenu()
        		delay 0.3
        	end repeat
        	my checkMatch()
        end setMatch

        on chooseMatchOnce()
        	set pp to my currentPanel()
        	set shown to my matchValue(pp)
        	set menuNames to my openMatchMenu(pp)
        	set hits to my menuHits(menuNames, item matchItem of itemNames)
        	if (count of hits) is not 1 then
        		set keep to my shownEntry(menuNames, shown)
        		if keep is 0 then
        			my dismissMenu()
        		else
        			my clickMatchItem(pp, keep)
        		end if
        		error "LOCALIZATION_UNRESOLVED: the all/any popup: " & (count of hits) & " menu entries match the name Mail's tables give"
        	end if
        	my clickMatchItem(pp, item 1 of hits)
        	delay 0.35
        end chooseMatchOnce

        -- The checkbox whose title is the item's name; its index among the panel's checkboxes.
        on checkboxIndex(itemIndex, what)
        	set hits to my menuHits(my checkboxTitles(my currentPanel()), item itemIndex of itemNames)
        	if (count of hits) is not 1 then error "LOCALIZATION_UNRESOLVED: " & what & ": " & (count of hits) & " checkboxes carry the title Mail's tables give"
        	return item 1 of hits
        end checkboxIndex

        on checkboxIsOn(k)
        	return ((my checkboxValue(my currentPanel(), k)) as integer) is 1
        end checkboxIsOn

        on setCheckbox(itemIndex, wantOn, what)
        	set k to my checkboxIndex(itemIndex, what)
        	repeat 3 times
        		if (my checkboxIsOn(k)) is wantOn then return
        		my clickCheckbox(my currentPanel(), k)
        		delay 0.3
        	end repeat
        	if (my checkboxIsOn(k)) is not wantOn then error "UI_MISMATCH: " & what & " did not take the requested state"
        end setCheckbox

        on checkCheckbox(itemIndex, wantOn, what)
        	if (my checkboxIsOn(my checkboxIndex(itemIndex, what))) is not wantOn then error "UI_MISMATCH: " & what & " reads back the other state"
        end checkCheckbox
        """#,
    ].joined(separator: "\n\n")

    // MARK: - Editor (create_smart_mailbox / update_smart_mailbox)

    /// What to put in the editor. Names are not here: every menu entry and checkbox is an
    /// index into `EditorLanguage.items`, and the script picks the language from what Mail's
    /// field menu lists (design: Resolve criterion names at runtime from Mail's own loctable).
    struct EditorPlan: Equatable {
        struct Row: Equatable {
            /// 1-based index into `EditorLanguage.items`.
            var fieldItem: Int
            /// 1-based index, or 0 when the row has no comparison popup.
            var qualifierItem: Int = 0
            /// The text field's content, or nil when the row has no text field.
            var text: String? = nil
            /// 1-based index, or 0 when the row has no unit popup.
            var unitItem: Int = 0
        }

        /// One interface language, or several that name every item identically.
        struct Language: Equatable {
            /// Per probe item, the names it can have. All must appear in the field menu.
            var probes: [[String]]
            /// Per item, the names it can have, in the order the plan's indices refer to.
            var items: [[String]]
        }

        /// Selecting the existing smart mailbox to edit; nil for a create.
        struct Target: Equatable {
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

    private static func stringList(_ strings: [String]) -> String {
        "{" + strings.map { "\"\(appleScriptEscape($0))\"" }.joined(separator: ", ") + "}"
    }

    private static func listOfLists(_ lists: [[String]]) -> String {
        "{" + lists.map(stringList).joined(separator: ", ") + "}"
    }

    /// One osascript that fills Mail's smart mailbox editor and confirms it. In order:
    ///
    /// 1. Refuse with `MAIL_BUSY`, before Mail is brought forward, when Mail has a window
    ///    that is not a plain viewer window. Then bring Mail to the front and poll
    ///    `frontmost` for 2 s; otherwise `MAIL_NOT_FRONTMOST` before any menu is pressed.
    /// 2. Update only: find or open a viewer window, record the one selected sidebar row,
    ///    expand the smart mailbox section if collapsed, select the level-1 row named
    ///    `target.name`, and poll 3 s until the viewer title starts with the name and the
    ///    edit menu item is enabled.
    /// 3. Refuse when an editor panel is already open (it is not ours to cancel). Press the
    ///    new or edit menu item and wait 4 s for the panel, as a sheet or as a window.
    /// 4. Read the field menu of the first criterion row and pick the one language whose
    ///    probe names all appear; otherwise `LOCALIZATION_UNRESOLVED`.
    /// 5. Remove criterion rows until one is left, add rows up to the requested count, then
    ///    fill each row left to right, reading every control back after setting it.
    /// 6. Set and read back the name, the all/any popup and the two checkboxes; read
    ///    everything once more; only then press the default button and wait 5 s for the
    ///    panel to close (`confirmed`).
    /// 7. After the main `try`, so it also runs on error: when the menu item was pressed and
    ///    the editor was not confirmed, press the cancel button of any open panel; collapse
    ///    the section if expanded here; reselect the recorded sidebar row when its label is
    ///    unchanged; close the viewer if opened here.
    /// 8. Return JSON: `version`, `status` ("ok" or "error"), `message`, `error_number`,
    ///    `stage`, `confirmed`, `panel_left_open`, `selection_restored`, `ui_restored`,
    ///    `panel_retries` (statements done again because a reference did not resolve).
    ///
    /// Expected failures are `error "<CODE>: …"` inside the main `try`.
    static func editorScript(_ plan: EditorPlan) -> String {
        let rows = plan.rows.map { row in
            "{\(row.fieldItem), \(row.qualifierItem), \(row.text == nil ? "false" : "true"), "
                + "\"\(appleScriptEscape(row.text ?? ""))\", \(row.unitItem)}"
        }.joined(separator: ", ")
        let groups = plan.languages.map { "{\(listOfLists($0.probes)), \(listOfLists($0.items))}" }.joined(separator: ", ")
        let menuItem = plan.target == nil ? newSmartMailboxMenuItem : editSmartMailboxMenuItem
        return #"""
        use framework "Foundation"
        use scripting additions

        property mailboxName : "\#(appleScriptEscape(plan.name))"
        property matchItem : \#(plan.matchItem)
        property sentItem : \#(plan.includeSentItem)
        property trashItem : \#(plan.includeTrashItem)
        property wantSent : \#(plan.includeSent)
        property wantTrash : \#(plan.includeTrash)
        property rowSpecs : {\#(rows)}
        property languageGroups : {\#(groups)}
        property isUpdate : \#(plan.target != nil)
        property targetName : "\#(appleScriptEscape(plan.target?.name ?? ""))"
        property sectionTitles : \#(stringList(plan.target?.sectionTitles ?? []))
        property itemNames : {}
        property panelCache : missing value
        property openMenu : 0
        property panelRetries : 0

        \#(locatorHandlers)

        \#(panelHandlers)

        set statusCode to "ok"
        set statusMessage to ""
        set statusNumber to 0
        set stage to "bring Mail to the front"
        set menuPressed to false
        set confirmed to false
        set panelLeftOpen to false
        set openedViewer to false
        set expandedByUs to false
        set selectionChanged to false
        set recordedRow to 0
        set recordedLabel to ""
        set selectionRestored to true
        set uiRestored to true

        try
        	\#(mainTryMarker)
        	tell application "System Events"
        		if not (exists process "Mail") then error "UI_NOT_FOUND: Mail is not running"
        	end tell
        	set busyWindows to my busyWindowCount()
        	if busyWindows > 0 then error "MAIL_BUSY: Mail has " & busyWindows & " open window(s) that are not plain viewer windows (a message being written, a message window, settings, or a sheet). Filling the editor beside them can act on the wrong window, so Mail was not brought forward and nothing was opened or changed. Finish or close them and try again."
        	tell application "System Events"
        		set frontmost of process "Mail" to true
        	end tell
        	set isFront to false
        	repeat 20 times
        		tell application "System Events" to set isFront to frontmost of process "Mail"
        		if isFront then exit repeat
        		delay 0.1
        	end repeat
        	if not isFront then error "MAIL_NOT_FRONTMOST: Mail did not come to the front within 2 seconds; no menu item was pressed"

        	if isUpdate then
        		set stage to "select the smart mailbox in the sidebar"
        		set wi to my viewerIndex()
        		if wi is 0 then
        			if not my pressMenuItem("\#(newViewerWindowMenuItem)") then error "UI_NOT_FOUND: the menu item \#(newViewerWindowMenuItem)"
        			set openedViewer to true
        			repeat 30 times
        				delay 0.1
        				set wi to my viewerIndex()
        				if wi is not 0 then exit repeat
        			end repeat
        			if wi is 0 then error "UI_NOT_FOUND: no viewer appeared within 3 seconds of pressing \#(newViewerWindowMenuItem)"
        		else
        			my raiseWindow(wi)
        			delay 0.2
        		end if
        		-- Opening or raising a viewer reorders windows, and the order can still be
        		-- settling: find the viewer and its sidebar together, again, for up to 2 s
        		-- (live: with a second Mail window open, one run in six read the other window).
        		set p to missing value
        		repeat 10 times
        			set wi to my viewerIndex()
        			if wi is not 0 then
        				try
        					set p to my sidebarPath(wi)
        				end try
        			end if
        			if p is not missing value then exit repeat
        			delay 0.2
        		end repeat
        		if wi is 0 then error "UI_NOT_FOUND: the viewer is no longer open"
        		if p is missing value then error "UI_NOT_FOUND: the sidebar outline \#(sidebarOutlineIdentifier)"
        		if not openedViewer then
        			try
        				set selections to my rowSelections(wi, p)
        				set selectedRows to {}
        				repeat with r from 1 to count of selections
        					if (item r of selections) is true then set end of selectedRows to r
        				end repeat
        				if (count of selectedRows) is 1 then
        					set recordedLabel to my rowLabel(wi, p, item 1 of selectedRows)
        					set recordedRow to item 1 of selectedRows
        				end if
        			end try
        		end if
        		set levels to my allRowLevels(wi, p)
        		set sectionIndex to my sectionRowIndex(wi, p, levels)
        		if not my rowDisclosing(wi, p, sectionIndex) then
        			my setRowDisclosing(wi, p, sectionIndex, true)
        			set expandedByUs to true
        			delay 0.3
        			set levels to my allRowLevels(wi, p)
        		end if
        		set targetIndex to my targetRowIndex(wi, p, sectionIndex, levels)
        		my selectRow(wi, p, targetIndex)
        		set selectionChanged to true
        		set shownTitle to ""
        		set targetSelected to false
        		repeat 30 times
        			delay 0.1
        			set shownTitle to my viewerTitle()
        			if my titleShowsTarget(shownTitle) and my menuItemEnabled("\#(editSmartMailboxMenuItem)") then
        				set targetSelected to true
        				exit repeat
        			end if
        		end repeat
        		if not targetSelected then error "UI_MISMATCH: after selecting the smart mailbox, the viewer title did not show it or \#(editSmartMailboxMenuItem) stayed disabled (title: " & shownTitle & ")"
        	end if

        	set stage to "open the editor"
        	if (my panelPath()) is not missing value then error "UI_MISMATCH: a smart mailbox editor is already open in Mail; it was left as it is and nothing was changed"
        	if not my pressMenuItem("\#(menuItem)") then error "UI_NOT_FOUND: the menu item \#(menuItem)"
        	set menuPressed to true
        	repeat 40 times
        		delay 0.1
        		set panelCache to my panelPath()
        		if panelCache is not missing value then exit repeat
        	end repeat
        	if panelCache is missing value then error "UI_NOT_FOUND: the smart mailbox editor did not open within 4 seconds of pressing \#(menuItem)"
        	delay 0.8

        	set stage to "recognise the interface language"
        	my detectLanguage()

        	set stage to "set the criterion rows"
        	repeat
        		set shownRows to my criterionRowCount()
        		if shownRows ≤ 1 then exit repeat
        		my changeRowCount(shownRows, "\#(removeRowButtonIdentifier)", shownRows - 1)
        	end repeat
        	if (my criterionRowCount()) is not 1 then error "UI_MISMATCH: the editor shows " & (my criterionRowCount()) & " criterion rows where one was expected"
        	repeat with n from 1 to ((count of rowSpecs) - 1)
        		my changeRowCount(n, "\#(addRowButtonIdentifier)", n + 1)
        	end repeat
        	repeat with i from 1 to count of rowSpecs
        		set stage to "fill criterion " & i
        		my fillRow(i, item i of rowSpecs)
        	end repeat

        	set stage to "set the name and the options"
        	my setName()
        	my setMatch()
        	my setCheckbox(sentItem, wantSent, "the include-sent checkbox")
        	my setCheckbox(trashItem, wantTrash, "the include-trash checkbox")

        	set stage to "read everything back"
        	my checkName()
        	my checkMatch()
        	my checkCheckbox(sentItem, wantSent, "the include-sent checkbox")
        	my checkCheckbox(trashItem, wantTrash, "the include-trash checkbox")
        	if (my criterionRowCount()) is not (count of rowSpecs) then error "UI_MISMATCH: the editor shows " & (my criterionRowCount()) & " criterion rows where " & (count of rowSpecs) & " were set"
        	repeat with i from 1 to count of rowSpecs
        		my verifyRow(i, item i of rowSpecs)
        	end repeat
        	if not (my defaultEnabled(my currentPanel())) then error "UI_MISMATCH: the editor's default button is disabled"

        	set stage to "confirm"
        	\#(confirmMarker)
        	my pressDefault(my currentPanel())
        	repeat 50 times
        		delay 0.1
        		if (my panelPath()) is missing value then
        			set confirmed to true
        			exit repeat
        		end if
        	end repeat
        	if not confirmed then error "UI_MISMATCH: the editor stayed open after its default button was pressed"
        on error errorMessage number errorNumber
        	set statusCode to "error"
        	set statusMessage to errorMessage as text
        	set statusNumber to errorNumber
        end try
        \#(mainEndMarker)

        -- Cancel: an editor this script opened and did not confirm is never left open.
        if menuPressed and not confirmed then
        	repeat 3 times
        		try
        			set leftover to my panelPath()
        			if leftover is missing value then exit repeat
        			my pressCancel(leftover)
        		on error
        			-- An open menu can block the button: dismiss it and try again.
        			my dismissMenu()
        		end try
        		delay 0.4
        	end repeat
        	try
        		set panelLeftOpen to ((my panelPath()) is not missing value)
        	on error
        		set panelLeftOpen to true
        	end try
        end if
        -- Restore 1: collapse the section expanded here (collapsing deselects, so it comes
        -- after the edit). Indices are found again: selecting retitled the window.
        if expandedByUs then
        	try
        		set wi to my viewerIndex()
        		set p to my sidebarPath(wi)
        		if p is missing value then error "UI_NOT_FOUND: the sidebar outline"
        		my setRowDisclosing(wi, p, my sectionRowIndex(wi, p, my allRowLevels(wi, p)), false)
        		delay 0.2
        	on error
        		set uiRestored to false
        	end try
        end if
        -- Restore 2: the sidebar row that was selected, when the row at that position still
        -- carries the same label. A viewer opened here had no selection to restore.
        if selectionChanged and not openedViewer then
        	set selectionRestored to false
        	if recordedRow is not 0 then
        		try
        			set wi to my viewerIndex()
        			set p to my sidebarPath(wi)
        			considering case
        				if (my rowLabel(wi, p, recordedRow)) is recordedLabel then
        					my selectRow(wi, p, recordedRow)
        					set selectionRestored to true
        				end if
        			end considering
        		end try
        	end if
        end if
        -- Restore 3: close the viewer opened here (the only viewer, since none existed).
        -- The click is confirmed by the viewer going away: Mail ignores it while the editor
        -- sheet is still sliding shut (live: the click returned and the window stayed).
        if openedViewer then
        	set viewerClosed to false
        	repeat 4 times
        		try
        			set wi to my viewerIndex()
        			if wi is 0 then
        				set viewerClosed to true
        				exit repeat
        			end if
        			my closeWindow(wi)
        		end try
        		repeat 10 times
        			delay 0.1
        			try
        				if (my viewerIndex()) is 0 then
        					set viewerClosed to true
        					exit repeat
        				end if
        			end try
        		end repeat
        		if viewerClosed then exit repeat
        	end repeat
        	if not viewerClosed then set uiRestored to false
        end if

        set payload to current application's NSMutableDictionary's dictionary()
        payload's setObject:1 forKey:"version"
        payload's setObject:statusCode forKey:"status"
        payload's setObject:statusMessage forKey:"message"
        payload's setObject:statusNumber forKey:"error_number"
        payload's setObject:stage forKey:"stage"
        payload's setObject:confirmed forKey:"confirmed"
        payload's setObject:panelLeftOpen forKey:"panel_left_open"
        payload's setObject:selectionRestored forKey:"selection_restored"
        payload's setObject:uiRestored forKey:"ui_restored"
        payload's setObject:panelRetries forKey:"panel_retries"
        set jsonData to current application's NSJSONSerialization's dataWithJSONObject:payload options:0 |error|:(missing value)
        if jsonData is missing value then error "the smart mailbox editor result could not be serialized"
        return (current application's NSString's alloc()'s initWithData:jsonData encoding:(current application's NSUTF8StringEncoding)) as string
        """#
    }

    /// Marks the one place the default button is pressed; tests check that every setting
    /// and every read-back sits before it.
    static let confirmMarker = "-- confirm: every control was set and read back"
}
