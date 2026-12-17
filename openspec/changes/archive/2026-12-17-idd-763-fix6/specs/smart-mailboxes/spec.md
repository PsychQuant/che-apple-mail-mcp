## MODIFIED Requirements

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

### Requirement: List the messages of a smart mailbox

`list_smart_mailbox_messages` SHALL take an `id` and an optional `limit`, an integer from 1 to 500 with a default of 50 (any other value SHALL be refused as an invalid parameter before anything is read), and SHALL return `messages`, `truncated` and `evaluation`, whose only value is `"sqlite"`. It SHALL evaluate the smart mailbox as an Envelope Index query and SHALL NOT open, select or change anything in Mail's windows. A smart mailbox is evaluable when it has the standard shape and every criterion is one of `from`, `any_recipient`, `subject`, `date_received`, `date_last_viewed`, `flagged`, `read_status`, `has_attachment` with a qualifier this capability supports. The query SHALL apply the junk exclusion always, the trash exclusion unless `include_trash` is true, and the sent exclusion unless `include_sent` is true. The translation SHALL NOT substitute `contains` for a qualifier it does not recognize. A date criterion "in the last N days" SHALL match a date at or after the start of the local day that lies N minus 1 days before today, a week counting as 7 days; it has no upper bound, so a date after now matches. This range is the server's reading of the criterion; what Mail shows for dates at the edges and in the future was not calibrated, and a difference there is a known limit. A text value SHALL match literally: `%`, `_` and the escape character in it SHALL each be escaped as a Unicode scalar, so that one followed by a combining mark is still escaped. The exclusions go by the mailbox a message is in, so the result can hold messages Mail does not show in that smart mailbox (observed: drafts, and Gmail messages that are sent mail only by their label); the tool description SHALL say so. Every mailbox of an account that the Envelope Index holds and Mail's account list does not SHALL be excluded, because Mail does not show the messages of an account it no longer has; the tool description SHALL say so. Mailboxes of the On My Mac store (URL scheme `local`), which is not an account in Mail's list, SHALL be kept, also when their URL carries the same id as mailboxes of an account Mail no longer lists. Mail's account list SHALL be read only when the Envelope Index holds a mailbox of an account other than the On My Mac store; when it holds On My Mac mailboxes only, no account's role can apply and Mail SHALL NOT be asked anything. When the list is read, an empty list SHALL NOT be taken as Mail having no accounts: like a list that cannot be read, it is not established and the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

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

