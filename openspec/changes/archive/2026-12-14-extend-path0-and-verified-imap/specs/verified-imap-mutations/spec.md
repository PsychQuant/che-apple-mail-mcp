## Purpose

Use verified remote identities for explicit IMAP changes and separate local cache evidence from confirmed server state.

## ADDED Requirements

### Requirement: Measure local flag updates in isolation

The experiment SHALL use synthetic rows and a disposable database. It SHALL compare read columns, bitmap flags, mailbox counters, action queues and simulated remote evidence. No application path SHALL write flags to the live Mail database.

#### Scenario: A local update lacks an upload action

- **WHEN** synthetic local read fields and flags change without an upload queue entry
- **THEN** the experiment records local counter changes, absence of queued work and unchanged remote evidence, including after a reopen

##### Example: Read bit and count

- **GIVEN** one unread synthetic row 42 has flags 0 and no queued actions
- **WHEN** the experiment changes both the read column and bit 1 to 1
- **THEN** the unread count becomes 0, the server read column stays 0 and the action count stays 0

### Requirement: Verify the remote identity before any mutation

The direct path SHALL use the configured account and existing credential handling and serialization. It SHALL require an exact account, mailbox, local row (except for the explicit draft receipt below), remote UID, nonzero UIDVALIDITY and matching unique Message-ID before issuing a mutation. It SHALL reject ambiguous selectors, deleted messages, conflicting local state and stale identities. It SHALL NOT use the local row ID as an IMAP UID or select a mailbox by a display-name guess.

#### Scenario: A stale generation stops the write

- **WHEN** the selected mailbox has a different UIDVALIDITY or the UID belongs to another Message-ID
- **THEN** no flag, copy, move, expunge, script or GUI call is issued

##### Example: Changed generation

- **GIVEN** the index associates UID 501 with UIDVALIDITY 700
- **WHEN** the server selects the mailbox with UIDVALIDITY 701
- **THEN** the operation is refused with no mutation command

### Requirement: Verify pending draft receipts without a local row

Only `mark_read` and `flag_email` with explicit IMAP transport SHALL accept an `appended` draft receipt in place of a local ID. The caller SHALL supply the configured account UUID, address and drafts mailbox. The tool SHALL require a nonzero UInt32 UID and UIDVALIDITY, reject the wildcard UID, and recheck the unique Message-ID, server drafts role and Draft flag. A receipt SHALL NOT authorize transfers or deletion. A local failure SHALL NOT select a receipt implicitly.

#### Scenario: Receipt from a newly appended draft

- **WHEN** a draft has not yet appeared in the local index but its complete receipt is supplied
- **THEN** the tool verifies it against the configured drafts mailbox before changing a single flag
- **AND** an unmarked message, stale generation, ambiguous selector or different mailbox permits no write

##### Example: Receipt for UID 501

- **GIVEN** an appended draft receipt names UID 501 and UIDVALIDITY 700
- **WHEN** the server confirms the drafts mailbox and Draft flag on `<one@example.invalid>`
- **THEN** setting Seen and clearing Flagged issue exactly one command each to UID 501

### Requirement: Change a single flag and read it back

For explicit IMAP changes the server SHALL change only the requested Seen or Flagged flag on the verified UID. It SHALL return `unchanged` without a write if the observed state already matches, `confirmed` only after checking the resulting state, and `unknown` for uncertain outcomes after dispatch. It SHALL NOT retry or write to the local store.

#### Scenario: Lost response during a flag change

- **WHEN** a requested flag write loses its response or fails verification
- **THEN** the tool reports `unknown` with no second attempt or Mail fallback

##### Example: Missing flag evidence

- **GIVEN** UID 501 is read and the IMAP library represents a missing FLAGS field as an empty list
- **WHEN** a read-back omits FLAGS and a UID search cannot confirm the empty state
- **THEN** the server refuses before writing or returns `unknown` after dispatch, without repeating the change

### Requirement: Verify move copy and trash without broad expunge

Copy and move SHALL address one UID and a distinct, exactly identified destination. Move SHALL require native MOVE with fallback disabled. Delete SHALL only move to the unique server-declared Trash mailbox. A confirmed transfer SHALL require a verified source-to-destination UID mapping, a matching destination identity and correct source disposition. No general EXPUNGE or retry is allowed.

#### Scenario: Transfer completion and partial outcomes

- **WHEN** the server reports a transfer
- **THEN** the destination UID and Message-ID and source disposition are checked before reporting `confirmed`
- **AND** missing or contradictory evidence after dispatch produces `unknown` without a retry
