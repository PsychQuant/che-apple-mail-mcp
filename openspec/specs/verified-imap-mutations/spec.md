# verified-imap-mutations Specification

## Purpose

Use verified remote identities for explicit IMAP changes and separate local cache evidence from confirmed server state.

## Requirements

### Requirement: Measure local flag updates in isolation

The experiment SHALL use synthetic rows and a disposable database. It SHALL compare read columns, bitmap flags, mailbox counters, action queues and simulated remote evidence. No application path SHALL write flags to the live Mail database.

#### Scenario: A local update lacks an upload action

- **WHEN** synthetic local read fields and flags change without an upload queue entry
- **THEN** the experiment records local counter changes, absence of queued work and unchanged remote evidence, including after a reopen

##### Example: Read bit and count

- **GIVEN** one unread synthetic row 42 has flags 0 and no queued actions
- **WHEN** the experiment changes both the read column and bit 1 to 1
- **THEN** the unread count becomes 0, the server read column stays 0 and the action count stays 0


<!-- @trace
source: extend-path0-and-verified-imap
updated: 2026-12-14
code:
  - Sources/MailSQLite/FDACheckReport.swift
  - Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py
  - Tests/CheAppleMailMCPTests/LocalMailReaderTests.swift
  - plugin/rules/compose-signature.md
  - Tests/CheAppleMailMCPTests/SmartMailboxToolsTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift
  - plugin/CLAUDE.md
  - Sources/MailSQLite/SmartMailboxModel.swift
  - Sources/CheAppleMailMCP/MailAccessPolicy.swift
  - Sources/MailSQLite/LocalMailFile.swift
  - Tests/CheAppleMailMCPTests/ExportHandlerTests.swift
  - Sources/MailSQLite/SmartMailboxQuery.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift
  - Tests/CheAppleMailMCPTests/AccountIdentityTests.swift
  - mcpb/PRIVACY.md
  - Tests/CheAppleMailMCPTests/Path0PilotTests.swift
  - Sources/CheAppleMailMCP/main.swift
  - Tests/MailSQLiteTests/SmartMailboxStoreTests.swift
  - Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift
  - Tests/CheAppleMailMCPTests/SpecialMailboxesScriptBuilderTests.swift
  - docs/path0-write-evidence.md
  - Sources/MailSQLite/IndexReaderProvider.swift
  - plugin/rules/compose-wrapper-free.md
  - Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift
  - Sources/MailSQLite/SmartMailboxStore.swift
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexConcurrencyTests.swift
  - Experiments/Path0Flags/verify.py
  - Sources/CheAppleMailMCP/LocalMailReaders.swift
  - Sources/CheAppleMailMCP/AccountIdentityCache.swift
  - Sources/MailSQLite/SmartMailboxIndex.swift
  - Sources/CheAppleMailMCP/LocalAddressParser.swift
  - Tests/CheAppleMailMCPTests/StalenessCheckTests.swift
  - PRIVACY.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMutationTool.swift
  - Sources/CheAppleMailMCP/DirectTransport/AppendDraftTool.swift
  - Tests/CheAppleMailMCPTests/ComposeRefusalTests.swift
  - Tests/CheAppleMailMCPTests/ExportAllowedRootsConfigTests.swift
  - Tests/CheAppleMailMCPTests/ServerSchemaTests.swift
  - Tests/CheAppleMailMCPTests/LocalMailboxRoleTests.swift
  - server.json
  - Tests/CheAppleMailMCPTests/StdioShutdownTests.swift
  - Tests/CheAppleMailMCPTests/ToolAccessTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexReaderTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/VerifiedIMAP.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Sources/CheAppleMailMCP/SmartMailboxJSON.swift
  - Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift
  - Tests/CheAppleMailMCPTests/NoBodyInjectionGuardTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPTests.swift
  - Tests/MailSQLiteTests/FDACheckReportTests.swift
  - Tests/MailSQLiteTests/IndexReaderProviderTests.swift
  - Sources/MailSQLite/LocalIMAPIdentity.swift
  - Tests/MailSQLiteTests/SmartMailboxCriterionTests.swift
  - Tests/MailSQLiteTests/SmartMailboxQueryTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift
  - mcpb/manifest.json
  - CHANGELOG.md
  - README.md
  - README_zh-TW.md
  - Sources/CheAppleMailMCP/LocalMailboxRoles.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
  - Sources/CheAppleMailMCP/ToolAccess.swift
  - Tests/CheAppleMailMCPTests/ComposeDisclosureGuardTests.swift
  - Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift
  - Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift
  - Tests/MailSQLiteTests/LocalIMAPIdentityTests.swift
  - Sources/CheAppleMailMCP/SmartMailboxTools.swift
  - Sources/MailSQLite/EnvelopeIndexReader.swift
