## MODIFIED Requirements

### Requirement: Verify configured mailbox roles before reading

A user-provided role map SHALL be scoped by account UUID and matched by exact path components to one indexed mailbox. The server SHALL mark configured role results and keep them separate from proof obtained through Mail. It SHALL NOT use these results to authorize changes or infer roles from names. Local draft listing SHALL require a verified drafts mapping.

A configured drafts path says which mailbox to read, not what each message in it is: the mailbox can hold other mail. The local draft listing SHALL return every undeleted message of the configured mailbox, and each row SHALL carry `is_draft` as true, false or null (unknown), the value `list_emails` gives for the same message. A row SHALL NOT be left out because its status is false or unknown: a draft synced from a server or another device can carry no evidence of being a draft, and its status reads false when the mailbox name is not one the server knows as a drafts folder. The tool description SHALL say that the configured result is the content of the mailbox and not a list of verified drafts.

#### Scenario: Local drafts with explicit roles

- **WHEN** only one mailbox of the specified account matches the configured drafts components
- **THEN** its messages return the existing draft ID and subject fields
- **AND** ambiguous or missing matches cannot broaden the query to another mailbox

##### Example: Nested Drafts folder

- **GIVEN** an account explicitly maps drafts to `["Parent", "Drafts"]`
- **WHEN** a draft listing is requested in never
- **THEN** its only result identifies row `10` with subject `Re: first` and source `configured`

#### Scenario: Configured drafts mailbox holds other mail

- **WHEN** the configured drafts mailbox holds drafts, ordinary messages and messages whose draft status is unknown
- **THEN** every undeleted one of them is returned with source `configured`, and its `is_draft` tells which it is

##### Example: Configured drafts mailbox with other mail

| message in the configured mailbox | listed | `is_draft` |
| --------------------------------- | ------ | ---------- |
| Mail's draft type | yes | `true` |
| type 0, no draft evidence, the mailbox is named `All Mail` | yes | `false` |
| type 0, no draft evidence, the mailbox is named as a drafts folder | yes | `null` |
| no type value | yes | `null` |
| deleted | no | not applicable |
