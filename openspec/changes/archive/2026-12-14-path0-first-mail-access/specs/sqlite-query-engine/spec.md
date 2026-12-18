## MODIFIED Requirements

### Requirement: SQLite database connection management

The system SHALL open `~/Library/Mail/V10/MailData/Envelope Index` in read-only mode using `SQLITE_OPEN_READONLY`. The system SHALL verify the database file exists and is accessible before attempting to open it. If the file is not accessible, the system SHALL return an error message stating that Full Disk Access permission is required.

The system SHALL keep ONE read-only connection that concurrent request handlers share. That connection SHALL be opened in serialized threading mode (`SQLITE_OPEN_FULLMUTEX`) and SHALL carry a busy timeout (`sqlite3_busy_timeout`, 5000 ms), so that overlapping read tools queue on the connection instead of using it at the same time. Each reader method SHALL prepare, step and finalize its statements within its own call.

A failure to open the Envelope Index SHALL NOT be final for the process. The system SHALL treat the index reader as unavailable until an open succeeds, retry the open when a read tool needs the reader and at least 30 seconds have passed since the last attempt, and log every retry outcome to stderr together with the result and `errno` of a plain read probe of the index file. A failure that repeats unchanged SHALL NOT be logged again. A connection counts as open only after a first query (`SELECT 1 FROM sqlite_master LIMIT 1`) has run on it.

#### Scenario: Successful database connection

- **WHEN** the MCP server initializes and the Envelope Index database is accessible
- **THEN** the system opens a read-only SQLite connection in serialized mode with a busy timeout, ready to serve queries from concurrent request handlers

##### Example: An independent local read

- **GIVEN** the injected index contains one mailbox with an unread count of 7
- **WHEN** a `never` server starts and handles `get_unread_count` without filters
- **THEN** it reports 7 without invoking a script or requesting a sync

#### Scenario: Concurrent read tools share the connection safely

- **WHEN** two or more read tools (for example `get_special_mailboxes`, `search_emails`, `list_mailboxes`) run at the same time against the same server process
- **THEN** every call completes with the same result it would have produced alone, no call crashes the process or spins without making progress, and the calls queue on the shared connection instead of overlapping on it

#### Scenario: Database file not accessible

- **WHEN** the MCP server attempts to open the Envelope Index and the file does not exist or access is denied
- **THEN** the system returns an error indicating Full Disk Access permission is required for the terminal application

##### Example: Missing test index

- **GIVEN** the index path points to a missing file in a temporary directory
- **WHEN** the server in `never` handles `get_unread_count` without filters
- **THEN** it reports `LOCAL_DATA_UNAVAILABLE` with Full Disk Access guidance, and the index file remains absent

#### Scenario: Index unavailable at startup becomes available later

- **WHEN** the Envelope Index cannot be opened when the MCP server starts, and can be opened 30 or more seconds later
- **THEN** the first read tool that needs the index after that moment opens the reader, takes the SQLite fast path, and logs that the reader recovered. During the outage only tools with an existing Mail fallback in the `auto` policy can use that fallback. In `never` the server SHALL NOT invoke Mail.

#### Scenario: A repeated identical failure is logged once

- **WHEN** the Envelope Index cannot be opened, and every retry fails with the same error and the same probe result
- **THEN** the failure is logged at startup and not again on later retries; a changed error or probe result, or an explicit `check_fda`, is logged

#### Scenario: check_fda reports the server's actual state

- **WHEN** `check_fda` runs while the server's index reader is unavailable
- **THEN** the system retries the open at once, ignoring the retry interval, and the report states whether the reader is open, has just recovered, or is still unavailable (with the open error and the instruction to reconnect the server), instead of reporting only whether the file can be read

#### Scenario: Database file path with V10

- **WHEN** the system resolves the Envelope Index path
- **THEN** the system uses `~/Library/Mail/V10/MailData/Envelope Index` with the V10 path segment defined as a named constant

### Requirement: List accounts via filesystem

By default `list_accounts` SHALL enumerate UUID-named directories in `~/Library/Mail/V10/` and resolve account names from `MailData/Signatures/AccountsMap.plist` without requiring an open Envelope Index. It SHALL distinguish an unreadable directory from a successful scan with no accounts. A file or symbolic link with a UUID name SHALL NOT count as an account directory. Injected test storage and mappings SHALL replace the production sources.

For local rows the server SHALL keep `id` and `uuid` equal to the directory UUID, use the resolved primary address as `name`, `display_name`, `user_name` and the sole `email_addresses` entry when known, and report `account_source: "local"`, `identity_complete: false`, and JSON null for `enabled`. For a missing or opaque mapping it SHALL use the UUID as both names, an empty `user_name` and an empty address list. It SHALL NOT disclose an opaque account URL as a local address. The local row returned by `get_account_info` SHALL follow the same field semantics.

In `auto`, if scanning fails or any local row lacks a primary address, the default listing SHALL try the existing native listing once. It SHALL return native rows annotated with `account_source: "mail"` on success. If native listing fails, it SHALL retain the local results from a successful scan or report an error if neither source succeeded. In `never` the default listing SHALL use local results only and report `LOCAL_DATA_UNAVAILABLE` for a failed scan. The server SHALL accept an optional boolean `include_configured`, default false. True in `auto` SHALL require the native listing and propagate its failure. True in `never` SHALL fail with `MAIL_APP_DISABLED`. An explicitly supplied non-boolean SHALL fail before requesting account data.

#### Scenario: List all accounts

- **WHEN** `list_accounts` is called with default arguments, the account directories all have mapped addresses, and the index is unavailable
- **THEN** the system returns the locally derived array with UUIDs and primary addresses without requesting Mail or connecting to a server

##### Example: One mapped account

- **GIVEN** directory `11111111-1111-4111-8111-111111111111` has mapped address `owner@example.invalid`
- **WHEN** the caller requests the default list
- **THEN** the only row has that UUID as `id`, name `owner@example.invalid`, `enabled: null`, `account_source: "local"` and `identity_complete: false`

#### Scenario: Missing address in the local mapping

- **WHEN** an opaque Exchange account is present and `auto` cannot fetch the native listing
- **THEN** the result keeps that account's UUID and empty addresses without asserting an enabled state
- **AND** the same scan in `never` returns the local rows without any native attempt

#### Scenario: Configured aliases or enabled state requested

- **WHEN** the caller specifies `include_configured: true` in `auto`
- **THEN** the server returns the native list with configured addresses and boolean enabled state or reports the native failure
- **AND** in `never` the call is refused before dispatch

#### Scenario: Empty directory and inaccessible directory

- **WHEN** the directory is readable but has no account directories
- **THEN** default listing returns an empty array without asking Mail
- **AND** an unreadable directory in `never` produces a named error instead of an empty array
