## MODIFIED Requirements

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
