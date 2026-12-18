## Purpose

The MCP server uses locally available mail data before asking Mail to act. A process can forbid application control while retaining local reads and explicitly requested direct transport.

## ADDED Requirements

### Requirement: Select Mail access once at server startup

The MCP server SHALL read `CHE_MAIL_APP_ACCESS` once. Absence and the exact value `auto` select local-first access with existing application-dependent operations available. The exact value `never` disables application control. Every other value SHALL fail startup before tool registration with an error naming the setting and supported values without echoing the input. A tool argument SHALL NOT change this policy. Independent server instances SHALL NOT share mutable policy state.

Production startup, initialization, and tool discovery SHALL NOT request new mail, start an AppleScript, attempt a native identity refresh, open a URL or connect to a mail server. The local index provider SHALL retain its initial open and recovery behavior. Explicit synchronization tools in `auto` SHALL remain available. The internal startup-sync test option SHALL default to false and SHALL be ineffective in `never`.

#### Scenario: Start without any mail applications

- **WHEN** a client initializes and lists tools with the setting absent, set to `auto`, or set to `never`
- **THEN** the server retains the same tool names and MCP access annotations and starts no Mail or transport work
- **AND** an unavailable Envelope Index does not prevent the handshake

#### Scenario: Version warning without a startup sync

- **WHEN** the running binary is older than the version in its local sidecar at startup
- **THEN** the existing restart warning reaches standard error independently of Mail, without an Automation preflight
- **AND** a matching version stays silent and a later mismatch can still trigger the existing one-time warning

##### Example: A newer binary has been installed

- **GIVEN** the running version is `5.0.0` and the adjacent version file contains `99.0.0`
- **WHEN** the server starts in `never`
- **THEN** standard error names the installed version and advises restarting, without calling a script

#### Scenario: Invalid value

- **WHEN** the setting is empty, misspelled or mixed case
- **THEN** the server refuses startup without falling back to a more permissive value

##### Example: Typo in a restricted configuration

- **GIVEN** the environment contains `CHE_MAIL_APP_ACCESS=nevre`
- **WHEN** the server is constructed
- **THEN** the error names `CHE_MAIL_APP_ACCESS`, `auto` and `never`, omits `nevre`, and no tool is registered

#### Scenario: Explicit startup work in the controlled stdio probe

- **WHEN** the test probe requests startup sync in `auto` and blocks its fake runner for six seconds
- **THEN** the existing initialization and shutdown deadlines remain effective
- **AND** in `never` even the explicit startup request does not enter the runner

### Requirement: Enforce the complete operation before touching Mail

The server SHALL classify every registered tool name exactly once as independent of application control, locally available with conditional Mail use, direct transport, or dependent on application control. A registered tool with no classification SHALL NOT execute in `never`. Unknown tool names SHALL still be reported as unknown. Explicit non-prompting permission probes, log inspection, compose-length calculation and local classification policy management SHALL remain available.

In `never` the server SHALL refuse operations that require AppleScript, an Apple Event to perform a Mail action, GUI automation, or opening a mail URL with `MAIL_APP_DISABLED` and the tool name before performing any side effect of the operation. The refusal SHALL precede draft insertion, classification planning or dispatch, clipboard capture, URL opening, script execution and network fallback. This restriction SHALL hold when Mail is already running. In `auto` the current safeguards on Mail-dependent writes SHALL remain effective.

#### Scenario: A tool requires Mail

- **WHEN** a Mail-dependent operation such as `mark_read`, `create_draft`, `apply_email_classification` or `open_mailto` is requested in `never`
- **THEN** the caller receives a policy refusal without a script, clipboard change, window, draft, plan, audit entry or remote write

##### Example: Direct draft still needs Mail

- **GIVEN** `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` and `CHE_MAIL_APP_ACCESS=never`
- **WHEN** `create_draft` has eligible plain text and a known sender
- **THEN** it fails with `MAIL_APP_DISABLED` before entering the direct writer or its GUI fallback

#### Scenario: Concurrent policies

- **WHEN** two server instances under different policies receive the same Mail-dependent request
- **THEN** only the `auto` instance can reach its injected native runner

### Requirement: Local reads preserve missing, partial and empty results

