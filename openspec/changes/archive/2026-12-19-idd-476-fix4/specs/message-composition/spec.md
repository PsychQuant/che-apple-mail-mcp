## MODIFIED Requirements

### Requirement: Draft display-name recipients are filled through AX-addressed fields

This requirement governs the GUI path. When `create_draft` takes the GUI path (the direct write of Requirement: Direct-write draft path is off, ineligible, or did not create the draft), or `update_draft`, which reuses its mechanism, receives a `to`, `cc`, or `bcc` list in which any entry carries a display name (`Name <addr>`), the system SHALL omit that entire list from the `mailto:` URL and SHALL fill it through the compose window's GUI. For each such list the system SHALL locate the address field by its Accessibility identifier — `Mail.toField`, `Mail.ccField`, or `Mail.bccField` — set keyboard focus on that field, paste the comma-joined recipient list from the clipboard, and press Tab to commit the tokens. The system SHALL NOT locate a field by Tab order and SHALL NOT assign the list through the field's AX value.

The field lookup SHALL be polled (the AX tree settles for a beat after the window opens) rather than judged on a single probe. After committing, the system SHALL read the field's child token elements and SHALL require (a) the token count to equal the number of recipients in that list and (b) for each recipient that carries a display name, that token's AX value to equal the display name. A bare address's token value SHALL NOT be compared: Mail renders an address that has a Contacts card as the card's name, so the token text is not an invariant — cc and bcc addresses are verified by the post-save receipt; `to` addresses are not receipt-verified (the count gate is their only check). Any count mismatch, any named-token mismatch, and any field that cannot be located, SHALL abort before the save keystroke, close only the compose window this call opened, and fail the call naming the field and the mismatch.

A draft that the direct write creates fills no compose window, so no field is located or read back for it.

No executable check: the scope sentence adds no behaviour to the GUI path; that the direct write fills no window is checked by the direct-write tests, which run with no compose window at all.

#### Scenario: Named cc recipients become tokens in the Cc field

- **WHEN** `create_draft` takes the GUI path with `cc: ["王小明 <ming@example.com>", "b@example.com"]`
- **THEN** the compose window's `Mail.ccField` SHALL contain exactly two tokens
- **AND** the first token's AX value SHALL be `王小明`; the second token's value SHALL NOT be compared (it may render as a Contacts card name)
- **AND** the `mailto:` URL SHALL carry no `cc` parameter

#### Scenario: Missing address field aborts before save

- **WHEN** a display-name `cc` list is to be filled and no element with identifier `Mail.ccField` exists in the compose window
- **THEN** the call SHALL fail naming `Mail.ccField` as unlocatable
- **AND** no save keystroke SHALL be dispatched
- **AND** the compose window opened by this call SHALL be closed

#### Scenario: Token count mismatch aborts before save

- **WHEN** two named cc recipients are pasted and the `Mail.ccField` afterwards exposes one token
- **THEN** the call SHALL fail naming the expected count (2) and the observed count (1)
- **AND** no draft SHALL be created

##### Example: read-back expectations per recipient form

| Recipient as supplied | Expected token AX value |
| --- | --- |
| `王小明 <ming@example.com>` | `王小明` |
| `b@example.com` | (not compared — Mail may render a Contacts card name; the count still requires one token) |
| `"Doe, Jane" <jane@example.com>` | `Doe, Jane` |

### Requirement: Draft recipient receipt verifies addresses after save