-->

---
### Requirement: Verify the remote identity before any mutation

The direct path SHALL use the configured account and existing credential handling and serialization. It SHALL require an exact account, mailbox, local row (except for the explicit draft receipt below), remote UID, nonzero UIDVALIDITY and matching unique Message-ID before issuing a mutation. It SHALL reject ambiguous selectors, deleted messages, conflicting local state and stale identities. It SHALL NOT use the local row ID as an IMAP UID or select a mailbox by a display-name guess.

#### Scenario: A stale generation stops the write

- **WHEN** the selected mailbox has a different UIDVALIDITY or the UID belongs to another Message-ID
- **THEN** no flag, copy, move, expunge, script or GUI call is issued

##### Example: Changed generation

- **GIVEN** the index associates UID 501 with UIDVALIDITY 700
- **WHEN** the server selects the mailbox with UIDVALIDITY 701
- **THEN** the operation is refused with no mutation command


<!-- @trace
source: extend-path0-and-verified-imap
updated: 2026-12-14
code:
  - Sources/MailSQLite/FDACheckReport.swift
  - Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py
  - Tests/CheAppleMailMCPTests/LocalMailReaderTests.swift
  - plugin/rules/compose-signature.md
  - Tests/CheAppleMailMCPTests/SmartMailboxToolsTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift
  - plugin/CLAUDE.md
  - Sources/MailSQLite/SmartMailboxModel.swift
  - Sources/CheAppleMailMCP/MailAccessPolicy.swift
  - Sources/MailSQLite/LocalMailFile.swift
  - Tests/CheAppleMailMCPTests/ExportHandlerTests.swift
  - Sources/MailSQLite/SmartMailboxQuery.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift
  - Tests/CheAppleMailMCPTests/AccountIdentityTests.swift
  - mcpb/PRIVACY.md
  - Tests/CheAppleMailMCPTests/Path0PilotTests.swift
  - Sources/CheAppleMailMCP/main.swift
  - Tests/MailSQLiteTests/SmartMailboxStoreTests.swift
  - Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift
  - Tests/CheAppleMailMCPTests/SpecialMailboxesScriptBuilderTests.swift
  - docs/path0-write-evidence.md
  - Sources/MailSQLite/IndexReaderProvider.swift
  - plugin/rules/compose-wrapper-free.md
  - Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift
  - Sources/MailSQLite/SmartMailboxStore.swift
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexConcurrencyTests.swift
  - Experiments/Path0Flags/verify.py
  - Sources/CheAppleMailMCP/LocalMailReaders.swift
  - Sources/CheAppleMailMCP/AccountIdentityCache.swift
  - Sources/MailSQLite/SmartMailboxIndex.swift
  - Sources/CheAppleMailMCP/LocalAddressParser.swift
  - Tests/CheAppleMailMCPTests/StalenessCheckTests.swift
  - PRIVACY.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMutationTool.swift
  - Sources/CheAppleMailMCP/DirectTransport/AppendDraftTool.swift
  - Tests/CheAppleMailMCPTests/ComposeRefusalTests.swift
  - Tests/CheAppleMailMCPTests/ExportAllowedRootsConfigTests.swift
  - Tests/CheAppleMailMCPTests/ServerSchemaTests.swift
  - Tests/CheAppleMailMCPTests/LocalMailboxRoleTests.swift
  - server.json
  - Tests/CheAppleMailMCPTests/StdioShutdownTests.swift
  - Tests/CheAppleMailMCPTests/ToolAccessTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexReaderTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/VerifiedIMAP.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Sources/CheAppleMailMCP/SmartMailboxJSON.swift
  - Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift
  - Tests/CheAppleMailMCPTests/NoBodyInjectionGuardTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPTests.swift
  - Tests/MailSQLiteTests/FDACheckReportTests.swift
  - Tests/MailSQLiteTests/IndexReaderProviderTests.swift
  - Sources/MailSQLite/LocalIMAPIdentity.swift
  - Tests/MailSQLiteTests/SmartMailboxCriterionTests.swift
  - Tests/MailSQLiteTests/SmartMailboxQueryTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift
  - mcpb/manifest.json
  - CHANGELOG.md
  - README.md
  - README_zh-TW.md
  - Sources/CheAppleMailMCP/LocalMailboxRoles.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
  - Sources/CheAppleMailMCP/ToolAccess.swift
  - Tests/CheAppleMailMCPTests/ComposeDisclosureGuardTests.swift
  - Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift
  - Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift
  - Tests/MailSQLiteTests/LocalIMAPIdentityTests.swift
  - Sources/CheAppleMailMCP/SmartMailboxTools.swift
  - Sources/MailSQLite/EnvelopeIndexReader.swift
