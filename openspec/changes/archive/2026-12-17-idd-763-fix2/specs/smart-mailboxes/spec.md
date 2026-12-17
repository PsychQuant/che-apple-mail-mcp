## ADDED Requirements

### Requirement: Treat a read Mail does not answer as unknown

Inside the editor and the sidebar, a read Mail does not answer SHALL NOT be taken as "not there". The children of the editor and of its criterion area, and the role of each of them, SHALL be readable for the criterion rows to be counted; a control that does not tell its role SHALL stop the run with `UI_MISMATCH`, because skipping it could leave an old criterion row uncounted. A checkbox or a menu entry that does not tell its title SHALL NOT be passed over when the wanted one is looked for. The Smart Mailboxes section SHALL tell whether it is expanded before the server expands it; when it does not, the call SHALL fail with `UI_NOT_FOUND` and the section SHALL be left as it is. A sidebar row that does not tell whether it is selected SHALL leave the previous selection unrecorded and SHALL NOT count as unselected when the target's selection is checked.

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

##### Example: unreadable sidebar state

| section | Mail does not answer for | Result |
| ------- | ------------------------ | ------ |
| expanded | whether it is expanded | `UI_NOT_FOUND`; not expanded or collapsed by the server; window state as before |

## MODIFIED Requirements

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

### Requirement: Verify the editor contents before confirming

After setting each control in the smart mailbox editor sheet (`AXIdentifier` `Mail.smartMailboxPanel`), the server SHALL read the control back and compare it with the expected value: popup buttons by displayed name, text fields by text, checkboxes by state. When any comparison fails, the server SHALL press the sheet's cancel button, located by its `AXCancelButton` attribute, and fail with `UI_MISMATCH`. The server SHALL press the sheet's default button, located by its `AXDefaultButton` attribute, only after every comparison has passed. When the editor opens with a prefilled criterion, the server SHALL overwrite it rather than keep it. A control that still shows its old value after it was operated MAY be operated again, at most 3 times in all; a control that shows any third value SHALL be a mismatch, and a text field that shows one SHALL NOT be set again. For a text field every read made while waiting for the value counts: a third value seen once cancels, even when the field shows the requested value afterwards. The default button SHALL be pressed at most once per call.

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
| the requested name | the name without its last character | `UI_MISMATCH`, the name field set once, cancelled, default button not pressed |
| the requested name | `zzz` for a moment, then the requested name | `UI_MISMATCH` naming `zzz`, the name field set once, default button not pressed |
| a criterion value | the value without its last character | `UI_MISMATCH`, the value field set once, cancelled, default button not pressed |

### Requirement: Read back the plist after every write

After confirming the editor, the server SHALL poll the plist every 0.25 seconds for at most 5 seconds. For a create it SHALL look for a MailboxID absent before the write whose name matches; a store whose plist file did not exist before the write SHALL count as holding no smart mailboxes, and a file still absent during polling SHALL count as not yet written. For an update it SHALL look at the same MailboxID, and SHALL keep polling while the stored definition still equals the one read before the write and differs from the request, because Mail may write the plist after the editor closes; a request equal to the definition read before the write SHALL be verified at once. When the entry is found the result SHALL carry `verified: true` if the stored definition equals the requested one and `verified: false` with a `diff` otherwise. When the time runs out the result SHALL carry `verified: "pending"`, with `id` null for a create and the target's id for an update, and SHALL tell the caller to confirm with `list_smart_mailboxes` whether the smart mailbox was created. A stored definition that is not in the standard shape this capability writes SHALL NOT be verified: its `diff` SHALL carry a line saying so, even when every criterion equals the request. When the default button was pressed but the editor was not seen to close, the server SHALL read the plist back the same way. When the plist then holds the requested definition the result SHALL carry `verified: true`, with `panel_left_open: true` when the editor could not be closed afterwards. When the plist holds an entry that differs from the request the call SHALL fail with the editor's error, naming the smart mailbox id and every difference, telling the caller to check `list_smart_mailboxes`, and still saying what was left in Mail's windows (the editor left open, the selection or the window not restored), because a save that was not seen to complete cannot be told from a change made by something else. When nothing matching appears it SHALL fail with the editor's error and tell the caller to check `list_smart_mailboxes`. The server SHALL NOT delete or revert a smart mailbox in any of these cases.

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

##### Example: unconfirmed save that differs

| editor after the default button | plist | windows afterwards | Result |
| ------------------------------- | ----- | ------------------ | ------ |
| stayed open | a new entry of the requested name with 2 of the 3 criteria | editor still open, selection and window not restored | the error names the entry's id and the difference, says the editor is still open, and carries `selection_restored: false` and `ui_restored: false` in its text |

### Requirement: List the messages of a smart mailbox