When a draft was created through the GUI path with any display-name `cc` or `bcc` recipient, then after the save keystroke the system SHALL locate the new draft in the drafts mailbox by exact subject match (the same subject-match strategy as `update_draft`'s post-create id receipt — currently two independent reads; merging them is tracked in #409), read the address of every cc recipient and every bcc recipient, and compare each set with the addresses the caller supplied. When both sets match, the result SHALL include `recipients_verified: true`. When either set differs, or the draft cannot be located, the result SHALL include `recipients_verified: false` and a `recipients_diff` JSON object (`{"cc":{"expected":[…],"found":[…]},"bcc":{…}}`) listing, per field, the expected and found addresses; the draft SHALL be kept, and the call SHALL NOT be reported as failed. When the receipt script itself cannot run (timeout, Automation refusal, runtime error), the result SHALL include `recipients_verified: false` and `recipients_receipt: unavailable` with the reason, SHALL NOT claim the draft was not found, and SHALL NOT retry the failed script (only a not-found result is polled, because the save can land asynchronously). The AX token read-back and this receipt are both required: the read-back proves the fill landed, the receipt proves the addresses Mail stored.

`update_draft` SHALL gate its delete of the old draft on this receipt only after its post-create id receipt has confirmed the replacement exists: when the confirmed replacement's receipt reports a definitive mismatch, the old draft SHALL be kept and the result SHALL say `deleted_old: false` with a note that states what was observed, says the receipt identifies a draft by subject only, and SHALL NOT instruct the caller to delete anything; an unavailable or not-found receipt SHALL NOT gate the delete, and a phantom create SHALL keep being reported as unconfirmed rather than as a mismatch.

A draft created by Requirement: Direct-write draft path is not read back this way: its recipient rows are the ones the write recorded, and its result SHALL NOT include `recipients_verified`.

No executable check: the scope sentence adds no behaviour to the GUI path, and the direct write's result text is checked by its own tests (`DirectDraftPathOutcomeTests`).

#### Scenario: Receipt matches

- **WHEN** a draft was created through the GUI path with `cc: ["王小明 <ming@example.com>"]` and the saved draft's cc recipient address is `ming@example.com`
- **THEN** the result SHALL include `recipients_verified: true`

#### Scenario: Receipt differs but the draft is kept

- **WHEN** a draft was created through the GUI path with `bcc: ["甲 <a@example.org>", "乙 <b@example.org>"]` and the saved draft's bcc recipient addresses are `a@example.org` only
- **THEN** the result SHALL include `recipients_verified: false`
- **AND** `recipients_diff.bcc.expected` SHALL be `["a@example.org", "b@example.org"]` and `recipients_diff.bcc.found` SHALL be `["a@example.org"]`
- **AND** the draft SHALL NOT be deleted

#### Scenario: Receipt script fails — reported as unavailable, not as absence

- **WHEN** the receipt script of a draft created through the GUI path throws (for example the 45 s AppleScript deadline)
- **THEN** the result SHALL include `recipients_verified: false` and `recipients_receipt: unavailable`
- **AND** the result SHALL NOT say the draft was not found
- **AND** the script SHALL NOT be re-run

#### Scenario: update_draft keeps the old draft on a definitive mismatch

- **WHEN** `update_draft` created its replacement, its post-create id receipt confirmed a new id, and the confirmed replacement's recipient receipt reports a definitive mismatch
- **THEN** the old draft SHALL NOT be deleted
- **AND** the result SHALL include `deleted_old: false` and a note naming the recipient mismatch, stating that two drafts MAY exist and that the receipt identifies a draft by subject only

#### Scenario: update_draft reports a phantom create as unconfirmed, not as a mismatch

- **WHEN** `update_draft`'s post-create id receipt finds no new id (phantom create), even though the recipient receipt read a same-subject draft whose addresses differ from the request
- **THEN** the result SHALL say `deleted_old: false` with a "not confirmed" note
- **AND** SHALL NOT report a recipient mismatch

#### Scenario: Receipt not applicable to bare-address drafts

- **WHEN** a draft was created through the GUI path with `cc: ["b@example.com"]` and no display-name recipient in any list
- **THEN** the system SHALL NOT perform the recipient receipt
- **AND** the result SHALL NOT include `recipients_verified`

### Requirement: Direct-write draft path

When the environment variable `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`, `create_draft` SHALL first attempt to create the draft by writing it directly into Mail's local store (the Envelope Index and an `.emlx` file) and then asking Mail to upload it. When the variable is unset or has any other value, `create_draft` SHALL NOT attempt the direct write and its result SHALL carry no note about it.

Before writing anything, the system SHALL check eligibility. The call is ineligible, and SHALL take the GUI path, when any of the following holds. This list is closed; no other condition makes a call ineligible at this stage. The conditions SHALL be checked in this order, each across all entries it concerns, and the reason reported SHALL be that of the first condition that holds:

1. `format` is not `plain`.
2. `attachments` is non-empty.
3. `bcc` is non-empty. Mail's store keeps no Bcc recipient in its `recipients` table (no row of any type other than 0 and 1 was found when the store was read read-only on 2026-12-18, #476), so a Bcc recipient is not written directly.
4. `to` is empty.
5. A `to` or `cc` entry carries a display name that contains a control character (U+0000 to U+001F, or U+007F).
6. A `to` or `cc` entry, once its optional display name is removed, is not a plain addr-spec, or is longer than 254 octets, the SMTP path limit (RFC 5321 section 4.5.3.1.3); or its display name contains an ASCII comma outside a quoted string (#411: the GUI path refuses that form, and the direct write SHALL NOT accept what the GUI path refuses), or its display name is an empty quoted string (`"" <addr>`). Header folding cannot split an address, so the length is bounded here.
7. `subject` is empty.
8. `from_address` is absent or empty.
9. `from_address` is not a bare addr-spec.
10. `signature` has mode `named`. The direct write inserts no signature yet (#587), so a named one is applied on the GUI path. Mode `none` is what the direct write produces; mode `mail_default` is checked by gate (3).

After eligibility passes and before writing, the system SHALL also require all of the following, checked in this order, and SHALL take the GUI path at the first that fails: (1) Mail's version is 16.x and the macOS major version is 27; (2) `from_address` maps to exactly one Mail account; (3) when `signature` is `mail_default`, Mail's `AccountsMap.plist` lists no signature for that account (an unreadable list fails this gate), because a signature Mail would insert is not written directly; (4) the Envelope Index is readable; (5) the account's Drafts mailbox is identified and matched to a mailbox path in the index; (6) the store opens for writing; (7) the store's `messages` columns equal the verified set and every other table it writes has its required columns; (8) that Drafts path corresponds to exactly one mailbox row and its URL is an IMAP URL; (9) a sender address row already exists for `from_address` in that account. On each call, gate (2) SHALL read Mail's `AccountsMap.plist`, and gate (3) SHALL treat the signature list as unreadable while iCloud-synced signatures exist (Mail's `Signatures` folder in iCloud Drive) and SHALL otherwise read it from `AccountsMap.plist`; the exception is a server built with an account mapping (a test seam): then gate (2) SHALL answer from that mapping alone, and gate (3) SHALL treat the signature list as unreadable. A draft created by the direct write SHALL carry a disclosure that no signature was inserted.

The write SHALL record the recipients the way Mail records them. Each `to` and `cc` entry SHALL become one `recipients` row, and no recipient row SHALL replace another: a store whose `recipients` key would replace an earlier row of the same draft SHALL make the write fail before the upload request, and the call SHALL take the GUI path. Each row SHALL carry `type` 0 for a `to` entry and 1 for a `cc` entry, and `position` numbered from 0 across all `to` entries in the order given and then all `cc` entries in the order given. Each row SHALL point at the `addresses` row whose `address` equals the entry's address and whose `comment` equals the entry's display name, or the empty string when the entry has none; the write SHALL create that `addresses` row when none exists and SHALL NOT change an existing one. The `address` comparison SHALL follow the collation of the store's `address` column (Mail's is `NOCASE`, so case does not matter) and the `comment` comparison SHALL be exact, as Mail's own rows are; the write SHALL look up the row with exactly that `address` and `comment` (`comment` compared exactly even in a store whose column compares otherwise) before inserting one, SHALL insert only when no such row exists, and SHALL NOT add a second row for a pair that already has one; when the store refuses to insert the requested name and no row holds exactly that name, the write SHALL fail and the call SHALL take the GUI path; which spelling Mail uploads when the stored row differs only in case from the entry is part of the live check in #480. The address SHALL be stored without surrounding whitespace. The display name SHALL be stored as decoded text: without the surrounding quotes and quoted-pair escapes of the input, and not as RFC 2047 encoded words. The message SHALL carry a `To:` header naming every `to` entry and, when `cc` is non-empty, a `Cc:` header naming every `cc` entry, in the same order as the rows. A display name SHALL be written as given, quoted when it contains an RFC 5322 special, two spaces in a row, or a space at its start or end (a reader collapses or drops whitespace around unquoted words), only when it is made of printable ASCII, does not contain `=?`, and is at most 200 octets. Any other display name SHALL be written as RFC 2047 `B` encoded words of UTF-8, each holding at most 45 octets of the name, so that a reader decodes exactly the stored name; a single character longer than 45 octets SHALL be split between its Unicode scalars. No header line SHALL exceed 998 octets, and no line holding an encoded word SHALL exceed 76 characters. A header SHALL be folded only between mailboxes, between two encoded words of one name, and between an encoded name and its angle address, never inside an encoded word or an addr-spec. A list of bare addresses folds at the spaces after its commas, as before #476. A list with a display name that does not fit one line, or that holds an encoded name, SHALL put each mailbox on its own line, and an encoded name's angle address SHALL go on its own continuation line. A call whose `to` holds only bare addresses and whose `cc` is empty SHALL produce the same `To:` header as before #476 and no `Cc:` header.

Until #480 records a live check of a draft written this way, the `create_draft` tool description SHALL state that writing `cc` recipients and display names directly has not yet been run against a real Mail store, and SHALL name #480.

The write SHALL happen inside a single `BEGIN IMMEDIATE` transaction, with the `.emlx` file renamed into place inside that transaction. A failure during the write SHALL roll the transaction back and remove the file, and the call SHALL take the GUI path. The write SHALL record, as the directories it created, only the directory levels its own creation call made; a level that already existed, or that another process created first, SHALL NOT be recorded. When the write fails, and when a committed write is reversed, the system SHALL remove the recorded directories after the `.emlx` file, deepest first, removing a directory only while it is empty and without removing anything inside it. A recorded directory that no longer exists SHALL be skipped and the removal SHALL go on to the next level up; the removal SHALL stop at the first recorded directory that still exists and cannot be removed. When a removal fails for a reason other than the directory not being empty or no longer existing, the system SHALL write a line naming the directory and the reason to stderr. Removing those directories SHALL NOT change the error a failed write reports, and a directory that cannot be removed SHALL NOT make reversing the write fail.

After the write commits, the system SHALL ask Mail to upload the draft by toggling the draft's read status to unread and back to read. The upload request succeeds when that toggle completes without error. If it fails, the system SHALL reverse the write exactly and take the GUI path. If the write cannot be reversed because Mail has already uploaded the draft, the system SHALL report the draft as created and SHALL NOT take the GUI path. If it cannot be reversed for any other reason, the system SHALL report the draft as created with its upload pending, SHALL NOT claim that it was uploaded or when it will be, and SHALL NOT take the GUI path. Once the upload request has succeeded, the system SHALL NOT take the GUI path for that call, because doing so would create a second draft. A reversed direct write that continues on the GUI path is not a retry through a body-assigning path; Requirement: Runtime composing failures propagate without falling back continues to govern failures of the GUI path itself.

After the upload is confirmed, the system SHALL look at the draft's local read flag up to four times until it can be read. If a look shows the draft unread, the system SHALL re-assert its read status once and look again up to eight times. The tool result SHALL end with ` [note: the draft is uploaded but still shows as unread locally]` when no look after the re-assert shows it read but at least one shows it unread, and with ` [note: the draft is uploaded but its local read status could not be read]` when all four looks before any re-assert, or all eight looks after the re-assert, fail to read the flag. A look that fails to read the flag SHALL write a line naming `messages.read` and the cause to stderr; a look whose read works and finds no row for the draft SHALL NOT write to stderr. Either look counts as not able to read the flag.

The direct-write path SHALL NOT require Accessibility. It requires Full Disk Access, because it writes Mail's store, and Automation, because it toggles the draft's read status.

Whenever the call takes the GUI path after the direct write was attempted or found ineligible (other than the variable being unset), the tool result SHALL end with ` [experimental direct-write not used: <reason> — GUI path]`, where `<reason>` names the condition that failed.

#### Scenario: Variable unset leaves create_draft unchanged

- **WHEN** `create_draft` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` unset
- **THEN** the system SHALL NOT open the store for writing
- **AND** the tool result SHALL NOT contain `experimental direct-write`

#### Scenario: An ineligible call names its reason and writes nothing

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, no attachments, a non-empty `bcc`, and inputs the GUI path's preflight accepts
- **THEN** the system SHALL NOT open the store for writing
- **AND** the draft SHALL be created through the GUI path
- **AND** the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

#### Scenario: A failed upload request reverses the write

- **WHEN** the direct write commits and the request asking Mail to upload the draft fails before Mail has uploaded it
- **THEN** the system SHALL delete every row and the `.emlx` file the write created
- **AND** the system SHALL remove every directory the write created for the `.emlx` file that is still empty
- **AND** the draft SHALL be created through the GUI path

#### Scenario: No fallback after the upload request succeeds

- **WHEN** the upload request succeeds but the upload is not confirmed within the wait
- **THEN** the system SHALL NOT take the GUI path
- **AND** the tool result SHALL state that the draft is in Mail's Drafts with its upload pending

#### Scenario: A failed upload request that cannot be reversed is not reported as uploaded

- **WHEN** the upload request fails and reversing the write fails for a reason other than Mail having uploaded the draft
- **THEN** the system SHALL NOT take the GUI path
- **AND** the tool result SHALL state that the upload request failed and the write could not be reversed, and SHALL NOT state that the draft was uploaded

#### Scenario: Unreadable read status after the upload is reported as unknown

- **WHEN** the upload is confirmed, a look shows the draft unread, and every look after the re-assert fails to read the flag
- **THEN** the tool result SHALL end with ` [note: the draft is uploaded but its local read status could not be read]`

#### Scenario: A failed write removes the directories it created and keeps the rest

- **WHEN** the write fails after the `.emlx` file was placed, or while placing it after its directories were created
- **THEN** the system SHALL remove every directory level the write created for the file
- **AND** the system SHALL NOT remove a directory level that existed before the write
- **AND** the error the call reports SHALL be the error of the failed step

##### Example: a new hash block is removed after a later step fails
- **GIVEN** a Drafts store whose `Data` directory exists, and the next message row id 20000, so the file goes to `Data/0/2/Messages/20000.emlx`
- **WHEN** the write places the file and then fails at a later step with the error `no WriteTransactionGeneration`
- **THEN** `Data/0`, `Data/0/2` and `Data/0/2/Messages` no longer exist, `Data` still exists, and the write reports `no WriteTransactionGeneration`

##### Example: a failure while placing the file removes the new directories
- **GIVEN** the same store and row id
- **WHEN** placing the file fails after `Data/0/2/Messages` was created and before the file was written
- **THEN** `Data/0` no longer exists and `Data` still exists

#### Scenario: A directory that is not empty is kept

- **WHEN** the write fails, or a committed write is reversed, and a directory the write created now holds a file the write did not place
- **THEN** the system SHALL remove the `.emlx` file it placed
- **AND** the system SHALL keep that directory and every directory above it, together with the other file
- **AND** reversing a committed write SHALL NOT report a failure because of that directory

##### Example: another file in the new Messages directory survives a failed write
- **GIVEN** the write created `Data/0/2/Messages` and placed `20000.emlx` in it, and another file `20001.emlx` appeared in that directory
- **WHEN** the write fails at a later step
- **THEN** `20000.emlx` is removed, and `20001.emlx`, `Data/0/2/Messages`, `Data/0/2` and `Data/0` remain

##### Example: another file in the new Messages directory survives a reversal
- **GIVEN** a committed write that created `Data/0/2/Messages`, and another file `20001.emlx` that appeared in that directory
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `20000.emlx` is removed, and `20001.emlx` and its directories remain

#### Scenario: Reversing a committed write removes the directories it created

- **WHEN** a committed write that created directories for its `.emlx` file is reversed
- **THEN** the system SHALL remove those directories once the file is removed
- **AND** the system SHALL NOT remove a directory level that existed before the write

##### Example: reversal removes only the levels the write created
- **GIVEN** a store where `Data/0` already exists, and a committed write that created `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`
- **WHEN** the write is reversed
- **THEN** `Data/0/2` no longer exists and `Data/0` still exists

#### Scenario: A file already at the target path is not touched

- **WHEN** the write finds a file already at the path where its `.emlx` file would go
- **THEN** the write SHALL fail without writing any row
- **AND** the system SHALL NOT remove or change that file or its directory

##### Example: an existing 20000.emlx is left as it was
- **GIVEN** `Data/0/2/Messages/20000.emlx` already exists with other content
- **WHEN** the write for row id 20000 runs
- **THEN** the write fails, and the file keeps its content and its directory remains

#### Scenario: A recorded directory that no longer exists is skipped

- **WHEN** a committed write that created directories for its `.emlx` file is reversed, and another process has already removed the deepest of those directories
- **THEN** the system SHALL skip that directory and remove the remaining directories the write created
- **AND** reversing the write SHALL succeed

##### Example: a vanished Messages directory does not stop the cleanup
- **GIVEN** a committed write that created `Data/0`, `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`, and another process removed `20000.emlx` and then `Data/0/2/Messages`
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `Data/0/2` and `Data/0` no longer exist, and `Data` still exists

#### Scenario: A removal that fails for another reason is noted and stops the cleanup

- **WHEN** a committed write is reversed and removing a directory it created fails for a reason other than the directory not being empty or no longer existing
- **THEN** the system SHALL write a line naming that directory and the reason to stderr
- **AND** the system SHALL keep that directory and every directory above it
- **AND** reversing the write SHALL succeed

##### Example: a permission failure on Messages is noted on stderr
- **GIVEN** a committed write that created `Data/0`, `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`, and `Data/0/2` made read-only so `Data/0/2/Messages` cannot be removed
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `20000.emlx` is removed, `Data/0/2/Messages`, `Data/0/2` and `Data/0` remain, and stderr has a line containing `could not remove created directory` and the path of `Data/0/2/Messages`

#### Scenario: A failed look at the read flag names its cause

- **WHEN** the system looks at the draft's local read flag and the read fails
- **THEN** the look SHALL count as not able to read the flag
- **AND** the system SHALL write a line naming `messages.read` and the cause to stderr

##### Example: a missing messages table is reported on stderr
- **GIVEN** a store in which the `messages` table cannot be read (renamed away)
- **WHEN** the system reads the read flag of draft row 1
- **THEN** the answer is "cannot tell", and stderr has a line containing `messages.read read failed`

#### Scenario: A draft row that is gone is not reported as a failed read

- **WHEN** the system looks at the draft's local read flag, the read works, and no row exists for the draft
- **THEN** the look SHALL count as not able to read the flag
- **AND** the system SHALL NOT write to stderr

##### Example: a deleted draft row reads as cannot tell without a log line
- **GIVEN** a store whose `messages` table has no row 999
- **WHEN** the system reads the read flag of draft row 999
- **THEN** the answer is "cannot tell", and nothing is written to stderr

#### Scenario: A server built with an account mapping answers the account gate from it

- **WHEN** the server was built with an account mapping and `create_draft` builds its direct-write path
- **THEN** the path's account lookup SHALL answer from that mapping alone, matching addresses without regard to case
- **AND** the path's signature lookup SHALL answer that the signature list cannot be read

##### Example: the injected mapping answers and the signature list is unreadable
- **GIVEN** a server built with the mapping `UUID-A` → `a@example.invalid`
- **WHEN** its direct-write path looks up `A@EXAMPLE.INVALID`, then `nobody@example.invalid`, then the signature list of `UUID-A`
- **THEN** the answers are `["UUID-A"]`, an empty list, and "cannot be read"

#### Scenario: Gate 3 reads the signature list as unreadable while iCloud signatures exist

- **WHEN** gate (3) looks up an account's signature list and Mail's iCloud `Signatures` folder exists
- **THEN** the lookup SHALL answer that the list cannot be read, whatever `AccountsMap.plist` lists
- **AND** when the folder does not exist, the lookup SHALL answer the list `AccountsMap.plist` holds for the account

##### Example: an empty local list becomes unreadable once iCloud signatures appear
- **GIVEN** an `AccountsMap.plist` whose account `A` lists no signatures, and no iCloud `Signatures` folder
- **WHEN** the signature list of `A` is looked up, then the folder is created and it is looked up again
- **THEN** the first answer is an empty list and the second is "cannot be read"

#### Scenario: Recipient forms decide eligibility

- **WHEN** `create_draft` is invoked with the variable set to `1` and every other condition met
- **THEN** a `to` or `cc` entry that is a bare address, a bare address in angle brackets, or a display name with an address SHALL be eligible
- **AND** an entry whose display name holds a control character, or an unquoted comma, SHALL be ineligible and name its condition

##### Example: recipient forms and their eligibility

| Field | Entry | Result |
| --- | --- | --- |
| `cc` | `c@example.invalid` | eligible |
| `to` | `Ann Lee <ann@example.invalid>` | eligible |
| `to` | `<ann@example.invalid>` | eligible |
| `cc` | `"Doe, Jane" <jane@example.invalid>` | eligible |
| `cc` | `Doe, Jane <jane@example.invalid>` | ineligible, condition 6 |
| `to` | `Ann\nBcc: x@example.invalid <ann@example.invalid>` (a line feed in the name) | ineligible, condition 5 |
| `bcc` | `b@example.invalid` | ineligible, condition 3 |

#### Scenario: Named To and Cc recipients are recorded as Mail records them

- **WHEN** the direct write creates a draft with named and bare `to` entries and a named `cc` entry
- **THEN** the `recipients` rows SHALL carry type 0 for the `to` entries and 1 for the `cc` entry, numbered from 0 across both
- **AND** each row SHALL point at the `addresses` row holding that address and that decoded display name

##### Example: rows for two To recipients and one Cc recipient
- **GIVEN** a store whose `addresses` table holds `(ann@example.invalid, '')`
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>", "bob@example.invalid"]` and `cc: ["王小明 <ming@example.invalid>"]`
- **THEN** the rows are `(type 0, position 0) → (ann@example.invalid, 'Ann Lee')`, `(type 0, position 1) → (bob@example.invalid, '')` and `(type 1, position 2) → (ming@example.invalid, '王小明')`, and the row `(ann@example.invalid, '')` is unchanged

##### Example: an address already known under the same name is reused
- **GIVEN** a store whose `addresses` table holds `(ann@example.invalid, 'Ann Lee')` as row 7
- **WHEN** the write records `to: ["Ann Lee <ANN@example.invalid>"]`
- **THEN** the recipient row points at row 7 and no `addresses` row is added

#### Scenario: To and Cc headers name the recipients

- **WHEN** the direct write builds the message for named and bare recipients
- **THEN** the `To:` and `Cc:` headers SHALL name them in order, with non-ASCII names as encoded words
- **AND** no header line SHALL exceed 998 octets

##### Example: headers for a named To and a non-ASCII Cc
- **GIVEN** `to: ["Ann Lee <ann@example.invalid>", "bob@example.invalid"]` and `cc: ["王小明 <ming@example.invalid>"]`
- **WHEN** the message is built
- **THEN** it has the line `To: Ann Lee <ann@example.invalid>, bob@example.invalid` and a `Cc:` header that decodes to `王小明 <ming@example.invalid>`

##### Example: a bare To with no Cc keeps its header
- **GIVEN** `to: ["a@example.invalid", "b@example.invalid"]` and no `cc`
- **WHEN** the message is built
- **THEN** it has the line `To: a@example.invalid, b@example.invalid` and no `Cc:` header

##### Example: a long Cc list folds one mailbox per line
- **GIVEN** a `cc` of 40 entries `Person Number NN <personNN@example.invalid>`
- **WHEN** the message is built
- **THEN** every line of the header block is at most 998 octets, and unfolding the `Cc:` header gives all 40 mailboxes in order

#### Scenario: The tool description names the pending live check

- **WHEN** a caller reads the `create_draft` tool description
- **THEN** it SHALL say that writing `cc` and display names directly has not yet run against a real Mail store, and SHALL name #480

##### Example: the create_draft description carries the #480 caveat
- **GIVEN** the registered `create_draft` tool
- **WHEN** its description is read
- **THEN** it contains `NOT YET RUN AGAINST A REAL MAIL STORE` and `#480`

#### Scenario: Recipient conditions are reported in their order

- **WHEN** one `to` entry fails condition 6 and one `cc` entry fails condition 5
- **THEN** the reason reported SHALL be condition 5

##### Example: a control character in a Cc name outranks a bad To address
- **GIVEN** `to: ["Ann <not-an-address>"]` and `cc: ["Bob\u{7F} <bob@example.invalid>"]`
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with the display-name control-character reason, and the timing code is `not_attempted:displayNameControlCharacter`

#### Scenario: Display names survive the header round trip

- **WHEN** the direct write builds a `To:` header for a named recipient
- **THEN** unfolding the header and decoding it with an RFC 2047 decoder SHALL give back exactly the name and the address
- **AND** no line SHALL exceed 998 octets, and no line holding an encoded word SHALL exceed 76 characters

##### Example: hostile display names round-trip within the line limits
| Display name | Written as |
| --- | --- |
| `Ann Lee` | as given |
| `Doe, Jane` | quoted |
| `He said "hi" \ ok` | quoted with quoted-pairs |
| `=?utf-8?B?QW5u?=` | encoded words (holds `=?`) |
| `王小明` | encoded words |
| 300 ASCII characters | encoded words (over 200 octets) |
| 1,000 ASCII characters holding `=?utf-8?` | encoded words |
| `e` followed by 60 combining acute accents | encoded words, split between scalars |

##### Example: a short encoded name and a bare address go on separate lines
- **GIVEN** `cc: ["王小明 <ming@example.invalid>", "bob@example.invalid"]`
- **WHEN** the message is built
- **THEN** the `Cc:` header lines are `Cc: =?utf-8?B?546L5bCP5piO?=`, ` <ming@example.invalid>,` and ` bob@example.invalid`

#### Scenario: Recipient addresses are stored trimmed

- **WHEN** a `to` entry has whitespace around its address
- **THEN** the stored `addresses` row and the `To:` header SHALL carry the address without that whitespace

##### Example: a padded bare To is stored without its spaces
- **GIVEN** `to: ["  ann@example.invalid  "]`
- **WHEN** the recipients are prepared for the store
- **THEN** the recipient is `ann@example.invalid` with an empty display name, and the header is `To: ann@example.invalid`

##### Example: a quoted name with quoted-pairs is stored decoded
- **GIVEN** `to: ["\"He said \\\"hi\\\"\" <he@example.invalid>"]`
- **WHEN** the recipients are prepared for the store and the message is built
- **THEN** the stored display name is `He said "hi"` and the header is `To: "He said \"hi\"" <he@example.invalid>`

#### Scenario: A reversed named draft leaves no draft rows before the GUI path

- **WHEN** the direct write commits a draft with named `to` and `cc` entries and the upload request then fails before Mail has uploaded it
- **THEN** the draft's `messages`, `recipients` and other rows the reversal owns, and its `.emlx`, SHALL be gone before the GUI path starts
- **AND** `addresses` rows the write created are outside the reversal; #628 tracks them

##### Example: named To and Cc rows are gone when the GUI path starts
- **GIVEN** a call with `to: ["Ann Lee <ann@example.invalid>"]` and `cc: ["王小明 <ming@example.invalid>"]` whose upload request fails
- **WHEN** the GUI path starts
- **THEN** the store's draft row counts equal those before the call and no `.emlx` was left

#### Scenario: A Bcc call names the Bcc reason on the GUI path

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, no attachments, a non-empty `bcc`, and inputs the GUI path's preflight accepts
- **THEN** the GUI path SHALL run once, the store SHALL NOT be opened for writing and nothing SHALL be written to it
- **AND** the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

##### Example: a Bcc call ends with the Bcc fallback note
- **GIVEN** direct write enabled and `bcc: ["c@example.invalid"]`
- **WHEN** `create_draft` runs
- **THEN** the GUI path runs once, the store's draft row counts are unchanged, and the result ends with the Bcc fallback note

#### Scenario: Whitespace inside angle brackets is not part of the address

- **WHEN** a `to` or `cc` entry is a bare address in angle brackets with spaces inside the brackets
- **THEN** the call SHALL be eligible, and the stored address and the header SHALL carry the address without those spaces
- **AND** an entry with a line break inside the brackets SHALL take the GUI path (condition 6)

##### Example: a folded bare angle address takes the GUI path
- **GIVEN** `to: ["<\r\n ann@example.invalid>"]`
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with condition 6

##### Example: a padded bare angle address is eligible and written trimmed
- **GIVEN** `to: ["< ann@example.invalid >"]`
- **WHEN** eligibility is checked, the recipients are prepared for the store and the message is built
- **THEN** the call is eligible, the recipient is `ann@example.invalid` with an empty display name, and the header is `To: ann@example.invalid`

#### Scenario: Repeated spaces in a name survive a reader

- **WHEN** a printable ASCII display name has two spaces in a row
- **THEN** the name SHALL be written as a quoted string, and an RFC 5322 reader SHALL get back the name with its spaces

##### Example: a name with two spaces is quoted
- **GIVEN** `to: ["\"Ann  Lee\" <ann@example.invalid>"]`
- **WHEN** the message is built and its `To:` header is parsed as an RFC 5322 mailbox
- **THEN** the header is `To: "Ann  Lee" <ann@example.invalid>` and the parsed name is `Ann  Lee`

#### Scenario: A store that compares names loosely makes the write take the GUI path

- **WHEN** the store refuses to insert the entry's address under its name, because its key compares `comment` without regard to case and a row holds the address under a name that differs only in case, and no row holds exactly that name
- **THEN** the write SHALL fail with `recipient address row missing` before the upload request, and the call SHALL take the GUI path

##### Example: a NOCASE comment column refuses a differently cased name
- **GIVEN** a store whose `addresses` table is `UNIQUE(address, comment)` with `comment COLLATE NOCASE`, holding `(ann@example.invalid, 'ANN LEE')`
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the write throws `recipient address row missing`, no draft row is left, and the existing row keeps `ANN LEE`

##### Example: a NOCASE comment column sends the call to the GUI path without an upload request
- **GIVEN** the same store behind the direct-write path, with direct write enabled
- **WHEN** `create_draft` runs with `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** no upload is requested, the GUI path runs once, and the store's draft row counts are unchanged

#### Scenario: The plain-name length limit is 200 octets

- **WHEN** a printable ASCII name without `=?` is 200 octets long, or 201
- **THEN** the 200-octet name SHALL be written as given and the 201-octet name SHALL be written as encoded words

##### Example: names of 200 and 201 octets
- **GIVEN** names of 200 and of 201 letters `a`
- **WHEN** each is written in a `To:` header
- **THEN** the first header holds the 200 letters as given and the second holds `=?utf-8?B?` words and not the letters

#### Scenario: An earlier condition outranks Bcc

- **WHEN** `create_draft` is invoked with the variable set to `1`, a non-empty `bcc`, and an attachment
- **THEN** the reason reported SHALL be condition 2 (attachments), not condition 3

##### Example: a Bcc call with an attachment names the attachment reason
- **GIVEN** `to: ["a@example.invalid"]`, `bcc: ["b@example.invalid"]` and one attachment path
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with the attachments reason

#### Scenario: An existing pair is reused in a store without a unique key

- **WHEN** the store's `addresses` table has no unique key and already holds the entry's exact address and name
- **THEN** the write SHALL point the recipient row at that row and SHALL NOT add another

##### Example: no duplicate address row without a unique key
- **GIVEN** a store whose `addresses` table has no unique key and holds `(ann@example.invalid, 'Ann Lee')` as row 7
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the recipient row points at row 7 and the table still holds one row for that pair

#### Scenario: Edge spaces in a name survive a reader

- **WHEN** a printable ASCII display name starts or ends with a space
- **THEN** the name SHALL be written as a quoted string, and an RFC 5322 reader SHALL get back the name with that space

##### Example: a name with a trailing space is quoted
- **GIVEN** `to: ["\"Ann \" <ann@example.invalid>"]`
- **WHEN** the message is built and its `To:` header is parsed as an RFC 5322 mailbox
- **THEN** the header is `To: "Ann " <ann@example.invalid>` and the parsed name is `Ann ` with its trailing space

#### Scenario: A recipients key that would replace a row makes the write fail

- **WHEN** the store's `recipients` table would replace an earlier row of the same draft on a key conflict, and a `to` and a `cc` entry hold the same address
- **THEN** the write SHALL fail before the upload request, no row of the draft SHALL remain, and the call SHALL take the GUI path

##### Example: a REPLACE key on recipients fails the write
- **GIVEN** a store whose `recipients` table has `UNIQUE(message, address) ON CONFLICT REPLACE`
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["ann@example.invalid"]`
- **THEN** the write throws, and no `messages` or `recipients` row of the draft remains

##### Example: a failing Cc insert after the To insert leaves nothing
- **GIVEN** a store with a trigger that refuses inserting a `recipients` row of type 1
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws, no `messages` or `recipients` row of the draft remains, and the `.emlx` file is gone

#### Scenario: A line break at the edge of a named recipient's address takes the GUI path

- **WHEN** a named `to` or `cc` entry has a line break just inside its angle brackets
- **THEN** the call SHALL be ineligible with condition 6

##### Example: a named address with a line break inside the brackets
- **GIVEN** `cc: ["Ann <\r\nann@example.invalid>"]` and, separately, `to: ["Ann <ann@example.invalid\r\n>"]`
- **WHEN** eligibility is checked
- **THEN** both calls are ineligible with condition 6
