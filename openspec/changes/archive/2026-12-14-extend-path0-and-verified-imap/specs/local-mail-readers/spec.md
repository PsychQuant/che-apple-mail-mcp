## Purpose

Reduce Mail automation by reading local configuration and indexed messages with explicit provenance and predictable failure modes.

## ADDED Requirements

### Requirement: Parse single addresses without Mail

Both address extraction tools SHALL handle a single mailbox in Swift, including bare addresses, quoted display names, escaped quotes, Unicode and comments. They SHALL NOT invoke Mail. They SHALL reject unsafe or ambiguous input.

#### Scenario: One mailbox with a quoted comma

- **WHEN** the caller passes `"Doe, Jane" <jane@example.invalid>`
- **THEN** the two tools return `Doe, Jane` and `jane@example.invalid` independently without a script
- **AND** a list of two mailboxes or a line break is rejected

### Requirement: Read local settings before automation

The server SHALL use available, verified Mail files for signature names and content, rule names and settings, SMTP server names and host names, and Mail version information. It SHALL preserve existing useful fields, disclose unavailable dynamic fields on a partial app report, and neither execute signature content nor expose credentials. A missing, ambiguous, inaccessible or unsupported source SHALL allow only the existing native read in auto or a named failure in never. Local test storage SHALL be isolated.

#### Scenario: Known and unsupported local metadata

- **WHEN** a supported plist or signature fixture is available
- **THEN** the matching result is returned without a Mail call
- **AND** a missing or malformed source in never cannot turn into a successful empty list or an AppleScript call

##### Example: SMTP metadata only

- **GIVEN** a local delivery account named `Work` uses `smtp.example.invalid`
- **WHEN** the SMTP list is requested
- **THEN** the only fields returned are `name` equal to `Work` and `server_name` equal to `smtp.example.invalid`

### Requirement: Verify configured mailbox roles before reading

A user-provided role map SHALL be scoped by account UUID and matched by exact path components to one indexed mailbox. The server SHALL mark configured role results and keep them separate from proof obtained through Mail. It SHALL NOT use these results to authorize changes or infer roles from names. Local draft listing SHALL require a verified drafts mapping.

#### Scenario: Local drafts with explicit roles

- **WHEN** only one mailbox of the specified account matches the configured drafts components
- **THEN** its messages return the existing draft ID and subject fields
- **AND** ambiguous or missing matches cannot broaden the query to another mailbox

##### Example: Nested Drafts folder

- **GIVEN** an account explicitly maps drafts to `["Parent", "Drafts"]`
- **WHEN** a draft listing is requested in never
- **THEN** its only result identifies row `10` with subject `Re: first` and source `configured`

### Requirement: Read smart mailboxes and evaluate supported criteria

The server SHALL list definitions from Mail's smart mailbox plist and evaluate supported criteria in the Envelope Index. It SHALL refuse unsupported conditions and unresolved special mailbox exclusions without returning partial matches. The never policy SHALL prohibit native resolution and GUI operations.

#### Scenario: Smart mailbox proof is incomplete

- **WHEN** a criterion is not evaluable or a necessary exclusion cannot be resolved locally in never
- **THEN** the server returns a named refusal without calling Mail or listing unfiltered messages

##### Example: Unsupported body criterion

- **GIVEN** a smart mailbox contains a Body criterion with expression `unsupported`
- **WHEN** its messages are requested in never
- **THEN** the call refuses the untranslatable predicate without running a script