-->

---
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


<!-- @trace
source: extend-path0-and-verified-imap
updated: 2026-12-14
code:
  - Sources/MailSQLite/FDACheckReport.swift
  - Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py
  - Tests/CheAppleMailMCPTests/LocalMailReaderTests.swift
  - plugin/rules/compose-signature.md
  - Tests/CheAppleMailMCPTests/SmartMailboxToolsTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift
  - plugin/CLAUDE.md
  - Sources/MailSQLite/SmartMailboxModel.swift
  - Sources/CheAppleMailMCP/MailAccessPolicy.swift
  - Sources/MailSQLite/LocalMailFile.swift
  - Tests/CheAppleMailMCPTests/ExportHandlerTests.swift
  - Sources/MailSQLite/SmartMailboxQuery.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift
  - Tests/CheAppleMailMCPTests/AccountIdentityTests.swift
  - mcpb/PRIVACY.md
  - Tests/CheAppleMailMCPTests/Path0PilotTests.swift
  - Sources/CheAppleMailMCP/main.swift
  - Tests/MailSQLiteTests/SmartMailboxStoreTests.swift
  - Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift
  - Tests/CheAppleMailMCPTests/SpecialMailboxesScriptBuilderTests.swift
  - docs/path0-write-evidence.md
  - Sources/MailSQLite/IndexReaderProvider.swift
  - plugin/rules/compose-wrapper-free.md
  - Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift
  - Sources/MailSQLite/SmartMailboxStore.swift
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexConcurrencyTests.swift
  - Experiments/Path0Flags/verify.py
  - Sources/CheAppleMailMCP/LocalMailReaders.swift
  - Sources/CheAppleMailMCP/AccountIdentityCache.swift
  - Sources/MailSQLite/SmartMailboxIndex.swift
  - Sources/CheAppleMailMCP/LocalAddressParser.swift
  - Tests/CheAppleMailMCPTests/StalenessCheckTests.swift
  - PRIVACY.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMutationTool.swift
  - Sources/CheAppleMailMCP/DirectTransport/AppendDraftTool.swift
  - Tests/CheAppleMailMCPTests/ComposeRefusalTests.swift
  - Tests/CheAppleMailMCPTests/ExportAllowedRootsConfigTests.swift
  - Tests/CheAppleMailMCPTests/ServerSchemaTests.swift
  - Tests/CheAppleMailMCPTests/LocalMailboxRoleTests.swift
  - server.json
  - Tests/CheAppleMailMCPTests/StdioShutdownTests.swift
  - Tests/CheAppleMailMCPTests/ToolAccessTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexReaderTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/VerifiedIMAP.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Sources/CheAppleMailMCP/SmartMailboxJSON.swift
  - Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift
  - Tests/CheAppleMailMCPTests/NoBodyInjectionGuardTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPTests.swift
  - Tests/MailSQLiteTests/FDACheckReportTests.swift
  - Tests/MailSQLiteTests/IndexReaderProviderTests.swift
  - Sources/MailSQLite/LocalIMAPIdentity.swift
  - Tests/MailSQLiteTests/SmartMailboxCriterionTests.swift
  - Tests/MailSQLiteTests/SmartMailboxQueryTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift
  - mcpb/manifest.json
  - CHANGELOG.md
  - README.md
  - README_zh-TW.md
  - Sources/CheAppleMailMCP/LocalMailboxRoles.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
  - Sources/CheAppleMailMCP/ToolAccess.swift
  - Tests/CheAppleMailMCPTests/ComposeDisclosureGuardTests.swift
  - Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift
  - Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift
  - Tests/MailSQLiteTests/LocalIMAPIdentityTests.swift
  - Sources/CheAppleMailMCP/SmartMailboxTools.swift
  - Sources/MailSQLite/EnvelopeIndexReader.swift
-->

---
### Requirement: Change a single flag and read it back

For explicit IMAP changes the server SHALL change only the requested Seen or Flagged flag on the verified UID. It SHALL return `unchanged` without a write if the observed state already matches, `confirmed` only after checking the resulting state, and `unknown` for uncertain outcomes after dispatch. It SHALL NOT retry or write to the local store.

