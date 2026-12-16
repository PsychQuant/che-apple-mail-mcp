## MODIFIED Requirements

### Requirement: Trash uniqueness covers the plain and the special-use listings

When a deletion needs the Trash mailbox, the direct path SHALL read the server's capabilities. When the server advertises SPECIAL-USE, the direct path SHALL ask for the special-use mailboxes and SHALL judge uniqueness on the union of the mailboxes marked `\Trash` in the plain listing and in the special-use listing, with names compared scalar by scalar. More than one distinct mailbox in that union SHALL be refused before any write. A capability read that fails, or a special-use request that fails on a server that advertises SPECIAL-USE, SHALL be refused before any write, also when the plain listing marks exactly one mailbox. A server that does not advertise SPECIAL-USE SHALL NOT be asked for its special-use mailboxes.

#### Scenario: A second Trash appears only in the special-use listing

- **WHEN** the plain listing marks one mailbox `\Trash` and the special-use listing marks a different mailbox `\Trash`
- **THEN** the deletion is refused and no `UID MOVE` is issued

##### Example: Trash marks across the two listings

- **GIVEN** a server with message UID 501 in INBOX whose plain listing marks Bin `\Trash`

| Server advertises SPECIAL-USE | Capability read after the listing | Special-use listing | Result |
| --- | --- | --- | --- |
| yes | succeeds | marks Archive | refused, no `UID MOVE` |
| yes | succeeds | marks Bin | `UID MOVE 501` to `Bin` |
| yes | succeeds | request fails | refused, no `UID MOVE`; the request was sent |
| unknown | fails | not asked | refused, no `UID MOVE` |

- **WHEN** the direct path performs the deletion of that message (the operation `delete_email` runs with `transport: "imap"`)
- **THEN** the result is the one in the row's last column

##### Example: Names that only look alike stay distinct

- **GIVEN** the names `Café` written with one scalar for the last letter and `Café` written with `e` followed by a combining acute accent
- **WHEN** the two names are taken together for the uniqueness check
- **THEN** they count as two mailboxes
