import Foundation

/// add-smart-mailboxes (#763): GUI scripts for smart mailboxes.
///
/// Mail's AppleScript dictionary has no smart mailboxes, so everything here drives Mail's
/// window through System Events. Every element is located by its AXIdentifier (or by
/// `window 1` right after raising a window found by identifier), never by a title: window
/// titles change when the sidebar selection changes (observed in the task 1.1 calibration).
///
/// Sections of this file:
/// - Shared identifiers.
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

    /// System Events handlers that find things by AXIdentifier. Indexed loops, each fetch in
    /// its own `try`: a for-in item fetch can throw -2700 while the AX tree settles (#295).
    static let locatorHandlers = """
    on findMenuItemById(theId)
    	tell application "System Events"
    		tell process "Mail"
    			set barCount to 0
    			try
    				set barCount to count of menu bar items of menu bar 1
    			end try
    			repeat with b from 1 to barCount
    				try
    					set theMenu to menu 1 of menu bar item b of menu bar 1
    					set itemCount to count of menu items of theMenu
    					repeat with i from 1 to itemCount
    						try
    							set candidate to menu item i of theMenu
    							if (value of attribute "AXIdentifier" of candidate) is theId then return candidate
    						end try
    					end repeat
    				end try
    			end repeat
    		end tell
    	end tell
    	return missing value
    end findMenuItemById

    on findViewerWindow()
    	tell application "System Events"
    		tell process "Mail"
    			set windowCount to 0
    			try
    				set windowCount to count of windows
    			end try
    			repeat with i from 1 to windowCount
    				try
    					set candidate to window i
    					if (value of attribute "AXIdentifier" of candidate) starts with "\(viewerWindowIdentifierPrefix)" then return candidate
    				end try
    			end repeat
    		end tell
    	end tell
    	return missing value
    end findViewerWindow

    on outlineIn(theGroup)
    	tell application "System Events"
    		set areaCount to 0
    		try
    			set areaCount to count of scroll areas of theGroup
    		end try
    		repeat with s from 1 to areaCount
    			try
    				set theArea to scroll area s of theGroup
    				set outlineCount to count of outlines of theArea
    				repeat with o from 1 to outlineCount
    					set theOutline to outline o of theArea
    					if (value of attribute "AXIdentifier" of theOutline) is "\(sidebarOutlineIdentifier)" then return theOutline
    				end repeat
    			end try
    		end repeat
    	end tell
    	return missing value
    end outlineIn

    -- Observed: outline 1 of scroll area 1 of splitter group 1 of the viewer. Searched by
    -- identifier over two levels of splitter groups in case the layout nests one more.
    on findSidebarOutline(theWindow)
    	if theWindow is missing value then return missing value
    	tell application "System Events"
    		set groupCount to 0
    		try
    			set groupCount to count of splitter groups of theWindow
    		end try
    		repeat with g from 1 to groupCount
    			try
    				set theGroup to splitter group g of theWindow
    				set found to my outlineIn(theGroup)
    				if found is not missing value then return found
    				set innerCount to count of splitter groups of theGroup
    				repeat with h from 1 to innerCount
    					set found to my outlineIn(splitter group h of theGroup)
    					if found is not missing value then return found
    				end repeat
    			end try
    		end repeat
    	end tell
    	return missing value
    end findSidebarOutline

    on rowLevel(theRow)
    	tell application "System Events" to return (value of attribute "AXDisclosureLevel" of theRow) as integer
    end rowLevel

    -- The index of the one level-0 row whose title is a smart mailbox section title.
    on sectionRowIndex(theOutline)
    	set found to {}
    	tell application "System Events"
    		set rowCount to count of rows of theOutline
    		repeat with r from 1 to rowCount
    			try
    				set theRow to row r of theOutline
    				if my rowLevel(theRow) is 0 then
    					set rowTitle to (value of static text 1 of UI element 1 of theRow) as text
    					considering case
    						if sectionTitles contains rowTitle then set end of found to r
    					end considering
    				end if
    			end try
    		end repeat
    	end tell
    	if (count of found) is not 1 then error "UI_NOT_FOUND: the Smart Mailboxes section of the sidebar (" & (count of found) & " matching rows)"
    	return item 1 of found
    end sectionRowIndex
    """

    // MARK: - Mail evaluation (list_smart_mailbox_messages)

    /// One osascript that selects the smart mailbox `targetName` in a viewer window, reads
    /// what Mail shows, and puts the window back. In order:
    ///
    /// 1. Bring Mail to the front and poll `frontmost` for 2 s; otherwise `MAIL_NOT_FRONTMOST`
    ///    before any menu is pressed.
    /// 2. Find a viewer window by AXIdentifier; with none, press `newViewerWindow` and wait
    ///    3 s (`openedViewer`). With one, raise it and record `selected mailboxes`.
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
        	set theWindow to my findViewerWindow()
        	if theWindow is missing value then return ""
        	tell application "System Events"
        		set theTitle to name of theWindow
        	end tell
        	if theTitle is missing value then return ""
        	return theTitle as text
        end viewerTitle

        -- Mail enables "Edit Smart Mailbox" only while a smart mailbox is selected.
        on editItemEnabled()
        	set theItem to my findMenuItemById("\(editSmartMailboxMenuItem)")
        	if theItem is missing value then return false
        	tell application "System Events" to return (enabled of theItem) is true
        end editItemEnabled

        on titleShowsTarget(theTitle)
        	considering case
        		return (theTitle is targetName) or (theTitle starts with (targetName & " "))
        	end considering
        end titleShowsTarget

        -- The index of the one level-1 row under the section whose name is the target.
        on targetRowIndex(theOutline, sectionIndex)
        	set found to {}
        	tell application "System Events"
        		set rowCount to count of rows of theOutline
        		repeat with r from (sectionIndex + 1) to rowCount
        			set theRow to row r of theOutline
        			set theLevel to my rowLevel(theRow)
        			if theLevel is 0 then exit repeat
        			if theLevel is 1 then
        				try
        					set rowName to (value of text field 1 of UI element 1 of theRow) as text
        					considering case
        						if rowName is targetName then set end of found to r
        					end considering
        				end try
        			end if
        		end repeat
        	end tell
        	if (count of found) is not 1 then error "UI_NOT_FOUND: the smart mailbox row in the sidebar (" & (count of found) & " rows named the target under the section)"
        	return item 1 of found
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

        	set viewerWindow to my findViewerWindow()
        	if viewerWindow is missing value then
        		set newItem to my findMenuItemById("\(newViewerWindowMenuItem)")
        		if newItem is missing value then error "UI_NOT_FOUND: the menu item \(newViewerWindowMenuItem)"
        		tell application "System Events" to perform action "AXPress" of newItem
        		set openedViewer to true
        		repeat 30 times
        			delay 0.1
        			set viewerWindow to my findViewerWindow()
        			if viewerWindow is not missing value then exit repeat
        		end repeat
        		if viewerWindow is missing value then error "UI_NOT_FOUND: no viewer appeared within 3 seconds of pressing \(newViewerWindowMenuItem)"
        	else
        		tell application "System Events" to perform action "AXRaise" of viewerWindow
        		delay 0.2
        		try
        			tell application "Mail" to set recordedSelection to selected mailboxes of message viewer 1
        		end try
        	end if

        	set theOutline to my findSidebarOutline(my findViewerWindow())
        	if theOutline is missing value then error "UI_NOT_FOUND: the sidebar outline \(sidebarOutlineIdentifier)"
        	set sectionIndex to my sectionRowIndex(theOutline)
        	tell application "System Events"
        		set sectionRow to row sectionIndex of theOutline
        		if (value of attribute "AXDisclosing" of sectionRow) is false then
        			set value of attribute "AXDisclosing" of sectionRow to true
        			set expandedByUs to true
        			delay 0.3
        		end if
        	end tell

        	set targetIndex to my targetRowIndex(theOutline, sectionIndex)
        	tell application "System Events" to set selected of row targetIndex of theOutline to true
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
        -- Restore 2: collapse the section, after reading (collapsing deselects).
        if expandedByUs then
        	try
        		set restoreOutline to my findSidebarOutline(my findViewerWindow())
        		set restoreIndex to my sectionRowIndex(restoreOutline)
        		tell application "System Events" to set value of attribute "AXDisclosing" of row restoreIndex of restoreOutline to false
        	on error
        		set uiRestored to false
        	end try
        end if
        -- Restore 3: close the viewer opened here.
        if openedViewer then
        	try
        		set openedWindow to my findViewerWindow()
        		if openedWindow is missing value then error "UI_NOT_FOUND: the opened viewer is gone"
        		tell application "System Events" to click (value of attribute "AXCloseButton" of openedWindow)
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
