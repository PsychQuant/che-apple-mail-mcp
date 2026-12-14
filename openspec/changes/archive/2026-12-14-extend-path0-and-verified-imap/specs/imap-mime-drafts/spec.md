## Purpose

Prepare an editable message in the configured server's drafts mailbox without a compose window and leave submission as a separate decision.

## ADDED Requirements

### Requirement: Compose MIME drafts without Mail

Explicit IMAP `create_draft` SHALL validate a configured sender, To, Cc and Bcc recipients, display names, subject and body. It SHALL support plain text and HTML, encode names and non-ASCII data correctly, reject injected headers, reject unknown arguments and refuse unsupported signature choices. An explicit reply Message-ID SHALL create threading headers without inferring recipients. The generated MIME SHALL carry no Mail draft marker.

#### Scenario: A named recipient and reply reference

- **WHEN** a verified sender creates a draft with a named recipient, a Cc recipient and a valid reply Message-ID
- **THEN** the decoded recipients and content match the request, the threading headers include the parent, and no SMTP or GUI operation occurs

##### Example: Named Cc round trip

- **GIVEN** Cc is `李同學 <cc@x.example>` and the parent ID is `<parent@x.example>`
- **WHEN** the draft is appended to the synthetic Drafts mailbox
- **THEN** the decoded Cc matches the input and both In-Reply-To and References contain `<parent@x.example>`

### Requirement: Validate attachments before direct append

The new draft route SHALL apply existing outbound file restrictions before accessing attachment bytes and SHALL enforce regular files, bounded sizes and safe MIME filenames. Invalid data SHALL stop before connecting. The server SHALL issue at most one APPEND, retain the existing outcome semantics and return the generated Message-ID. It SHALL leave `append_draft` and the separate `send_draft` protections intact.

#### Scenario: A draft has an attachment

- **WHEN** an allowed file is attached to a direct draft
- **THEN** its MIME part round-trips the filename and bytes
- **AND** a denied file causes no connection or draft while an uncertain append causes no second write

##### Example: Binary and empty files

- **GIVEN** `data.bin` contains the byte range 0 through 255 and `empty.txt` contains zero bytes
- **WHEN** a draft with an HTML alternative includes both attachments
- **THEN** the decoded parts retain both filenames and preserve the 256 bytes and the empty file
