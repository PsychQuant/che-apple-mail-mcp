## MODIFIED Requirements

### Requirement: Trash uniqueness covers the plain and the special-use listings

When a deletion needs the Trash mailbox, the direct path SHALL read the server's capabilities. When the special-use listing may be asked for (the capabilities hold the exact text `SPECIAL-USE`), the direct path SHALL ask for the special-use mailboxes and SHALL judge uniqueness on the union of the mailboxes marked `\Trash` in the plain listing and in the special-use listing, with names compared scalar by scalar. More than one distinct mailbox in that union SHALL be refused before any write. A capability read that fails, or a special-use request that fails, SHALL be refused before any write, also when the plain listing marks exactly one mailbox. A server whose capabilities hold SPECIAL-USE only in another letter case SHALL be refused as the requirement on the special-use listing states, also when the plain listing marks exactly one mailbox. A server that does not advertise SPECIAL-USE in any letter case SHALL NOT be asked for its special-use mailboxes.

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

### Requirement: The special-use listing is asked only when the library sends the query

The direct transport SHALL call the IMAP library's special-use listing only when the server's capabilities hold the exact text `SPECIAL-USE`, because the library sends the query only for that spelling and otherwise infers mailbox roles from mailbox names. When the capabilities hold that exact text, the listing may be asked for whatever other spellings are also present. When the capabilities hold SPECIAL-USE only in another ASCII letter case, the direct transport SHALL NOT call the listing and SHALL refuse the operation that would have needed it, before any write. A deletion needs the listing whenever it needs the Trash mailbox. A lookup of the drafts mailbox or the sent mailbox needs it only when the plain listing marks no mailbox for that role; a plain listing that marks the role decides without the capabilities being read. The refusal SHALL say that the capability's letter case is the reason and SHALL hold no mailbox name. A capability read that fails SHALL be refused with its own reason, not with the letter-case reason. A mailbox SHALL NOT be chosen for a role because of its name.

#### Scenario: The capability is advertised in another letter case

- **WHEN** the server's capabilities hold `Special-Use` and not `SPECIAL-USE`, and an operation needs the special-use listing
- **THEN** the operation is refused before any write, the refusal names the capability's letter case, and no special-use listing is requested

##### Example: Spelling of the capability

- **GIVEN** a server with message UID 501 in INBOX that lists mailboxes named `Trash` and `Drafts`

| Capabilities | Plain listing marks | Operation | Result |
| --- | --- | --- | --- |
| hold `Special-Use` | nothing | deletion of UID 501 | refused for the letter case, no `UID MOVE`, no `LIST … RETURN (SPECIAL-USE)` |
| hold `Special-Use` | Bin as `\Trash` | deletion of UID 501 | refused for the letter case, no `UID MOVE` |
| hold `Special-Use` | nothing | find the drafts mailbox | refused for the letter case; no mailbox name in the refusal |
| cannot be read | nothing for drafts | find the drafts mailbox | refused because the capabilities could not be read; the letter case is not named |
| hold no SPECIAL-USE | nothing | deletion of UID 501 | refused without the letter-case reason, no `UID MOVE` |

- **WHEN** the direct transport performs the operation
- **THEN** the result is the one in the row's last column

##### Example: Which spellings count

| Capability texts | Special-use listing |
| --- | --- |
| `SPECIAL-USE` | may be asked |
| `Special-Use` | refused for the letter case |
| `special-use` | refused for the letter case |
| `special-use` and `SPECIAL-USE` | may be asked |
| `SPECIAL-USE=1` | not advertised |
| `IMAP4rev1` | not advertised |

- **WHEN** the capability texts are classified
- **THEN** the answer is the one in the row
