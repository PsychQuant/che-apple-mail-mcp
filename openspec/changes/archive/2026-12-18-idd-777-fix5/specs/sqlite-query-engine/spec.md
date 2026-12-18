## MODIFIED Requirements

### Requirement: list_emails and get_unread_count scope the local read by account_id

When `list_emails` or `get_unread_count` is given a non-empty `account_id`, the local read SHALL return only rows of the account with exactly that identifier, whatever `account_name` says and whichever accounts share that display name. The identifier SHALL be compared as written with the account part of the mailbox URL, the text between `://` and the next `/`: `%` and `_` in it SHALL NOT match other characters, another letter case is another identifier, and an identifier whose bytes hold a `/` names no account, also when a combining mark follows the slash. A mailbox whose URL has no `://`, and a mailbox of the On My Mac store (URL scheme `local` in any letter case) that carries the identifier, are not mailboxes of the account. An empty or absent `account_id` SHALL leave the scope to `account_name`, as before: the account it resolves to is matched as it was before this requirement, ASCII case folded. `list_mailboxes` follows the same two rules: an `account_id` the caller gave is compared exactly, and one the server resolved from `account_name` is matched as before. When the mailbox is not found in the account that `account_id` names, `list_emails` SHALL report that from the local read and SHALL NOT ask Mail for the same mailbox.

#### Scenario: Two accounts share a display name

- **WHEN** two accounts have the same display name and the call carries the `account_id` of one of them
- **THEN** the result holds only that account's messages or unread count

##### Example: Same display name, two accounts

- **GIVEN** accounts `UUID-A` and `UUID-B`, both shown as `Shared`, each with an `INBOX`: `UUID-A` holds the message with subject `from A` and 3 unread, `UUID-B` holds `from B` and 5 unread

| Read | `account_name` | `account_id` | Result |
| --- | --- | --- | --- |
| messages of `INBOX` | `Shared` | `UUID-A` | `from A` only |
| messages of `INBOX` | `Shared` | `UUID-B` | `from B` only |
| messages of `INBOX` | `Other name` | `UUID-B` | `from B` only |
| unread of `INBOX` | `Shared` | `UUID-A` | 3 |
| unread of `INBOX` | `Shared` | `UUID-B` | 5 |
| unread, no mailbox | `Shared` | `UUID-B` | 5 |
| messages of `INBOX` | `Shared` | `UUID-_` | no message of either account |
| unread of `INBOX` | `Shared` | `UUID-%` | not 3, not 5 and not 8 |

- **WHEN** the local read runs with the row's arguments
- **THEN** the result is the one in the last column
