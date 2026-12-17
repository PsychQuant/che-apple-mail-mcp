## ADDED Requirements

### Requirement: Use configured mailbox roles and the Mail access policy for the exclusions

For each account whose mailboxes the Envelope Index holds, `list_smart_mailbox_messages` SHALL take a needed role (junk always; trash and sent as the definition asks) from `mailbox-roles.json` when that file gives the account a path for the role. A configured path SHALL match exactly one Envelope Index mailbox of the account on the same reading of the index the other roles are established on; a mailbox of the On My Mac store that carries the account's id does not count. Zero or several matches, and a `mailbox-roles.json` that cannot be used, SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

Mail SHALL be asked only for the roles the configuration leaves open, in the way the listing requirement describes. When every needed role of every such account is configured, Mail SHALL NOT be asked anything, its account list included. Under `CHE_MAIL_APP_ACCESS=never` Mail SHALL NOT be asked at all: a role the configuration leaves open SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, naming the accounts and roles to configure. A role that is not established SHALL never be left out of the query.

The result SHALL carry `exclusion_source`: `local` when the index holds On My Mac mailboxes only, `configured` when every role came from `mailbox-roles.json`, `mail` when every role came from Mail, and `mixed` otherwise.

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

## MODIFIED Requirements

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
