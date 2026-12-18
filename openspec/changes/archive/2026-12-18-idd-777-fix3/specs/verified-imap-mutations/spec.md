## MODIFIED Requirements

### Requirement: Verify pending draft receipts without a local row

Only `mark_read` and `flag_email` with explicit IMAP transport SHALL accept an `appended` draft receipt in place of a local ID. The caller SHALL supply the configured account UUID, address and drafts mailbox. The tool SHALL require a nonzero UInt32 UID and UIDVALIDITY, reject the wildcard UID, and recheck the unique Message-ID, the drafts mailbox and the Draft flag. The drafts mailbox is the one the direct transport finds for the account, in its fixed order: the mailbox the server marks as drafts, or, when the server marks none, the selectable mailbox the maintainer named in `direct-transport.json`; the receipt's mailbox SHALL be that mailbox, compared as written. When that lookup refuses, its own reason SHALL be reported. A receipt SHALL NOT authorize transfers or deletion. A local failure SHALL NOT select a receipt implicitly.

#### Scenario: Receipt from a newly appended draft

- **WHEN** a draft has not yet appeared in the local index but its complete receipt is supplied
- **THEN** the tool verifies it against the configured drafts mailbox before changing a single flag
- **AND** an unmarked message, stale generation, ambiguous selector or different mailbox permits no write

##### Example: Receipt for UID 501

- **GIVEN** an appended draft receipt names UID 501 and UIDVALIDITY 700
- **WHEN** the server confirms the drafts mailbox and Draft flag on `<one@example.invalid>`
- **THEN** setting Seen and clearing Flagged issue exactly one command each to UID 501
