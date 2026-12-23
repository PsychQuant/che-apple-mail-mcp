## MODIFIED Requirements

### Requirement: Ineligible composing calls fail without side effects

When a composing tool cannot use its non-injecting path, it SHALL fail with an error that names the reason and states an actionable alternative, and SHALL NOT create a draft, send mail, or delete an existing draft.

The set of ineligibility reasons SHALL be exactly the following eight, and SHALL NOT be extended by analogy. They govern the GUI path; when `create_draft` creates the draft through Requirement: Direct-write draft path, reasons 3, 5 and 8 do not apply, because that path sends no keystrokes and opens no file picker. When the call goes on to the GUI path, the GUI path's reasons apply in full.

1. `format` is `markdown` or `html`; for `create_draft` with the direct write enabled, this applies when the direct write does not create the draft (Requirement: Direct-write draft path), and the error then names the direct write's reason
2. the subject is empty (the clean path identifies its compose window by title)
3. Accessibility is not granted (GUI keystrokes are unavailable)
4. a supplied `from_address` is not a simple addr-spec
5. an attachment path contains non-ASCII characters (the GUI types the path into the file picker; Requirement: Direct-write attachments has no such limit)
6. a `to`, `cc`, or `bcc` recipient carries a display name on a send (`compose_email`); on a draft, display-name recipients are filled through the GUI, or written by Requirement: Direct-write draft path when it creates the draft, and are not a refusal reason
7. `signature` has mode `named` and the name is missing or not unique among Mail's signatures, refused before the mailto hand-off (#322)
8. the percent-encoded `mailto:` URL is longer than 8000 characters (`MAILTO_URL_TOO_LONG`), refused on the GUI path before any GUI operation, and for `compose_email` and `update_draft` before any Mail query (the direct write has no such limit); `check_compose_length` reports the exact total, body and overhead sizes

No executable check: the change to reason 5 names the direct write as a second path for such files, whose behaviour is checked by the examples of Requirement: Direct-write attachments; the change to reason 1 names the direct write's rich-format failure, whose behaviour is checked by the examples of Requirement: Direct-write draft path; the change to reason 6 only names the direct write as a second path for draft display names; the GUI path's behaviour is unchanged, and the direct write's handling of display names is checked by the examples of Requirement: Direct-write draft path.

#### Scenario: Missing Accessibility fails and names the zero-TCC alternative

- **WHEN** `create_draft` is invoked while Accessibility is not granted, the direct-write path does not create the draft and the call goes on to the GUI path
- **THEN** the tool SHALL fail naming Accessibility as the reason
- **AND** the error SHALL name `open_mailto` as an alternative that requires no TCC grant, noting that it cannot carry attachments
- **AND** the GUI path SHALL create no draft; when the direct write had asked for an upload before, the error SHALL also say that an upload Mail may already have begun is not ruled out

#### Scenario: Direct write needs no Accessibility