#### Scenario: Lost response during a flag change

- **WHEN** a requested flag write loses its response or fails verification
- **THEN** the tool reports `unknown` with no second attempt or Mail fallback

##### Example: Missing flag evidence

- **GIVEN** UID 501 is read and the IMAP library represents a missing FLAGS field as an empty list
- **WHEN** a read-back omits FLAGS and a UID search cannot confirm the empty state
- **THEN** the server refuses before writing or returns `unknown` after dispatch, without repeating the change


<!-- @trace
source: extend-path0-and-verified-imap
updated: 2026-12-14
code:
  - Sources/MailSQLite/FDACheckReport.swift
  - Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py
  - Tests/CheAppleMailMCPTests/LocalMailReaderTests.swift
  - plugin/rules/compose-signature.md
  - Tests/CheAppleMailMCPTests/SmartMailboxToolsTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift
  - plugin/CLAUDE.md
  - Sources/MailSQLite/SmartMailboxModel.swift
  - Sources/CheAppleMailMCP/MailAccessPolicy.swift
  - Sources/MailSQLite/LocalMailFile.swift
  - Tests/CheAppleMailMCPTests/ExportHandlerTests.swift
  - Sources/MailSQLite/SmartMailboxQuery.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift
  - Tests/CheAppleMailMCPTests/AccountIdentityTests.swift
  - mcpb/PRIVACY.md
  - Tests/CheAppleMailMCPTests/Path0PilotTests.swift
  - Sources/CheAppleMailMCP/main.swift
  - Tests/MailSQLiteTests/SmartMailboxStoreTests.swift
  - Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift
  - Tests/CheAppleMailMCPTests/SpecialMailboxesScriptBuilderTests.swift
  - docs/path0-write-evidence.md
  - Sources/MailSQLite/IndexReaderProvider.swift
  - plugin/rules/compose-wrapper-free.md
  - Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift
  - Sources/MailSQLite/SmartMailboxStore.swift
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexConcurrencyTests.swift
  - Experiments/Path0Flags/verify.py
  - Sources/CheAppleMailMCP/LocalMailReaders.swift
  - Sources/CheAppleMailMCP/AccountIdentityCache.swift
  - Sources/MailSQLite/SmartMailboxIndex.swift
  - Sources/CheAppleMailMCP/LocalAddressParser.swift
  - Tests/CheAppleMailMCPTests/StalenessCheckTests.swift
  - PRIVACY.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMutationTool.swift
  - Sources/CheAppleMailMCP/DirectTransport/AppendDraftTool.swift
  - Tests/CheAppleMailMCPTests/ComposeRefusalTests.swift
  - Tests/CheAppleMailMCPTests/ExportAllowedRootsConfigTests.swift
  - Tests/CheAppleMailMCPTests/ServerSchemaTests.swift
  - Tests/CheAppleMailMCPTests/LocalMailboxRoleTests.swift
  - server.json
  - Tests/CheAppleMailMCPTests/StdioShutdownTests.swift
  - Tests/CheAppleMailMCPTests/ToolAccessTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexReaderTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/VerifiedIMAP.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Sources/CheAppleMailMCP/SmartMailboxJSON.swift
  - Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift
  - Tests/CheAppleMailMCPTests/NoBodyInjectionGuardTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPTests.swift
  - Tests/MailSQLiteTests/FDACheckReportTests.swift
  - Tests/MailSQLiteTests/IndexReaderProviderTests.swift
  - Sources/MailSQLite/LocalIMAPIdentity.swift
  - Tests/MailSQLiteTests/SmartMailboxCriterionTests.swift
  - Tests/MailSQLiteTests/SmartMailboxQueryTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift
  - mcpb/manifest.json
  - CHANGELOG.md
  - README.md
  - README_zh-TW.md
  - Sources/CheAppleMailMCP/LocalMailboxRoles.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
  - Sources/CheAppleMailMCP/ToolAccess.swift
  - Tests/CheAppleMailMCPTests/ComposeDisclosureGuardTests.swift
  - Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift
  - Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift
  - Tests/MailSQLiteTests/LocalIMAPIdentityTests.swift
  - Sources/CheAppleMailMCP/SmartMailboxTools.swift
  - Sources/MailSQLite/EnvelopeIndexReader.swift
-->

---
### Requirement: Verify move copy and trash without broad expunge

