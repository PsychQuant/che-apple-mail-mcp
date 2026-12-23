## MODIFIED Requirements

### Requirement: Validate attachments before direct append

The new draft route SHALL apply existing outbound file restrictions before accessing attachment bytes and SHALL enforce regular files, bounded sizes and safe MIME filenames. A path that leads into the closed part of the home directory, as condition 6 of Requirement: Direct-write attachments (`message-composition`) defines it, SHALL be refused by its number, before anything else is said about any path. Invalid data SHALL stop before connecting. The server SHALL issue at most one APPEND, retain the existing outcome semantics and return the generated Message-ID. It SHALL leave `append_draft` and the separate `send_draft` protections intact.

#### Scenario: A draft has an attachment

- **WHEN** an allowed file is attached to a direct draft
- **THEN** its MIME part round-trips the filename and bytes
- **AND** a denied file causes no connection or draft while an uncertain append causes no second write

##### Example: Binary and empty files

- **GIVEN** `data.bin` contains the byte range 0 through 255 and `empty.txt` contains zero bytes
- **WHEN** a draft with an HTML alternative includes both attachments
- **THEN** the decoded parts retain both filenames and preserve the 256 bytes and the empty file
