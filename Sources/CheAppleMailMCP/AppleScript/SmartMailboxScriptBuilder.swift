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
/// - `messagesScript`: Mail evaluation for `list_smart_mailbox_messages` (task 2.3).
/// - (task 3.3 adds the editor scripts for create / update here.)
enum SmartMailboxScriptBuilder {

    // MARK: - Shared identifiers (task 1.1 calibration, macOS 27 / Mail V10)

    static let viewerWindowIdentifierPrefix = "Mail.messageViewer.window"
    static let newViewerWindowMenuItem = "Mail.menuBar.fileMenu.newViewerWindow"
    static let sidebarOutlineIdentifier = "MailboxesOutlineView"
    static let editSmartMailboxMenuItem = "Mail.menuBar.mailboxMenu.editSmartMailbox"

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
        """
        -- The row number of the one level-0 row titled with a smart mailbox section title.
        on sectionRowIndex(wi, p)
        	set found to {}
        	set unreadable to 0
        	set lastProblem to ""
        	set total to my rowCount(wi, p)
        	repeat with r from 1 to total
        		try
        			if my rowLevel(wi, p, r) is 0 then
        				set rowTitleText to my rowTitle(wi, p, r)
        				considering case
        					if sectionTitles contains rowTitleText then set end of found to r
        				end considering
        			end if
        		on error problem
        			set unreadable to unreadable + 1
        			set lastProblem to problem
        		end try
        	end repeat
        	if (count of found) is 1 then return item 1 of found
        	if unreadable > 0 then error "UI_NOT_FOUND: the Smart Mailboxes section of the sidebar (" & (count of found) & " matching rows; " & unreadable & " of " & total & " rows could not be read: " & lastProblem & ")"
        	error "UI_NOT_FOUND: the Smart Mailboxes section of the sidebar (" & (count of found) & " matching rows of " & total & ")"
        end sectionRowIndex
        """,
    ].joined(separator: "\n\n")

    // MARK: - Mail evaluation (list_smart_mailbox_messages)

    /// One osascript that selects the smart mailbox `targetName` in a viewer window, reads
    /// what Mail shows, and puts the window back. In order:
    ///
    /// 1. Bring Mail to the front and poll `frontmost` for 2 s; otherwise `MAIL_NOT_FRONTMOST`
    ///    before any menu is pressed.
    /// 2. Find a viewer window by AXIdentifier; with none, press `newViewerWindow` and wait
    ///    3 s (`openedViewer`). With one, raise it and record `selected mailboxes`. Then find
    ///    the viewer's index again (both steps can reorder windows).
    /// 3. In the sidebar outline, find the one level-0 row titled with one of `sectionTitles`
    ///    and expand it if collapsed (`expandedByUs`).
    /// 4. Under it, find the one level-1 row named `targetName` (`text field 1`), select it,
    ///    and poll 3 s until the viewer title starts with the name and the
    ///    `editSmartMailbox` menu item is enabled (it is only while a smart mailbox is selected).
    /// 5. Read the title and `count of visible messages` until two reads agree (at most 10
    ///    reads 0.3 s apart), then up to `limit + 1` visible messages.
    /// 6. Restore, after the main `try` so it also runs on error: reselect the recorded
    ///    mailboxes, collapse the section if expanded here, close the window if opened here.
    /// 7. Return JSON (NSJSONSerialization): `status` ("ok" or "error"), `message`,
    ///    `error_number`, `title`, `visible_count`, `messages` (each `id`, `subject`,
    ///    `sender`, `date_received` as Unix seconds or null, `mailbox`, `account`),
    ///    `selection_restored`, `ui_restored`.
    ///
    /// Expected failures are `error "<CODE>: …"` inside the main `try`; the handler records
    /// them, so they come back as JSON with the restore flags rather than as a script error.
    /// The title/count cross-check, `truncated` and date formatting happen in Swift.
    static func messagesScript(targetName: String, sectionTitles: [String], limit: Int) -> String {
        let titles = sectionTitles.map { "\"\(appleScriptEscape($0))\"" }.joined(separator: ", ")
        return """
        use framework "Foundation"
        use scripting additions

        property targetName : "\(appleScriptEscape(targetName))"
        property sectionTitles : {\(titles)}
        property fetchLimit : \(max(limit, 0) + 1)

        \(locatorHandlers)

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

        -- Mail enables "Edit Smart Mailbox" only while a smart mailbox is selected.
        on editItemEnabled()
        	return my menuItemEnabled("\(editSmartMailboxMenuItem)")
        end editItemEnabled

        on titleShowsTarget(theTitle)
        	considering case
        		return (theTitle is targetName) or (theTitle starts with (targetName & " "))
        	end considering
        end titleShowsTarget

        -- The row number of the one level-1 row under the section whose name is the target.
        on targetRowIndex(wi, p, sectionIndex)
        	set found to {}
        	set unreadable to 0
        	set lastProblem to ""
        	set total to my rowCount(wi, p)
        	repeat with r from (sectionIndex + 1) to total
        		set theLevel to my rowLevel(wi, p, r)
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

        set statusCode to "ok"
        set statusMessage to ""
        set statusNumber to 0
        set openedViewer to false
        set expandedByUs to false
        set recordedSelection to missing value
        set selectionChanged to false
        set selectionRestored to true
        set uiRestored to true
        set windowTitle to ""
        set visibleCount to -1
        set messageRows to current application's NSMutableArray's array()

        try
        	\(mainTryMarker)
        	tell application "System Events"
        		if not (exists process "Mail") then error "UI_NOT_FOUND: Mail is not running"
        		set frontmost of process "Mail" to true
        	end tell
        	set isFront to false
        	repeat 20 times
        		tell application "System Events" to set isFront to frontmost of process "Mail"
        		if isFront then exit repeat
        		delay 0.1
        	end repeat
        	if not isFront then error "MAIL_NOT_FRONTMOST: Mail did not come to the front within 2 seconds; no menu item was pressed"

        	set wi to my viewerIndex()
        	if wi is 0 then
        		if not my pressMenuItem("\(newViewerWindowMenuItem)") then error "UI_NOT_FOUND: the menu item \(newViewerWindowMenuItem)"
        		set openedViewer to true
        		repeat 30 times
        			delay 0.1
        			set wi to my viewerIndex()
        			if wi is not 0 then exit repeat
        		end repeat
        		if wi is 0 then error "UI_NOT_FOUND: no viewer appeared within 3 seconds of pressing \(newViewerWindowMenuItem)"
        	else
        		my raiseWindow(wi)
        		delay 0.2
        		try
        			tell application "Mail" to set recordedSelection to selected mailboxes of message viewer 1
        		end try
        	end if
        	-- Opening or raising a viewer can reorder windows: find its index again.
        	set wi to my viewerIndex()
        	if wi is 0 then error "UI_NOT_FOUND: the viewer is no longer open"

        	set p to my sidebarPath(wi)
        	if p is missing value then error "UI_NOT_FOUND: the sidebar outline \(sidebarOutlineIdentifier)"
        	set sectionIndex to my sectionRowIndex(wi, p)
        	if not my rowDisclosing(wi, p, sectionIndex) then
        		my setRowDisclosing(wi, p, sectionIndex, true)
        		set expandedByUs to true
        		delay 0.3
        	end if

        	set targetIndex to my targetRowIndex(wi, p, sectionIndex)
        	my selectRow(wi, p, targetIndex)
        	set selectionChanged to true
        	set confirmed to false
        	repeat 30 times
        		delay 0.1
        		set windowTitle to my viewerTitle()
        		if my titleShowsTarget(windowTitle) and my editItemEnabled() then
        			set confirmed to true
        			exit repeat
        		end if
        	end repeat
        	if not confirmed then error "UI_MISMATCH: after selecting the smart mailbox, the viewer title did not show it or \(editSmartMailboxMenuItem) stayed disabled (title: " & windowTitle & ")"

        	set lastCount to -2
        	set lastTitle to ""
        	repeat 10 times
        		tell application "Mail" to set currentCount to count of (visible messages of message viewer 1)
        		set currentTitle to my viewerTitle()
        		if currentCount = lastCount and currentTitle = lastTitle then exit repeat
        		set lastCount to currentCount
        		set lastTitle to currentTitle
        		delay 0.3
        	end repeat
        	set windowTitle to currentTitle
        	if not my titleShowsTarget(windowTitle) then error "UI_MISMATCH: the viewer stopped showing the smart mailbox while it was read (title: " & windowTitle & ")"

        	tell application "Mail"
        		set theMessages to visible messages of message viewer 1
        		set visibleCount to count of theMessages
        		set takeCount to visibleCount
        		if takeCount > fetchLimit then set takeCount to fetchLimit
        		repeat with i from 1 to takeCount
        			set theMessage to item i of theMessages
        			set rowValue to current application's NSMutableDictionary's dictionary()
        			rowValue's setObject:((id of theMessage) as text) forKey:"id"
        			set subjectText to ""
        			try
        				set rawSubject to subject of theMessage
        				if rawSubject is not missing value then set subjectText to rawSubject as text
        			end try
        			rowValue's setObject:subjectText forKey:"subject"
        			set senderText to ""
        			try
        				set rawSender to sender of theMessage
        				if rawSender is not missing value then set senderText to rawSender as text
        			end try
        			rowValue's setObject:senderText forKey:"sender"
        			set receivedSeconds to missing value
        			try
        				set receivedSeconds to ((current application's NSDate's dateWithTimeInterval:0 sinceDate:(date received of theMessage))'s timeIntervalSince1970()) as real
        			end try
        			if receivedSeconds is missing value then
        				rowValue's setObject:(current application's NSNull's |null|()) forKey:"date_received"
        			else
        				rowValue's setObject:receivedSeconds forKey:"date_received"
        			end if
        			set mailboxText to ""
        			set accountText to ""
        			try
        				set theMailbox to mailbox of theMessage
        				set mailboxText to (name of theMailbox) as text
        				set accountText to (name of account of theMailbox) as text
        			end try
        			rowValue's setObject:mailboxText forKey:"mailbox"
        			rowValue's setObject:accountText forKey:"account"
        			messageRows's addObject:rowValue
        		end repeat
        	end tell
        on error errorMessage number errorNumber
        	set statusCode to "error"
        	set statusMessage to errorMessage as text
        	set statusNumber to errorNumber
        end try
        \(mainEndMarker)

        -- Restore 1: the viewer's recorded selection. Only a viewer that existed before
        -- had one; a window opened here is closed below instead.
        if selectionChanged and not openedViewer then
        	if recordedSelection is missing value then
        		set selectionRestored to false
        	else if (count of recordedSelection) is 0 then
        		set selectionRestored to false
        	else
        		try
        			tell application "Mail" to set selected mailboxes of message viewer 1 to recordedSelection
        		on error
        			set selectionRestored to false
        		end try
        	end if
        end if
        -- Restore 2: collapse the section, after reading (collapsing deselects). Indices are
        -- found again: the selection changes have retitled the window.
        if expandedByUs then
        	try
        		set wi to my viewerIndex()
        		set p to my sidebarPath(wi)
        		if p is missing value then error "UI_NOT_FOUND: the sidebar outline"
        		my setRowDisclosing(wi, p, my sectionRowIndex(wi, p), false)
        	on error
        		set uiRestored to false
        	end try
        end if
        -- Restore 3: close the viewer opened here (the only viewer, since none existed).
        if openedViewer then
        	try
        		set wi to my viewerIndex()
        		if wi is 0 then error "UI_NOT_FOUND: the opened viewer is gone"
        		my closeWindow(wi)
        	on error
        		set uiRestored to false
        	end try
        end if

        set payload to current application's NSMutableDictionary's dictionary()
        payload's setObject:1 forKey:"version"
        payload's setObject:statusCode forKey:"status"
        payload's setObject:statusMessage forKey:"message"
        payload's setObject:statusNumber forKey:"error_number"
        payload's setObject:windowTitle forKey:"title"
        payload's setObject:visibleCount forKey:"visible_count"
        payload's setObject:messageRows forKey:"messages"
        payload's setObject:selectionRestored forKey:"selection_restored"
        payload's setObject:uiRestored forKey:"ui_restored"
        set jsonData to current application's NSJSONSerialization's dataWithJSONObject:payload options:0 |error|:(missing value)
        if jsonData is missing value then error "smart mailbox evaluation output could not be serialized"
        return (current application's NSString's alloc()'s initWithData:jsonData encoding:(current application's NSUTF8StringEncoding)) as string
        """
    }
}
