## ADDED Requirements

### Requirement: Trash uniqueness covers the plain and the special-use listings

When a deletion needs the Trash mailbox, the direct path SHALL read the server's capabilities. When the server advertises SPECIAL-USE, the direct path SHALL ask for the special-use mailboxes and SHALL judge uniqueness on the union of the mailboxes marked `\Trash` in the plain listing and in the special-use listing, with names compared scalar by scalar. More than one distinct mailbox in that union SHALL be refused before any write. A capability read that fails, or a special-use request that fails on a server that advertises SPECIAL-USE, SHALL be refused before any write. A server that does not advertise SPECIAL-USE SHALL NOT be asked for its special-use mailboxes.

#### Scenario: A second Trash appears only in the special-use listing

- **WHEN** the plain listing marks one mailbox `\Trash` and the special-use listing marks a different mailbox `\Trash`
- **THEN** the deletion is refused and no `UID MOVE` is issued

##### Example: Trash marks across the two listings

- **GIVEN** a server that advertises SPECIAL-USE, with message UID 501 in INBOX

| Plain listing marks `\Trash` | Special-use listing | Result |
| --- | --- | --- |
| Bin | marks Archive | refused, no `UID MOVE` |
| Bin | marks Bin | `UID MOVE 501 Bin` |
| none | request fails | refused, no `UID MOVE` |

- **WHEN** `delete_email` is called with `transport: "imap"` for that message
- **THEN** the result is the one in the row's last column