Copy and move SHALL address one UID and a distinct, exactly identified destination. Move SHALL require native MOVE with fallback disabled. Delete SHALL only move to the unique server-declared Trash mailbox. A confirmed transfer SHALL require a verified source-to-destination UID mapping, a matching destination identity and correct source disposition. No general EXPUNGE or retry is allowed.

#### Scenario: Transfer completion and partial outcomes

- **WHEN** the server reports a transfer
- **THEN** the destination UID and Message-ID and source disposition are checked before reporting `confirmed`
- **AND** missing or contradictory evidence after dispatch produces `unknown` without a retry

<!-- @trace
source: extend-path0-and-verified-imap
updated: 2026-12-14
code:
  - Sources/MailSQLite/FDACheckReport.swift
  - Tests/CheAppleMailMCPTests/Fixtures/imap_mutations.py
  - Tests/CheAppleMailMCPTests/LocalMailReaderTests.swift
  - plugin/rules/compose-signature.md
  - Tests/CheAppleMailMCPTests/SmartMailboxToolsTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift
  - plugin/CLAUDE.md
  - Sources/MailSQLite/SmartMailboxModel.swift
  - Sources/CheAppleMailMCP/MailAccessPolicy.swift
  - Sources/MailSQLite/LocalMailFile.swift
  - Tests/CheAppleMailMCPTests/ExportHandlerTests.swift
  - Sources/MailSQLite/SmartMailboxQuery.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/SwiftMailSession.swift
  - Tests/CheAppleMailMCPTests/AccountIdentityTests.swift
  - mcpb/PRIVACY.md
  - Tests/CheAppleMailMCPTests/Path0PilotTests.swift
  - Sources/CheAppleMailMCP/main.swift
  - Tests/MailSQLiteTests/SmartMailboxStoreTests.swift
  - Tests/CheAppleMailMCPTests/LocalAccountListingTests.swift
  - Tests/CheAppleMailMCPTests/SpecialMailboxesScriptBuilderTests.swift
  - docs/path0-write-evidence.md
  - Sources/MailSQLite/IndexReaderProvider.swift
  - plugin/rules/compose-wrapper-free.md
  - Tests/CheAppleMailMCPTests/StalenessWiringGuardTests.swift
  - Sources/MailSQLite/SmartMailboxStore.swift
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexConcurrencyTests.swift
  - Experiments/Path0Flags/verify.py
  - Sources/CheAppleMailMCP/LocalMailReaders.swift
  - Sources/CheAppleMailMCP/AccountIdentityCache.swift
  - Sources/MailSQLite/SmartMailboxIndex.swift
  - Sources/CheAppleMailMCP/LocalAddressParser.swift
  - Tests/CheAppleMailMCPTests/StalenessCheckTests.swift
  - PRIVACY.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMutationTool.swift
  - Sources/CheAppleMailMCP/DirectTransport/AppendDraftTool.swift
  - Tests/CheAppleMailMCPTests/ComposeRefusalTests.swift
  - Tests/CheAppleMailMCPTests/ExportAllowedRootsConfigTests.swift
  - Tests/CheAppleMailMCPTests/ServerSchemaTests.swift
  - Tests/CheAppleMailMCPTests/LocalMailboxRoleTests.swift
  - server.json
  - Tests/CheAppleMailMCPTests/StdioShutdownTests.swift
  - Tests/CheAppleMailMCPTests/ToolAccessTests.swift
  - Tests/MailSQLiteTests/EnvelopeIndexReaderTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/VerifiedIMAP.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Sources/CheAppleMailMCP/SmartMailboxJSON.swift
  - Tests/CheAppleMailMCPTests/LocalReadPolicyTests.swift
  - Tests/CheAppleMailMCPTests/NoBodyInjectionGuardTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPTests.swift
  - Tests/MailSQLiteTests/FDACheckReportTests.swift
  - Tests/MailSQLiteTests/IndexReaderProviderTests.swift
  - Sources/MailSQLite/LocalIMAPIdentity.swift
  - Tests/MailSQLiteTests/SmartMailboxCriterionTests.swift
  - Tests/MailSQLiteTests/SmartMailboxQueryTests.swift
  - Tests/CheAppleMailMCPTests/VerifiedIMAPWireTests.swift
  - mcpb/manifest.json
  - CHANGELOG.md
  - README.md
  - README_zh-TW.md
  - Sources/CheAppleMailMCP/LocalMailboxRoles.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
  - Sources/CheAppleMailMCP/ToolAccess.swift
  - Tests/CheAppleMailMCPTests/ComposeDisclosureGuardTests.swift
  - Tests/CheAppleMailMCPTests/DirectDraftMessageTests.swift
  - Tests/CheAppleMailMCPTests/MailAccessPolicyTests.swift
  - Tests/MailSQLiteTests/LocalIMAPIdentityTests.swift
  - Sources/CheAppleMailMCP/SmartMailboxTools.swift
  - Sources/MailSQLite/EnvelopeIndexReader.swift