- **WHEN** `create_draft` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`, a call that passes every eligibility condition and every pre-write gate of Requirement: Direct-write draft path, Full Disk Access and Automation granted, and Accessibility not granted
- **THEN** the draft SHALL be created through the direct-write path
- **AND** the tool SHALL NOT fail for reason 3

#### Scenario: Non-ASCII attachment path fails with the manual recipe

- **WHEN** `create_draft` is invoked with an attachment path containing non-ASCII characters and takes the GUI path
- **THEN** the tool SHALL fail naming the path as the reason
- **AND** the error SHALL direct the caller to create the draft without `attachments` and attach the file manually
- **AND** the GUI path SHALL create no draft; when the direct write had asked for an upload before, the error SHALL also say that an upload Mail may already have begun is not ruled out

#### Scenario: Display-name recipient on a send fails rather than degrading silently

- **WHEN** `compose_email` is invoked with `cc: ["王小明 <ming@example.com>"]`
- **THEN** the tool SHALL fail naming display-name recipients on a send as the reason
- **AND** the error SHALL direct the caller to `create_draft`, where display-name recipients are supported
- **AND** no mail SHALL be sent

#### Scenario: Display-name recipient on a draft is not a refusal reason

- **WHEN** `create_draft` is invoked with `bcc: ["王小明 <ming@example.com>"]` and every other eligibility condition holds
- **THEN** the tool SHALL NOT fail for reason 6
- **AND** SHALL proceed to fill the Bcc field

### Requirement: Direct-write draft path

When the environment variable `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`, `create_draft` SHALL first attempt to create the draft by writing it directly into Mail's local store (the Envelope Index and an `.emlx` file) and then asking Mail to upload it. When the variable is unset or has any other value, `create_draft` SHALL NOT attempt the direct write and its result SHALL carry no note about it.

In this requirement, a statement that the call SHALL take the GUI path applies to a call with `format` `plain` that is not a reply; a call with `format` `markdown` or `html` (#477), and a call with `reply_to_message_id` (#478), SHALL instead fail as the paragraph on calls that are only written directly states below. The exact reversal of a write before the upload request succeeds, and the rule that no call takes the GUI path once it has succeeded, apply to every format.

Before writing anything, the system SHALL check eligibility. The call is ineligible, and SHALL take the GUI path, when any of the following holds. This list is closed; no other condition makes a call ineligible at this stage. The conditions SHALL be checked in this order, each across all entries it concerns, and the reason reported SHALL be that of the first condition that holds:

1. `format` is `markdown` or `html` and the body cannot be rendered: a non-empty `html` body whose plain-text alternative is empty, or `markdown` that Foundation cannot parse or whose rendered HTML, before Mail's document shell is added, exceeds the IMAP draft body limit; and a `markdown` or `html` body whose UTF-8 length exceeds that limit, which SHALL be refused before the body is handed to any parser (#477). A `plain` body is always rendered.
2. `attachments` holds a file that cannot be written directly, as the closed list of Requirement: Direct-write attachments states, or the body has no place for the references to the files. When the direct write finds that a file of an accepted list changed, or cannot read it in full, the call SHALL fail in every format and say so, and SHALL NOT take the GUI path: the path may name another file by then. It SHALL look for such a change when it reads the files, and once more before any call whose list it accepted goes on to the GUI path, also after a reversed write. The GUI path then checks and opens the paths itself, at its own time, as it did before #479; what Mail opens is not bound to the file the direct write checked.
3. `bcc` is non-empty. Mail's store keeps no Bcc recipient in its `recipients` table (no row of any type other than 0 and 1 was found when the store was read read-only on 2026-12-18, #476), so a Bcc recipient is not written directly.
4. `to` is empty.
5. A `to` or `cc` entry carries a display name that contains a control character (U+0000 to U+001F, or U+007F).
6. A `to` or `cc` entry, once its optional display name is removed, is not a plain addr-spec, or is longer than 254 octets, the SMTP path limit (RFC 5321 section 4.5.3.1.3); or its display name contains an ASCII comma outside a quoted string (#411: the GUI path refuses that form, and the direct write SHALL NOT accept what the GUI path refuses), or its display name is an empty quoted string (`"" <addr>`). Header folding cannot split an address, so the length is bounded here.
7. `subject` is empty.
8. `from_address` is absent or empty.
9. `from_address` is not a bare addr-spec.
10. `signature` has mode `named`. The direct write inserts no signature yet (#587), so a named one is applied on the GUI path. Mode `none` is what the direct write produces; mode `mail_default` is checked by gate (3).

After eligibility passes and before writing, the system SHALL also require all of the following, checked in this order, and SHALL take the GUI path at the first that fails: (1) Mail's version is 16.x and the macOS major version is 27; (2) `from_address` maps to exactly one Mail account; (3) when `signature` is `mail_default`, Mail's `AccountsMap.plist` lists no signature for that account (an unreadable list fails this gate), because a signature Mail would insert is not written directly; (4) the Envelope Index is readable; (5) the account's Drafts mailbox is identified and matched to a mailbox path in the index; (6) the store opens for writing; (7) the store's `messages` columns equal the verified set and every other table it writes has its required columns; (8) that Drafts path corresponds to exactly one mailbox row and its URL is an IMAP URL; (9) a sender address row already exists for `from_address` in that account; (10) for a call with `reply_to_message_id` only, the original is found and usable as Requirement: Direct-write reply drafts states. Gate (7) SHALL also require the columns of `message_references` for a call with `reply_to_message_id`, the only call that writes that table. On each call, gate (2) SHALL read Mail's `AccountsMap.plist`, and gate (3) SHALL treat the signature list as unreadable while iCloud-synced signatures exist (Mail's `Signatures` folder in iCloud Drive) and SHALL otherwise read it from `AccountsMap.plist`; the exception is a server built with an account mapping (a test seam): then gate (2) SHALL answer from that mapping alone, and gate (3) SHALL treat the signature list as unreadable. A draft created by the direct write SHALL carry a disclosure that no signature was inserted.

The write SHALL record the recipients the way Mail records them. Each `to` and `cc` entry SHALL become one `recipients` row, and no recipient row SHALL replace another: a store whose `recipients` key would replace an earlier row of the same draft SHALL make the write fail before the upload request, and the call SHALL take the GUI path. As the last statement before `COMMIT`, after every other write of the transaction, the write SHALL read the draft's `recipients` rows back, joined with the `addresses` rows they point at, and SHALL fail, so that the call takes the GUI path, when they differ from the expected rows in count, in `type` or `position` (a value that is not an integer, `NULL` included, is a difference), or in the address and name the joined row holds (the address compared under the `address` column's collation, the name byte for byte). Each row SHALL carry `type` 0 for a `to` entry and 1 for a `cc` entry, and `position` numbered from 0 across all `to` entries in the order given and then all `cc` entries in the order given. Each row SHALL point at the `addresses` row whose `address` equals the entry's address and whose `comment` equals the entry's display name, or the empty string when the entry has none; the write SHALL create that `addresses` row when none exists and SHALL NOT change an existing one. The `address` comparison SHALL follow the collation of the store's `address` column (Mail's is `NOCASE`, so case does not matter) and the `comment` comparison SHALL be exact, as Mail's own rows are; the write SHALL look up the row with exactly that `address` and `comment` (`comment` compared exactly even in a store whose column compares otherwise) before inserting one, SHALL insert only when no such row exists, and SHALL NOT add a second row for a pair that already has one; when the store refuses to insert the requested name and no row holds exactly that name, the write SHALL fail and the call SHALL take the GUI path; which spelling Mail uploads when the stored row differs only in case from the entry is part of the live check in #480. The address SHALL be stored without surrounding whitespace. The display name SHALL be stored as decoded text: without the surrounding quotes and quoted-pair escapes of the input, and not as RFC 2047 encoded words. The message SHALL carry a `To:` header naming every `to` entry and, when `cc` is non-empty, a `Cc:` header naming every `cc` entry, in the same order as the rows. A display name SHALL be written as given, quoted when it contains an RFC 5322 special, two spaces in a row, or a space at its start or end (a reader collapses or drops whitespace around unquoted words), only when it is made of printable ASCII, does not contain `=?`, and is at most 200 octets. Any other display name SHALL be written as RFC 2047 `B` encoded words of UTF-8, each holding at most 45 octets of the name, so that a reader decodes exactly the stored name; a single character longer than 45 octets SHALL be split between its Unicode scalars. No header line SHALL exceed 998 octets, and no line holding an encoded word SHALL exceed 76 characters. A header SHALL be folded only between mailboxes, between two encoded words of one name, and between an encoded name and its angle address, never inside an encoded word or an addr-spec. A list of bare addresses folds at the spaces after its commas, as before #476. A list with a display name that does not fit one line, or that holds an encoded name, SHALL put each mailbox on its own line, and an encoded name's angle address SHALL go on its own continuation line. A call whose `to` holds only bare addresses and whose `cc` is empty SHALL produce the same `To:` header as before #476 and no `Cc:` header.

The body SHALL be rendered by the renderer of the explicit IMAP draft path (`IMAPMIMEDraftBody`), so that the caller's body renders the same on both paths (#477; a reply's quote is added to it afterwards, on this path only, #478): for `markdown`, Foundation's inline Markdown (bold, italic, code, strikethrough, and `http`, `https` and `mailto` links; line breaks kept; no block structure is rendered: headings, lists, quotes, code blocks and tables are not built, and markers such as `#` and `-` at the start of a line stay as text, while inline syntax such as matching backticks is still read as inline markup) gives the HTML and the plain text; for `html`, the caller's HTML is the HTML, and the plain text is that path's plain-text alternative. The message SHALL stay `multipart/alternative`. For `plain` the parts SHALL be laid out as before #477: an empty `text/plain` part and the escaped text in `text/html`; their transfer encoding follows the rule below, which, unlike before #477, encodes the rendered `text/html` part as quoted-printable when it holds a NUL or a carriage return not followed by a line feed (a carriage return at the very end of a `plain` body is followed by the shell's line feed and stays `7bit`). For `markdown` and `html` the `text/plain` part SHALL carry the plain text; the `text/html` part SHALL carry, for `markdown`, the rendered HTML inside the same `<html>` and `<body>` elements the `plain` layout uses, and for `html` the caller's HTML unchanged; into either, a reply inserts its quote as Requirement: Direct-write reply drafts states. Each rendered part SHALL be `7bit` `us-ascii` when every character is ASCII, it holds no NUL and no carriage return that is not followed by a line feed, and no line is longer than 998 octets with its line ending (LF or CRLF) excluded; otherwise it SHALL be `quoted-printable` `utf-8`, which encodes NUL and carriage return.