`list_smart_mailbox_messages` SHALL take an `id` and an optional `limit` (default 50, maximum 500) and SHALL return `messages`, `truncated` and `evaluation`, whose only value is `"sqlite"`. It SHALL evaluate the smart mailbox as an Envelope Index query and SHALL NOT open, select or change anything in Mail's windows. A smart mailbox is evaluable when it has the standard shape and every criterion is one of `from`, `any_recipient`, `subject`, `date_received`, `date_last_viewed`, `flagged`, `read_status`, `has_attachment` with a qualifier this capability supports. The query SHALL apply the junk exclusion always, the trash exclusion unless `include_trash` is true, and the sent exclusion unless `include_sent` is true. The translation SHALL NOT substitute `contains` for a qualifier it does not recognize. A text value SHALL match literally: `%`, `_` and the escape character in it SHALL each be escaped as a Unicode scalar, so that one followed by a combining mark is still escaped. The exclusions go by the mailbox a message is in, so the result can hold messages Mail does not show in that smart mailbox (observed: drafts, and Gmail messages that are sent mail only by their label); the tool description SHALL say so. Every mailbox of an account that the Envelope Index holds and Mail's account list does not SHALL be excluded, because Mail does not show the messages of an account it no longer has; the tool description SHALL say so. Mailboxes of the On My Mac store, which is not an account in Mail's list, SHALL be kept. Mail's account list SHALL be read only when the Envelope Index holds a mailbox of an account other than the On My Mac store; when it holds On My Mac mailboxes only, no account's role can apply and Mail SHALL NOT be asked anything. When the list is read, an empty list SHALL NOT be taken as Mail having no accounts: like a list that cannot be read, it is not established and the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

The call SHALL fail, returning no messages, with the first of these that applies, checked in this order:

1. `SMART_MAILBOX_NOT_FOUND` when no smart mailbox has the `id`.
2. `SMART_MAILBOX_NOT_EVALUABLE` when the smart mailbox is not evaluable. The message SHALL name every criterion that cannot be translated, each with its position in `criteria` and the reason, and SHALL say when the shape is not standard, next to the criteria it names when both apply. No Apple Event SHALL be sent in this case.
3. `ENVELOPE_INDEX_UNAVAILABLE` when the Envelope Index cannot be opened.
4. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a mailbox that an applicable exclusion needs cannot be established. For each account Mail lists that has a mailbox in the Envelope Index, a needed role is established only when Mail names a mailbox for it and confirms exactly one Envelope Index mailbox as that role. Mail naming no mailbox for the role, and an index with no candidate for the named mailbox, are not established, because the name read cannot tell a missing mailbox from a failed read and the candidate search skips mailboxes it cannot verify. The account list is established only when every record Mail returns for it can be read; a list with a record that cannot be read is not established.
5. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a mailbox row whose role was established is, when the messages are read, gone, no longer decodable, or holding another URL than the one it was classified with. A row id alone SHALL NOT be taken as the same mailbox.
6. `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` when a message matching the criteria is in a mailbox whose junk, trash or sent role was not established: a mailbox row whose URL cannot be decoded, a message with no mailbox row, or a message with no mailbox at all. The count SHALL be taken over the criteria alone, without the exclusions, and the message SHALL give the number of such messages. A message in such a mailbox that does not match the criteria SHALL NOT cause this failure.
7. The query's own error, stating that no messages were returned, when a read fails or SQLite refuses to bind a value.

The checks of steps 5 and 6 and the read of the messages SHALL run in one SQLite read transaction, so that they see the same state of the index.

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
| cannot be read, and the index holds On My Mac mailboxes only | the Outbox of the On My Mac store | returned; Mail is asked nothing |

##### Example: classified mailbox changed

