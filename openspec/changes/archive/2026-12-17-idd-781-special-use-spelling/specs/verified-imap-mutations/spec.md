## ADDED Requirements

### Requirement: The special-use listing is asked only when the library sends the query

The direct transport SHALL treat a server as advertising SPECIAL-USE when a capability equals `SPECIAL-USE` without regard to ASCII letter case. It SHALL call the IMAP library's special-use listing only when the capability is spelled exactly `SPECIAL-USE`, because the library sends the query only for that spelling and otherwise infers mailbox roles from mailbox names. When the server advertises SPECIAL-USE in any other spelling, the direct transport SHALL NOT call the listing and SHALL refuse the operation that needed it before any write, for the Trash mailbox, the drafts mailbox and the sent mailbox alike. The refusal SHALL say that the capability's spelling is the reason. A mailbox SHALL NOT be chosen for a role because of its name.

#### Scenario: The capability is advertised in another letter case

- **WHEN** the server's capabilities hold `Special-Use` and an operation needs the Trash, drafts or sent mailbox
- **THEN** the operation is refused before any write and no special-use listing is requested

##### Example: Spelling of the capability

- **GIVEN** a server whose plain listing marks no mailbox and lists mailboxes named `Trash` and `Drafts`, with message UID 501 in INBOX

| Capability as the server spells it | Operation | Result |
| --- | --- | --- |
| `Special-Use` | deletion of UID 501 | refused, no `UID MOVE`, no `LIST … RETURN (SPECIAL-USE)` |
| `Special-Use` | find the drafts mailbox | refused; the refusal names the capability's spelling; no `LIST … RETURN (SPECIAL-USE)` |
| (absent) | deletion of UID 501 | refused, no `UID MOVE`, no `LIST … RETURN (SPECIAL-USE)` |

- **WHEN** the direct transport performs the operation
- **THEN** the result is the one in the row's last column

##### Example: Which spellings count

| Capability text | Advertised | Listing may be asked |
| --- | --- | --- |
| `SPECIAL-USE` | yes | yes |
| `Special-Use` | yes | no |
| `special-use` | yes | no |
| `SPECIAL-USE=1` | no | no |
| `IMAP4rev1` | no | no |

- **WHEN** the capability text is classified
- **THEN** the two answers are the ones in the row