The server SHALL attempt existing local reads before their native alternatives. In `auto` it SHALL preserve existing tool-specific fallback eligibility and SQLite-only search projections. In `never` it SHALL check every conditional Mail boundary, including per-item and download paths. When an operation would require a forbidden native fallback and has no usable local answer, the result SHALL contain `LOCAL_DATA_UNAVAILABLE`, the tool name and a reason. A known permission failure SHALL retain guidance about Full Disk Access. Diagnostics SHALL NOT announce an AppleScript fallback that the policy suppresses. Parameter errors, definitive empty results, attachment destination checks and publication failures SHALL retain their distinct outcomes. A local miss SHALL NOT trigger an IMAP or SMTP request.

#### Scenario: Full local hit or confirmed empty result

- **WHEN** a valid local lookup finds the requested data or a query completes with no matching rows
- **THEN** either policy returns the existing successful result without entering an application or direct-transport fallback

##### Example: Empty search is conclusive

- **GIVEN** the test index contains one subject `first` and the policy is `never`
- **WHEN** `search_emails` searches subject `absent` with `limit: 5`
- **THEN** the response contains `results: []`, `returned: 0`, `limit: 5` and `truncated: false`

#### Scenario: Partial message

- **WHEN** `get_email` in `never` reads valid headers from a partial message with no downloaded body
- **THEN** it preserves the available content with `body_downloaded: false` and `nudge_delivered: false` without requesting a download

#### Scenario: Missing attachment or unavailable reader

- **WHEN** a missing local part would require Mail to download it or a local query fails and needs native fallback in `never`
- **THEN** the tool reports the local limitation without invoking Mail even with `download_if_missing: true`
- **AND** the failure does not publish a substitute file or overwrite an existing destination

#### Scenario: Mixed batch

- **WHEN** `get_emails_batch` or `list_attachments_batch` encounters a local miss between two local hits in `never`
- **THEN** the server preserves both successes and places the failed item's ID and named error in its original position without a native call

### Requirement: Export identity refresh requires an explicit request

Both `batch_export_emails_markdown` and `export_emails_markdown` SHALL read local content. With `opts.refresh_identity` false or absent, an export in `auto` SHALL use an already cached identity snapshot younger than 300 seconds if available. A cache miss, expiry, or refresh in flight without a fresh snapshot SHALL use local identity data immediately without starting or joining a refresh. In `never` exports SHALL use local identity data only. A local-only decision SHALL retain `identity_source: "sqlite_primary_fallback"`, `identity_complete: false` and `direction_inferred: true` on written items. A missing alias SHALL NOT be proof of incoming mail.

In `auto`, `opts.refresh_identity: true` SHALL use the existing forced refresh with its existing grant requirement, coalescing, five-second wait budget, failure disclosure and cancellation behavior. In `never` that request SHALL return `MAIL_APP_DISABLED` before creating any export output. Existing input validation, path containment, locking, draft and attachment handling SHALL remain in force.

#### Scenario: Cold and expired cache

- **WHEN** an export has no usable cached snapshot and no refresh was requested
- **THEN** it discloses inferred directions without loading native identities

##### Example: Cache lifetime boundary

| Age in seconds | Existing snapshot | Result in auto with refresh absent |
| --- | --- | --- |
| 299 | complete | mail_account_cache |
| 300 | complete | sqlite_primary_fallback |
| 301 | complete | sqlite_primary_fallback |

#### Scenario: Explicit refresh

- **WHEN** two `auto` exports request a concurrent refresh
- **THEN** they share one native refresh and retain existing attribution and cancellation behavior
- **AND** a `never` export requesting the same option fails without a native call or output files

### Requirement: Direct transport remains explicit and independent

In both policies only the explicitly selected `append_draft` and `send_draft` tools SHALL use the existing direct transport for configured accounts. Selecting `draft_id` SHALL retain the local Message-ID lookup. A server-side `message_id` SHALL NOT require local message lookup. Invalid configuration or unavailable credentials SHALL NOT cause an application fallback. A failed or uncertain write SHALL NOT be repeated through another route. Existing duplicate submission prevention, refusal of Mail-marked drafts, and separate post-submission outcomes SHALL remain in force.

#### Scenario: Configured account without an index

- **WHEN** the caller explicitly appends a draft and then separately selects it by `message_id` with an injected direct session in `never`
- **THEN** the tools can complete using the server-side ID without opening Mail or requiring a local index

#### Scenario: Unavailable or uncertain transport

- **WHEN** an account is not configured or an append or submission returns `unknown`
- **THEN** the existing refusal or unknown outcome reaches the caller without any other write, script or GUI attempt
