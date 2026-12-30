## MODIFIED Requirements

### Requirement: Read local settings before automation

The server SHALL use available, verified Mail files for signature names and content, rule names and settings, SMTP server names and host names, and Mail version information. It SHALL preserve existing useful fields, disclose unavailable dynamic fields on a partial app report, and neither execute signature content nor expose credentials. A missing, ambiguous, inaccessible or unsupported source SHALL allow only the existing native read in auto or a named failure in never. A file that is rewritten, replaced or removed while it is read SHALL count as inaccessible: after the read, the path SHALL still lead to the file that was opened, with the size, modification time and change time it had before the first byte was read. A write that leaves both times as they were, and a file that was already half written before the read, are not detected. Local test storage SHALL be isolated.

#### Scenario: Known and unsupported local metadata

- **WHEN** a supported plist or signature fixture is available
- **THEN** the matching result is returned without a Mail call
- **AND** a missing or malformed source in never cannot turn into a successful empty list or an AppleScript call

##### Example: SMTP metadata only

- **GIVEN** a local delivery account named `Work` uses `smtp.example.invalid`
- **WHEN** the SMTP list is requested
- **THEN** the only fields returned are `name` equal to `Work` and `server_name` equal to `smtp.example.invalid`

#### Scenario: A local file changes while it is read

- **WHEN** a local settings file is rewritten in place, replaced or removed between the moment it is opened and the end of the read
- **THEN** its contents are not used, also when its size did not change

##### Example: a rewrite in place of the same size is refused
- **GIVEN** a settings file with 12 bytes
- **WHEN** the same file is overwritten with 12 other bytes after it was opened and before it was read
- **THEN** the read is refused, and a later read of the file at rest returns the new bytes

##### Example: a file replaced during the read is refused
- **GIVEN** a settings file that was opened
- **WHEN** another file is renamed over its path before the read ends
- **THEN** the read is refused
