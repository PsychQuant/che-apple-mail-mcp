## MODIFIED Requirements

### Requirement: Verify the remote identity before any mutation

The direct path SHALL use the configured account and existing credential handling and serialization. It SHALL require an exact account, mailbox, local row (except for the explicit draft receipt below), remote UID, nonzero UIDVALIDITY and matching unique Message-ID before issuing a mutation. It SHALL reject ambiguous selectors, deleted messages, conflicting local state and stale identities. It SHALL NOT use the local row ID as an IMAP UID or select a mailbox by a display-name guess.

The direct path SHALL read the local identity again during verification and refuse when it differs from the first read. That comparison and the comparison with the caller's values SHALL be byte for byte, except that the account address and UUID the caller gives are compared without regard to ASCII letter case. `expected_message_id` is optional. Without it no value of the caller names the message, so the checks establish only that the row names one message on the server and did not change during the call; the parameter description SHALL say so.

#### Scenario: A stale generation stops the write

- **WHEN** the selected mailbox has a different UIDVALIDITY or the UID belongs to another Message-ID
- **THEN** no flag, copy, move, expunge, script or GUI call is issued

##### Example: Changed generation

- **GIVEN** the index associates UID 501 with UIDVALIDITY 700
- **WHEN** the server selects the mailbox with UIDVALIDITY 701
- **THEN** the operation is refused with no mutation command

#### Scenario: The local row changes during verification

- **WHEN** the second read of the local identity differs from the first in any byte
- **THEN** the operation is refused with no mutation command

##### Example: a mailbox respelled during verification is another mailbox
- **GIVEN** the first read gives the mailbox `Café` with U+00E9
- **WHEN** the second read gives `Café` with `e` and U+0301, which Unicode treats as equivalent
- **THEN** the two identities differ
