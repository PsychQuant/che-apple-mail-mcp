# smart-mailboxes Specification

## Purpose

Lets callers list Mail's smart mailboxes, list the messages a smart mailbox contains, and create or modify a smart mailbox without quitting Mail. Smart mailboxes exist only in Mail's own plist store and window, so this capability reads that store directly and writes through Mail's editor window with every selection verified.

## Requirements

### Requirement: List smart mailboxes from Mail's plist store

The `list_smart_mailboxes` tool SHALL read `SyncedSmartMailboxes.plist` in the active `~/Library/Mail/V*/MailData` directory, merged by MailboxID with `SmartMailboxesLocalProperties.plist`, and SHALL return one entry per smart mailbox with `id`, `name`, `match` (`"all"` or `"any"`), `include_sent`, `include_trash`, `criteria`, `editable`, `unread_count` (Mail's `MailboxUnreadCount` from the local properties file, or null when absent), and `in_folder`. Smart mailboxes inside smart mailbox folders (`MailboxChildren`) SHALL be listed with `in_folder: true`, every other with `in_folder: false`; the folders themselves, which carry no criteria, SHALL NOT. Each criterion whose plist `Header` is in the criterion mapping table SHALL be returned with `editable: true` and the keys the write tools take for its field, so that a listed criterion can be passed back unchanged: `field`, `qualifier` and `value` for a text or date field, `field` and `value` for `flagged` and `read_status`, and `field` alone for `has_attachment`. A key the field does not take SHALL be omitted, not returned as null. The write tools SHALL accept `editable: true` on a criterion, which is how the listing returns one it can map, and SHALL refuse any other value of that key with `INVALID_DEFINITION`. Each criterion whose `Header` is not in the table SHALL be returned with `field: null`, the raw `header`, `qualifier_raw` and `expression_raw`, and `editable: false`. A smart mailbox's `editable` SHALL be true only when every one of its criteria is editable. The tool SHALL NOT use AppleScript to read smart mailboxes.

#### Scenario: Mixed supported and unsupported criteria

- **WHEN** the plist holds a smart mailbox whose criteria are one `from` criterion and one criterion with a `Header` outside the mapping table
- **THEN** the entry lists the `from` criterion with `editable: true`, lists the other criterion with `field: null` and its raw header, and the entry's `editable` is false

#### Scenario: Smart mailbox inside a folder

- **WHEN** the plist holds a folder entry without criteria whose `MailboxChildren` contains one smart mailbox
- **THEN** the result lists the child smart mailbox and does not list the folder

#### Scenario: Store unreadable

- **WHEN** the plist cannot be read because Full Disk Access is not granted or the file does not exist
- **THEN** the tool fails with `SMART_MAILBOX_STORE_UNREADABLE` and does not fall back to AppleScript

##### Example: listed criterion passed back

| criterion as listed | given to a write tool | Result |
| ------------------- | --------------------- | ------ |
| a text, a date, a `flagged`, a `read_status` and a `has_attachment` criterion, each with `editable: true` | unchanged | accepted; the definition holds the same five criteria |
| a text criterion | with `editable: false` | `INVALID_DEFINITION` naming `editable` |

##### Example: listed entry

| plist entry | listed |
| ----------- | ------ |
| at the top level, only mapped criteria, unread count 4 in the local properties | `editable: true`, `in_folder: false`, `unread_count: 4` |
| in a folder, a `from` criterion and a criterion with `Header` `Priority`, no unread count in the local properties | `editable: false`, `in_folder: true`, `unread_count: null`, the `Priority` criterion raw with `field: null` |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Closed list of editable criterion fields

The editable criterion fields SHALL be exactly these nine: `from`, `any_recipient`, `subject`, `entire_message`, `date_received`, `date_last_viewed`, `flagged`, `read_status`, `has_attachment`. No other field SHALL be accepted by `create_smart_mailbox` or `update_smart_mailbox`, and no field SHALL be added to this list by similarity. Text fields (`from`, `any_recipient`, `subject`, `entire_message`) SHALL accept the qualifiers `contains`, `does_not_contain`, `begins_with`, `ends_with`, `is_equal_to` and a non-empty string value. Date fields (`date_received`, `date_last_viewed`) SHALL accept only the qualifier `in_last` with a value `{amount, unit}` where `amount` is an integer from 1 to 9999 and `unit` is `days` or `weeks`. `flagged` SHALL take a boolean value and no qualifier, `read_status` SHALL take `"read"` or `"unread"` and no qualifier, and `has_attachment` SHALL take neither. Each field's mapping to the plist `Header`, `Qualifier` and `Expression` SHALL be recorded in one table, and each row SHALL cite the observation it rests on.

#### Scenario: Unsupported field refused

- **WHEN** `create_smart_mailbox` is called with a criterion whose `field` is `account`
- **THEN** the call fails with `UNSUPPORTED_CRITERION` naming the field, and no Mail window is opened

##### Example: field and qualifier validation

| field | qualifier | value | Result |
| ----- | --------- | ----- | ------ |
| `from` | `contains` | `"example.test"` | accepted |
| `subject` | `ends_with` | `"report"` | accepted |
| `from` | `is_greater_than` | `"x"` | `UNSUPPORTED_CRITERION` |
| `subject` | `contains` | `""` | `INVALID_DEFINITION` |
| `account` | `is_equal_to` | `"iCloud"` | `UNSUPPORTED_CRITERION` |
| `date_received` | `in_last` | `{amount: 7, unit: "days"}` | accepted |
| `date_received` | `in_last` | `{amount: 3, unit: "months"}` | `UNSUPPORTED_CRITERION` |
| `date_last_viewed` | `not_in_last` | `{amount: 2, unit: "weeks"}` | `UNSUPPORTED_CRITERION` |
| `date_received` | `in_last` | `{amount: 0, unit: "days"}` | `INVALID_DEFINITION` |
| `flagged` | (none) | `true` | accepted |
| `read_status` | (none) | `"seen"` | `INVALID_DEFINITION` |
| `has_attachment` | (none) | (none) | accepted |


<!-- @trace
source: add-smart-mailboxes
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Map criteria to the plist representation

The server SHALL convert between the criterion model and the plist using exactly these rules, observed on macOS 27 with Mail V10: `from`, `any_recipient`, `subject`, `entire_message` map to `Header` values `from`, `AnyRecipient`, `subject`, `Body`; text `contains` has no `Qualifier` key and the other text qualifiers map to `DoesNotContain`, `BeginsWith`, `EndsWith`, `IsEqualTo`; `in_last` maps to `Qualifier` `IsLessThan` with `Expression` set to the amount as a string, `DateIsRelative` true and `DateUnitType` 1 for days or 2 for weeks; `flagged` and `read_status` map to `Header` `Flag` with `Expression` `MessageIsFlagged` or `MessageIsRead` and `Qualifier` `IsEqualTo` for true or `"read"` and `IsNotEqualTo` for false or `"unread"`; `has_attachment` maps to `Header` `ContainsAttachments`. User criteria SHALL sit in one `Compound` named `user criteria` whose `AllCriteriaMustBeSatisfied` is true for `match: "all"` and false for `match: "any"`; the outer level SHALL hold `NotInJunkMailbox`, plus `NotInTrashMailbox` when `include_trash` is false and `NotInASpecialMailbox` with `SpecialMailboxType` 3 when `include_sent` is false. Any plist shape outside these rules SHALL be listed as not editable.

#### Scenario: Calibrated mailbox read back

- **WHEN** the plist holds the outer criteria `NotInJunkMailbox` and `NotInTrashMailbox` and a `user criteria` compound with `AllCriteriaMustBeSatisfied` false containing `Header` `subject`, `Qualifier` `BeginsWith`, `Expression` `calib-subj`
- **THEN** the listed definition is `match: "any"`, `include_trash: false`, `include_sent: true`, and one criterion `{field: "subject", qualifier: "begins_with", value: "calib-subj"}`

#### Scenario: Not-in-last date stays read-only

- **WHEN** a criterion has `Header` `DateLastViewed`, `Qualifier` `IsGreaterThan`, `DateIsRelative` true
- **THEN** it is listed with `field: null`, its raw values, and `editable: false`

##### Example: calibrated mailbox

| plist criterion | listed |
| --------------- | ------ |
| `Header` `subject`, `Qualifier` `BeginsWith`, `Expression` `calib-subj` | `subject begins_with "calib-subj"` |
| outer level without `NotInASpecialMailbox` | `include_sent: true` |
| outer level with `NotInTrashMailbox` | `include_trash: false` |


<!-- @trace
source: add-smart-mailboxes
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Validate a smart mailbox definition before any GUI action

`create_smart_mailbox` and `update_smart_mailbox` SHALL validate the whole definition before activating Mail. The name SHALL be non-empty after trimming, `criteria` SHALL contain 1 to 20 entries, and `match` SHALL be `"all"` or `"any"`. The name and every text value SHALL NOT contain a control character (Unicode general category Cc, which includes newline and tab), because the editor's text fields cannot hold one. A text value SHALL NOT be blank, that is empty or whitespace only: what Mail's editor does with such a value was not observed. `include_sent` and `include_trash` SHALL default to false when omitted. A failed validation SHALL return `INVALID_DEFINITION` or `UNSUPPORTED_CRITERION` and SHALL NOT activate Mail.

#### Scenario: Control character in a value

- **WHEN** `create_smart_mailbox` is called with a `subject contains` criterion whose value contains a newline
- **THEN** the call fails with `INVALID_DEFINITION` naming the criterion, and Mail is not activated

#### Scenario: Too many criteria

- **WHEN** `create_smart_mailbox` is called with 21 criteria
- **THEN** the call fails with `INVALID_DEFINITION` and Mail is not activated

##### Example: refused definitions

| argument | Result |
| -------- | ------ |
| name of spaces only | `INVALID_DEFINITION`, the editor is not filled |
| 21 criteria | `INVALID_DEFINITION`, the editor is not filled |
| `subject contains` with a newline in the value | `INVALID_DEFINITION`, the editor is not filled |

##### Example: criterion text of spaces

| text value | on input | when stored in the plist |
| ---------- | -------- | ------------------------ |
| empty | `INVALID_DEFINITION` | not an editable criterion |
| one space | `INVALID_DEFINITION` | not an editable criterion |
| an ideographic space and a space | `INVALID_DEFINITION` | not an editable criterion |
| `x` with a space on each side | accepted | editable, spaces kept |


<!-- @trace
source: idd-763-fix2
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Resolve criterion names from Mail's own localization table

When filling the smart mailbox editor, the server SHALL select criterion fields and qualifiers by their displayed names, and SHALL take those names at run time from `SmartMailboxCriterionView.loctable` inside the installed Mail.app bundle, keyed by the table keys recorded in the criterion mapping table. The server SHALL determine Mail's interface language by reading the names the open field menu lists and choosing a language whose `From`, `Any recipient`, `Subject` and `Entire message` names all appear in that list. Languages that give identical strings for every item this capability uses (for example `en` and `en_GB`) SHALL count as one. Each menu selection SHALL match exactly one entry of the menu against the item's names in that language; an item can have several loctable keys, and any of their strings is accepted. When the tables cannot be read, a key is missing, no language qualifies, the qualifying languages differ on an item this capability uses, or a menu matches zero or several entries, the server SHALL press the editor's cancel button and fail with `LOCALIZATION_UNRESOLVED`. The server SHALL NOT select a menu item by position and SHALL NOT use names compiled into the server.

#### Scenario: Interface language identified

- **WHEN** the open field menu lists the Traditional Chinese names, and every language whose four probe names all appear in the menu gives the same strings as `zh_TW` for every item this capability uses
- **THEN** the server selects items by their `zh_TW` names

#### Scenario: No language matches

- **WHEN** the open field menu lists names that match no language in the table
- **THEN** the server presses the cancel button, fails with `LOCALIZATION_UNRESOLVED`, and no smart mailbox is created or changed

##### Example: interface language groups

| languages in the tables | field menu lists | Result |
| ----------------------- | ---------------- | ------ |
| `en`, `en_GB` identical, `fr` different | the English names | one English group |
| `en`, `fr` | names of neither | `LOCALIZATION_UNRESOLVED` |


<!-- @trace
source: add-smart-mailboxes
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Verify the editor contents before confirming

After setting each control in the smart mailbox editor sheet (`AXIdentifier` `Mail.smartMailboxPanel`), the server SHALL read the control back and compare it with the expected value: popup buttons by displayed name, text fields by text, checkboxes by state. When any comparison fails, the server SHALL press the sheet's cancel button, located by its `AXCancelButton` attribute, and fail with `UI_MISMATCH`. The server SHALL press the sheet's default button, located by its `AXDefaultButton` attribute, only after every comparison has passed. When the editor opens with a prefilled criterion, the server SHALL overwrite it rather than keep it. A control that still shows its old value after it was operated MAY be operated again, at most 3 times in all; a control that shows any third value SHALL be a mismatch, and a text field that shows one SHALL NOT be set again. For a text field, a popup button and a checkbox every read made while waiting for the value counts: a third value seen once cancels, even when the control shows the requested value afterwards. The old value is the one the control showed before the server first operated it in this call: a later attempt SHALL NOT take a new reading as the old value, so a value that is neither that one nor the requested one cancels also when it is first seen at the start of the next attempt. For a checkbox the mixed state is such a value, whichever state was requested. The read that ends an attempt counts like the reads before it: when it is the first to show the requested value, the control is set and is not operated again. The default button SHALL be pressed at most once per call.

#### Scenario: Popup reads back a different name

- **WHEN** after selecting the qualifier `contains` the popup reads back a different name
- **THEN** the server presses the cancel button, fails with `UI_MISMATCH`, and the smart mailbox store is unchanged

##### Example: popup lands on another entry

| popup | chosen | reads back | Result |
| ----- | ------ | ---------- | ------ |
| comparison, showing `contains` | `ends_with` | `is_equal_to` | `UI_MISMATCH`, chosen once, cancelled, default button not pressed |
| comparison, showing `contains` | `ends_with` | `is_equal_to` for a moment, then `ends_with` | `UI_MISMATCH` naming `is_equal_to`, chosen once, default button not pressed |
| a checkbox, showing off | on | the mixed state for a moment, then on | `UI_MISMATCH`, cancelled, default button not pressed |

##### Example: third value at the next attempt

Each control ignores what is done to it and keeps its old value while it is waited for; the first read of the next attempt shows another value.

| control | old value | first read of the next attempt | Result |
| ------- | --------- | ------------------------------ | ------ |
| a checkbox | off | the mixed state | `UI_MISMATCH`, pressed once, cancelled, default button not pressed |
| the name field | empty | `third` | `UI_MISMATCH` naming `third`, set once, cancelled |
| a comparison popup | `contains` | another entry than the one chosen | `UI_MISMATCH`, chosen once, cancelled |

##### Example: requested value at the end of an attempt

| control | while it is waited for | the read that ends the attempt | Result |
| ------- | ---------------------- | ------------------------------ | ------ |
| the name field | its old value | the requested name | set once; the smart mailbox is saved under that name |

##### Example: text field shows a third value

| text set | field reads back | Result |
| -------- | ---------------- | ------ |
| the requested name | the name without its last character | `UI_MISMATCH`, the name field set once, cancelled, default button not pressed |
| the requested name | `zzz` for a moment, then the requested name | `UI_MISMATCH` naming `zzz`, the name field set once, default button not pressed |
| a criterion value | the value without its last character | `UI_MISMATCH`, the value field set once, cancelled, default button not pressed |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Create a smart mailbox through Mail's editor

`create_smart_mailbox` SHALL open the editor by pressing the menu item whose `AXIdentifier` is `Mail.menuBar.mailboxMenu.newSmartMailbox`, fill name, match, the two include options and every criterion, verify them, and confirm. Mail SHALL NOT be required to quit. The server SHALL look for the editor panel (`AXIdentifier` `Mail.smartMailboxPanel`) both as a sheet of any Mail window and as a standalone window, because Mail opens it as a window when no viewer window exists. When Accessibility is not granted the call SHALL fail with `ACCESSIBILITY_REQUIRED` before opening the editor. When Mail has an open window that is not a plain viewer window (any window whose `AXIdentifier` does not begin with `Mail.messageViewer.window`, or a viewer window carrying a sheet), `create_smart_mailbox` and `update_smart_mailbox` SHALL fail with `MAIL_BUSY` before pressing any menu item. This check SHALL be made at the start and again as the last read before each press that opens a window or the editor, because a window can open in between. The order at such a press is fixed: the menu item is found and seen enabled first, because finding it and waiting for its state can take seconds; Mail's windows are then read; the item is then pressed, with nothing read between that read and the press. A menu item SHALL be pressed only when Mail said it is enabled; a state that cannot be read is not enabled. A `MAIL_BUSY` raised after the call already opened a viewer or changed the sidebar SHALL NOT say that nothing was opened or changed: it says that the editor was not opened and no smart mailbox was changed. The server SHALL operate the editor through the Accessibility API and SHALL NOT activate Mail, send any keyboard event, move the pointer or use the clipboard; a popup menu it opened and cannot pick from SHALL be closed with the menu's own cancel action. When Mail is not running, does not answer, or the menu item or panel cannot be found the call SHALL fail with `UI_NOT_FOUND`. On every failure after the menu item was pressed, including when its own time limit runs out, the server SHALL search both places for an open panel and press its cancel button.

#### Scenario: Panel opens as a standalone window

- **WHEN** Mail has no viewer window and the new-smart-mailbox menu item is pressed
- **THEN** the server finds the panel as a standalone window and fills it the same way as a sheet

#### Scenario: Another Mail window is open

- **WHEN** Mail has a window in which a message is being written
- **THEN** the call fails with `MAIL_BUSY`, no menu item is pressed, and that window is untouched

#### Scenario: Another application is in front

- **WHEN** `create_smart_mailbox` is called while another application is frontmost
- **THEN** the smart mailbox is created and that application stays frontmost

#### Scenario: Create with three criteria

- **WHEN** `create_smart_mailbox` is called with name `測試-763-a`, match `all` and three supported criteria while Accessibility is granted
- **THEN** a smart mailbox with that name appears in the plist with the three criteria, and the result carries its `id` and `verified: true`

##### Example: window that opens while the menu item is looked for

| press | a window in which a message is written opens | Result |
| ----- | -------------------------------------------- | ------ |
| the new-smart-mailbox item, for a create | while the menu item's state is read | `MAIL_BUSY` naming 1 open window; nothing pressed |
| the new-viewer item, for an update with no viewer | while the menu item's state is read | `MAIL_BUSY` naming 1 open window; nothing pressed |
| the edit item, for an update with no viewer | after the server opened its viewer | `MAIL_BUSY`; the editor is not opened; the message says so and does not say that nothing was opened |

##### Example: create outcomes

| Mail's interface | Result |
| ---------------- | ------ |
| one viewer window | created, default button pressed once |
| the first two popup presses, two menu entry presses and one add press ignored | created with exactly the requested rows |
| a window with identifier `_NS:41` open | `MAIL_BUSY`, nothing pressed |
| a window with identifier `_NS:41` that opens after the first check | `MAIL_BUSY`; the editor is not opened |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Update a smart mailbox by replacing its whole definition

`update_smart_mailbox` SHALL accept the same complete definition as `create_smart_mailbox` together with an `id`. It SHALL look the name up in the plist by `id`, fail with `SMART_MAILBOX_NOT_FOUND` when the id is absent, fail with `SMART_MAILBOX_NOT_EDITABLE` when the target sits inside a smart mailbox folder (the sidebar search covers only the rows directly under the section), fail with `SMART_MAILBOX_NAME_AMBIGUOUS` when the name belongs to more than one smart mailbox, counting those inside smart mailbox folders (the sidebar check goes by name, and a row inside a folder could be the one that is selected), and fail with `SMART_MAILBOX_NOT_EDITABLE` when the current definition holds a criterion that is not editable. Otherwise it SHALL select the smart mailbox in the sidebar, press the menu item whose `AXIdentifier` is `Mail.menuBar.mailboxMenu.editSmartMailbox`, remove criterion rows until one remains, overwrite that row, add the remaining rows, verify, and confirm. It SHALL NOT support adding or removing a single criterion in place.

#### Scenario: Target inside a smart mailbox folder

- **WHEN** `update_smart_mailbox` targets a smart mailbox that `list_smart_mailboxes` shows with `in_folder: true`
- **THEN** the call fails with `SMART_MAILBOX_NOT_EDITABLE` and Mail is not activated

#### Scenario: Target holds an unsupported criterion

- **WHEN** `update_smart_mailbox` targets a smart mailbox whose criteria include one with `editable: false`
- **THEN** the call fails with `SMART_MAILBOX_NOT_EDITABLE` and Mail is not activated

#### Scenario: Duplicate names

- **WHEN** two smart mailboxes outside folders and one inside a folder share the target's name
- **THEN** the call fails with `SMART_MAILBOX_NAME_AMBIGUOUS` naming 3 smart mailboxes, and Mail is not activated

##### Example: rows replaced

| rows before | rows requested | rows saved |
| ----------- | -------------- | ---------- |
| 1 | 3 | the 3 requested, in order |
| 3 | 3 | the 3 requested, in order |
| 5 | 3 | the 3 requested, in order |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Select a smart mailbox in the sidebar and restore the window state

Selecting a smart mailbox for `update_smart_mailbox` SHALL follow these steps in order: open a viewer window with the menu item `Mail.menuBar.fileMenu.newViewerWindow` when no window whose `AXIdentifier` begins with `Mail.messageViewer.window` exists; in the outline `MailboxesOutlineView`, expand the level-0 row whose title equals Mail's localized `SmartMailboxesSectionTitlte` string when it is collapsed; select the level-1 row whose name equals the target name; confirm that this row is the only selected one and that `Mail.menuBar.mailboxMenu.editSmartMailbox` is enabled; and, after the editor opens and before anything in it is changed, confirm that its name field shows the target name, cancelling with `UI_MISMATCH` when it does not. Before selecting, when the viewer window already existed and exactly one sidebar row is selected, the server SHALL record that row's position and label, both taken from one reading of the sidebar and from no further read of the row: the reading on which the target is found or, when the server has to expand the section first, the last reading before it does, because the position is compared again only after the section is collapsed. A selected row that tells no name on that reading leaves the selection unrecorded. After the edit finishes, and not before, the server SHALL collapse the section if it expanded it, reselect the recorded row when the row at that position still carries the recorded label (or, when the recorded row was the target itself, its new name), and close the viewer window if it opened it, confirming that the window is gone. When collapsing or closing fails the result SHALL carry `ui_restored: false`. When the viewer window already existed and the recorded row cannot be reselected (none was recorded, or the label at that position changed) the result SHALL carry `selection_restored: false`. When the row cannot be found the call SHALL fail with `UI_NOT_FOUND` after restoring.

#### Scenario: Editor opens on another smart mailbox

- **WHEN** the editor opened for an update shows a name other than the target's
- **THEN** the server presses the cancel button, fails with `UI_MISMATCH`, and no smart mailbox is changed

#### Scenario: Existing viewer with one selected row

- **WHEN** a viewer window exists with one mailbox selected in the sidebar and the Smart Mailboxes section is expanded
- **THEN** after the edit the server reselects that row and the result carries neither `selection_restored: false` nor `ui_restored: false`

#### Scenario: Collapsed section and no viewer window

- **WHEN** Mail has no viewer window and the Smart Mailboxes section is collapsed
- **THEN** the server opens a viewer window, expands the section, selects the target, performs the operation, then collapses the section and closes the window it opened

##### Example: selection restored

| selected before the update | Mail answers for that row's name | Result |
| -------------------------- | -------------------------------- | ------ |
| another smart mailbox | once per look at the sidebar | the update is saved and that row is selected again; `ui_restored: true` |

##### Example: window state after an update

| before | after |
| ------ | ----- |
| viewer open, section expanded, `Inbox` selected | the same, `Inbox` selected |
| no viewer, section collapsed | section collapsed, no viewer |
| editor opens showing `Other` instead of `Existing` | cancelled with `UI_MISMATCH`, nothing saved |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Read back the plist after every write

After confirming the editor, the server SHALL poll the plist every 0.25 seconds for at most 5 seconds. The 5 seconds are counted from the moment the editor run returns, which is after Mail's window was put back; the time that takes is not part of them. A read that comes back after the 5 seconds SHALL NOT decide the outcome: the result is then `verified: "pending"`. No read SHALL be started after the 5 seconds. For a create it SHALL look for a MailboxID absent before the write whose name matches, in whatever Unicode spelling Mail stored it; a store whose plist file did not exist before the write SHALL count as holding no smart mailboxes, and a file still absent during polling SHALL count as not yet written. For an update it SHALL look at the same MailboxID, and SHALL keep polling while the stored definition still equals the one read before the write and differs from the request, because Mail may write the plist after the editor closes; a request equal to the definition read before the write SHALL be verified at once. When the entry is found the result SHALL carry `verified: true` if the stored definition equals the requested one and `verified: false` with a `diff` otherwise. The name and every text value SHALL be compared by Unicode scalars, as the SQLite evaluation compares text: a stored text that is only canonically equivalent to the requested one (precomposed `é` and `e` with U+0301) can match other messages, so it is a difference. Because the two look alike, the `diff` line for such a text SHALL write the characters that differ as `\u{…}` and say that the texts are two Unicode spellings of the same text. When the time runs out the result SHALL carry `verified: "pending"`, with `id` null for a create and the target's id for an update, and SHALL tell the caller to confirm with `list_smart_mailboxes` whether the smart mailbox was created. A stored definition that is not in the standard shape this capability writes SHALL NOT be verified: its `diff` SHALL carry a line saying so, even when every criterion equals the request. When the default button was pressed but the editor was not seen to close, the server SHALL read the plist back the same way. When the plist then holds the requested definition the result SHALL carry `verified: true`, with `panel_left_open: true` when the editor could not be closed afterwards. When the plist holds an entry that differs from the request the call SHALL fail with the editor's error, naming the smart mailbox id and every difference, telling the caller to check `list_smart_mailboxes`, and still saying what was left in Mail's windows (the editor left open, the selection or the window not restored), because a save that was not seen to complete cannot be told from a change made by something else. When nothing matching appears it SHALL fail with the editor's error and tell the caller to check `list_smart_mailboxes`. The server SHALL NOT delete or revert a smart mailbox in any of these cases.

#### Scenario: Stored definition differs

- **WHEN** after a create the stored entry's second criterion has a different qualifier from the request
- **THEN** the result carries `verified: false` and a `diff` naming that criterion, and the smart mailbox is kept

#### Scenario: Update read before Mail has written

- **WHEN** after an update the first read still shows the definition that was stored before the write, and a later read within 5 seconds shows the requested definition
- **THEN** the result carries `verified: true`, not a `diff` against the old definition

#### Scenario: Editor closes late

- **WHEN** the editor is still open when the wait after its default button ends, and the plist then holds the requested definition
- **THEN** the result carries `verified: true`

#### Scenario: Plist not updated within the limit

- **WHEN** no matching entry appears within 5 seconds of confirming
- **THEN** the result carries `verified: "pending"` and `id: null`

##### Example: text in another Unicode spelling

| requested | stored | Result |
| --------- | ------ | ------ |
| a `subject` value with U+00E9 | the same scalars | no line for it |
| a `subject` value with U+00E9 | the value with `e` and U+0301 in its place | `verified: false`; the line shows `\u{E9}` and `e\u{301}` |
| a new smart mailbox named `Caf` and U+00E9 | a new entry named `Cafe` and U+0301 | `verified: false` with the entry's `id`, not `"pending"`; the line names both spellings |

##### Example: read-back outcomes

| plist after confirming | Result |
| ---------------------- | ------ |
| the requested definition from the third read on | `verified: true` |
| another definition | `verified: false` with one `diff` line per difference |
| nothing new for 5 seconds | `verified: "pending"` after 21 reads |
| the requested criteria in a non-standard shape | not verified; the `diff` has a line about the shape |
| the requested definition, from a first read that takes 6 seconds | `verified: "pending"` |
| the requested definition, from a first read that takes 1 second | `verified: true` |
| nothing new, from a first read that takes 4.9 seconds | `verified: "pending"` after 1 read |

#### Scenario: Unconfirmed save that differs

- **WHEN** the editor stayed open after its default button was pressed, and the plist then holds a new entry with the requested name whose criteria differ from the request
- **THEN** the call fails with `UI_MISMATCH`, the message names that entry's id and the differences, and nothing is deleted or reverted

##### Example: editor left open

| editor after the default button | plist | Result |
| ------------------------------- | ----- | ------ |
| stayed open and could not be closed | the requested definition | `verified: true`, `panel_left_open: true` |

##### Example: unconfirmed save that differs

| editor after the default button | plist | windows afterwards | Result |
| ------------------------------- | ----- | ------------------ | ------ |
| stayed open | a new entry of the requested name with 2 of the 3 criteria | editor still open, selection and window not restored | the error names the entry's id and the difference, says the editor is still open, and carries `selection_restored: false` and `ui_restored: false` in its text |


<!-- @trace
source: idd-805-smart-mailbox-text
updated: 2026-12-27
code:
  - Sources/MailSQLite/SmartMailboxReadback.swift
-->

---
### Requirement: List the messages of a smart mailbox

`list_smart_mailbox_messages` SHALL take an `id` and an optional `limit`, an integer from 1 to 500 with a default of 50 (any other value SHALL be refused as an invalid parameter before anything is read), and SHALL return `messages`, `truncated`, `evaluation`, whose only value is `"sqlite"`, and `exclusion_source` (see the requirement on configured mailbox roles). It SHALL evaluate the smart mailbox as an Envelope Index query and SHALL NOT open, select or change anything in Mail's windows. A smart mailbox is evaluable when it has the standard shape and every criterion is one of `from`, `any_recipient`, `subject`, `date_received`, `date_last_viewed`, `flagged`, `read_status`, `has_attachment` with a qualifier this capability supports. The query SHALL apply the junk exclusion always, the trash exclusion unless `include_trash` is true, and the sent exclusion unless `include_sent` is true. The translation SHALL NOT substitute `contains` for a qualifier it does not recognize. A date criterion "in the last N days" SHALL match a date at or after the start of the local day that lies N minus 1 days before today, a week counting as 7 days; it has no upper bound, so a date after now matches. This range is the server's reading of the criterion; what Mail shows for dates at the edges and in the future was not calibrated, and a difference there is a known limit. A text value SHALL match literally: `%`, `_` and the escape character in it SHALL each be escaped as a Unicode scalar, so that one followed by a combining mark is still escaped. The exclusions go by the mailbox a message is in, so the result can hold messages Mail does not show in that smart mailbox (observed: drafts, and Gmail messages that are sent mail only by their label); the tool description SHALL say so. Every mailbox of an account that the Envelope Index holds and Mail's account list does not SHALL be excluded, because Mail does not show the messages of an account it no longer has; the tool description SHALL say so. Mailboxes of the On My Mac store (URL scheme `local`), which is not an account in Mail's list, SHALL be kept, also when their URL carries the same id as mailboxes of an account Mail no longer lists. Mail's account list SHALL be read only when the Envelope Index holds a mailbox of an account other than the On My Mac store and a needed role of such an account is not configured in `mailbox-roles.json`; when it holds On My Mac mailboxes only, no account's role can apply and Mail SHALL NOT be asked anything. When the list is read, an empty list SHALL NOT be taken as Mail having no accounts: like a list that cannot be read, it is not established and the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

The call SHALL fail, returning no messages, with the first of these that applies, checked in this order:

1. `SMART_MAILBOX_NOT_FOUND` when no smart mailbox has the `id`.
2. `SMART_MAILBOX_NOT_EVALUABLE` when the smart mailbox is not evaluable. The message SHALL name every criterion that cannot be translated, each with its position in `criteria` and the reason, and SHALL say when the shape is not standard, next to the criteria it names when both apply. No Apple Event SHALL be sent in this case.
3. `ENVELOPE_INDEX_UNAVAILABLE` when the Envelope Index cannot be opened, including when the connection the listing opens for itself (see below) cannot be opened. That connection SHALL be opened before the exclusions are resolved and before Mail is asked anything, so that this failure comes before the ones below, and the messages SHALL be read on that same connection, not on another one opened later.
4. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a mailbox that an applicable exclusion needs cannot be established. For each account Mail lists that has a mailbox in the Envelope Index, a needed role is established only when Mail names a mailbox for it and confirms exactly one Envelope Index mailbox as that role. Mail naming no mailbox for the role, and an index with no candidate for the named mailbox, are not established, because the name read cannot tell a missing mailbox from a failed read and the candidate search skips mailboxes it cannot verify. The account list is established only when every record Mail returns for it can be read; a list with a record that cannot be read is not established, and a last record of spaces only is such a record, not the end of the list. A mailbox of the On My Mac store that carries the account's id SHALL NOT be offered as a candidate for one of its roles, nor taken for a path Mail confirmed: Mail's answer for the account says nothing about it.
5. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a mailbox row whose role was established is, when the messages are read, gone, no longer decodable, or holding another URL than the one it was classified with. A row id alone SHALL NOT be taken as the same mailbox: every row used for an exclusion SHALL carry the URL recorded when the roles were established, and the roles SHALL be established on that one read alone: the accounts, the candidates offered to Mail for each role, and the rows a confirmed path stands for all come from it, so that the URL checked again when the messages are read is the URL a role was proved with. A mailbox URL whose stored bytes hold a NUL or are not valid UTF-8 SHALL NOT be read as shortened or repaired text: its row is not classified. The URL read again SHALL be compared with the recorded one as stored, code unit by code unit: another spelling of the same characters is another URL.
6. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a message matching the criteria is in a mailbox whose junk, trash or sent role was not established: a mailbox row whose URL cannot be decoded, a message with no mailbox row, or a message with no mailbox at all. The count SHALL be taken over the criteria alone, without the exclusions, and the message SHALL give the number of such messages. A message in such a mailbox that does not match the criteria SHALL NOT cause this failure.
7. The query's own error, stating that no messages were returned, when a read fails or SQLite refuses to bind a value.

The checks of steps 5 and 6 and the read of the messages SHALL run in one SQLite read transaction, so that they see the same state of the index. That transaction SHALL run on a connection opened for the call: the connection the server's other requests share SHALL NOT carry it, because a second listing would fail on it and other reads would be taken into its snapshot.

A smart mailbox id written to the diagnostics log SHALL have its control characters removed and SHALL be cut at 64 characters; the id comes from the plist and is only known to be a non-empty string.

#### Scenario: Entire-message criterion is refused

- **WHEN** the smart mailbox has the criteria `from contains` and `entire_message contains`, in that order
- **THEN** the call fails with `SMART_MAILBOX_NOT_EVALUABLE`, the message names `criteria[1]` and `entire_message`, and no Apple Event is sent

#### Scenario: Every untranslatable criterion is named

- **WHEN** the smart mailbox has an `entire_message` criterion at position 0 and a criterion with the raw header `FlaggedStatus` at position 2
- **THEN** the message of the `SMART_MAILBOX_NOT_EVALUABLE` failure names both `criteria[0]` and `criteria[2]`

#### Scenario: Exclusion mailboxes cannot be established

- **WHEN** every criterion is translatable and Mail does not confirm the junk mailbox of an account
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` and returns no messages

#### Scenario: Mail names no junk mailbox

- **WHEN** every criterion is translatable and Mail returns no junk mailbox name for an account
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, the message names the account and the junk role, and no messages are returned

#### Scenario: Named junk mailbox with no candidate

- **WHEN** every criterion is translatable, Mail names the junk mailbox of an account `Spam`, and no Envelope Index mailbox of that account has `Spam` as its name
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, the message names the junk role and `Spam`, and no messages are returned

##### Example: evaluation outcome

| Criteria | Exclusion mailboxes established | Outcome |
| -------- | ------------------------------- | ------- |
| `from contains`, `flagged` | yes | messages, `evaluation: "sqlite"` |
| `subject begins_with`, `read_status` | yes | messages, `evaluation: "sqlite"` |
| `from contains`, `entire_message contains` | yes | `SMART_MAILBOX_NOT_EVALUABLE` |
| `from contains`, `entire_message contains` | no | `SMART_MAILBOX_NOT_EVALUABLE` |
| `from contains` | no | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| raw header outside the mapping table | yes | `SMART_MAILBOX_NOT_EVALUABLE` |

#### Scenario: Match in a mailbox that could not be classified

- **WHEN** every criterion is translatable, the exclusion mailboxes are established, and one matching message is in a mailbox row whose URL cannot be decoded
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, the message says 1 matching message is in such a mailbox, and no messages are returned

##### Example: unclassified mailbox

| message | matches the criteria | Outcome |
| ------- | -------------------- | ------- |
| in a mailbox row whose URL cannot be decoded | yes | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, 1 matching message, nothing returned |
| with no mailbox row | yes | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, 1 matching message |
| with no mailbox row | no | not a failure; the listing is unaffected |
| with no mailbox at all, while junk, trash and sent exclusions apply | yes | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, 1 matching message |
| in the junk mailbox | yes | left out; not a failure |

##### Example: literal wildcard with a combining mark

| `subject contains` value | stored subjects | messages matched |
| ------------------------ | --------------- | ---------------- |
| `%` followed by U+0301 | `x` U+0301 `y`; `a%` U+0301 `b`; `a_` U+0301 `b` | only `a%` U+0301 `b` |
| `_` followed by U+0301 | the same three | only `a_` U+0301 `b` |

#### Scenario: Account Mail no longer lists

- **WHEN** the Envelope Index holds mailboxes of an account that Mail's account list does not contain, and a message in one of them matches the criteria
- **THEN** that message is not returned, and a matching message in the On My Mac store is returned

##### Example: accounts Mail no longer lists

| Mail's account list | matching message in | Outcome |
| ------------------- | ------------------- | ------- |
| lists the other accounts only | the inbox of an indexed account the list lacks | left out |
| lists the other accounts only | the Outbox of the On My Mac store | returned |
| cannot be read | a mailbox of an account | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| empty | a mailbox of an account | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| has a record with an empty account name | a mailbox of an account | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| has an empty record between two records, or before the first | a mailbox of an account | the list is not taken as read |
| cannot be read, and the index holds On My Mac mailboxes only | the Outbox of the On My Mac store | returned; Mail is asked nothing |
| lists the other accounts only | a `local` mailbox whose URL carries the id of an account the list lacks | returned; the remote mailbox with that id is left out |
| lists the account, whose junk mailbox Mail names `Spam`; the index has `local://<id>/Spam` and no remote `Spam` | a mailbox of the account | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`: no candidate for the junk mailbox; Mail is not asked to confirm |
| ends with a record of spaces only | a mailbox of an account | the list is not taken as read |

##### Example: classified mailbox changed

| classified mailbox row | when the messages are read | Outcome |
| ---------------------- | -------------------------- | ------- |
| rows 1 to 4, each with its URL | unchanged; a matching message sits in row 9, never classified | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 matching message |
| row 9 | no such row | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |
| row 1, classified as `…/Archive` | holds `…/INBOX` | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |
| the junk row, used for the exclusion without a recorded URL | unchanged | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |
| the junk row, renamed while Mail confirms the roles, with a new row taking the junk URL | renamed | the role stays on the row it was proved for: `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |
| a row whose URL is the inbox URL, a NUL and three more characters | holds a matching message | not classified: `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 matching message |
| a row whose URL bytes are not valid UTF-8, with a NUL after them or without one | any | not classified |
| a row classified under one spelling of an accented path | holds the other spelling of the same characters | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |

##### Example: value SQLite cannot bind

| value | SQLite's length limit | Outcome |
| ----- | --------------------- | ------- |
| 30,000 characters in one of two `from contains` criteria, match any | 20,000 | the call fails with the bind error; no messages from the other criterion |

##### Example: criterion and shape both named

| stored smart mailbox | Message of `SMART_MAILBOX_NOT_EVALUABLE` |
| -------------------- | ---------------------------------------- |
| no junk exclusion; criteria `from`, then `entire_message` | names `criteria[1]`: `entire_message`, then the non-standard shape |

##### Example: limit values

| `limit` | Outcome |
| ------- | ------- |
| absent | 50 |
| 0, 501, -1, 2.5, the string `5`, true, null | refused as an invalid parameter; Mail is asked nothing |

##### Example: relative date range

| criterion, evaluated on 2026-11-23 10:00 +08:00 | date received | Matches |
| ----------------------------------------------- | ------------- | ------- |
| in the last 3 days | 2026-11-21 00:00:00 +08:00 | yes |
| in the last 3 days | 2026-11-20 23:59:59 +08:00 | no |
| in the last 3 days | none | no |
| in the last 1 day | 2026-11-23 00:00:00 +08:00 | yes |
| in the last 1 day | 2026-11-22 23:59:59 +08:00 | no |
| in the last 1 day | 2026-11-24 10:00 +08:00, after now | yes |

##### Example: listing beside another read

| the server's shared connection | Outcome |
| ------------------------------ | ------- |
| has a transaction open | the listing returns its messages; that transaction is still open afterwards |
| is open, but the index file is gone when the listing opens its own | the listing fails as index unavailable, not as a query error |
| is open, the index file is gone, and Mail's account list cannot be read | index unavailable; Mail is asked nothing |
| is open; the listing is handed the connection opened before the exclusions | the messages are read on that connection and on no other |

##### Example: id in the diagnostics log

| id | written to the log as |
| -- | --------------------- |
| `A`, newline, `B`, escape, `[0m`, NUL, `C` | `AB[0mC` |
| 200 characters | its first 64 |


<!-- @trace
source: idd-777-smart-mailbox-policy
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Tool access tiers for smart mailbox tools

`list_smart_mailboxes` SHALL be in the `readLocal` tier, `list_smart_mailbox_messages` in `readMail`, and `create_smart_mailbox` and `update_smart_mailbox` in `change`.

#### Scenario: Tier lookup

- **WHEN** `ToolAccess.of("create_smart_mailbox")` is evaluated
- **THEN** it returns the `change` tier

##### Example: tiers

| tool | tier |
| ---- | ---- |
| `list_smart_mailboxes` | `readLocal` |
| `list_smart_mailbox_messages` | `readMail` |
| `create_smart_mailbox` | `change` |
| `update_smart_mailbox` | `change` |

<!-- @trace
source: add-smart-mailboxes
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Keep malformed store entries listed and read-only

When reading a smart mailbox from the plist, the server SHALL NOT drop or reinterpret an entry it cannot read as a criterion. An entry of the user criteria that is not a dictionary SHALL be listed as a criterion with `field: null` and null raw values. A `Qualifier` or `Expression` that is present with a type other than string SHALL make its criterion raw; only an absent `Qualifier` SHALL mean the default qualifier. A stored text value containing a control character SHALL make its criterion raw, because the editor cannot hold it. An entry of `MailboxCriteria` that is not a dictionary, and an outer predicate other than the ones the standard shape has, SHALL be listed after the user criteria. In each of these cases the smart mailbox SHALL be `editable: false`.

An exclusion (`NotInJunkMailbox`, `NotInTrashMailbox`, `NotInASpecialMailbox` of type 3) and the user-criteria wrapper SHALL count as such only in the shape Mail writes: the fields `Header`, `CriterionUniqueId` and `Name` as strings, plus `SpecialMailboxType` as an integer on the sent exclusion, and `AllCriteriaMustBeSatisfied` as a boolean and `Criteria` as a list on the wrapper. One with any other field, or a field of another type, SHALL be listed as a raw criterion and SHALL NOT switch an include option; such a wrapper SHALL be listed raw as a whole, and neither its criteria nor its match flag SHALL be read out of it. Each exclusion counts once: a second one of the same kind SHALL be listed raw. The wrapper is opened only when exactly one entry presents itself as the wrapper (a `Compound` entry with the wrapper's name) and that one has the shape above: with none, with several, or with a well-formed one beside a malformed namesake, each SHALL be listed raw as a whole, because merging several would lose which criteria belong together and how each list is matched. `MailboxCriteria` that is not a list SHALL be listed as one entry that cannot be read, not as no criteria. A criterion SHALL likewise hold only the fields of its kind. A plist boolean SHALL NOT be read as a number, nor a number as a boolean. A stored text value that is blank SHALL make its criterion raw. An unread count in the local properties that is not a plist integer SHALL count as absent.

The store as a whole SHALL be refused with `SMART_MAILBOX_STORE_UNREADABLE` when two smart mailboxes share one id, when an entry is not a dictionary, when an entry with criteria has no id or no name, when an entry has neither criteria nor children (it is not shown to be a folder), or when an entry's children are not a list: an id is how every tool names a smart mailbox, and a listing with a hole would pass for the whole store.

#### Scenario: User criterion that is not a dictionary

- **WHEN** the user criteria of a smart mailbox hold a `from` criterion and a plain string
- **THEN** the smart mailbox is listed with the `from` criterion and a raw criterion with null values, and its `editable` is false

##### Example: malformed plist entries

| stored | listed as | smart mailbox `editable` |
| ------ | --------- | ------------------------ |
| user criteria: `from` = `x`, then the string `oops` | `from contains x`, then a raw criterion with null header | false |
| `subject` with `Qualifier` the number 5 | raw, header `subject`, qualifier null | false |
| `from` with `Qualifier` null; `ContainsAttachments` with `Expression` 1 | not an editable criterion | false |
| `subject` whose text starts with NUL; `from` `BeginsWith` a value with a newline | not an editable criterion | false |
| the number 42 among the outer criteria | a raw criterion with null header | false |
| an outer `SenderIsVIP` next to the user criteria | `from contains x`, then raw header `SenderIsVIP` | false |

##### Example: exclusion and wrapper shapes

| stored outer entries | Result |
| -------------------- | ------ |
| junk, trash and sent exclusions with `CriterionUniqueId` and `Name` strings | standard shape, editable, trash and sent excluded |
| a junk exclusion with `Qualifier` the number 5 | not standard; listed as raw header `NotInJunkMailbox` |
| a trash exclusion with an `Expression` | not editable; listed raw; `include_trash` stays true |
| a wrapper whose `AllCriteriaMustBeSatisfied` is the number 1 | not standard, not editable; the only criterion listed is the raw wrapper, header `Compound` |
| two junk exclusions and two trash exclusions | not standard, not editable; the second of each is listed raw after the user criteria |
| two wrappers, one matching all and one matching any | not editable; two raw `Compound` entries, no criterion read out of either |
| `MailboxCriteria` that is a string | not standard, not editable; one raw entry with null header |
| a wrapper with an `Expression` | not editable |
| a well-formed wrapper and a second one whose match flag is the number 1 | not editable; two raw `Compound` entries, no criterion read out of either |

##### Example: plist scalar types

| stored | Result |
| ------ | ------ |
| a date criterion with `DateIsRelative` true and `DateUnitType` 1 | `in_last` 7 days |
| the same with `DateUnitType` true | not an editable criterion |
| the same with `DateIsRelative` 1 | not an editable criterion |
| the same with `DateUnitType` 1.5 | not an editable criterion |
| `from` with a `DateUnitType`; `ContainsAttachments` with an unknown field; `from` with a numeric `CriterionUniqueId` | not an editable criterion |
| `MailboxAllCriteriaMustBeSatisfied` the number 1 | smart mailbox not editable |
| unread counts true, 2.5 and 3 for three smart mailboxes | absent, absent, 3 |

##### Example: store entries that cannot be identified

| store | Result |
| ----- | ------ |
| a smart mailbox with id `A`, and another with id `A` inside a folder | `SMART_MAILBOX_STORE_UNREADABLE`: 2 smart mailboxes share the id A |
| an entry whose name is a number; an entry with criteria and no id; an entry that is a string; an entry with a name and neither criteria nor children | `SMART_MAILBOX_STORE_UNREADABLE` |
| an entry whose children are a string | `SMART_MAILBOX_STORE_UNREADABLE` |


<!-- @trace
source: idd-763-fix5
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Act only on the windows the call bound

While filling the editor the server SHALL act only on the viewer window in which it selected the target and on the editor panel it found after pressing the menu item, each compared by Accessibility element identity. Once the panel is bound, whether Mail still shows it SHALL be decided by looking for that element among Mail's windows and their sheets, without reading an identifier.

Before opening a viewer window the server SHALL read Mail's windows and their identifiers; when Mail does not answer, the call SHALL fail with `UI_NOT_FOUND` and no menu item SHALL be pressed. The last read before the new-viewer press SHALL be of Mail's windows, made after the menu item was found and seen enabled, and a viewer found on it SHALL be used: the item is then not pressed, and no second viewer is opened beside it. After pressing the new-viewer menu item it SHALL read the viewers again half a second after the first one appears. Exactly one viewer is taken as the one this call opened. With more than one, none SHALL be used or closed, the call SHALL fail with `UI_NOT_FOUND` and the result SHALL carry `ui_restored: false`. A viewer that was asked for and never identified, because it appeared after the wait, SHALL also end in `ui_restored: false`. The server SHALL close only a viewer it identified as its own.

Element identity does not say who opened a window. A single viewer, or a single editor panel, that appears after the server's press is taken as the call's own; a window the user opens in that moment, while Mail ignores the server's press, cannot be told apart. This limit is accepted.

When the panel it bound is no longer present, the server SHALL NOT fill or confirm another panel, and the call SHALL fail with `UI_NOT_FOUND`, also when the panel is lost before its first criterion row was read. When Mail does not answer a read of its windows, their identifiers, their sheets or a sheet's identifier, the server SHALL treat the state as unknown: before any menu item is pressed the call SHALL fail with `UI_NOT_FOUND` without pressing anything, and after the default button was pressed a window that cannot be read SHALL NOT count as a closed editor.

#### Scenario: Viewer the user opens during the run

- **WHEN** the server opened a viewer window for an update and the user opens a second viewer window before the edit finishes
- **THEN** the server closes the window it opened and leaves the user's window open

#### Scenario: Window contents cannot be read

- **WHEN** Mail does not answer when asked for the children of its viewer window, before anything was pressed
- **THEN** the call fails with `UI_NOT_FOUND` saying Mail did not answer, and nothing is pressed

##### Example: window identity

| during the run | Result |
| -------------- | ------ |
| the user opens a second viewer window while the server's own is open | the server closes its own window only; the user's stays open |
| the editor panel is replaced by another one while it is being filled | default button not pressed, nothing saved, `UI_NOT_FOUND` |
| a viewer of the user's appears together with the one the server asked for | `UI_NOT_FOUND` naming 2 viewer windows; neither is closed, the editor is not opened, `ui_restored: false` |
| the viewer the server asked for appears 12 seconds after the press | `UI_NOT_FOUND`; nothing is closed, `ui_restored: false` |
| a viewer of the user's is there on the last look before the new-viewer press | that viewer is used and the update is saved in it; no viewer is opened, none is closed |
| the editor closes a moment after it opened, before any of its criterion rows showed | `UI_NOT_FOUND`, default button not pressed |

##### Example: unreadable window contents

| Mail does not answer for | when | Result |
| ------------------------ | ---- | ------ |
| the viewer window's children | before anything is pressed | `UI_NOT_FOUND` saying Mail did not answer; nothing pressed |
| the viewer window's children | after a default button press that Mail ignored | not confirmed, the error says the editor stayed open, the editor is cancelled |
| the window list, from the second read on | after the busy check | `UI_NOT_FOUND` saying Mail did not answer; nothing pressed |
| the editor panel's identifier | after a default button press that Mail ignored | not confirmed, the error says the editor stayed open, the editor is found by identity and cancelled |


<!-- @trace
source: idd-763-fix5
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Check the target and the time limit immediately before confirming

Immediately before pressing the editor's default button, the server SHALL, for an update, read the store again and cancel with `UI_MISMATCH` when the target cannot be read, is no longer in the store, is now inside a folder or differs from what was read before the editor opened, or now shares its name with another smart mailbox; the message SHALL name the target's id. It SHALL then check the call's time limit and, when the limit has run out, cancel without pressing the default button. It SHALL then read the editor's contents back once more and compare them with the request as it did before the store check, cancelling with `UI_MISMATCH` on a difference: the store check takes time, and what is confirmed is what was read after it. After these checks it SHALL read the default button again from the panel it bound; when that panel is no longer shown, the call SHALL fail with `UI_NOT_FOUND` and SHALL NOT count as confirmed, unless the limit has run out by then, which is then what is reported. The time limit SHALL be checked once more after that read, with nothing but the press left to do. A press Mail does not accept SHALL NOT count as the confirmation, even when the editor is then seen closed: the store decides, as for an editor that was not seen to close.

#### Scenario: Target changed while the editor was open

- **WHEN** the target of an update is renamed in the store after the editor opened and before the default button is pressed
- **THEN** the server presses the cancel button, the default button is not pressed, and the call fails with `UI_MISMATCH` naming the target's id

#### Scenario: Time limit runs out before the default button

- **WHEN** reading the editor's default button takes longer than the time left for the call
- **THEN** the default button is not pressed, the editor is cancelled, and the failure states the time limit

##### Example: target changed before confirming

The check is the one the tool makes: it reads the store again and compares the target with what was read before the editor opened.

| store when checked | Result |
| ------------------ | ------ |
| the target as read before the editor opened | the default button is pressed |
| the target renamed | cancelled, `UI_MISMATCH` naming the id |
| the target with an added criterion that is not editable | cancelled, `UI_MISMATCH` naming the id |
| another smart mailbox with the target's name | cancelled, `UI_MISMATCH` naming the id |
| no entry with the target's id | cancelled, `UI_MISMATCH` naming the id |
| unchanged, but the editor closed while the store was read | default button not pressed, not confirmed, `UI_NOT_FOUND` |

##### Example: deadline before confirming

| time limit | reading the default button takes | Result |
| ---------- | -------------------------------- | ------ |
| 90 seconds | 120 seconds | default button not pressed, nothing saved, editor cancelled, the failure says `within 90 seconds` |
| 90 seconds | 120 seconds on its second read, after the store check | default button not pressed, nothing saved, the failure says `within 90 seconds` |
| 90 seconds | no time; the store check takes 200 seconds and the editor is gone after it | default button not pressed; the failure says `within 90 seconds`, not that the editor is gone |
| 90 seconds | 120 seconds on its second read, which gives no button | default button not pressed; the failure says `within 90 seconds` |

##### Example: editor changed during the store check

| while the store is read again | Result |
| ----------------------------- | ------ |
| the name in the open editor is changed | `UI_MISMATCH` naming the name field; default button not pressed, nothing saved, editor cancelled |

##### Example: editor gone before confirming

| while the store is read again | Result |
| ----------------------------- | ------ |
| the editor closes | `UI_NOT_FOUND`; default button not pressed, not counted as confirmed |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Treat an explicit null as a value

`create_smart_mailbox` and `update_smart_mailbox` SHALL NOT read an explicit JSON null as an omitted argument. A null `include_sent` or `include_trash` SHALL fail with `INVALID_DEFINITION` naming the argument. A null `qualifier` or `value` in a criterion SHALL be checked as a qualifier or value that is present. An argument name the tool does not define SHALL fail with `INVALID_DEFINITION` naming it; `id` is such an argument for `create_smart_mailbox`, whatever its value. In each case Mail SHALL NOT be activated.

#### Scenario: Null include option

- **WHEN** `create_smart_mailbox` is called with `include_trash` set to null
- **THEN** the call fails with `INVALID_DEFINITION` naming `include_trash`, and the editor is not filled

##### Example: explicit null

| argument | Result |
| -------- | ------ |
| `include_trash`: null | `INVALID_DEFINITION` naming `include_trash` |
| `include_trashed`: null | `INVALID_DEFINITION`: unknown argument `include_trashed` |
| `id`: null on a create | `INVALID_DEFINITION`: `create_smart_mailbox` takes no id |
| `flagged` with `qualifier`: null | `INVALID_DEFINITION`: `criteria[0]`: `flagged` takes no qualifier |
| `has_attachment` with `value`: null | `INVALID_DEFINITION`: `criteria[0]`: `has_attachment` takes no value |


<!-- @trace
source: idd-763-fix2
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Run one smart mailbox write at a time

Within one server process, `create_smart_mailbox` and `update_smart_mailbox` SHALL run one at a time: a call that arrives while another is between reading the store and finishing its read-back SHALL wait for it, so that each call compares the store with the state its own write left.

The gate ends when a call's read-back ends, and Mail can write later. So when a `create_smart_mailbox` ends without its new entry showing in the store (`verified: "pending"`, or an error after the default button was pressed), the server SHALL remember the name. A later create of that name in the same server process SHALL fail with `SMART_MAILBOX_WRITE_UNCONFIRMED` before anything is opened, until the store shows an entry of that name that was not there before the earlier call; from then on the name is free again. This covers one server process: a write made by another process, or by the user in Mail, is outside it.

#### Scenario: Two creates with the same name

- **WHEN** two `create_smart_mailbox` calls with the same name arrive at the same time
- **THEN** each result carries `verified: true` and its own `id`

##### Example: concurrent writes

| calls | Result |
| ----- | ------ |
| two creates named `測試-763-a` started together | both `verified: true`, ids `NEW-1` and `NEW-2` |

##### Example: create after an unconfirmed create

| earlier create of the name | store when the next create of that name starts | Result |
| -------------------------- | ---------------------------------------------- | ------ |
| ended `verified: "pending"` | no new entry of the name | `SMART_MAILBOX_WRITE_UNCONFIRMED`; the editor is not opened |
| ended `verified: "pending"` | not relevant: the next create has another name | the editor is opened |
| ended `verified: "pending"` | holds the earlier call's entry | the editor is opened |


<!-- @trace
source: idd-763-fix2
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Offer incomplete interface languages for recognition only

The languages compared with the open field menu SHALL include every language in Mail's tables that names the four probe items, including a language that lacks a name for another item this capability uses; a language without a probe name SHALL be left out, because the field menu can never match it. A table entry that is blank SHALL count as no name, for the sidebar section title as for every other item: it names nothing, and it would match a menu entry whose title is empty. When the field menu matches a language that lacks a name, alone or together with another language, the server SHALL press the cancel button and fail with `LOCALIZATION_UNRESOLVED` without choosing any menu entry. When no language in the tables names every item, the call SHALL fail with `LOCALIZATION_UNRESOLVED` before opening anything.

#### Scenario: Incomplete language with the same probe names

- **WHEN** the field menu lists names that match a complete language and a language that gives the same names but lacks a unit
- **THEN** the server presses the cancel button and fails with `LOCALIZATION_UNRESOLVED`

##### Example: incomplete interface languages

| languages in the tables | field menu matches | Result |
| ----------------------- | ------------------ | ------ |
| one complete, one lacking a qualifier, one lacking the section title | not applicable | all three offered; the two incomplete ones marked as lacking 1 name |
| one complete, one lacking a probe name | not applicable | only the complete one offered |
| one complete, one with the same names but lacking a unit | both | two entries offered; `LOCALIZATION_UNRESOLVED`, cancelled |
| one lacking the section title | it alone | `LOCALIZATION_UNRESOLVED`, no menu entry chosen, cancelled |
| one complete, one whose qualifier entry is a space, one whose probe entry is empty | not applicable | the first two offered, the second marked as lacking 1 name; the third left out |
| one complete, one whose section title is a space | not applicable | only the first one's title is looked for in the sidebar |


<!-- @trace
source: idd-763-fix3
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Treat a read Mail does not answer as unknown

Inside the editor and the sidebar, a read Mail does not answer SHALL NOT be taken as "not there". The children of the editor and of its criterion area, and the role of each of them, SHALL be readable for the criterion rows to be counted; a control that does not tell its role SHALL stop the run with `UI_MISMATCH`, because skipping it could leave an old criterion row uncounted. A checkbox or a menu entry that does not tell its title SHALL NOT be passed over when the wanted one is looked for. The titles of a menu's entries SHALL be read once, while the menu is open, and the match and the press SHALL use that one reading; Mail may stop answering for the entries when the menu closes. A menu item that does not tell whether it is enabled SHALL NOT be pressed; this holds for the entries of a popup menu as for the items of the menu bar. For an entry of a popup menu the state SHALL be the last thing read before the press; for a menu bar item that opens a window or the editor, Mail's windows are read once more after it, as the create requirement orders. A popup's menu SHALL count as closed only when the popup was read and shows none, or when the popup does not answer, every popup of the editor was read (those of the criterion area whether or not they fall into a row) and that popup is no longer among them: choosing a field makes Mail replace the row's controls, and a popup Mail removed has no menu. A popup that shows a menu is never taken as removed, and a reading of the editor's popups that fails says nothing. The server SHALL cancel only a menu it opened itself: a popup that already shows a menu is not pressed, and that menu is left as it is. No popup SHALL be pressed, on a first attempt as on a later one, while a menu the server opened earlier is not known to be closed; a menu that is open but does not list its entries SHALL be waited for, not pressed again. A popup, text field or checkbox whose current value cannot be read SHALL NOT be operated, because whether it later "still shows its old value" could not be told; this includes the popup whose menu is opened to recognise the interface language, and every repeated press of a popup. When a value cannot be read back because the editor is no longer open, the call SHALL fail with `UI_NOT_FOUND`, not with `UI_MISMATCH`. The Smart Mailboxes section SHALL tell whether it is expanded before the server expands it; when it does not, the call SHALL fail with `UI_NOT_FOUND` and the section SHALL be left as it is. A sidebar row that does not tell whether it is selected SHALL leave the previous selection unrecorded and SHALL NOT count as unselected when the target's selection is checked. Before the target row is chosen, every sidebar row SHALL tell its level, and every section row and every row directly inside the Smart Mailboxes section its name; otherwise the call SHALL fail with `UI_NOT_FOUND` and nothing SHALL be selected, because a row that does not answer could be the target's namesake. The section and the target SHALL be found on that same reading of levels and names, not on a second one. When restoring, the server SHALL collapse the section only when the section says it is expanded; when it does not answer, nothing is written and the result carries `ui_restored: false`.

#### Scenario: Criterion control without a role

- **WHEN** the controls of the criterion rows do not answer for their role
- **THEN** no menu entry is chosen, the editor is cancelled and the call fails with `UI_MISMATCH`

#### Scenario: Section that does not tell its state

- **WHEN** the Smart Mailboxes section is expanded and does not answer when asked whether it is
- **THEN** the call fails with `UI_NOT_FOUND`, the section is neither expanded nor collapsed by the server, and the result does not carry `ui_restored: false`

##### Example: unreadable editor controls

| Mail does not answer for | Result |
| ------------------------ | ------ |
| the role of the controls of the criterion rows | `UI_MISMATCH`, no menu entry chosen, cancelled, default button not pressed |
| whether a menu item is enabled | `UI_NOT_FOUND`, nothing pressed, neither the editor item nor the new-viewer item |
| whether the entries of a popup menu are enabled | `UI_NOT_FOUND`, no entry chosen, cancelled, default button not pressed |
| the entries of a popup menu, once that menu has closed | no effect: the smart mailbox is saved as requested |
| the current value of the popup buttons | `UI_NOT_FOUND` while the interface language is recognised; no menu opened |
| the current value of a popup, after a press of it that Mail ignored | `UI_NOT_FOUND`; the popup is pressed once |

##### Example: menu that does not close

| the menu of the popup used to recognise the language | Result |
| ---------------------------------------------------- | ------ |
| was open before the server touched the popup | `UI_NOT_FOUND`; the popup is not pressed and that menu is not cancelled |
| stays open when it is cancelled | `UI_NOT_FOUND` saying a menu could not be closed; no popup is pressed over it, no entry chosen, nothing saved |

##### Example: unreadable sidebar state

| section | Mail does not answer for | Result |
| ------- | ------------------------ | ------ |
| expanded | whether it is expanded | `UI_NOT_FOUND`; not expanded or collapsed by the server; window state as before |
| expanded, with two rows named like the target | the name of one of those rows | `UI_NOT_FOUND`; nothing selected, the editor not opened |
| expanded, with two rows named like the target | the name of one of those rows, from its second read on | `UI_NOT_FOUND` naming 2 rows; nothing selected |
| collapsed, expanded by the server | whether it is expanded, from then on | not collapsed again; `ui_restored: false` |


<!-- @trace
source: idd-763-fix6
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Limits this version accepts

The following are known and accepted, and are not defects of this capability. The list is closed: a limit is accepted only when it is named here.

1. Element identity does not say who opened a window. A single viewer window, or a single editor panel, that appears after the server's press is taken as the call's own.
2. The write gate and the note about an unconfirmed create cover one server process. A write made by another process, or by the user in Mail, is outside them.
3. The range of an "in the last N days" criterion was not calibrated against what Mail shows at its edges and for dates after now.
4. A call cancelled while it waits for the write gate still runs (tracked in #804).
5. The editor's time limit is measured with the wall clock (tracked in #806).
6. An editor that appears only after the wait for it has ended is not reported (tracked in #807).
7. An update that follows an unconfirmed update of the same smart mailbox can read the earlier call's late write as its own result (tracked in #808).
8. An update checks that the editor shows the target's name, not its definition (tracked in #809).
9. The note about an unconfirmed create is cleared by any new entry of that name, including one the server renamed to it (tracked in #810).
10. The criterion controls are grouped into rows by their position; a control between two rows is not counted (tracked in #811).
11. When Mail's window is put back, the Smart Mailboxes section is found again by its title, not by the row that was expanded.
12. While the editor is being filled, the other tools that talk to Mail through AppleScript wait for it, as they do for `compose_email` and `create_draft`: two flows driving Mail's windows at once would interfere.
13. The look at Mail's windows and the press that follows it are two separate Accessibility calls. A window that opens after that look and before the press is not seen.

#### Scenario: A limit is not reported as a failure

- **WHEN** the server opens a viewer window and exactly one viewer window appears
- **THEN** the server uses and later closes that window as its own

No executable check: the list states what the capability does not promise; each item is either covered by the Example of the requirement it belongs to (items 1 to 3 and 11 to 13) or tracked in the issue it names (items 4 to 10).

<!-- @trace
source: idd-805-smart-mailbox-text
updated: 2026-12-27
code:
  - Sources/MailSQLite/SmartMailboxReadback.swift
-->

---
### Requirement: Use configured mailbox roles and the Mail access policy for the exclusions

For each account whose mailboxes the Envelope Index holds, `list_smart_mailbox_messages` SHALL take a needed role (junk always; trash and sent as the definition asks) from `mailbox-roles.json` when that file gives the account a path for the role. A configured path SHALL match exactly one Envelope Index mailbox of the account on the same reading of the index the other roles are established on, its components compared as written, code unit by code unit, so that another Unicode spelling of a name is another path; a mailbox of the On My Mac store that carries the account's id does not count. Zero or several matches, and a `mailbox-roles.json` that cannot be used, SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

Mail SHALL be asked only for the roles the configuration leaves open, in the way the listing requirement describes. When every needed role of every such account is configured, Mail SHALL NOT be asked anything, its account list included. When Mail's account list is read, because some account has an open role, it SHALL be applied to every such account, also one whose roles are all configured: the mailboxes of an account that list does not hold SHALL be excluded. One Envelope Index mailbox SHALL NOT be established for two roles, whichever source gave each; when that happens the call SHALL fail with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`. Under `CHE_MAIL_APP_ACCESS=never` Mail SHALL NOT be asked at all: a role the configuration leaves open SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, naming the accounts and roles to configure. A role that is not established SHALL never be left out of the query.

The result SHALL carry `exclusion_source`: `local` when the index holds On My Mac mailboxes only, `configured` when every role came from `mailbox-roles.json`, `mail` when every role came from Mail, and `mixed` otherwise. Mailboxes excluded because Mail's account list does not hold their account count as coming from Mail.

`create_smart_mailbox` and `update_smart_mailbox` have no path other than Mail's own editor. Under `CHE_MAIL_APP_ACCESS=never` they SHALL fail with `MAIL_APP_DISABLED` before anything is read or opened.

#### Scenario: Roles configured for every account

- **WHEN** `mailbox-roles.json` gives junk, trash and sent for the only indexed account and the access policy is `never`
- **THEN** the messages are listed with `exclusion_source: "configured"` and no script is sent to Mail

#### Scenario: A role left open under never

- **WHEN** `mailbox-roles.json` gives only the junk mailbox of an account, the definition excludes trash and sent, and the access policy is `never`
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` and no script is sent to Mail

##### Example: configured roles and access policy

| mailbox-roles.json | access policy | Mail | Result |
| ------------------ | ------------- | ---- | ------ |
| junk, trash and sent for the one indexed account | `never` or `auto` | not asked | listed, `exclusion_source: "configured"` |
| roles for one of two indexed accounts | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk only | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| none | `auto` | confirms junk, trash and sent | listed, `exclusion_source: "mail"` |
| junk only | `auto` | confirms trash and sent | listed, `exclusion_source: "mixed"` |
| none | `auto` | confirms nothing, or a mailbox row goes away while it confirms | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk as `Café` in one Unicode spelling; the index holds only the other spelling | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk given as the mailbox Mail then confirms as trash | `auto` | confirms trash and sent | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` naming two roles |
| an unsupported Body criterion | `never` or `auto` | not asked | `SMART_MAILBOX_NOT_EVALUABLE` |

##### Example: writing tools under never

| tool | access policy | Result |
| ---- | ------------- | ------ |
| `create_smart_mailbox` | `never` | `MAIL_APP_DISABLED`; nothing read or opened, no script sent |
| `update_smart_mailbox` | `never` | `MAIL_APP_DISABLED`; nothing read or opened, no script sent |

##### Example: configured roles and Mail's account list

| mailbox-roles.json | Mail's account list | Result |
| ------------------ | ------------------- | ------ |
| every role of account A; none for account B | holds B only | A's mailboxes are left out, B's roles come from Mail; `exclusion_source: "mixed"` |
| none | holds neither indexed account | their mailboxes are left out; On My Mac messages are listed; `exclusion_source: "mail"` |

<!-- @trace
source: idd-777-fix4
updated: 2026-12-18
code:
  - .spectra.yaml
-->