-->

---
### Requirement: Trash uniqueness covers the plain and the special-use listings

When a deletion needs the Trash mailbox, the direct path SHALL read the server's capabilities. When the server advertises SPECIAL-USE, the direct path SHALL ask for the special-use mailboxes and SHALL judge uniqueness on the union of the mailboxes marked `\Trash` in the plain listing and in the special-use listing, with names compared scalar by scalar. More than one distinct mailbox in that union SHALL be refused before any write. A capability read that fails, or a special-use request that fails on a server that advertises SPECIAL-USE, SHALL be refused before any write, also when the plain listing marks exactly one mailbox. A server that does not advertise SPECIAL-USE SHALL NOT be asked for its special-use mailboxes.

#### Scenario: A second Trash appears only in the special-use listing

- **WHEN** the plain listing marks one mailbox `\Trash` and the special-use listing marks a different mailbox `\Trash`
- **THEN** the deletion is refused and no `UID MOVE` is issued

##### Example: Trash marks across the two listings

- **GIVEN** a server with message UID 501 in INBOX whose plain listing marks Bin `\Trash`

| Server advertises SPECIAL-USE | Capability read after the listing | Special-use listing | Result |
| --- | --- | --- | --- |
| yes | succeeds | marks Archive | refused, no `UID MOVE` |
| yes | succeeds | marks Bin | `UID MOVE 501` to `Bin` |
| yes | succeeds | request fails | refused, no `UID MOVE`; the request was sent |
| unknown | fails | not asked | refused, no `UID MOVE` |

- **WHEN** the direct path performs the deletion of that message (the operation `delete_email` runs with `transport: "imap"`)
- **THEN** the result is the one in the row's last column

##### Example: Names that only look alike stay distinct

- **GIVEN** the names `Café` written with one scalar for the last letter and `Café` written with `e` followed by a combining acute accent
- **WHEN** the two names are taken together for the uniqueness check
- **THEN** they count as two mailboxes

---
### Requirement: The special-use listing is asked only when the library sends the query

The direct transport SHALL treat a server as advertising SPECIAL-USE when a capability equals `SPECIAL-USE` without regard to ASCII letter case. It SHALL call the IMAP library's special-use listing only when the capability is spelled exactly `SPECIAL-USE`, because the library sends the query only for that spelling and otherwise infers mailbox roles from mailbox names. When the server advertises SPECIAL-USE in any other spelling, the direct transport SHALL NOT call the listing and SHALL refuse the operation that needed it before any write, for the Trash mailbox, the drafts mailbox and the sent mailbox alike. The refusal SHALL say that the capability's spelling is the reason. A mailbox SHALL NOT be chosen for a role because of its name.

#### Scenario: The capability is advertised in another letter case

- **WHEN** the server's capabilities hold `Special-Use` and an operation needs the Trash, drafts or sent mailbox
- **THEN** the operation is refused before any write and no special-use listing is requested

##### Example: Spelling of the capability

- **GIVEN** a server whose plain listing marks no mailbox and lists mailboxes named `Trash` and `Drafts`, with message UID 501 in INBOX

| Capability as the server spells it | Operation | Result |
| --- | --- | --- |
| `Special-Use` | deletion of UID 501 | refused, no `UID MOVE`, no `LIST … RETURN (SPECIAL-USE)` |
| `Special-Use` | find the drafts mailbox | refused; the refusal names the capability's spelling; no `LIST … RETURN (SPECIAL-USE)` |
| (absent) | deletion of UID 501 | refused, no `UID MOVE`, no `LIST … RETURN (SPECIAL-USE)` |

- **WHEN** the direct transport performs the operation
- **THEN** the result is the one in the row's last column

##### Example: Which spellings count

| Capability text | Advertised | Listing may be asked |
| --- | --- | --- |
| `SPECIAL-USE` | yes | yes |
| `Special-Use` | yes | no |
| `special-use` | yes | no |
| `SPECIAL-USE=1` | no | no |
| `IMAP4rev1` | no | no |

- **WHEN** the capability text is classified
- **THEN** the two answers are the ones in the row
