## MODIFIED Requirements

### Requirement: Direct-write reply drafts

`create_draft` without `transport: "imap"` SHALL accept `reply_to_message_id`, the Message-ID of the original with or without angle brackets, when `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`, and SHALL then accept the boolean `include_original`, default `true`. When the variable has any other value, or is unset, `reply_to_message_id` SHALL be refused by name before any Mail work, with an error that names `transport: "imap"` and the variable. `include_original` without `reply_to_message_id`, a `reply_to_message_id` that is not one Message-ID, an `include_original` that is not a boolean, and a reply whose `subject` holds a NUL character, which neither the store nor the header keeps, SHALL be refused as invalid parameters. A Message-ID here is printable ASCII without spaces or angle brackets that holds an `@` with text on both sides. These two parameters SHALL be checked before `format`, so that a reply without the variable is refused by `reply_to_message_id` in every format. The recipients and the subject SHALL be exactly the ones the caller gives: the system SHALL NOT infer a recipient from the original and SHALL NOT add `Re: `.

The original SHALL be looked up by its Message-ID in the local index, among messages not marked deleted. The sender of a message chooses its Message-ID, so several different messages can carry one id, and the index row that comes first says nothing about which of them the caller means. A message SHALL be used only from the account of `from_address`, and not from the Junk or Trash mailbox of that account or a mailbox under one of them; these two are the ones Mail confirms by its own objects (#376), never a mailbox with such a name. A message there is ignored, also when it carries the same Message-ID. Mail SHALL be asked first and the index read after it, at most 1000 rows with the id, and every remaining row SHALL be read before one is used. Under the write lock and before anything is written, the rows with the id that are not marked deleted SHALL be read once more, in one query, and the files of the copies SHALL be looked at once more: when a row was added, moved, deleted or given another date since, or when a file is gone or is not as it was before it was read (its device, inode, size, modification time or change time differ, or the complete file of a partial download is there), the call SHALL fail at gate (10) and ask to call again. This look stands after the lock is taken, because Mail can change a file while the call waits for the lock; it SHALL list no directory and open no file, so that the lock is held briefly. The lock is the store's and does not hold a file back: a change of a file after this look is not noticed, and the draft then quotes the text that was read. A row is a copy of the original when its `.emlx` carries the requested id in its `Message-ID` header and no other, of whatever length; a row whose file carries anything else is no copy and SHALL be passed over. The copies SHALL be one message: they SHALL agree in sender, date, subject, `In-Reply-To`, `References` and, where a copy is complete, in their text and HTML bodies, line endings aside. Nothing else is compared: messages that differ only in, say, recipients or attachments count as copies. The call SHALL fail at gate (10), with nothing written, with a reason that says which of these holds:

- no local message has the Message-ID;
- only another account has it (naming `from_address`);
- it stands only in Junk or Trash;
- the Junk and Trash mailboxes of the account could not be confirmed;
- more than 50 of these rows, or more than 1000 rows in all, have it;
- the file of a row is missing or unreadable, so that the copies cannot be compared;
- no file holds exactly the requested Message-ID;
- `include_original` is `true` and a copy is only partly downloaded (naming `include_original: false`);
- the copies are different messages (naming in what they differ).

The tool result SHALL name the row id, the sender and the date of the message the draft replies to and say whether it is quoted. The date is the one of the index, else the one of the `Date` header, else the result says that it is unknown. The sender is received text. Its address SHALL come first and whole, in lower case, read from the `From` header before the encoded words there are decoded: as it stands when it is printable ASCII without spaces, quotation marks, backslashes, brackets, commas, semicolons and colons, else between double quotes. Of a header with several senders it is the first, and the result SHALL say of how many: the entries of the header, readable or not. A quotation mark, comma or bracket in a comment or a domain literal (`@[…]`) of the header is text and separates or joins no senders. The header SHALL be read by Unicode scalar, so that a combining scalar next to a delimiter or at the start of a folded line hides nothing. When no address can be read, or it is longer than 320 octets or holds a control character, the result SHALL say that the address cannot be read. After it SHALL stand the display name, when there is one, or the whole header, when no address can be read, when there are several senders, or when the decoded header gives another address: labelled as received text, on one line, between double quotes, with a backslash before each double quote and each backslash in it. This text SHALL be cut to 200 Unicode scalars, and the label SHALL then say so.

The draft SHALL carry `In-Reply-To` with the original's Message-ID, and `References` with the original's reference chain followed by its Message-ID (RFC 5322 section 3.6.4): the ids of the original's `References` header, or, when it has none, the id of its `In-Reply-To` header when that holds exactly one id, of whatever length. An id taken from received mail SHALL be used only when it is such a Message-ID in angle brackets and stands outside a comment in parentheses and outside a quoted string; anything else in those headers SHALL be ignored, and a `<` that begins no such id SHALL NOT change how the comments and quoted strings after it are read. After a comment that is never closed, the rest of the header SHALL be read as the text of a comment is: quotes have no meaning there, a backslash escapes the next character, and a comment that is closed is still skipped. A repeated id SHALL be kept once, at its first place, and the original's own Message-ID SHALL stand last only. A chain longer than 100 ids SHALL be cut to its first id and its last 99. No line of these headers SHALL exceed 998 octets: an id in those headers that does not fit on a continuation line of its own (longer than 995 octets without its brackets) SHALL be ignored, without changing how what follows it is read, and a `reply_to_message_id` that does not SHALL be refused as an invalid parameter.

The store rows SHALL follow what Mail was observed to write for a reply draft it builds itself (#478, live observation of 2026-12-19): the draft has a conversation of its own, not the original's; `messages.root_status` is 0; and `message_references` holds one row for each id of `References`, in that order, whose `reference` is the same hash the index uses for a Message-ID and whose `is_originator` is 1 for the first and 0 for the others. When the subject begins with the four characters `Re: ` and any text follows, a combining mark included, `messages.subject_prefix` SHALL hold `Re: ` and the `subjects` row SHALL hold the rest; any other subject SHALL be stored whole without a prefix. The `Subject` header SHALL carry the whole subject in both cases. These rows SHALL be written in the same transaction as the draft. A reference row SHALL NOT replace an existing row: a store whose key would do that SHALL make the write fail. The draft's conversation and its link to the draft, `root_status`, the subject and its prefix, and the reference rows SHALL be read back after every write of the transaction and before the read-back of the recipients, which stays the last statement before `COMMIT`; a difference SHALL make the write fail. The prefix is compared exactly, and the subject under the collation of the `subjects` column, as the lookup that reuses an existing row does; the `Subject` header always carries the caller's spelling. What Requirement: Direct-write draft path says of stores whose triggers Mail's schema does not have applies to these rows too. When the write is reversed the draft's reference rows SHALL be removed, and the reversal SHALL fail, changing nothing, when one of them remains. A call without `reply_to_message_id` SHALL write the rows it wrote before #478.

When `include_original` is `true`, the HTML part SHALL hold, after the caller's body and outside it, the quote markup Mail uses: a line break, a `div` of class `AppleOriginalContents`, and in it a `blockquote type="cite"` with an attribution line and the original's text. The quoted text SHALL be the original's plain text with its line endings normalized and without the line breaks at its end, or, when it has none, the plain-text alternative of its HTML; it and the attribution SHALL be escaped scalar by scalar, so that a `<`, `>` or `&` is escaped whatever combining scalar stands next to it, and no markup, image or link element of the original enters the draft. In an HTML body the quote SHALL stand before its `</body>`, else before its `</html>`, else at its end, and so after the body and outside every element of the caller. How a browser repairs irregular HTML is not followed; the call SHALL read only the closed form below, and SHALL fail at gate (10) with a reason that names `include_original: false` for a body outside it. The form is: text; `<!doctype …>`; comments that hold neither `<!--` nor `--!>` and do not begin with `>` or `->`; the elements without an end tag `base`, `br`, `col`, `hr`, `img`, `link`, `meta` and `wbr`; `style` and `title` with their end tags; and the elements `a`, `abbr`, `address`, `article`, `aside`, `b`, `bdi`, `bdo`, `big`, `blockquote`, `caption`, `center`, `cite`, `code`, `colgroup`, `dd`, `del`, `details`, `dfn`, `div`, `dl`, `dt`, `em`, `figcaption`, `figure`, `font`, `footer`, `h1` to `h6`, `head`, `header`, `i`, `ins`, `kbd`, `li`, `main`, `mark`, `nav`, `ol`, `p`, `pre`, `q`, `s`, `samp`, `section`, `small`, `span`, `strike`, `strong`, `sub`, `summary`, `sup`, `table`, `tbody`, `td`, `tfoot`, `th`, `thead`, `time`, `tr`, `tt`, `u`, `ul` and `var`, each closed by its own end tag in order. `html` and `body` may stand once each, outside every other element, with or without their end tags, and after `</body>` or `</html>` only white space, comments and `</html>` may follow. Each attribute stands after white space, its name begins with a letter and holds letters, digits, `-`, `.`, `:` and `_`, and its value, when it has one, follows `=` directly, in quotes or without white space, quotes, `<`, `=`, `>` and backquotes. No other construct is in the form, and this list SHALL NOT be extended by similarity. A `plain` or `markdown` body is always rendered in this form. Whether the caller's own styles hide the quote is not checked. The quoted text SHALL keep its spaces and its line breaks when shown. With `format` `markdown` or `html`, the `text/plain` part SHALL end with the attribution line and then the quoted text, each line of the quoted text prefixed with `>`; with `format` `plain` the `text/plain` part SHALL stay empty. The attribution line SHALL name the sender's display name, or the address when there is none, and the time the original was sent, in the local time zone; it SHALL be written in Traditional Chinese when that is the system's first preferred language (by its script, or by its region when it names none) and in English otherwise. An original without any text, or whose text exceeds the draft body limit, SHALL make the call fail at gate (10) with a reason that names `include_original: false`.

Until #480 records a live check, the `create_draft` tool description SHALL say that a reply written directly has not been run against a real Mail store, SHALL say that the rows for a reply inside a longer thread and the look of the draft in Mail's conversation view were not observed, and SHALL name #480.

#### Scenario: A reply names the original and its chain

- **WHEN** the direct write builds a reply
- **THEN** `In-Reply-To` and `References` SHALL be those of RFC 5322 section 3.6.4

##### Example: reference chains
- **GIVEN** originals with Message-ID `<p@x>` and these headers

| Original's `References` | Original's `In-Reply-To` | `References` of the reply |
|---|---|---|
| none | none | `<p@x>` |
| `<a@x> <b@x>` | `<b@x>` | `<a@x> <b@x> <p@x>` |
| none | `<a@x>` | `<a@x> <p@x>` |
| none | `<a@x> <b@x>` | `<p@x>` |
| `<a@x> <p@x> <a@x> <b@x>` | none | `<a@x> <b@x> <p@x>` |
| `<a@x> junk <b x@x> <c@x` | none | `<a@x> <p@x>` |
| `(see <c@x>) <a@x> "<d@x>" <not-an-id>` | none | `<a@x> <p@x>` |
| `<broken (see <c@x>) "<d@x>" <a@x>` | none | `<a@x> <p@x>` |
| `(unfinished (see <c@x>) <a@x>` | none | `<a@x> <p@x>` |

- **WHEN** the reply's headers are built
- **THEN** `In-Reply-To` is `<p@x>` and `References` is the last column

##### Example: a long chain is cut and folded
- **GIVEN** an original whose `References` holds 150 ids of 60 octets each
- **WHEN** the reply's headers are built
- **THEN** `References` holds 100 ids, the first of the original's chain first and the original's own last, and no line exceeds 998 octets

##### Example: an id too long for a line is dropped alone
- **GIVEN** an original whose `References` holds an id of 995 octets, an id of 1000 octets that contains `(`, and `<ok@x> ) <next@x>`
- **WHEN** the reply's headers are built
- **THEN** `References` holds the first id, `<ok@x>`, `<next@x>` and the original's own, and no line exceeds 998 octets

#### Scenario: A reply is stored the way Mail stores its own

- **WHEN** a reply is written to the store
- **THEN** its rows SHALL be the observed ones

##### Example: rows of a reply in a one-message thread
- **GIVEN** a synthetic store with an original `<p@x>` in a conversation of its own, and a reply with subject `Re: Plan`
- **WHEN** the reply is written
- **THEN** the draft's `conversation_id` differs from the original's, `root_status` is 0, `subject_prefix` is `Re: `, its `subject` is the original's `subjects` row `Plan`, and `message_references` holds exactly one row for it, with the hash of `p@x` and `is_originator` 1

##### Example: rows of a reply inside a longer thread
- **GIVEN** a reply whose `References` is `<a@x> <b@x> <p@x>`
- **WHEN** the reply is written
- **THEN** `message_references` holds three rows in that order, with `is_originator` 1, 0 and 0

##### Example: a subject without Re is stored whole
- **GIVEN** a reply with subject `Plan B`
- **WHEN** the reply is written
- **THEN** `subject_prefix` is `NULL`, the `subjects` row is `Plan B`, and the header is `Subject: Plan B`

##### Example: a draft that is not a reply is stored as before
- **GIVEN** a direct write without `reply_to_message_id` and with subject `Re: Plan`
- **WHEN** the draft is written to a store without a `message_references` table
- **THEN** it is created, `root_status` is 1 and `subject_prefix` is `NULL`

##### Example: a reference row that a trigger changes fails the write
- **GIVEN** a store whose trigger sets `is_originator` to 0
- **WHEN** a reply is written
- **THEN** the write fails, and no row of the draft remains

##### Example: reversing a reply removes its reference rows
- **GIVEN** a synthetic store and an upload request that fails
- **WHEN** a reply is created
- **THEN** every table that reversing a direct write restores (#628 names what it leaves) and `message_references` hold the rows they held before, the original's conversation is unchanged, and the GUI path is not called

##### Example: a reference row that would replace another fails the write
- **GIVEN** a store whose `message_references` key on `reference` replaces on conflict, with a row of another message for the hash of `a@x`
- **WHEN** a reply whose `References` begins with `<a@x>` is written
- **THEN** the write fails, the other message's row is unchanged, and no row or file of the draft remains

##### Example: a reply row that a trigger changes fails the write
- **GIVEN** stores whose triggers change, in turn, the draft's `root_status`, its `subject_prefix`, its `subject`, its `conversation_id`, its `message_id`, and the row that links its conversation to it
- **WHEN** a reply is written
- **THEN** each write fails, and no row of the draft remains

##### Example: a reversal that leaves a reference row fails
- **GIVEN** a written reply in a store that ignores deletes from `message_references`
- **WHEN** the write is reversed
- **THEN** the reversal fails, and the draft's rows and file are still there

#### Scenario: The original is quoted as text

- **WHEN** `include_original` is `true`
- **THEN** the original's text SHALL stand in the quote markup, escaped

##### Example: the HTML of a plain reply
- **GIVEN** body `My answer`, an original sent by `Ann Lee <ann@x>` on 2026-12-19 14:27 local time with the text `1 < 2` and `bye` on two lines, and English as the first preferred language
- **WHEN** the reply's HTML part is built
- **THEN** after `My answer` it holds `<br id="lineBreakAtBeginningOfMessage"><div class="AppleOriginalContents" style="direction: ltr;"><br><blockquote type="cite"><div>On 2026-12-19 14:27, Ann Lee wrote:</div><br class="Apple-interchange-newline"><div style="white-space: pre-wrap;">1 &lt; 2<br>bye</div></blockquote></div><br>`, and the `text/plain` part is empty

##### Example: attribution lines
- **GIVEN** the sender and time of the previous example
- **WHEN** the attribution line is built with Traditional Chinese as the first preferred language, then in English without a known time, then in English for the sender `ann@x`
- **THEN** it is `Ann Lee 於 2026-12-19 14:27 寫道：`, then `Ann Lee wrote:`, then `On 2026-12-19 14:27, ann@x wrote:`

##### Example: an HTML original is quoted without its markup
- **GIVEN** an original with only an HTML body `<p>Hi <img src="https://x/t.gif"><b>you</b></p></blockquote>`
- **WHEN** it is quoted
- **THEN** the quoted text is `Hi you`, and the draft holds neither `t.gif` nor a second `</blockquote>`

##### Example: a Markdown reply quotes in both parts
- **GIVEN** `format: "markdown"`, body `**Yes**`, and an original with the text `a`, an empty line and `b`
- **WHEN** the message is built
- **THEN** the `text/plain` part is `Yes`, an empty line, the attribution line, `> a`, `>` and `> b`, and the HTML part holds `<strong>Yes</strong>` before the quote

##### Example: the quote goes inside the body element of an HTML reply
- **GIVEN** `format: "html"` and body `<html><body><p>Yes</p></BODY></html>`
- **WHEN** the message is built
- **THEN** the quote stands between `<p>Yes</p>` and `</BODY></html>`

##### Example: include_original false quotes nothing
- **GIVEN** a reply with `include_original: false` to an original that is only partly downloaded
- **WHEN** the reply is created
- **THEN** the draft carries `In-Reply-To` and `References`, and holds neither `blockquote` nor `AppleOriginalContents`

##### Example: the quote goes before the end tag of the body, not before its look-alikes
- **GIVEN** `format: "html"` and, in turn, the bodies `<body><p>Yes</p></body><!-- </body> -->`, `<p>Yes</p><!-- </body> -->`, `<p title="</body>">Yes</p>` and `<style></body></style><p>Yes</p>`
- **WHEN** the message is built
- **THEN** the quote stands before `</body><!--` in the first and at the end of the other three

##### Example: an HTML body outside the closed form
- **GIVEN** `format: "html"` and, in turn, the bodies `<p>Yes</p><!-- open`, `<div hidden><p>Yes</p>`, `<body><div>Yes</body>`, `<b><i>Yes</b></i>`, `<li>Yes`, `<b><li>Yes</b>`, `<!-- note --!><div hidden>Yes<!-- tail -->`, `<body>Yes</body><div>More</body>`, `<div ="><div hidden>">Yes</div>`, `<svg></svg>`, `<noscript></noscript>`, `<template></template>`, `<script></script>` and `1 < 2 </`
- **WHEN** a reply that quotes its original is built
- **THEN** each fails with a reason that names `include_original: false`

##### Example: the whitespace of a plain-text original
- **GIVEN** an original with the text of two spaces and `code`, a line end, `x`, and two line ends
- **WHEN** it is quoted
- **THEN** the quoted text is two spaces and `code`, a line end, and `x`

##### Example: the first preferred languages that are Traditional Chinese
- **GIVEN** the first preferred language `zh-Hant-TW`, `zh-TW`, `zh-HK`, `zh-MO` or `zh-Hant`, and then `zh-Hans-MO`, `zh-CN`, `zh`, `ja-JP` or `en-TW`
- **WHEN** the language of the attribution line is chosen
- **THEN** it is Traditional Chinese for the first five and English for the others

##### Example: received markup next to combining scalars
- **GIVEN** an original whose text and sender hold `<`, `>`, `&` and `"`, each followed by U+0301 and by U+FE0F, and `<` after U+0600, and one whose HTML body spells `<script>` with character references
- **WHEN** it is quoted
- **THEN** no raw `<` or `>` of the original stands in the HTML part, every other scalar of the text is kept, and a `"` after a Markdown link's address cannot end the attribute

#### Scenario: The original must be found and usable

- **WHEN** a reply's original cannot be used
- **THEN** the call SHALL fail at gate (10), write nothing, and not take the GUI path

##### Example: unusable originals
- **GIVEN** a synthetic store and, in turn: no message with the Message-ID; a message marked deleted; a partly downloaded message; a message whose file is missing; a message whose file carries another Message-ID; a message whose file carries the Message-ID and a second one; a message whose file carries another Message-ID and the requested one only in a comment; a message without any text; a message whose text is one octet over the draft body limit
- **WHEN** `create_draft` is called as a reply with `include_original` `true`
- **THEN** each call fails with a reason naming its case, the timing code is `not_attempted:reply_original`, no row or file is written, no upload is requested, and the GUI path is not called

##### Example: copies of one message
- **GIVEN** the same message in two mailboxes of the account of `from_address`, once with CRLF and once with LF line endings, a row there whose file holds another Message-ID, and another text under the same Message-ID in Junk, in a mailbox under Trash and in another account
- **WHEN** a reply to it is created
- **THEN** the draft is created, quotes the text of the two copies, and the result names the first copy's row id, `ann@example.invalid`, the display name `Ann Lee` and the date

##### Example: two messages with one Message-ID
- **GIVEN** two messages in the account of `from_address` with the same Message-ID that differ, in turn, in sender, in date, in subject, in text, in HTML, in `References` and in `In-Reply-To`, in either order of their rows; and, with `include_original: false`, two that differ in sender where one is only partly downloaded, and two complete ones that differ in text after a partial one
- **WHEN** a reply to that id is created
- **THEN** each call fails with a reason that names the difference, the timing code is `not_attempted:reply_original`, no row or file is written, no upload is requested, and the GUI path is not called

##### Example: an original that may not be used
- **GIVEN** in turn: the message only in another account, also in a mailbox whose path holds `://` and the identifier of the account of `from_address`; only in Junk; only in a mailbox under Trash; once in the account and 1000 times in others; in the Inbox, while Mail names no Junk mailbox, and while Mail does not confirm the Trash mailbox; 51 copies; a complete copy next to one that is only partly downloaded, and next to one without a file
- **WHEN** `create_draft` is called as a reply with `include_original` `true`
- **THEN** each call fails with a reason naming its case, nothing is written, no upload is requested, and the GUI path is not called

##### Example: the copies change while the reply is prepared
- **GIVEN** an original, and a different message with the same Message-ID that is added while Mail is asked for the Junk and Trash mailboxes; then, in turn, after the copies were read, a row with the id that is added, moved to another mailbox, marked deleted or given another date, a file that is replaced, and a partial download that completes
- **WHEN** a reply to it is created
- **THEN** the first call fails because the messages differ, the others because the messages with the id changed, and for each no row or file is written, no upload is requested, and the GUI path is not called

##### Example: the date of the original in the result
- **GIVEN** an original without a date in the index, once with a `Date` header and once with one that cannot be read
- **WHEN** a reply to it is created
- **THEN** the result names the date of the header, then says that the date is unknown

##### Example: the sender in the result
- **GIVEN** originals with these `From` headers, where `N` stands for 200 times `n`

| `From` | Sender in the result |
|---|---|
| `Ann Lee <Ann@x.example>` | `ann@x.example (display name, received text: "Ann Lee")` |
| `<ann@x.example>` | `ann@x.example` |
| `NN <ann@x.example>` | `ann@x.example (display name, received text, cut to its first 200 characters: "N")` |
| `"x <real@bank.example>" <evil@x.example>` | `evil@x.example (display name, received text: "x <real@bank.example>")` |
| `=?utf-8?Q?x_=3Creal=40bank.example=3E=2C?= <evil@x.example>` | `evil@x.example (From header, received text: "x <real@bank.example>, <evil@x.example>")` |
| `=?utf-8?Q?5=22?= <ann@x.example>` | `ann@x.example (From header, received text: "5\" <ann@x.example>")` |
| `A <a@x.example>, B <b@x.example>` | `a@x.example, the first of 2 senders (From header, received text: "A <a@x.example>, B <b@x.example>")` |
| `evil@x.example ("), (") <real@bank.example>` | `evil@x.example, the first of 2 senders (From header, received text: "evil@x.example (\"), (\") <real@bank.example>")` |
| `evil@["], "\"" <real@bank.example>` | `"evil@[\"]", the first of 2 senders (From header, received text: "evil@[\"], \"\\\"\" <real@bank.example>")` |
| `A <a@x.example>, B <b@x.example>, broken` | `a@x.example, the first of 3 senders (From header, received text: "A <a@x.example>, B <b@x.example>, broken")` |
| `Ann <"a ] b"@x.example>` | `"\"a ] b\"@x.example" (display name, received text: "Ann")` |
| `evil@[Z"], "\"" <real@bank.example>`, where `Z` stands for U+0308 | `"evil@[Z\"]", the first of 2 senders (From header, received text: "evil@[Z\"], \"\\\"\" <real@bank.example>")` |
| `Ann` | `a sender whose address cannot be read (From header, received text: "Ann")` |
| none | `a sender whose address cannot be read` |

- **WHEN** a reply to each is created
- **THEN** the result names the sender as in the last column, followed by the date

#### Scenario: The reply parameters are checked before any Mail work

- **WHEN** `create_draft` parses `reply_to_message_id` and `include_original`
- **THEN** unusable values SHALL be refused as invalid parameters

##### Example: reply parameters
- **GIVEN** a `create_draft` call without `transport`
- **WHEN** it carries, in turn, `reply_to_message_id: "<p@x>"` with the variable unset; `"p@x"` with the variable set; `"<a@x> <b@x>"`; `"p@x\r\nBcc: c@x"`; `"not-an-id"`; a number; `include_original: false` without `reply_to_message_id`; `include_original: "no"` with it; and a `subject` with a NUL character with it
- **THEN** the first is refused naming `transport=imap` and `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`, the second is accepted as `p@x`, and the others are refused naming the parameter

##### Example: a rich reply without the variable is refused by its reply parameter
- **GIVEN** a `create_draft` call with `format: "markdown"` and `reply_to_message_id: "<p@x>"`, and the variable unset
- **WHEN** the server runs the tool
- **THEN** the error names `reply_to_message_id`, `transport=imap` and `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`

#### Scenario: A reply that is not created names its alternatives

- **WHEN** the direct write does not create a reply
- **THEN** the error SHALL name the reply, the reason and the alternatives, except that after a write that could not be fully reversed it SHALL name no alternative and SHALL tell the caller to check the Drafts mailbox first

##### Example: a plain reply with Bcc
- **GIVEN** a plain reply with a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error names `reply_to_message_id`, `bcc is not written directly`, `transport: "imap"` and `reply_email`, and the GUI path is not called

#### Scenario: The tool description names what was not observed

- **WHEN** the `create_draft` tool description is inspected
- **THEN** it SHALL carry the caveat of this requirement

##### Example: the reply caveat of create_draft
- **GIVEN** the `create_draft` tool in the server's tool list
- **WHEN** its description is read
- **THEN** it contains `reply_to_message_id`, `longer thread`, `conversation view` and `#480`, and no longer says `this tool sets no In-Reply-To/References`
