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

- **WHEN** `create_draft` is invoked while Accessibility is not granted and the direct-write path does not create the draft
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
- **WHEN** the GUI path refuses the name
- **THEN** both errors give that reason; the first also says that an upload Mail may already have begun is not ruled out and to check the Drafts mailbox, and the second does not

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
