## MODIFIED Requirements

### Requirement: List VIP senders via filesystem

The system SHALL list VIP senders by reading `MailData/VIPMailboxes.plist` under the mail storage path, which is `~/Library/Mail/V10` unless a test overrides it (`mailStoragePathOverride`), so in production the file is `~/Library/Mail/V10/MailData/VIPMailboxes.plist`. When the reader was built with a VIP list path (a test seam), it SHALL read that file instead, and a reader that opened SHALL NOT read the user's VIP list. An empty listing SHALL mean that the file was read and lists nobody. A file that does not exist, cannot be read, is not a property list, or is a property list other than an array of dictionaries SHALL be a failed read, whichever path was read, and SHALL NOT be listed as empty.

`list_vip_senders` SHALL answer from that file when the reader opened and the read succeeded, and SHALL NOT ask Mail in that case. When the read failed, `auto` SHALL log the cause through `Diagnostics.emit` and ask Mail with AppleScript, and `never` SHALL fail with `LOCAL_DATA_UNAVAILABLE` and the cause. Neither the log line nor the error SHALL carry the file's path or anything it holds. When the reader did not open, `auto` asks Mail and `never` fails, as for the other local-first reads.

#### Scenario: List VIP senders

- **WHEN** `list_vip_senders` is called, the reader opened, and VIPMailboxes.plist is an array of dictionaries
- **THEN** the system returns those entries, an empty array included, and runs no AppleScript

#### Scenario: The VIP list could not be read

- **WHEN** the reader opened and VIPMailboxes.plist is absent, unreadable, not a property list, or not an array of dictionaries
- **THEN** the read fails with that cause and gives no empty list

##### Example: a VIP list that was not read is not an empty list
- **GIVEN** one path where no file exists, one file that is not a property list, one whose root is a dictionary, and one whose root is an empty array
- **WHEN** VIP senders are listed from each
- **THEN** the first three fail, each with its own cause, and the last gives an empty list

##### Example: a failed read of the VIP list is logged and Mail is asked
- **GIVEN** a server in `auto` whose VIP list path leads to no file, and a list script that returns `mail@example.invalid`
- **WHEN** `list_vip_senders` is called
- **THEN** standard error says that the file does not exist, one script ran, and the result is what it returned

##### Example: under never a failed read of the VIP list is a named failure
- **GIVEN** the same server in `never`
- **WHEN** `list_vip_senders` is called
- **THEN** the call fails with `LOCAL_DATA_UNAVAILABLE` and `The VIP list file does not exist.`, and no script ran

#### Scenario: A reader built with a VIP list path reads only that file

- **WHEN** the reader was built with a VIP list path and VIP senders are listed
- **THEN** the system SHALL return the entries of that file
- **AND** a path to a file that does not exist SHALL be a failed read, not a reason to read the user's list

##### Example: an injected VIP list is the one listed
- **GIVEN** a reader built with a VIP list path whose plist holds one entry, the dictionary `{"address": "vip@example.invalid"}`
- **WHEN** VIP senders are listed
- **THEN** the listing is exactly that one entry

#### Scenario: A server built with a VIP list path answers list_vip_senders from it

- **WHEN** the server was built with a VIP list path, its reader opened, and `list_vip_senders` is called
- **THEN** the result SHALL be the entries of that file
- **AND** no AppleScript SHALL run

##### Example: list_vip_senders answers from the server's VIP list path
- **GIVEN** a server built over a fixture index with a VIP list path whose plist holds the one entry `{"address": "vip@example.invalid"}`, and script seams that fail any AppleScript
- **WHEN** `list_vip_senders` is called
- **THEN** the result is a JSON array holding exactly that entry, and no script ran

#### Scenario: Without a VIP list path the reader reads under the mail storage path

- **WHEN** the reader was built without a VIP list path and VIP senders are listed
- **THEN** the system SHALL read `MailData/VIPMailboxes.plist` under the mail storage path
- **AND** with no test override of the mail storage path that file SHALL be `~/Library/Mail/V10/MailData/VIPMailboxes.plist`

##### Example: without an injected path the user's VIP list is read
- **GIVEN** no VIP list path and no test override of the mail storage path
- **WHEN** the default VIP list path is resolved
- **THEN** it is `<home>/Library/Mail/V10/MailData/VIPMailboxes.plist`

##### Example: the default follows the test override of the mail storage path
- **GIVEN** the mail storage path overridden to a test directory whose `MailData/VIPMailboxes.plist` holds the one entry `{"address": "override@example.invalid"}`, and a reader built without a VIP list path
- **WHEN** VIP senders are listed
- **THEN** the listing is exactly that entry