| classified mailbox row | when the messages are read | Outcome |
| ---------------------- | -------------------------- | ------- |
| rows 1 to 4, each with its URL | unchanged; a matching message sits in row 9, never classified | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 matching message |
| row 9 | no such row | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |
| row 1, classified as `…/Archive` | holds `…/INBOX` | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` for 1 changed mailbox |

##### Example: value SQLite cannot bind

| value | SQLite's length limit | Outcome |
| ----- | --------------------- | ------- |
| 60 characters in one of two `from contains` criteria, match any | 40 | the call fails with the bind error; no messages from the other criterion |

##### Example: criterion and shape both named

| stored smart mailbox | Message of `SMART_MAILBOX_NOT_EVALUABLE` |
| -------------------- | ---------------------------------------- |
| no junk exclusion; criteria `from`, then `entire_message` | names `criteria[1]`: `entire_message`, then the non-standard shape |

### Requirement: Keep malformed store entries listed and read-only

When reading a smart mailbox from the plist, the server SHALL NOT drop or reinterpret an entry it cannot read as a criterion. An entry of the user criteria that is not a dictionary SHALL be listed as a criterion with `field: null` and null raw values. A `Qualifier` or `Expression` that is present with a type other than string SHALL make its criterion raw; only an absent `Qualifier` SHALL mean the default qualifier. A stored text value containing a control character SHALL make its criterion raw, because the editor cannot hold it. An entry of `MailboxCriteria` that is not a dictionary, and an outer predicate other than the ones the standard shape has, SHALL be listed after the user criteria. In each of these cases the smart mailbox SHALL be `editable: false`.

An exclusion (`NotInJunkMailbox`, `NotInTrashMailbox`, `NotInASpecialMailbox` of type 3) and the user-criteria wrapper SHALL count as such only in the shape Mail writes: the fields `Header`, `CriterionUniqueId` and `Name` as strings, plus `SpecialMailboxType` as an integer on the sent exclusion, and `AllCriteriaMustBeSatisfied` as a boolean and `Criteria` as a list on the wrapper. One with any other field, or a field of another type, SHALL be listed as a raw criterion and SHALL NOT switch an include option. A criterion SHALL likewise hold only the fields of its kind. A plist boolean SHALL NOT be read as a number, nor a number as a boolean. A stored text value that is blank SHALL make its criterion raw.

The store as a whole SHALL be refused with `SMART_MAILBOX_STORE_UNREADABLE` when two smart mailboxes share one id, when an entry is not a dictionary, when an entry with criteria has no id or no name, or when an entry's children are not a list: an id is how every tool names a smart mailbox, and a listing with a hole would pass for the whole store.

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
| a wrapper whose `AllCriteriaMustBeSatisfied` is the number 1 | not standard, not editable |
| a wrapper with an `Expression` | not editable |

##### Example: plist scalar types

| stored | Result |
| ------ | ------ |
| a date criterion with `DateIsRelative` true and `DateUnitType` 1 | `in_last` 7 days |
| the same with `DateUnitType` true | not an editable criterion |
| the same with `DateIsRelative` 1 | not an editable criterion |
| the same with `DateUnitType` 1.5 | not an editable criterion |
| `from` with a `DateUnitType`; `ContainsAttachments` with an unknown field; `from` with a numeric `CriterionUniqueId` | not an editable criterion |
| `MailboxAllCriteriaMustBeSatisfied` the number 1 | smart mailbox not editable |

##### Example: store entries that cannot be identified

| store | Result |
| ----- | ------ |
| a smart mailbox with id `A`, and another with id `A` inside a folder | `SMART_MAILBOX_STORE_UNREADABLE`: 2 smart mailboxes share the id A |
| an entry whose name is a number; an entry with criteria and no id; an entry that is a string | `SMART_MAILBOX_STORE_UNREADABLE` |
| an entry whose children are a string | `SMART_MAILBOX_STORE_UNREADABLE` |

### Requirement: Act only on the windows the call bound

While filling the editor the server SHALL act only on the viewer window in which it selected the target and on the editor panel it found after pressing the menu item, each compared by Accessibility element identity. Once the panel is bound, whether Mail still shows it SHALL be decided by looking for that element among Mail's windows and their sheets, without reading an identifier.

Before opening a viewer window the server SHALL read Mail's windows and their identifiers; when Mail does not answer, the call SHALL fail with `UI_NOT_FOUND` and no menu item SHALL be pressed. After pressing the new-viewer menu item it SHALL read the viewers again half a second after the first one appears. Exactly one viewer is taken as the one this call opened. With more than one, none SHALL be used or closed, the call SHALL fail with `UI_NOT_FOUND` and the result SHALL carry `ui_restored: false`. A viewer that was asked for and never identified, because it appeared after the wait, SHALL also end in `ui_restored: false`. The server SHALL close only a viewer it identified as its own.

Element identity does not say who opened a window. A single viewer, or a single editor panel, that appears after the server's press is taken as the call's own; a window the user opens in that moment, while Mail ignores the server's press, cannot be told apart. This limit is accepted.

When the panel it bound is no longer present, the server SHALL NOT fill or confirm another panel, and the call SHALL fail with `UI_NOT_FOUND`. When Mail does not answer a read of its windows, their identifiers, their sheets or a sheet's identifier, the server SHALL treat the state as unknown: before any menu item is pressed the call SHALL fail with `UI_NOT_FOUND` without pressing anything, and after the default button was pressed a window that cannot be read SHALL NOT count as a closed editor.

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

##### Example: unreadable window contents

| Mail does not answer for | when | Result |
| ------------------------ | ---- | ------ |
| the viewer window's children | before anything is pressed | `UI_NOT_FOUND` saying Mail did not answer; nothing pressed |
| the viewer window's children | after a default button press that Mail ignored | not confirmed, the error says the editor stayed open, the editor is cancelled |
| the window list, from the second read on | after the busy check | `UI_NOT_FOUND` saying Mail did not answer; nothing pressed |
| the editor panel's identifier | after a default button press that Mail ignored | not confirmed, the error says the editor stayed open, the editor is found by identity and cancelled |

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

### Requirement: Offer incomplete interface languages for recognition only

The languages compared with the open field menu SHALL include every language in Mail's tables that names the four probe items, including a language that lacks a name for another item this capability uses; a language without a probe name SHALL be left out, because the field menu can never match it. A table entry that is blank SHALL count as no name: it names nothing, and it would match a menu entry whose title is empty. When the field menu matches a language that lacks a name, alone or together with another language, the server SHALL press the cancel button and fail with `LOCALIZATION_UNRESOLVED` without choosing any menu entry. When no language in the tables names every item, the call SHALL fail with `LOCALIZATION_UNRESOLVED` before opening anything.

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