A call with `format` `markdown` or `html`, and a call with `reply_to_message_id`, is only written directly: it SHALL NOT take the GUI path, which writes plain text only and cannot thread a reply. When the direct write does not create such a draft (the call is ineligible, a pre-write gate fails, the write fails and is rolled back, or the upload request fails and the write is reversed), the call SHALL fail with an error that names what could not be written another way (the format, the reply, or both), the reason, and the alternatives (for a rich body, `format: "plain"` or `transport: "imap"`; for a reply, `transport: "imap"`, which threads but does not quote the original, `reply_email` with `save_as_draft`, or a draft outside the thread without `reply_to_message_id` and `include_original`); it SHALL NOT carry the ` — GUI path]` note. The error SHALL say how far the call got, as one of four stages:

- Nothing was written (the call is ineligible, a pre-write gate fails, or the store refuses to begin the write transaction): the error SHALL say that the direct write did not create the draft and that nothing was written.
- The write failed and was rolled back: the error SHALL say that the direct write did not create the draft, that its write was rolled back, and that no upload was requested.
- The write failed and could not be fully reversed (the rollback failed, or the draft's `.emlx` file is still there or could not be confirmed gone): the error SHALL say so and that no upload was requested, SHALL tell the caller to check the Drafts mailbox before retrying, and SHALL NOT say that the write was rolled back.
- The upload request failed and the write was reversed: the error SHALL say that the local write was reversed and that an upload Mail may already have begun is not ruled out (#475), SHALL tell the caller to check the Drafts mailbox before retrying in any way, and SHALL NOT say, in any wording, that no draft was created or that nothing was written. 
A `plain` call that is not a reply and stops because an attachment changed SHALL get the statement of the stage it had reached, as above, and SHALL be told which attachment changed and that no other path was tried; only a call that had not yet asked for an upload SHALL be told to call again. When a call goes on to the GUI path after an upload request and the GUI path fails, whatever the error, that error SHALL be given together with the statements of the last stage: the write was reversed, an upload may already have begun, and the Drafts mailbox is to be checked.

When the reason is condition 1 (the body cannot be rendered), the error SHALL give the renderer's own reason (for a body over the limit, the limit in octets) and SHALL say that `transport: "imap"` uses the same renderer, so the body must be corrected to keep its format. The timing code of condition 1 stays `format`.

The direct write protects against Mail's own store shapes and against stores that fail the gates above. Stores that pass the gates but carry triggers or conflict clauses that Mail's schema does not have are outside this requirement (decided 2026-12-19, #476); two known limits follow from that: a unique key on `addresses` that compares `address` without regard to case while the `address` column itself compares exactly can make an insert fail that the lookup cannot see, so the call takes the GUI path; and the recipients `INSERT OR ABORT` overrides the conflict clause of statements inside a recipients trigger. The `Draft` value the writer takes SHALL order its recipients `to` first and then `cc`, keeping the order within each kind, whatever order its caller passed.

Until #480 records a live check of a draft written this way, the `create_draft` tool description SHALL state that writing `cc` recipients and display names directly has not yet been run against a real Mail store, and SHALL name #480.

The write SHALL happen inside a single `BEGIN IMMEDIATE` transaction, with the `.emlx` file renamed into place inside that transaction. A failure during the write SHALL roll the transaction back and remove the file, and the call SHALL take the GUI path; when the rollback fails, or the file is neither removed nor known to be absent afterwards, no call SHALL take the GUI path, whatever its format, and the call SHALL fail with the error of that stage. The write SHALL record, as the directories it created, only the directory levels its own creation call made; a level that already existed, or that another process created first, SHALL NOT be recorded. When the write fails, and when a committed write is reversed, the system SHALL remove the recorded directories after the `.emlx` file, deepest first, removing a directory only while it is empty and without removing anything inside it. A recorded directory that no longer exists SHALL be skipped and the removal SHALL go on to the next level up; the removal SHALL stop at the first recorded directory that still exists and cannot be removed. When a removal fails for a reason other than the directory not being empty or no longer existing, the system SHALL write a line naming the directory and the reason to stderr. Removing those directories SHALL NOT change the error a failed write reports, and a directory that cannot be removed SHALL NOT make reversing the write fail.

After the write commits, the system SHALL ask Mail to upload the draft by toggling the draft's read status to unread and back to read. The upload request succeeds when that toggle completes without error. If it fails, the system SHALL reverse the write exactly and take the GUI path. If the write cannot be reversed because Mail has already uploaded the draft, the system SHALL report the draft as created and SHALL NOT take the GUI path. If it cannot be reversed for any other reason, the system SHALL report the draft as created with its upload pending, SHALL NOT claim that it was uploaded or when it will be, and SHALL NOT take the GUI path. Once the upload request has succeeded, the system SHALL NOT take the GUI path for that call, because doing so would create a second draft. A reversed direct write that continues on the GUI path is not a retry through a body-assigning path; Requirement: Runtime composing failures propagate without falling back continues to govern failures of the GUI path itself.

After the upload is confirmed, the system SHALL look at the draft's local read flag up to four times until it can be read. If a look shows the draft unread, the system SHALL re-assert its read status once and look again up to eight times. The tool result SHALL end with ` [note: the draft is uploaded but still shows as unread locally]` when no look after the re-assert shows it read but at least one shows it unread, and with ` [note: the draft is uploaded but its local read status could not be read]` when all four looks before any re-assert, or all eight looks after the re-assert, fail to read the flag. A look that fails to read the flag SHALL write a line naming `messages.read` and the cause to stderr; a look whose read works and finds no row for the draft SHALL NOT write to stderr. Either look counts as not able to read the flag.

The direct-write path SHALL NOT require Accessibility. It requires Full Disk Access, because it writes Mail's store, and Automation, because it toggles the draft's read status.

Whenever a `plain` call that is not a reply takes the GUI path after the direct write was attempted or found ineligible (other than the variable being unset), the tool result SHALL end with ` [experimental direct-write not used: <reason> — GUI path]`, where `<reason>` names the condition that failed.

#### Scenario: Variable unset leaves create_draft unchanged

- **WHEN** `create_draft` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` unset
- **THEN** the system SHALL NOT open the store for writing
- **AND** the tool result SHALL NOT contain `experimental direct-write`

#### Scenario: An ineligible call names its reason and writes nothing

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, no attachments, a non-empty `bcc`, and inputs the GUI path's preflight accepts
- **THEN** the system SHALL NOT open the store for writing
- **AND** the call SHALL take the GUI path once
- **AND** when that path returns a result, the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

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

- **WHEN** conditions 1 to 4 pass, one `to` entry fails condition 6 and one `cc` entry fails condition 5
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
- **THEN** the GUI path SHALL run once, and the direct-write attempt SHALL NOT open the store for writing or write anything to it (the GUI save itself writes the draft)
- **AND** when the GUI path returns a result, the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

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

- **WHEN** a display name that qualifies for plain rendering (printable ASCII, no `=?`, at most 200 octets) has two spaces in a row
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

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, a non-empty `bcc`, and an attachment that cannot be written directly
- **THEN** the reason reported SHALL be condition 2 (attachments), not condition 3

##### Example: a Bcc call with an attachment names the attachment reason
- **GIVEN** `to: ["a@example.invalid"]`, `bcc: ["b@example.invalid"]` and the path of a file that does not exist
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

- **WHEN** a display name that qualifies for plain rendering (printable ASCII, no `=?`, at most 200 octets) starts or ends with a space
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
- **THEN** the write throws the trigger's error raised after it saw the draft's To row, no `messages` or `recipients` row of the draft remains, and the `.emlx` file is gone

#### Scenario: A line break at the edge of a named recipient's address takes the GUI path

- **WHEN** a named `to` or `cc` entry has a line break just inside its angle brackets
- **THEN** the call SHALL be ineligible with condition 6

##### Example: a named address with a line break inside the brackets
- **GIVEN** `cc: ["Ann <\r\nann@example.invalid>"]` and, separately, `to: ["Ann <ann@example.invalid\r\n>"]`
- **WHEN** eligibility is checked
- **THEN** both calls are ineligible with condition 6

#### Scenario: A silently skipped recipient row fails the write

- **WHEN** a store trigger silently skips the insert of a recipient row
- **THEN** the write SHALL fail before the upload request, no row of the draft and no `.emlx` file SHALL remain, and the call SHALL take the GUI path

##### Example: a trigger that ignores Cc rows fails the write
- **GIVEN** a store with a trigger that silently ignores inserting a `recipients` row of type 1
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: an ignored Cc row sends the call to the GUI path without an upload request
- **GIVEN** the same trigger in the store behind the direct-write path, with direct write enabled
- **WHEN** `create_draft` runs with `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** no upload is requested, the GUI path runs once, the store's draft row counts are unchanged, and no `.emlx` file was left

#### Scenario: The read-back checks types, the final state and the joined rows

- **WHEN** a recipient row of the draft holds a `NULL` `type` or `position`, or a later write of the transaction removes a recipient row, or a recipient's `addresses` row no longer holds the requested address and name
- **THEN** the write SHALL fail before the upload request, no row of the draft and no `.emlx` file SHALL remain, and the call SHALL take the GUI path

##### Example: a NULL type on the first To row fails the write
- **GIVEN** a store with a trigger that sets `type` to `NULL` after inserting a `recipients` row of type 0
- **WHEN** the write records `to: ["ann@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: a recipient removed by a later insert fails the write
- **GIVEN** a store with a trigger on `searchable_messages` that deletes the new draft's Cc row
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: a rewritten address row fails the write
- **GIVEN** a store with a trigger that changes the `comment` of the `addresses` row a new `recipients` row points at
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

#### Scenario: Recipients are ordered To first

- **WHEN** a caller builds a `Draft` with a Cc recipient before a To recipient
- **THEN** the `Draft` SHALL hold the To recipient first, and the write SHALL give it position 0

##### Example: Cc passed first still gets the later position
- **GIVEN** recipients `[cc: bob@example.invalid, to: ann@example.invalid]`
- **WHEN** the `Draft` is built and written
- **THEN** the `recipients` rows are `(type 0, position 0) → ann@example.invalid` and `(type 1, position 1) → bob@example.invalid`

#### Scenario: A rich body is written as a plain part and an HTML part

- **WHEN** the direct write builds the message for `format` `markdown` or `html`
- **THEN** the `text/plain` part SHALL carry the rendered plain text and the `text/html` part the rendered HTML

##### Example: Markdown gives strong text in HTML and its words in plain text
- **GIVEN** `format: "markdown"` and body `**Hi** there`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part contains `<strong>Hi</strong> there` inside the `<body>` element, and the `text/plain` part is `Hi there`

##### Example: HTML keeps the caller's markup and gets a plain alternative
- **GIVEN** `format: "html"` and body `<p>Hello <b>you</b></p>`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `<p>Hello <b>you</b></p>` and the `text/plain` part is `Hello you`

##### Example: a plain body keeps its layout
- **GIVEN** `format: "plain"` and body `a < b` and `c` on two lines
- **WHEN** the direct write builds the message
- **THEN** everything after the header block is, byte for byte, the empty `7bit` `us-ascii` `text/plain` part followed by the `7bit` `us-ascii` `text/html` part holding Mail's `<html>`/`<body>` shell around `a &lt; b<br>` and `c`, as before #477

##### Example: heading and list markers stay literal
- **GIVEN** `format: "markdown"` and body `# Title` and `- item` on two lines
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part holds `# Title` and `- item` as text, with no `<h1>` and no `<li>`

##### Example: CJK Markdown decodes to its text in both parts
- **GIVEN** `format: "markdown"` and body `**你好**`
- **WHEN** the direct write builds the message and both quoted-printable parts are decoded as UTF-8
- **THEN** the `text/plain` part is `你好` and the `text/html` part contains `<strong>你好</strong>`

#### Scenario: A rich body that cannot be rendered is ineligible

- **WHEN** `format` is `html` and a non-empty body has no visible text
- **THEN** eligibility SHALL report condition 1

##### Example: an image-only HTML body is ineligible
- **GIVEN** the direct write enabled, `format: "html"`, body `<img src="x">`, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: a Markdown body over the limit is ineligible
- **GIVEN** the direct write enabled, `format: "markdown"`, a body of 5,000,001 letters, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: Markdown whose rendered HTML exceeds the limit is ineligible
- **GIVEN** the direct write enabled, `format: "markdown"`, a body of `&` characters shorter than the limit whose escaped HTML is longer than it, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: a too-large Markdown source is refused before parsing
- **GIVEN** `format: "markdown"` and a body one octet longer than the IMAP draft body limit
- **WHEN** the body is rendered
- **THEN** rendering fails without calling the Markdown parser

##### Example: a disabled direct write does not render the body
- **GIVEN** the direct write disabled, `format: "html"` and a body that cannot be rendered
- **WHEN** eligibility is checked with a renderer that records its calls
- **THEN** it reports that the variable is not set, and the renderer was not called

#### Scenario: A rich call the direct write does not create fails without the GUI path

- **WHEN** `create_draft` is invoked with `format` `markdown` or `html` and the direct write does not create the draft
- **THEN** the GUI path SHALL NOT run
- **AND** the call SHALL fail naming the format and the direct write's reason

##### Example: a rich call with Bcc fails naming the Bcc reason
- **GIVEN** `format: "markdown"` and a direct-write attempt that reports `bcc is not written directly`
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, and the call fails with an invalid-parameter error naming `markdown`, `bcc is not written directly`, `format: "plain"` and `transport: "imap"`, without ` — GUI path]`

##### Example: a rich call whose upload request failed fails after the rollback
- **GIVEN** `format: "html"` and a direct-write attempt that wrote the draft, failed to ask Mail to upload it, and reversed the write
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, and the call fails naming `html`, saying the local write was reversed and an upload Mail may have begun is not ruled out, telling the caller to check the Drafts mailbox, and saying none of `did not create`, `Nothing was created` and `Nothing was written`

##### Example: a failed upload request reverses a rich write and fails
- **GIVEN** a synthetic store, `format: "html"`, and an upload request that fails before Mail uploads the draft
- **WHEN** `create_draft` runs
- **THEN** the store's row counts and files are as before the call, the GUI path is not called, and the error names `html`, says the local write was reversed, tells the caller to check the Drafts mailbox, and says none of `did not create`, `Nothing was written` and `Nothing was created`

##### Example: a body the renderer refuses is not sent to IMAP as a remedy
- **GIVEN** `format: "html"` and a direct-write attempt that reports condition 1
- **WHEN** `create_draft` runs
- **THEN** the error says `transport: "imap"` uses the same renderer and the body must be corrected

##### Example: an oversized HTML body is refused with the limit
- **GIVEN** a synthetic store, `format: "html"`, and a body with visible text one octet longer than the draft body limit
- **WHEN** `create_draft` runs
- **THEN** the error names the limit `5000000`, nothing is written, no upload is requested, the GUI path is not called, and the timing code is `not_attempted:format`

##### Example: the render reason wins over Bcc in the whole attempt
- **GIVEN** a synthetic store, `format: "html"`, body `<img src="x">` and a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error says HTML needs visible text and does not name Bcc, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a failed store write is rolled back before any upload request
- **GIVEN** a synthetic store whose trigger refuses recipient rows, and `format: "markdown"`
- **WHEN** `create_draft` runs
- **THEN** the store's row counts and files are as before the call, no upload is requested, the GUI path is not called, and the error says the write was rolled back and no upload was requested, without `Nothing was written` and without telling the caller to check the Drafts mailbox

##### Example: a renderable rich body with Bcc fails with the Bcc reason in the whole attempt
- **GIVEN** a synthetic store, `format: "markdown"`, body `**Hi** there` and a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error names `bcc is not written directly`, nothing is written, no upload is requested, the GUI path is not called, and the timing code is `not_attempted:bcc`

##### Example: Markdown that renders over the limit is refused with the limit
- **GIVEN** a synthetic store, `format: "markdown"` and a body of `&` characters shorter than the limit whose rendered HTML is longer than it
- **WHEN** `create_draft` runs
- **THEN** the error names the limit `5000000`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a failed write that leaves its file behind is not called rolled back
- **GIVEN** a store whose directory, after the `.emlx` file was placed, can in turn not be changed and not be searched, and a write that then fails
- **WHEN** the write fails for a `plain` call and for a reply
- **THEN** the writer reports that the write was not fully reversed, the GUI path is not called, and the error names that, `no upload was requested` and the Drafts mailbox, and does not say `rolled back`

##### Example: a store that refuses the write lock is not called rolled back
- **GIVEN** a synthetic store whose write lock another connection holds
- **WHEN** a reply is created
- **THEN** the error says that the store could not be opened for writing and that nothing was written, does not say `rolled back`, and the timing code is `not_attempted:writer_open`

#### Scenario: Characters 7bit cannot carry make the part quoted-printable

- **WHEN** a rich part holds a NUL or a carriage return not followed by a line feed
- **THEN** that part SHALL be `quoted-printable` `utf-8`

##### Example: a NUL in caller HTML makes the HTML part quoted-printable
- **GIVEN** `format: "html"` and body `<p>a` NUL `b</p>`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `quoted-printable` and holds `=00`

##### Example: a bare CR is encoded and a CRLF line of 998 octets stays 7bit
- **GIVEN** `format: "html"`, one body that holds `a`, a carriage return and `b`, and another whose first line is 998 ASCII octets followed by CRLF and `x`
- **WHEN** the direct write builds each message
- **THEN** the first `text/html` part is `quoted-printable` and holds `=0D`, and the second is `7bit`

##### Example: a plain body holding a NUL is quoted-printable
- **GIVEN** `format: "plain"` and body `a` NUL `b`
- **WHEN** the direct write builds the message
- **THEN** the `text/plain` part is still empty and `7bit`, and the `text/html` part is `quoted-printable` and holds `=00`

##### Example: a plain line of 998 octets ending in a CR is 7bit
- **GIVEN** `format: "plain"` and a body of 998 ASCII letters and a carriage return
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `7bit`, because the shell's line feed completes the line ending

#### Scenario: The whole attempt writes the rendered rich body

- **WHEN** a `markdown` call goes through the whole direct write and Mail confirms the upload
- **THEN** the `.emlx` written to the store SHALL carry the rendered plain part and HTML part

##### Example: a Markdown draft written through the whole attempt carries both parts
- **GIVEN** a synthetic store, `format: "markdown"`, body `**Hi** there`, and an upload request that Mail confirms
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, the result says the draft was created, and the saved `.emlx` holds `<strong>Hi</strong> there` and a `text/plain` part `Hi there`

### Requirement: Direct-write attachments

The direct write of Requirement: Direct-write draft path SHALL write the files named in `attachments` into the draft, whatever the script of their names. A file SHALL be written only when all of the following hold; this list is closed, and the list of files is accepted or refused as a whole, and a file that fails one makes the call ineligible by condition 2 of that requirement with a reason that says why:

1. There are at most 50 paths.
2. The path is absolute and shorter than the system's limit, holds no control character and no line or paragraph separator (U+2028, U+2029), and its last component has 1 to 255 octets and holds no backslash, no colon, no bidirectional control, and not both `=?` and `?=`, which some readers would decode.
3. It names a regular file on a volume of this computer, with its data downloaded, reached without a symbolic link, with one hard link.
4. It is at most 10 MiB, and all files together are at most 15 MiB, before encoding.
5. It passes the check that every composing tool applies to attachment paths (Requirement: Attachment paths must be regular files, with its refused and allowed directories).
6. It does not stand in one of these directories of the user's `Library`, which macOS protects and this process may read: `Mail`, `Containers/com.apple.mail`, `Messages`, `Safari`, `Containers/com.apple.Safari`, `Application Support/AddressBook`, `Calendars`, `Group Containers/group.com.apple.calendar`.

The paths SHALL be checked on every call against the files as they are then. The reason SHALL name the condition that failed and, where one file failed it, the file by its name, or by its number in the list when the path itself cannot be used. Each path SHALL be followed from the root, one directory at a time and through no link, and each directory on the way, the root and the last one before the name included, SHALL be compared by identity with the directories of conditions 5 and 6; what is reported about a file SHALL come from a look inside the directory reached that way. This SHALL be done for every path before anything is reported about any of them. One finding SHALL be reported for the list, the first in this order, and within one kind the one of the first path:

- a directory of conditions 5 and 6 on the way, by its identity or because the path is written under it, or a directory that cannot be examined: by the number of the path, without its name or anything about the file;
- a path or a file name that cannot be used as it is written: by its number;
- a path outside the directories the configuration allows (`MAIL_MCP_ATTACHMENT_ROOTS`): by its number;
- a path whose last directory that exists is on a volume that is not of this computer, whether or not the file exists;
- what a file is like: a link on the way, its existence, kind, links, data and size.

The name of a file SHALL NOT keep its directories from being compared. The bytes SHALL be read after the pre-write gates and before the write begins, each file through one descriptor, opened the same way from the root, and refused when it is not on a volume of this computer; after the last octet the directories passed on the way SHALL be compared once more with the directories of conditions 5 and 6 as they are then; when the identity, size or times of a file differ from the check, or it cannot be read in full, the call SHALL end by condition 2 with nothing written and without the GUI path. A call that is cancelled before the write begins, during or after the reading of its files, an empty file included, SHALL end the same way and SHALL NOT say that a file changed, also when one did. Source files SHALL NOT be changed.

The message SHALL have the layout Mail was observed to write for a draft with attachments (#479, live observation of 2026-12-19): `multipart/alternative` with the `text/plain` part and a `multipart/related` with `type="text/html"`, which holds the `text/html` part and then one part per file in the order given. Each file SHALL be `base64` in lines of at most 76 characters, with `Content-Disposition: attachment`, a `Content-Id` of its own, and the media type macOS knows for its extension, or `application/octet-stream` when it knows none or the type is `message/*` or `multipart/*`. A name made only of ASCII letters, digits, `.`, `_` and `-` SHALL be written as `filename=` and `name=` as it is; one that also holds spaces, `(`, `)`, `,`, `+`, `@`, `&` or `=`, and neither begins nor ends with a space, in quotes; every other name as `filename*=utf-8''` with percent-encoded octets (RFC 2231) and as `name=` with RFC 2047 encoded words. A reader SHALL decode exactly the octets of the last path component: no Unicode normalization is applied.

The `text/html` part SHALL hold, after the caller's body and, in a reply, before the quote, one reference per file in the same order: `<span class="Apple-string-attachment"><object type="application/x-apple-msg-attachment" width="64" data="cid:ID"></object></span>`, where `ID` is the `Content-Id` without its brackets. They SHALL stand at the place Requirement: Direct-write reply drafts defines for a quote, so an `html` body outside its closed form has no place for them and makes the call ineligible by condition 2. The `text/plain` part SHALL NOT mention the files.

`messages.flags`, and the flags in the `.emlx` file, SHALL carry `0x400` when the draft has at least one attachment, whatever the number, and `messages.size` SHALL count the files. The write SHALL add no row to the `attachments` table and no file under Mail's `Attachments` directory. The tool result SHALL name the number of files written into the draft and their size in octets. A call without attachments SHALL write the message and the rows it wrote before #479.

Until #480 records a live check, the `create_draft` tool description SHALL say that a draft with attachments written directly has not been run against a real Mail store; SHALL name what was not observed: that Mail lists it without a restart and opens it as an editable draft, that the server keeps it as a draft with its headers, body and files unchanged and without a quote wrapper other than the quote of a reply, that the store passes an integrity check, sending it from Mail, and Mail's own copy of each file, which is not written; SHALL say that an `html` body must be in the strict form to carry attachments; and SHALL name #480.

#### Scenario: The files are written in the observed layout

- **WHEN** the direct write builds a message with attachments
- **THEN** a MIME reader SHALL find the files with their names and octets

##### Example: one ASCII file and one Chinese file
- **GIVEN** `format: "plain"`, body `See files`, the file `probe.txt` with `hello` and a line end, and the file `申請書（最終版）.pdf` with the 256 octets 0 to 255
- **WHEN** the message is built
- **THEN** it is `multipart/alternative` with an empty `text/plain` and a `multipart/related; type="text/html"`; the first file is `text/plain` with `filename=probe.txt`; the second is `application/pdf` with `filename*=utf-8''%E7%94%B3`…; both decode to their octets; and the HTML holds two references after `See files`, whose `cid:` values are the two `Content-Id` values in order

##### Example: file names
- **GIVEN** the names `a b.txt`, `a;b"c.txt`, `a%b'c*.txt`, ` lead.txt`, `報告.pdf`, an NFC and an NFD spelling of `é.txt`, and a name of 85 Chinese characters (255 octets)
- **WHEN** each is written and read back
- **THEN** the octets of the name are unchanged, only the first is written in quotes without encoding, and no header line exceeds 998 octets

##### Example: media types
- **GIVEN** files named `x.pdf`, `x.png`, `x.eml`, `x` and `x.unknownext`
- **WHEN** they are written
- **THEN** the types are `application/pdf`, `image/png`, and `application/octet-stream` for the other three

#### Scenario: The store names the attachment

- **WHEN** a draft with attachments is written
- **THEN** its rows SHALL be those of a draft without, except for the flag and the size

##### Example: flag and size
- **GIVEN** a synthetic store
- **WHEN** drafts with no file, one file and two files are written
- **THEN** `flags` has `0x400` clear, set and set; `size` is the octet count in the first line of the `.emlx`; no other bit of `flags` differs; and no file appears under an `Attachments` directory

##### Example: a failed upload request removes a draft with attachments
- **GIVEN** a synthetic store, one attachment and an upload request that fails
- **WHEN** a `plain` draft is created
- **THEN** the tables and files are as before the call, the source file is unchanged, and the GUI path runs once

#### Scenario: A file that cannot be written directly makes the call ineligible

- **WHEN** a file fails the closed list
- **THEN** the direct write SHALL write nothing, and the reason SHALL be condition 2; a `plain` call that is not a reply then takes the GUI path, which checks the paths itself

##### Example: files that are refused
- **GIVEN** in turn: a relative path; a missing file; a directory; a symbolic link; a file with two hard links; a file of 10 MiB and one octet; two files of 8 MiB; a file under a refused directory, named with other letter case; a file over the size limit, a missing file and a directory, each under a refused directory; a missing file before one under a refused directory; a relative path before one under a refused directory; a name with a colon, and one with a line separator, under a refused directory; a missing file before a path written under a refused directory that is a link; a missing file before one on a network volume; a missing directory on a network volume; a path that ends in a slash after a refused directory written with two slashes; an existing and a missing file outside the allowed directories; a path through a link into a refused directory; a file on a network volume; and 51 paths
- **WHEN** `create_draft` runs as a `markdown` draft
- **THEN** each call fails with a reason that names its case, the timing code is `not_attempted:attachments`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a file that changes before it is read
- **GIVEN** a file that passes the check and is replaced before the bytes are read
- **WHEN** a `plain` call and a `markdown` call go on
- **THEN** each fails and says that the file changed, the timing code is `not_attempted:attachments`, nothing is written, and the GUI path is not called

##### Example: a file that becomes shorter while it is read
- **GIVEN** a `plain` call with one file that is cut off after it was opened
- **WHEN** the call goes on
- **THEN** it ends with `not_attempted:attachments`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a file name that the GUI path refuses after an upload request
- **GIVEN** a `plain` call with one file named `申請書.pdf`, whose upload request fails and whose write is reversed, and the same call stopped at the version gate
- **WHEN** the GUI path refuses the name, or a script of it fails
- **THEN** the errors give that reason; the first also says that an upload Mail may already have begun is not ruled out and to check the Drafts mailbox, and the second does not

##### Example: a file that changes before the GUI path
- **GIVEN** an accepted list, a file of it that is replaced afterwards, and, in turn, a Bcc recipient, a failed pre-write gate, a write that fails and is rolled back, and an upload request that fails after the bytes were read
- **WHEN** a `plain` call goes on
- **THEN** each call fails, says how far it got and that the file changed, the GUI path is not called, and the store is as before; with the file unchanged, each takes the GUI path once

##### Example: a refused directory that takes the place of a checked one
- **GIVEN** a file that passes the check, and a refused directory that did not exist then and is the directory of the file by the time the bytes are read
- **WHEN** the file is read, with the refused directory in place before the read, and then only after the last octet
- **THEN** both reads fail and no octet is returned

##### Example: an html body without a place for the references
- **GIVEN** `format: "html"`, the body `<div>Yes` and one attachment
- **WHEN** `create_draft` runs
- **THEN** the call fails with a reason that names the attachments and the strict form of HTML, and nothing is written

##### Example: a call that is cancelled while its files are read
- **GIVEN** a `plain` call with one file, cancelled before the first octet, before the first octet of a file that was also replaced, after the last one, with an empty file, and when the message is complete
- **WHEN** the call goes on
- **THEN** each ends with `not_attempted:attachments` and says that it was cancelled, nothing is written, no upload is requested, and the GUI path is not called

#### Scenario: Attachments go with every kind of body

- **WHEN** a Markdown draft, an HTML draft or a reply has attachments
- **THEN** the references SHALL stand after the caller's body and before the quote

##### Example: a reply with an attachment
- **GIVEN** a reply with body `My answer` to an original with the text `Their question`, and one attachment
- **WHEN** it is written
- **THEN** the HTML holds `My answer`, then the reference, then the quote, and the draft carries `In-Reply-To`, the attachment flag and the file

##### Example: Markdown and HTML bodies with an attachment
- **GIVEN** `format: "markdown"` with `**Yes**`, and `format: "html"` with `<html><body><p>Yes</p></body></html>`, each with one attachment
- **WHEN** the drafts are created and their message files are read
- **THEN** the reference stands after `Yes` and before `</body>`, the `text/plain` part is `Yes`, and the file is there with the `Content-Id` the reference names

#### Scenario: The result and the description say what was done and what was not observed

- **WHEN** the tool result and the `create_draft` description are read
- **THEN** they SHALL name the files written and the open checks

##### Example: the attachment caveat of create_draft
- **GIVEN** the `create_draft` tool in the server's tool list, and a draft created with two files of 6 and 256 octets
- **WHEN** the description and the result are read
- **THEN** the description names `#479`, `#480`, `10 MiB`, `15 MiB`, the strict form of HTML and each open check, and the result names 2 attachments and 262 octets
