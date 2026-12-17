# smart-mailboxes Specification

## Purpose

Lets callers list Mail's smart mailboxes, list the messages a smart mailbox contains, and create or modify a smart mailbox without quitting Mail. Smart mailboxes exist only in Mail's own plist store and window, so this capability reads that store directly and writes through Mail's editor window with every selection verified.

## Requirements

### Requirement: List smart mailboxes from Mail's plist store

The `list_smart_mailboxes` tool SHALL read `SyncedSmartMailboxes.plist` in the active `~/Library/Mail/V*/MailData` directory, merged by MailboxID with `SmartMailboxesLocalProperties.plist`, and SHALL return one entry per smart mailbox with `id`, `name`, `match` (`"all"` or `"any"`), `include_sent`, `include_trash`, `criteria`, `editable`, `unread_count` (Mail's `MailboxUnreadCount` from the local properties file, or null when absent), and `in_folder`. Smart mailboxes inside smart mailbox folders (`MailboxChildren`) SHALL be listed with `in_folder: true`, every other with `in_folder: false`; the folders themselves, which carry no criteria, SHALL NOT. Each criterion whose plist `Header` is in the criterion mapping table SHALL be returned as `field`, `qualifier`, `value` with `editable: true`. Each criterion whose `Header` is not in the table SHALL be returned with `field: null`, the raw `header`, `qualifier_raw` and `expression_raw`, and `editable: false`. A smart mailbox's `editable` SHALL be true only when every one of its criteria is editable. The tool SHALL NOT use AppleScript to read smart mailboxes.

#### Scenario: Mixed supported and unsupported criteria

- **WHEN** the plist holds a smart mailbox whose criteria are one `from` criterion and one criterion with a `Header` outside the mapping table
- **THEN** the entry lists the `from` criterion with `editable: true`, lists the other criterion with `field: null` and its raw header, and the entry's `editable` is false

#### Scenario: Smart mailbox inside a folder

- **WHEN** the plist holds a folder entry without criteria whose `MailboxChildren` contains one smart mailbox
- **THEN** the result lists the child smart mailbox and does not list the folder

#### Scenario: Store unreadable

- **WHEN** the plist cannot be read because Full Disk Access is not granted or the file does not exist
- **THEN** the tool fails with `SMART_MAILBOX_STORE_UNREADABLE` and does not fall back to AppleScript

##### Example: listed entry

| plist entry | listed |
| ----------- | ------ |
| at the top level, only mapped criteria, unread count 4 in the local properties | `editable: true`, `in_folder: false`, `unread_count: 4` |
| in a folder, a `from` criterion and a criterion with `Header` `Priority`, no unread count in the local properties | `editable: false`, `in_folder: true`, `unread_count: null`, the `Priority` criterion raw with `field: null` |


<!-- @trace
source: add-smart-mailboxes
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

`create_smart_mailbox` and `update_smart_mailbox` SHALL validate the whole definition before activating Mail. The name SHALL be non-empty after trimming, `criteria` SHALL contain 1 to 20 entries, and `match` SHALL be `"all"` or `"any"`. The name and every text value SHALL NOT contain a control character (Unicode general category Cc, which includes newline and tab), because the editor's text fields cannot hold one. `include_sent` and `include_trash` SHALL default to false when omitted. A failed validation SHALL return `INVALID_DEFINITION` or `UNSUPPORTED_CRITERION` and SHALL NOT activate Mail.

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


<!-- @trace
source: add-smart-mailboxes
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

After setting each control in the smart mailbox editor sheet (`AXIdentifier` `Mail.smartMailboxPanel`), the server SHALL read the control back and compare it with the expected value: popup buttons by displayed name, text fields by text, checkboxes by state. When any comparison fails, the server SHALL press the sheet's cancel button, located by its `AXCancelButton` attribute, and fail with `UI_MISMATCH`. The server SHALL press the sheet's default button, located by its `AXDefaultButton` attribute, only after every comparison has passed. When the editor opens with a prefilled criterion, the server SHALL overwrite it rather than keep it. A control that still shows its old value after it was operated MAY be operated again, at most 3 times in all; a control that shows any third value SHALL be a mismatch, and a text field that shows one SHALL NOT be set again. The default button SHALL be pressed at most once per call.

#### Scenario: Popup reads back a different name

- **WHEN** after selecting the qualifier `contains` the popup reads back a different name
- **THEN** the server presses the cancel button, fails with `UI_MISMATCH`, and the smart mailbox store is unchanged

##### Example: popup lands on another entry

| popup | chosen | reads back | Result |
| ----- | ------ | ---------- | ------ |
| comparison, showing `contains` | `ends_with` | `is_equal_to` | `UI_MISMATCH`, chosen once, cancelled, default button not pressed |

##### Example: text field shows a third value

| text set | field reads back | Result |
| -------- | ---------------- | ------ |
| the requested name | the name without its last character | `UI_MISMATCH`, the field set once, cancelled, default button not pressed |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Create a smart mailbox through Mail's editor

`create_smart_mailbox` SHALL open the editor by pressing the menu item whose `AXIdentifier` is `Mail.menuBar.mailboxMenu.newSmartMailbox`, fill name, match, the two include options and every criterion, verify them, and confirm. Mail SHALL NOT be required to quit. The server SHALL look for the editor panel (`AXIdentifier` `Mail.smartMailboxPanel`) both as a sheet of any Mail window and as a standalone window, because Mail opens it as a window when no viewer window exists. When Accessibility is not granted the call SHALL fail with `ACCESSIBILITY_REQUIRED` before opening the editor. When Mail has an open window that is not a plain viewer window (any window whose `AXIdentifier` does not begin with `Mail.messageViewer.window`, or a viewer window carrying a sheet), `create_smart_mailbox` and `update_smart_mailbox` SHALL fail with `MAIL_BUSY` before pressing any menu item. The server SHALL operate the editor through the Accessibility API and SHALL NOT activate Mail, send any keyboard event, move the pointer or use the clipboard; a popup menu it opened and cannot pick from SHALL be closed with the menu's own cancel action. When Mail is not running, does not answer, or the menu item or panel cannot be found the call SHALL fail with `UI_NOT_FOUND`. On every failure after the menu item was pressed, including when its own time limit runs out, the server SHALL search both places for an open panel and press its cancel button.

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

##### Example: create outcomes

| Mail's interface | Result |
| ---------------- | ------ |
| one viewer window | created, default button pressed once |
| the first two popup presses, two menu entry presses and one add press ignored | created with exactly the requested rows |
| a window with identifier `_NS:41` open | `MAIL_BUSY`, nothing pressed |


<!-- @trace
source: add-smart-mailboxes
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

Selecting a smart mailbox for `update_smart_mailbox` SHALL follow these steps in order: open a viewer window with the menu item `Mail.menuBar.fileMenu.newViewerWindow` when no window whose `AXIdentifier` begins with `Mail.messageViewer.window` exists; in the outline `MailboxesOutlineView`, expand the level-0 row whose title equals Mail's localized `SmartMailboxesSectionTitlte` string when it is collapsed; select the level-1 row whose name equals the target name; confirm that this row is the only selected one and that `Mail.menuBar.mailboxMenu.editSmartMailbox` is enabled; and, after the editor opens and before anything in it is changed, confirm that its name field shows the target name, cancelling with `UI_MISMATCH` when it does not. Before selecting, when the viewer window already existed and exactly one sidebar row is selected, the server SHALL record that row's position and label. After the edit finishes, and not before, the server SHALL collapse the section if it expanded it, reselect the recorded row when the row at that position still carries the recorded label (or, when the recorded row was the target itself, its new name), and close the viewer window if it opened it, confirming that the window is gone. When collapsing or closing fails the result SHALL carry `ui_restored: false`. When the viewer window already existed and the recorded row cannot be reselected (none was recorded, or the label at that position changed) the result SHALL carry `selection_restored: false`. When the row cannot be found the call SHALL fail with `UI_NOT_FOUND` after restoring.

#### Scenario: Editor opens on another smart mailbox

- **WHEN** the editor opened for an update shows a name other than the target's
- **THEN** the server presses the cancel button, fails with `UI_MISMATCH`, and no smart mailbox is changed

#### Scenario: Existing viewer with one selected row

- **WHEN** a viewer window exists with one mailbox selected in the sidebar and the Smart Mailboxes section is expanded
- **THEN** after the edit the server reselects that row and the result carries neither `selection_restored: false` nor `ui_restored: false`

#### Scenario: Collapsed section and no viewer window

- **WHEN** Mail has no viewer window and the Smart Mailboxes section is collapsed
- **THEN** the server opens a viewer window, expands the section, selects the target, performs the operation, then collapses the section and closes the window it opened

##### Example: window state after an update

| before | after |
| ------ | ----- |
| viewer open, section expanded, `Inbox` selected | the same, `Inbox` selected |
| no viewer, section collapsed | section collapsed, no viewer |
| editor opens showing `Other` instead of `Existing` | cancelled with `UI_MISMATCH`, nothing saved |


<!-- @trace
source: add-smart-mailboxes
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Read back the plist after every write

After confirming the editor, the server SHALL poll the plist every 0.25 seconds for at most 5 seconds. For a create it SHALL look for a MailboxID absent before the write whose name matches; a store whose plist file did not exist before the write SHALL count as holding no smart mailboxes, and a file still absent during polling SHALL count as not yet written. For an update it SHALL look at the same MailboxID, and SHALL keep polling while the stored definition still equals the one read before the write and differs from the request, because Mail may write the plist after the editor closes; a request equal to the definition read before the write SHALL be verified at once. When the entry is found the result SHALL carry `verified: true` if the stored definition equals the requested one and `verified: false` with a `diff` otherwise. When the time runs out the result SHALL carry `verified: "pending"`, with `id` null for a create and the target's id for an update, and SHALL tell the caller to confirm with `list_smart_mailboxes` whether the smart mailbox was created. A stored definition that is not in the standard shape this capability writes SHALL NOT be verified: its `diff` SHALL carry a line saying so, even when every criterion equals the request. When the default button was pressed but the editor was not seen to close, the server SHALL read the plist back the same way. When the plist then holds the requested definition the result SHALL carry `verified: true`, with `panel_left_open: true` when the editor could not be closed afterwards. When the plist holds an entry that differs from the request the call SHALL fail with the editor's error, naming the smart mailbox id and every difference and telling the caller to check `list_smart_mailboxes`, because a save that was not seen to complete cannot be told from a change made by something else. When nothing matching appears it SHALL fail with the editor's error and tell the caller to check `list_smart_mailboxes`. The server SHALL NOT delete or revert a smart mailbox in any of these cases.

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

##### Example: read-back outcomes

| plist after confirming | Result |
| ---------------------- | ------ |
| the requested definition from the third read on | `verified: true` |
| another definition | `verified: false` with one `diff` line per difference |
| nothing new for 5 seconds | `verified: "pending"` after 21 reads |
| the requested criteria in a non-standard shape | not verified; the `diff` has a line about the shape |

#### Scenario: Unconfirmed save that differs

- **WHEN** the editor stayed open after its default button was pressed, and the plist then holds a new entry with the requested name whose criteria differ from the request
- **THEN** the call fails with `UI_MISMATCH`, the message names that entry's id and the differences, and nothing is deleted or reverted

##### Example: editor left open

| editor after the default button | plist | Result |
| ------------------------------- | ----- | ------ |
| stayed open and could not be closed | the requested definition | `verified: true`, `panel_left_open: true` |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: List the messages of a smart mailbox

`list_smart_mailbox_messages` SHALL take an `id` and an optional `limit` (default 50, maximum 500) and SHALL return `messages`, `truncated` and `evaluation`, whose only value is `"sqlite"`. It SHALL evaluate the smart mailbox as an Envelope Index query and SHALL NOT open, select or change anything in Mail's windows. A smart mailbox is evaluable when it has the standard shape and every criterion is one of `from`, `any_recipient`, `subject`, `date_received`, `date_last_viewed`, `flagged`, `read_status`, `has_attachment` with a qualifier this capability supports. The query SHALL apply the junk exclusion always, the trash exclusion unless `include_trash` is true, and the sent exclusion unless `include_sent` is true. The translation SHALL NOT substitute `contains` for a qualifier it does not recognize. A text value SHALL match literally: `%`, `_` and the escape character in it SHALL each be escaped as a Unicode scalar, so that one followed by a combining mark is still escaped. The exclusions go by the mailbox a message is in, so the result can hold messages Mail does not show in that smart mailbox (observed: drafts, and Gmail messages that are sent mail only by their label); the tool description SHALL say so. Every mailbox of an account that the Envelope Index holds and Mail's account list does not SHALL be excluded, because Mail does not show the messages of an account it no longer has; the tool description SHALL say so. Mailboxes of the On My Mac store, which is not an account in Mail's list, SHALL be kept. An empty account list SHALL NOT be read as Mail having no accounts: like a list that cannot be read, it is not established and the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

The call SHALL fail, returning no messages, with the first of these that applies, checked in this order:

1. `SMART_MAILBOX_NOT_FOUND` when no smart mailbox has the `id`.
2. `SMART_MAILBOX_NOT_EVALUABLE` when the smart mailbox is not evaluable. The message SHALL name every criterion that cannot be translated, each with its position in `criteria` and the reason, and SHALL say when the shape is not standard. No Apple Event SHALL be sent in this case.
3. `ENVELOPE_INDEX_UNAVAILABLE` when the Envelope Index cannot be opened.
4. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a mailbox that an applicable exclusion needs cannot be established. For each account Mail lists, a needed role is established only when Mail names a mailbox for it and confirms exactly one Envelope Index mailbox as that role. Mail naming no mailbox for the role, and an index with no candidate for the named mailbox, are not established, because the name read cannot tell a missing mailbox from a failed read and the candidate search skips mailboxes it cannot verify. The account list is established only when every record Mail returns for it can be read; a list with a record that cannot be read is not established.
5. The query's own error, stating that no messages were returned, when the query fails.
6. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a message matching the criteria is in a mailbox whose junk, trash or sent role was not established: a mailbox row whose URL cannot be decoded, or a message with no mailbox row. The message SHALL give the number of such messages. A message in such a mailbox that does not match the criteria SHALL NOT cause this failure.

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
| cannot be read | any mailbox | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| empty | any mailbox | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| has a record with an empty account name | any mailbox | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |


<!-- @trace
source: idd-763-fix1-accounts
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


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Act only on the windows the call bound

While filling the editor the server SHALL act only on the viewer window in which it selected the target and on the editor panel it found after pressing the menu item, each compared by Accessibility element identity. It SHALL close only a viewer window it opened itself. When the panel it bound is no longer present, the server SHALL NOT fill or confirm another panel, and the call SHALL fail with `UI_NOT_FOUND`. When Mail does not answer a read of its windows, their identifiers or their sheets, the server SHALL treat the state as unknown: before any menu item is pressed the call SHALL fail with `UI_NOT_FOUND` without pressing anything, and after the default button was pressed a window that cannot be read SHALL NOT count as a closed editor.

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

##### Example: unreadable window contents

| Mail does not answer for | when | Result |
| ------------------------ | ---- | ------ |
| the viewer window's children | before anything is pressed | `UI_NOT_FOUND` saying Mail did not answer; nothing pressed |
| the viewer window's children | after a default button press that Mail ignored | not confirmed, the error says the editor stayed open, the editor is cancelled |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Check the target and the time limit immediately before confirming

Immediately before pressing the editor's default button, the server SHALL, for an update, read the store again and cancel with `UI_MISMATCH` when the target cannot be read, is no longer in the store, is now inside a folder or differs from what was read before the editor opened, or now shares its name with another smart mailbox; the message SHALL name the target's id. It SHALL then check the call's time limit and, when the limit has run out, cancel without pressing the default button.

#### Scenario: Target changed while the editor was open

- **WHEN** the target of an update is renamed in the store after the editor opened and before the default button is pressed
- **THEN** the server presses the cancel button, the default button is not pressed, and the call fails with `UI_MISMATCH` naming the target's id

#### Scenario: Time limit runs out before the default button

- **WHEN** reading the editor's default button takes longer than the time left for the call
- **THEN** the default button is not pressed, the editor is cancelled, and the failure states the time limit

##### Example: target changed before confirming

| store when checked | Result |
| ------------------ | ------ |
| the target as read before the editor opened | the default button is pressed |
| the target renamed | cancelled, `UI_MISMATCH` naming the id |
| the target with an added criterion that is not editable | cancelled, `UI_MISMATCH` naming the id |
| another smart mailbox with the target's name | cancelled, `UI_MISMATCH` naming the id |
| no entry with the target's id | cancelled, `UI_MISMATCH` naming the id |

##### Example: deadline before confirming

| time limit | reading the default button takes | Result |
| ---------- | -------------------------------- | ------ |
| 90 seconds | 120 seconds | default button not pressed, nothing saved, editor cancelled, the failure says `within 90 seconds` |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Treat an explicit null as a value

`create_smart_mailbox` and `update_smart_mailbox` SHALL NOT read an explicit JSON null as an omitted argument. A null `include_sent` or `include_trash` SHALL fail with `INVALID_DEFINITION` naming the argument. A null `qualifier` or `value` in a criterion SHALL be checked as a qualifier or value that is present. An argument name the tool does not define SHALL fail with `INVALID_DEFINITION` naming it. In each case Mail SHALL NOT be activated.

#### Scenario: Null include option

- **WHEN** `create_smart_mailbox` is called with `include_trash` set to null
- **THEN** the call fails with `INVALID_DEFINITION` naming `include_trash`, and the editor is not filled

##### Example: explicit null

| argument | Result |
| -------- | ------ |
| `include_trash`: null | `INVALID_DEFINITION` naming `include_trash` |
| `include_trashed`: null | `INVALID_DEFINITION`: unknown argument `include_trashed` |
| `flagged` with `qualifier`: null | `INVALID_DEFINITION`: `criteria[0]`: `flagged` takes no qualifier |
| `has_attachment` with `value`: null | `INVALID_DEFINITION`: `criteria[0]`: `has_attachment` takes no value |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Run one smart mailbox write at a time

Within one server process, `create_smart_mailbox` and `update_smart_mailbox` SHALL run one at a time: a call that arrives while another is between reading the store and finishing its read-back SHALL wait for it, so that each call compares the store with the state its own write left.

#### Scenario: Two creates with the same name

- **WHEN** two `create_smart_mailbox` calls with the same name arrive at the same time
- **THEN** each result carries `verified: true` and its own `id`

##### Example: concurrent writes

| calls | Result |
| ----- | ------ |
| two creates named `測試-763-a` started together | both `verified: true`, ids `NEW-1` and `NEW-2` |


<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->

---
### Requirement: Offer incomplete interface languages for recognition only

The languages compared with the open field menu SHALL include every language in Mail's tables that names the four probe items, including a language that lacks a name for another item this capability uses; a language without a probe name SHALL be left out, because the field menu can never match it. When the field menu matches a language that lacks a name, alone or together with another language, the server SHALL press the cancel button and fail with `LOCALIZATION_UNRESOLVED` without choosing any menu entry. When no language in the tables names every item, the call SHALL fail with `LOCALIZATION_UNRESOLVED` before opening anything.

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

<!-- @trace
source: idd-763-fix1
updated: 2026-12-17
code:
  - .spectra.yaml
-->