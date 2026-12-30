# message-composition Specification

## Purpose

TBD - created by archiving change 'compose-tools-format-parameter'. Update Purpose after archive.

## Requirements

### Requirement: Composing tools accept a format parameter

The Mail-backed operations of `compose_email`, `create_draft`, `reply_email` and `forward_email` SHALL accept an optional `format`. Mail accepts only `plain` and treats omission or null as plain. It SHALL reject HTML and Markdown by name without assigning body content via AppleScript, except as the next paragraph but one allows for `create_draft`. The format scenarios below refer to Mail-backed operations.

`create_draft` with explicit `transport: "imap"` SHALL also accept HTML and inline Markdown, whatever `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` holds. It SHALL build MIME according to the imap-mime-drafts capability, without invoking the Mail composer, GUI fallback, local store writer or Mail signature selection. It SHALL default to plain text on omission and reject null or unsupported formats.

`create_draft` without `transport: "imap"` SHALL also accept `markdown` and `html` when `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`; on that path an omitted `format`, null and the empty string SHALL mean `plain`, as on every Mail-backed path, and any other value that is not one of the three, a value that is not a string included, SHALL fail with a validation error naming `plain`, `markdown` and `html`; such a call is written only by Requirement: Direct-write draft path, and when the direct write does not create the draft the call SHALL fail as that requirement states, never through the GUI path. When the variable is unset or has any other value, `create_draft` SHALL reject `markdown` and `html` by name as the other Mail-backed operations do.

The requirements for Mail windows, AX recipient fields, clipboard use, Mail receipts, and the experimental local direct-write path apply only to Mail-backed operations. An explicit IMAP draft SHALL take precedence over `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`. The direct transport rules for MIME recipients, attachment checks and the APPEND receipt apply to that request.

#### Scenario: Format parameter omitted defaults to plain

- **WHEN** a caller invokes `compose_email` with body `"Hi\n\n*Regards*"` and no `format` argument
- **THEN** the body SHALL be delivered verbatim, with `*Regards*` appearing literally

#### Scenario: Markdown is rejected with a named reason

- **WHEN** a caller invokes any Mail-backed composing tool with `format: "markdown"`, other than `create_draft` with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` set to `1`
- **THEN** the tool SHALL fail with an error naming `markdown` as removed and directing the caller to `"plain"`
- **AND** no draft SHALL be created and no mail SHALL be sent

#### Scenario: HTML is rejected with a named reason

- **WHEN** a caller invokes any Mail-backed composing tool with `format: "html"`, other than `create_draft` with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` set to `1`
- **THEN** the tool SHALL fail with an error naming `html` as removed and directing the caller to `"plain"`
- **AND** no draft SHALL be created and no mail SHALL be sent

#### Scenario: Invalid format value is rejected

- **WHEN** a caller invokes any composing tool with `format: "rtf"`
- **THEN** the tool SHALL fail with a validation error naming the permitted value

#### Scenario: create_draft accepts rich formats only with the direct write

- **WHEN** `create_draft` without `transport: "imap"` parses `format: "markdown"` or `format: "html"`
- **THEN** the format SHALL be accepted when `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`
- **AND** it SHALL be rejected by name, with the same message the other Mail-backed operations give, when the variable is unset

##### Example: markdown is accepted with the direct write and refused without it
- **GIVEN** the `format` argument `"markdown"` of a `create_draft` call without `transport`
- **WHEN** it is parsed with the direct write enabled, and again with it disabled
- **THEN** the first parse returns `markdown`, and the second throws the removal message that names `markdown` and `"plain"`

##### Example: an unknown format with the direct write names all three values
- **GIVEN** the `format` argument `"rtf"` of a `create_draft` call without `transport`
- **WHEN** it is parsed with the direct write enabled
- **THEN** the error names `"plain"`, `"markdown"` and `"html"`

##### Example: an empty format is plain and a number names all three values
- **GIVEN** a `create_draft` call without `transport`, with the direct write enabled
- **WHEN** `format` is `""`, and again when it is the number `1`
- **THEN** the first parses as `plain`, and the second fails naming `"plain"`, `"markdown"` and `"html"`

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
### Requirement: Plain mode preserves existing behavior

With `format: "plain"` the system SHALL preserve literal text including HTML tags. It SHALL use one of the permitted sources in Requirement: Composing tools never inject a body via AppleScript. The Mail editor receives plain text. The experimental local direct-write draft has an empty `text/plain` part and carries escaped text in `text/html`, without Mail's auto-inserted signature. The explicit IMAP draft uses `text/plain` with standard MIME line endings and no HTML body.

#### Scenario: Plain body is delivered literally

- **WHEN** a caller invokes `compose_email` with `body: "<b>bold</b>"` and `format: "plain"`
- **THEN** the Mail editor receives the literal characters `<b>bold</b>` as plain text

#### Scenario: Plain body written directly is escaped

- **WHEN** `create_draft` creates a draft through the local direct-write path with `body: "<b>bold</b>"`
- **THEN** the draft's HTML part contains `&lt;b&gt;bold&lt;/b&gt;`, so the characters `<b>bold</b>` are shown literally

#### Scenario: Plain body is not assigned via AppleScript content

- **WHEN** the AppleScript emitted for a plain compose is inspected
- **THEN** it SHALL NOT assign the body through `content` or `html content`

#### Scenario: Plain IMAP draft keeps tags literal

- **WHEN** an IMAP draft is created with a plain body of `<b>bold</b>` and no attachments
- **THEN** its only content part is plain text that decodes to the supplied literal followed by CRLF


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
### Requirement: Signature preservation is out of scope

Mail-backed composing tools SHALL reject HTML and Markdown before invoking the editor. Existing Mail signature selection rules apply to native plain-text operations. An explicit IMAP draft SHALL accept only an omitted signature or mode `none` and SHALL NOT select, copy or add a Mail signature.

#### Scenario: Markdown-mode compose does not claim signature preservation

- **WHEN** a caller invokes `compose_email` with `format: "markdown"`
- **THEN** the tool refuses the format before signature selection or delivery
- **AND** an explicit IMAP draft with Markdown and a requested Mail signature also fails before connecting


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
### Requirement: AppleScript html content read is denied on messages

On macOS 13+ (including macOS 26), Mail.app's AppleScript scripting interface denies read access to the `html content` property of both incoming (inbox) messages and outgoing (draft) messages, returning error -1723 ("Access not allowed") or -1728 ("No such element"). This is a system-level restriction, not a code defect. The system SHALL treat `html content` as write-only for outgoing messages and unavailable-for-read on all messages. Any implementation path that reads `html content of originalMsg` SHALL wrap the read in an AppleScript `try` block and treat access denial as equivalent to the property being empty — falling back to the plain-text path defined in Requirement: Reply and forward wrap original content in HTML blockquote.

#### Scenario: Fetch-original script degrades gracefully when html content unreadable

- **WHEN** the system runs `buildFetchOriginalContentScript` against an inbox message that has HTML content
- **AND** AppleScript denies `html content` read with error -1723 or -1728
- **THEN** the script SHALL return a result with the HTML portion empty
- **AND** the downstream reply/forward logic SHALL use the plain-text path with HTML-escape + blockquote wrapping

---
### Requirement: Composing tools input schema exposes format parameter

Each composing tool SHALL expose optional `format` and SHALL NOT expose `require_wrapper_free`. Mail-only tools SHALL advertise exactly `["plain"]`. The `create_draft` schema SHALL advertise `["plain", "html", "markdown"]` and SHALL say that the additional formats are written by explicit IMAP whatever `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` holds, or, on the Mail-backed path (`transport: "mail"` or no `transport`), only by the experimental direct write (`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`), never through Mail's editor, and that the Mail-backed path refuses them without that variable; it SHALL name the limit on the UTF-8 length of a `markdown` or `html` body, SHALL say that the same limit applies to the HTML rendered from Markdown before Mail's document shell is added, and SHALL name the link schemes inline Markdown keeps (`http`, `https`, `mailto`); until #480 records a live check, it SHALL say that a rich body written directly has not yet been run against a real Mail store, and SHALL name #480.

#### Scenario: Schema advertises the single permitted format

- **WHEN** a Mail-only composing tool's schema is inspected
- **THEN** `format` SHALL be present with enum `["plain"]`
- **AND** `require_wrapper_free` SHALL be absent

#### Scenario: The create_draft format description names both rich-format writers

- **WHEN** the `create_draft` schema is inspected
- **THEN** the `format` description SHALL name `transport=imap` and `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`, and SHALL name #480

##### Example: the format description of create_draft
- **GIVEN** the `create_draft` tool in the server's tool list
- **WHEN** its `format` property's description is read
- **THEN** it contains `transport=imap`, `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`, `NOT YET RUN AGAINST A REAL MAIL STORE` and `#480`

##### Example: the format description names the limit and the link schemes
- **GIVEN** the `create_draft` tool in the server's tool list
- **WHEN** its `format` property's description is read
- **THEN** it contains the draft body limit in octets (5000000), `before Mail's document shell is added`, and `http, https and mailto`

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
### Requirement: From-scratch composing tools accept cc and bcc recipients

The `compose_email` and `create_draft` MCP tools SHALL each accept optional `cc` and `bcc` parameters, each an array of recipient strings. The `cc` and `bcc` properties SHALL NOT appear in the `required` array of either tool schema, and omitting them SHALL produce behavior identical to the single-recipient (`to`-only) path. Recipient strings supplied via `cc` / `bcc` SHALL be validated at the boundary identically to `to` recipients.

Bare addr-specs in `cc` / `bcc` SHALL ride the `mailto:` URL on both tools. A display-name form (`Name <addr>`) in `cc` / `bcc` SHALL be accepted by `create_draft` (and by `update_draft`, which reuses its mechanism) and filled through the AX-addressed field mechanism, because a `mailto:` URL carries only addr-spec per RFC 6068. A display-name form in any recipient list SHALL cause `compose_email` to fail per the ineligibility contract, because a fill that failed on a send would dispatch with missing recipients.

> `reply_email` instead exposes `cc_additional` (recipients added on top of those derived from `reply_all`) — a reply-context parameter with distinct semantics — and is not covered by this requirement. `forward_email` does not currently accept `cc` / `bcc`.

#### Scenario: create_draft schema advertises cc and bcc

- **WHEN** the `create_draft` tool schema is inspected
- **THEN** it SHALL expose optional `cc` and `bcc` array parameters

#### Scenario: Display-name cc is accepted on a draft

- **WHEN** `create_draft` is invoked with `cc: ["Name <a@b.co>"]`
- **THEN** the tool SHALL create the draft with `a@b.co` as a cc recipient displayed as `Name`
- **AND** the result SHALL include `recipients_verified`

#### Scenario: Display-name cc is refused on a send

- **WHEN** `compose_email` is invoked with `cc: ["Name <a@b.co>"]`
- **THEN** the tool SHALL fail per the ineligibility contract and send nothing

---
### Requirement: Composing tools never inject a body via AppleScript

The system SHALL NOT assign an outgoing message's body through the AppleScript `content` property, the `html content` property, or a `content:` entry in `make new outgoing message with properties`. Apple Mail wraps any AppleScript-assigned body in `<blockquote type="cite">` at MIME serialization, which several mail clients render as a quotation of the sender's own text and which the sender cannot observe locally.

Every composing tool SHALL obtain its body from exactly one of three sources:

1. Mail's own editor — via the `mailto:` hand-off for `compose_email` / `create_draft`, and via the native reply/forward verb plus paste for `reply_email` / `forward_email`.
2. For `create_draft` only, and only under the conditions of Requirement: Direct-write draft path, a MIME message the system builds itself and writes into Mail's local store. This source SHALL NOT pass the body through any AppleScript property; the only AppleScript it runs on the draft changes the draft's read status.
3. For `create_draft` with explicit IMAP transport only, a MIME message built by the server and appended directly to the configured drafts mailbox. This source SHALL NOT use any Mail automation.

No other body source is permitted.

#### Scenario: No composing path assigns content via AppleScript

- **WHEN** the AppleScript emitted by any composing tool is inspected, including the scripts the direct-write path runs
- **THEN** it SHALL contain no `set content`, no `set html content`, and no `content:` property in an outgoing-message construction

#### Scenario: A successful compose produces an unwrapped body

- **WHEN** `create_draft` succeeds with `format: "plain"` through any of these sources
- **THEN** the saved draft's source SHALL NOT contain `<blockquote type="cite">` wrapping the supplied body
- **AND** the quoted original of a reply written by Requirement: Direct-write reply drafts MAY stand in its own `<blockquote type="cite">`, which SHALL NOT contain the supplied body

##### Example: the supplied body of a reply stands outside the quote
- **GIVEN** a reply written directly with body `My answer` to an original whose text is `Their question`
- **WHEN** the saved draft's HTML is read
- **THEN** `My answer` comes before the only `<blockquote type="cite">`, and `Their question` is inside it

#### Scenario: The direct-write source is unavailable to the other composing tools

- **WHEN** `compose_email`, `reply_email`, or `forward_email` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` set
- **THEN** the tool SHALL obtain its body from Mail's own editor exactly as it does with the variable unset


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
### Requirement: Ineligible composing calls fail without side effects

When a composing tool cannot use its non-injecting path, it SHALL fail with an error that names the reason and states an actionable alternative, and that path SHALL NOT create a draft, send mail, or delete an existing draft. When `create_draft` had asked for an upload by Requirement: Direct-write draft path before it went on to that path, what Mail does with the upload is not known, and the error says so.

The set of ineligibility reasons SHALL be exactly the following eight, and SHALL NOT be extended by analogy. They govern the GUI path; when `create_draft` creates the draft through Requirement: Direct-write draft path, reasons 3, 5 and 8 do not apply, because that path sends no keystrokes and opens no file picker. When the call goes on to the GUI path, the GUI path's reasons apply in full.

1. `format` is `markdown` or `html`; for `create_draft` with the direct write enabled, this applies when the direct write does not create the draft (Requirement: Direct-write draft path), and the error then names the direct write's reason
2. the subject is empty (the clean path identifies its compose window by title)
3. Accessibility is not granted (GUI keystrokes are unavailable)
4. a supplied `from_address` is not a simple addr-spec
5. an attachment path contains non-ASCII characters (the GUI types the path into the file picker; Requirement: Direct-write attachments has no such limit)
6. a `to`, `cc`, or `bcc` recipient carries a display name on a send (`compose_email`); on a draft, display-name recipients are filled through the GUI, or written by Requirement: Direct-write draft path when it creates the draft, and are not a refusal reason
7. `signature` has mode `named` and the name is missing or not unique among Mail's signatures, refused before the mailto hand-off (#322)
8. the percent-encoded `mailto:` URL is longer than 8000 characters (`MAILTO_URL_TOO_LONG`), refused on the GUI path before any GUI operation, and for `compose_email` and `update_draft` before any Mail query (the direct write has no such limit); `check_compose_length` reports the exact total, body and overhead sizes

No executable check: the change to reason 5 names the direct write as a second path for such files, whose behaviour is checked by the examples of Requirement: Direct-write attachments; the change to reason 1 names the direct write's rich-format failure, whose behaviour is checked by the examples of Requirement: Direct-write draft path; the change to reason 6 only names the direct write as a second path for draft display names; the GUI path's behaviour is unchanged, and the direct write's handling of display names is checked by the examples of Requirement: Direct-write draft path.

#### Scenario: Missing Accessibility fails and names the zero-TCC alternative

- **WHEN** `create_draft` is invoked while Accessibility is not granted, the direct-write path does not create the draft and the call goes on to the GUI path
- **THEN** the tool SHALL fail naming Accessibility as the reason
- **AND** the error SHALL name `open_mailto` as an alternative that requires no TCC grant, noting that it cannot carry attachments
- **AND** the GUI path SHALL create no draft; when the direct write had asked for an upload before, the error SHALL also say that an upload Mail may already have begun is not ruled out

#### Scenario: Direct write needs no Accessibility

- **WHEN** `create_draft` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`, a call that passes every eligibility condition and every pre-write gate of Requirement: Direct-write draft path, Full Disk Access and Automation granted, and Accessibility not granted
- **THEN** the draft SHALL be created through the direct-write path
- **AND** the tool SHALL NOT fail for reason 3

#### Scenario: Non-ASCII attachment path fails with the manual recipe

- **WHEN** `create_draft` is invoked with an attachment path containing non-ASCII characters and takes the GUI path
- **THEN** the tool SHALL fail naming the path as the reason
- **AND** the error SHALL direct the caller to create the draft without `attachments` and attach the file manually
- **AND** the GUI path SHALL create no draft; when the direct write had asked for an upload before, the error SHALL also say that an upload Mail may already have begun is not ruled out

#### Scenario: Display-name recipient on a send fails rather than degrading silently

- **WHEN** `compose_email` is invoked with `cc: ["王小明 <ming@example.com>"]`
- **THEN** the tool SHALL fail naming display-name recipients on a send as the reason
- **AND** the error SHALL direct the caller to `create_draft`, where display-name recipients are supported
- **AND** no mail SHALL be sent

#### Scenario: Display-name recipient on a draft is not a refusal reason

- **WHEN** `create_draft` is invoked with `bcc: ["王小明 <ming@example.com>"]` and every other eligibility condition holds
- **THEN** the tool SHALL NOT fail for reason 6
- **AND** SHALL proceed to fill the Bcc field

---
### Requirement: Runtime composing failures propagate without falling back

When a composing tool's non-injecting path fails **after** it has begun operating — a GUI keystroke that does not land, a paste that does not take, a send stage that errors — the system SHALL propagate the error to the caller and SHALL NOT retry the operation through any body-assigning path.

Such a failure is distinct from the pre-flight ineligibility contract: it occurs after side effects are possible, so the error message SHALL describe how far the operation progressed and SHALL NOT claim that nothing happened. The existing post-dispatch classification (which distinguishes a failure before dispatch from one after it, so a caller can tell whether retrying risks a duplicate) SHALL continue to govern retry safety.

#### Scenario: A mid-operation GUI failure surfaces rather than falling back

- **WHEN** a composing tool's clean path opens its window and a subsequent GUI step fails
- **THEN** the tool SHALL return an error describing the failure
- **AND** the tool SHALL NOT assign the body through AppleScript as a fallback

#### Scenario: A post-dispatch failure is not presented as a no-op

- **WHEN** a send-stage failure occurs after the message has been dispatched
- **THEN** the error SHALL retain its post-dispatch classification so the caller can tell that retrying risks sending twice
- **AND** the error SHALL NOT state that no mail was sent

---
### Requirement: Draft display-name recipients are filled through AX-addressed fields

This requirement governs the GUI path. When `create_draft` takes the GUI path (the direct write of Requirement: Direct-write draft path is off, ineligible, or did not create the draft), or `update_draft`, which reuses its mechanism, receives a `to`, `cc`, or `bcc` list in which any entry carries a display name (`Name <addr>`), the system SHALL omit that entire list from the `mailto:` URL and SHALL fill it through the compose window's GUI. For each such list the system SHALL locate the address field by its Accessibility identifier — `Mail.toField`, `Mail.ccField`, or `Mail.bccField` — set keyboard focus on that field, paste the comma-joined recipient list from the clipboard, and press Tab to commit the tokens. The system SHALL NOT locate a field by Tab order and SHALL NOT assign the list through the field's AX value.

The field lookup SHALL be polled (the AX tree settles for a beat after the window opens) rather than judged on a single probe. After committing, the system SHALL read the field's child token elements and SHALL require (a) the token count to equal the number of recipients in that list and (b) for each recipient that carries a display name, that token's AX value to equal the display name. A bare address's token value SHALL NOT be compared: Mail renders an address that has a Contacts card as the card's name, so the token text is not an invariant — cc and bcc addresses are verified by the post-save receipt; `to` addresses are not receipt-verified (the count gate is their only check). Any count mismatch, any named-token mismatch, and any field that cannot be located, SHALL abort before the save keystroke, close only the compose window this call opened, and fail the call naming the field and the mismatch.

A draft that the direct write creates fills no compose window, so no field is located or read back for it.

No executable check: the scope sentence adds no behaviour to the GUI path; that the direct write fills no window is checked by the direct-write tests, which run with no compose window at all.

#### Scenario: Named cc recipients become tokens in the Cc field

- **WHEN** `create_draft` takes the GUI path with `cc: ["王小明 <ming@example.com>", "b@example.com"]`
- **THEN** the compose window's `Mail.ccField` SHALL contain exactly two tokens
- **AND** the first token's AX value SHALL be `王小明`; the second token's value SHALL NOT be compared (it may render as a Contacts card name)
- **AND** the `mailto:` URL SHALL carry no `cc` parameter

#### Scenario: Missing address field aborts before save

- **WHEN** a display-name `cc` list is to be filled and no element with identifier `Mail.ccField` exists in the compose window
- **THEN** the call SHALL fail naming `Mail.ccField` as unlocatable
- **AND** no save keystroke SHALL be dispatched
- **AND** the compose window opened by this call SHALL be closed

#### Scenario: Token count mismatch aborts before save

- **WHEN** two named cc recipients are pasted and the `Mail.ccField` afterwards exposes one token
- **THEN** the call SHALL fail naming the expected count (2) and the observed count (1)
- **AND** no draft SHALL be created

##### Example: read-back expectations per recipient form

| Recipient as supplied | Expected token AX value |
| --- | --- |
| `王小明 <ming@example.com>` | `王小明` |
| `b@example.com` | (not compared — Mail may render a Contacts card name; the count still requires one token) |
| `"Doe, Jane" <jane@example.com>` | `Doe, Jane` |

---
### Requirement: Bcc field is revealed on demand and disclosed, not restored

When a display-name `bcc` list is to be filled and the compose window exposes no element with identifier `Mail.bccField`, the system SHALL click the item of the View menu whose name contains `密件副本` or `Bcc` — the View menu itself SHALL be identified only by the menu-bar name `顯示方式` or `View`, and on a Mail UI in another language the reveal SHALL fail cleanly with `BCCREVEAL` naming that limit rather than scan other menus (the Window menu lists window titles, including this window's subject) — then poll until `Mail.bccField` exists, bounded by the same deadline used for From-popup population. The system SHALL NOT attempt to hide the field again afterwards. When the field was revealed by this call, the success result SHALL include `bcc_field_revealed: true`. If the menu item cannot be found or the field does not appear before the deadline, the call SHALL fail naming the Bcc field as unrevealable, close only the compose window this call opened, and create no draft.

#### Scenario: Hidden Bcc field is revealed and left visible

- **WHEN** `create_draft` is invoked with `bcc: ["密件人 <bcc@example.org>"]` and the compose window has no `Mail.bccField`
- **THEN** the system SHALL click the View menu item for the Bcc address field
- **AND** SHALL fill `Mail.bccField` once it exists
- **AND** the result SHALL include `bcc_field_revealed: true`
- **AND** the system SHALL NOT click the menu item a second time

#### Scenario: Bcc field cannot be revealed

- **WHEN** the View menu contains no item whose name contains `密件副本` or `Bcc` (or the View menu cannot be identified by name)
- **THEN** the call SHALL fail naming the Bcc field as unrevealable
- **AND** no draft SHALL be created

---
### Requirement: Draft recipient receipt verifies addresses after save

When a draft was created through the GUI path with any display-name `cc` or `bcc` recipient, then after the save keystroke the system SHALL locate the new draft in the drafts mailbox by exact subject match (the same subject-match strategy as `update_draft`'s post-create id receipt — currently two independent reads; merging them is tracked in #409), read the address of every cc recipient and every bcc recipient, and compare each set with the addresses the caller supplied. When both sets match, the result SHALL include `recipients_verified: true`. When either set differs, or the draft cannot be located, the result SHALL include `recipients_verified: false` and a `recipients_diff` JSON object (`{"cc":{"expected":[…],"found":[…]},"bcc":{…}}`) listing, per field, the expected and found addresses; the draft SHALL be kept, and the call SHALL NOT be reported as failed. When the receipt script itself cannot run (timeout, Automation refusal, runtime error), the result SHALL include `recipients_verified: false` and `recipients_receipt: unavailable` with the reason, SHALL NOT claim the draft was not found, and SHALL NOT retry the failed script (only a not-found result is polled, because the save can land asynchronously). The AX token read-back and this receipt are both required: the read-back proves the fill landed, the receipt proves the addresses Mail stored.

`update_draft` SHALL gate its delete of the old draft on this receipt only after its post-create id receipt has confirmed the replacement exists: when the confirmed replacement's receipt reports a definitive mismatch, the old draft SHALL be kept and the result SHALL say `deleted_old: false` with a note that states what was observed, says the receipt identifies a draft by subject only, and SHALL NOT instruct the caller to delete anything; an unavailable or not-found receipt SHALL NOT gate the delete, and a phantom create SHALL keep being reported as unconfirmed rather than as a mismatch.

A draft created by Requirement: Direct-write draft path is not read back this way: its recipient rows are the ones the write recorded, and its result SHALL NOT include `recipients_verified`.

No executable check: the scope sentence adds no behaviour to the GUI path, and the direct write's result text is checked by its own tests (`DirectDraftPathOutcomeTests`).

#### Scenario: Receipt matches

- **WHEN** a draft was created through the GUI path with `cc: ["王小明 <ming@example.com>"]` and the saved draft's cc recipient address is `ming@example.com`
- **THEN** the result SHALL include `recipients_verified: true`

#### Scenario: Receipt differs but the draft is kept

- **WHEN** a draft was created through the GUI path with `bcc: ["甲 <a@example.org>", "乙 <b@example.org>"]` and the saved draft's bcc recipient addresses are `a@example.org` only
- **THEN** the result SHALL include `recipients_verified: false`
- **AND** `recipients_diff.bcc.expected` SHALL be `["a@example.org", "b@example.org"]` and `recipients_diff.bcc.found` SHALL be `["a@example.org"]`
- **AND** the draft SHALL NOT be deleted

#### Scenario: Receipt script fails — reported as unavailable, not as absence

- **WHEN** the receipt script of a draft created through the GUI path throws (for example the 45 s AppleScript deadline)
- **THEN** the result SHALL include `recipients_verified: false` and `recipients_receipt: unavailable`
- **AND** the result SHALL NOT say the draft was not found
- **AND** the script SHALL NOT be re-run

#### Scenario: update_draft keeps the old draft on a definitive mismatch

- **WHEN** `update_draft` created its replacement, its post-create id receipt confirmed a new id, and the confirmed replacement's recipient receipt reports a definitive mismatch
- **THEN** the old draft SHALL NOT be deleted
- **AND** the result SHALL include `deleted_old: false` and a note naming the recipient mismatch, stating that two drafts MAY exist and that the receipt identifies a draft by subject only

#### Scenario: update_draft reports a phantom create as unconfirmed, not as a mismatch

- **WHEN** `update_draft`'s post-create id receipt finds no new id (phantom create), even though the recipient receipt read a same-subject draft whose addresses differ from the request
- **THEN** the result SHALL say `deleted_old: false` with a "not confirmed" note
- **AND** SHALL NOT report a recipient mismatch

#### Scenario: Receipt not applicable to bare-address drafts

- **WHEN** a draft was created through the GUI path with `cc: ["b@example.com"]` and no display-name recipient in any list
- **THEN** the system SHALL NOT perform the recipient receipt
- **AND** the result SHALL NOT include `recipients_verified`

---
### Requirement: Compose-window cleanup dismisses the discard-draft sheet

Before the mailto hand-off, if a Mail window already carries the call's subject as its title, the system SHALL refuse the call without opening a compose window, and the failure message SHALL state that nothing was sent.

When the clean compose path fails after its window has been identified and before its dispatch keystroke, the system SHALL classify that window from Mail's own window ids and titles, read together, as exactly one of: `absent` (the id captured at identification is gone), `owned` (the captured id is present once, its title is still exactly the subject, and exactly one window carries that title), `changed` (the captured id is present but its title is no longer the subject), `ambiguous` (the captured id still carries the subject but another window does too), or `unknown` (an id or title could not be read as the expected type, or the captured id appears more than once). The system SHALL close the window with `saving no` only when it is `owned`. If it is still `owned` afterwards, the system SHALL find the sheet only through a complete System Events scan in which exactly one window's title equals the subject case-sensitively. It SHALL re-check the classification before raising that window, after raising it (also requiring it to be Mail's front window), and immediately before clicking. It SHALL click only a button of a `Mail.sendMessageAlert` sheet whose title is exactly `不儲存`, `Don't Save`, or `Don’t Save`. The system SHALL NOT click the sheet's save or cancel buttons, and SHALL NOT close or click anything for a window that is `changed`, `ambiguous`, or `unknown`.

If a read or re-check fails during cleanup, the failure message SHALL add, after the original error, that cleanup failed, the check that failed, and that the compose window state is unknown. Otherwise, if the window is not `absent` at the end, the failure message SHALL state that a compose window was left open: naming its title when the window is `owned` or `ambiguous`, and saying that its state could not be verified (`unknown`) or that it changed title and was preserved (`changed`). Failures that occur before the window is identified (more than one new window carries the subject, new windows carry another title, no new window appears) SHALL NOT close any window; their messages SHALL state that nothing was sent and to inspect Mail before retrying, and they remain tracked by #333.

#### Scenario: Same-title window refuses before mailto

- **WHEN** a window titled with the call's subject is already open in Mail
- **THEN** the system SHALL NOT open a compose window
- **AND** the failure message SHALL state that nothing was sent

#### Scenario: Discard sheet is dismissed on abort

- **WHEN** a display-name fill aborts and `close saving no` leaves the compose window open behind a `Mail.sendMessageAlert` sheet
- **THEN** the system SHALL click the sheet's discard button
- **AND** the compose window SHALL no longer exist
- **AND** no draft with the call's subject SHALL exist in the drafts mailbox

#### Scenario: Window survives cleanup

- **WHEN** the discard button was clicked and the compose window still exists with the call's subject
- **THEN** the failure message SHALL name the window title and state that it was left open

#### Scenario: Unverifiable or changed window is preserved

- **WHEN** cleanup classifies the identified window as `changed`, `ambiguous`, or `unknown`
- **THEN** the system SHALL NOT close the window or click any sheet button
- **AND** the failure message SHALL state that the window was left open

---
### Requirement: Direct-write draft path

When the environment variable `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`, `create_draft` SHALL first attempt to create the draft by writing it directly into Mail's local store (the Envelope Index and an `.emlx` file) and then asking Mail to upload it. When the variable is unset or has any other value, `create_draft` SHALL NOT attempt the direct write and its result SHALL carry no note about it.

In this requirement, a statement that the call SHALL take the GUI path applies to a call with `format` `plain` that is not a reply; a call with `format` `markdown` or `html` (#477), and a call with `reply_to_message_id` (#478), SHALL instead fail as the paragraph on calls that are only written directly states below. The exact reversal of a write before the upload request succeeds, and the rule that no call takes the GUI path once it has succeeded, apply to every format.

Before writing anything, the system SHALL check eligibility. The call is ineligible, and SHALL take the GUI path, when any of the following holds. This list is closed; no other condition makes a call ineligible at this stage. The conditions SHALL be checked in this order, each across all entries it concerns, and the reason reported SHALL be that of the first condition that holds:

1. `format` is `markdown` or `html` and the body cannot be rendered: a non-empty `html` body whose plain-text alternative is empty, or `markdown` that Foundation cannot parse or whose rendered HTML, before Mail's document shell is added, exceeds the IMAP draft body limit; and a `markdown` or `html` body whose UTF-8 length exceeds that limit, which SHALL be refused before the body is handed to any parser (#477). A `plain` body is always rendered.
2. `attachments` holds a file that cannot be written directly, as the closed list of Requirement: Direct-write attachments states, or the body has no place for the references to the files. A file in the closed part of the home directory (condition 6 of that list) ends the call in every format, before any other condition is looked at, and the GUI path is not taken. When the direct write finds that a file of an accepted list changed, or cannot read it in full, the call SHALL fail in every format and say so, and SHALL NOT take the GUI path: the path may name another file by then. It SHALL look for such a change when it reads the files, and once more before any call whose list it accepted goes on to the GUI path, also after a reversed write. The GUI path then checks and opens the paths itself, at its own time, as it did before #479; what Mail opens is not bound to the file the direct write checked.
3. `bcc` is non-empty. Mail's store keeps no Bcc recipient in its `recipients` table (no row of any type other than 0 and 1 was found when the store was read read-only on 2026-12-18, #476), so a Bcc recipient is not written directly.
4. `to` is empty.
5. A `to` or `cc` entry carries a display name that contains a control character (U+0000 to U+001F, or U+007F).
6. A `to` or `cc` entry, once its optional display name is removed, is not a plain addr-spec, or is longer than 254 octets, the SMTP path limit (RFC 5321 section 4.5.3.1.3); or its display name contains an ASCII comma outside a quoted string (#411: the GUI path refuses that form, and the direct write SHALL NOT accept what the GUI path refuses), or its display name is an empty quoted string (`"" <addr>`). Header folding cannot split an address, so the length is bounded here.
7. `subject` is empty.
8. `from_address` is absent or empty.
9. `from_address` is not a bare addr-spec.
10. `signature` has mode `named`. The direct write inserts no signature yet (#587), so a named one is applied on the GUI path. Mode `none` is what the direct write produces; mode `mail_default` is checked by gate (3).

After eligibility passes and before writing, the system SHALL also require all of the following, checked in this order, and SHALL take the GUI path at the first that fails: (1) Mail's version is 16.x and the macOS major version is 27; (2) `from_address` maps to exactly one Mail account; (3) when `signature` is `mail_default`, Mail's `AccountsMap.plist` lists no signature for that account (an unreadable list fails this gate), because a signature Mail would insert is not written directly; (4) the Envelope Index is readable; (5) the account's Drafts mailbox is identified and matched to a mailbox path in the index; (6) the store opens for writing; (7) the store's `messages` columns equal the verified set and every other table it writes has its required columns; (8) that Drafts path corresponds to exactly one mailbox row and its URL is an IMAP URL; (9) a sender address row already exists for `from_address` in that account; (10) for a call with `reply_to_message_id` only, the original is found and usable as Requirement: Direct-write reply drafts states. Gate (7) SHALL also require the columns of `message_references` for a call with `reply_to_message_id`, the only call that writes that table. On each call, gate (2) SHALL read Mail's `AccountsMap.plist`, and gate (3) SHALL treat the signature list as unreadable while iCloud-synced signatures exist (Mail's `Signatures` folder in iCloud Drive) and SHALL otherwise read it from `AccountsMap.plist`; the exception is a server built with an account mapping (a test seam): then gate (2) SHALL answer from that mapping alone, and gate (3) SHALL treat the signature list as unreadable. A draft created by the direct write SHALL carry a disclosure that no signature was inserted.

The write SHALL record the recipients the way Mail records them. Each `to` and `cc` entry SHALL become one `recipients` row, and no recipient row SHALL replace another: a store whose `recipients` key would replace an earlier row of the same draft SHALL make the write fail before the upload request, and the call SHALL take the GUI path. After every other write of the transaction, as its last step before `COMMIT`, the write SHALL read the draft's `recipients` rows back, joined with the `addresses` rows they point at, and SHALL fail, so that the call takes the GUI path, when they differ from the expected rows in count, in `type` or `position` (a value that is not an integer, `NULL` included, is a difference), in which `addresses` row they point at (the row ID the write found or created for that recipient), or in the address and name the joined row holds (the address compared under the `address` column's collation, the name byte for byte). Under Mail's `NOCASE` collation an `addresses` row whose address was rewritten only in letter case passes this comparison; that is a known limit of the read-back (#836). Each row SHALL carry `type` 0 for a `to` entry and 1 for a `cc` entry, and `position` numbered from 0 across all `to` entries in the order given and then all `cc` entries in the order given. Each row SHALL point at the `addresses` row whose `address` equals the entry's address and whose `comment` equals the entry's display name, or the empty string when the entry has none; the write SHALL create that `addresses` row when none exists and SHALL NOT change an existing one. The `address` comparison SHALL follow the collation of the store's `address` column (Mail's is `NOCASE`, so case does not matter) and the `comment` comparison SHALL be exact, as Mail's own rows are; the write SHALL look up the row with exactly that `address` and `comment` (`comment` compared exactly even in a store whose column compares otherwise) before inserting one, SHALL insert only when no such row exists, and SHALL NOT add a second row for a pair that already has one; when the store refuses to insert the requested name and no row holds exactly that name, the write SHALL fail and the call SHALL take the GUI path; which spelling Mail uploads when the stored row differs only in case from the entry is part of the live check in #480. The address SHALL be stored without surrounding whitespace. The display name SHALL be stored as decoded text: without the surrounding quotes and quoted-pair escapes of the input, and not as RFC 2047 encoded words. The message SHALL carry a `To:` header naming every `to` entry and, when `cc` is non-empty, a `Cc:` header naming every `cc` entry, in the same order as the rows. A display name SHALL be written as given, quoted when it contains an RFC 5322 special, two spaces in a row, or a space at its start or end (a reader collapses or drops whitespace around unquoted words), only when it is made of printable ASCII, does not contain `=?`, and is at most 200 octets. Any other display name SHALL be written as RFC 2047 `B` encoded words of UTF-8, each holding at most 45 octets of the name, so that a reader decodes exactly the stored name; a single character longer than 45 octets SHALL be split between its Unicode scalars. No header line SHALL exceed 998 octets, and no line holding an encoded word SHALL exceed 76 characters. A header SHALL be folded only between mailboxes, between two encoded words of one name, and between an encoded name and its angle address, never inside an encoded word or an addr-spec. A list of bare addresses folds at the spaces after its commas, as before #476. A list with a display name that does not fit one line, or that holds an encoded name, SHALL put each mailbox on its own line, and an encoded name's angle address SHALL go on its own continuation line. A call whose `to` holds only bare addresses and whose `cc` is empty SHALL produce the same `To:` header as before #476 and no `Cc:` header.

The body SHALL be rendered by the renderer of the explicit IMAP draft path (`IMAPMIMEDraftBody`), so that the caller's body renders the same on both paths (#477; a reply's quote is added to it afterwards, on this path only, #478): for `markdown`, Foundation's inline Markdown (bold, italic, code, strikethrough, and `http`, `https` and `mailto` links; line breaks kept; no block structure is rendered: headings, lists, quotes, code blocks and tables are not built, and markers such as `#` and `-` at the start of a line stay as text, while inline syntax such as matching backticks is still read as inline markup) gives the HTML and the plain text; for `html`, the caller's HTML is the HTML, and the plain text is that path's plain-text alternative. The message SHALL stay `multipart/alternative`. For `plain` the parts SHALL be laid out as before #477: an empty `text/plain` part and the escaped text in `text/html`; their transfer encoding follows the rule below, which, unlike before #477, encodes the rendered `text/html` part as quoted-printable when it holds a NUL or a carriage return not followed by a line feed (a carriage return at the very end of a `plain` body is followed by the shell's line feed and stays `7bit`). For `markdown` and `html` the `text/plain` part SHALL carry the plain text; the `text/html` part SHALL carry, for `markdown`, the rendered HTML inside the same `<html>` and `<body>` elements the `plain` layout uses, and for `html` the caller's HTML unchanged; into either, a reply inserts its quote as Requirement: Direct-write reply drafts states. Each rendered part SHALL be `7bit` `us-ascii` when every character is ASCII, it holds no NUL and no carriage return that is not followed by a line feed, and no line is longer than 998 octets with its line ending (LF or CRLF) excluded; otherwise it SHALL be `quoted-printable` `utf-8`, which encodes NUL and carriage return.

A call with `format` `markdown` or `html`, and a call with `reply_to_message_id`, is only written directly: it SHALL NOT take the GUI path, which writes plain text only and cannot thread a reply. When the direct write does not create such a draft (the call is ineligible, a pre-write gate fails, the write fails and is rolled back, or the upload request fails and the write is reversed), the call SHALL fail with an error that names what could not be written another way (the format, the reply, or both), the reason, and the alternatives (for a rich body, `format: "plain"` or `transport: "imap"`; for a reply, `transport: "imap"`, which threads but does not quote the original, `reply_email` with `save_as_draft`, or a draft outside the thread without `reply_to_message_id` and `include_original`); it SHALL NOT carry the ` — GUI path]` note. The error SHALL say how far the call got, as one of four stages:

- Nothing was written (the call is ineligible, a pre-write gate fails, or the store refuses to begin the write transaction): the error SHALL say that the direct write did not create the draft and that nothing was written.
- The write failed and was rolled back: the error SHALL say that the direct write did not create the draft, that its write was rolled back, and that no upload was requested.
- The write failed and could not be fully reversed (the rollback failed, or the draft's `.emlx` file is still there or could not be confirmed gone): the error SHALL say so and that no upload was requested, SHALL tell the caller to check the Drafts mailbox before retrying, and SHALL NOT say that the write was rolled back.
- The upload request failed and the write was reversed: the error SHALL say that the local write was reversed and that an upload Mail may already have begun is not ruled out (#475), SHALL tell the caller to check the Drafts mailbox before retrying in any way, and SHALL NOT say, in any wording, that no draft was created or that nothing was written. 
A `plain` call that is not a reply and stops because an attachment changed SHALL get the statement of the stage it had reached, as above, and SHALL be told which attachment changed and that no other path was tried; only a call that had not yet asked for an upload SHALL be told to call again. When a call goes on to the GUI path after an upload request and the GUI path fails, whatever the error, that error SHALL be given together with the statements of the last stage: the write was reversed, an upload may already have begun, and the Drafts mailbox is to be checked.

When the reason is condition 1 (the body cannot be rendered), the error SHALL give the renderer's own reason (for a body over the limit, the limit in octets) and SHALL say that `transport: "imap"` uses the same renderer, so the body must be corrected to keep its format. The timing code of condition 1 stays `format`.

The direct write protects against Mail's own store shapes and against stores that fail the gates above. Stores that pass the gates but carry triggers or conflict clauses that Mail's schema does not have are outside this requirement (decided 2026-12-19, #476); two known limits follow from that: a unique key on `addresses` that compares `address` without regard to case while the `address` column itself compares exactly can make an insert fail that the lookup cannot see, so the call takes the GUI path; and the recipients `INSERT OR ABORT` overrides the conflict clause of statements inside a recipients trigger. The `Draft` value the writer takes SHALL order its recipients `to` first and then `cc`, keeping the order within each kind, whatever order its caller passed.

Until #480 records a live check of a draft written this way, the `create_draft` tool description SHALL state that writing `cc` recipients and display names directly has not yet been run against a real Mail store, and SHALL name #480.

The write SHALL happen inside a single `BEGIN IMMEDIATE` transaction, with the `.emlx` file renamed into place inside that transaction. A failure during the write SHALL remove the file and roll the transaction back, and the call SHALL take the GUI path; when the rollback fails, or the file is neither removed nor known to be absent afterwards, no call SHALL take the GUI path, whatever its format, and the call SHALL fail with the error of that stage. The write SHALL record, as the directories it created, only the directory levels its own creation call made; a level that already existed, or that another process created first, SHALL NOT be recorded. When the write fails, and when a committed write is reversed, the system SHALL remove the recorded directories after the `.emlx` file, deepest first, removing a directory only while it is empty and without removing anything inside it. When the write fails, the file and the directories SHALL be removed before the transaction is rolled back, while the write lock is still held, because the rollback frees the row id and another write could then place its own file at the same path; the exception is a transaction the store has already ended by itself. When a committed write is reversed, they SHALL be removed after the reversal commits. The directories are recorded by path, not by identity: one that another process removed and created again at the same path is removed as well, while it is empty; this is a known limit (#666). A recorded directory that no longer exists SHALL be skipped and the removal SHALL go on to the next level up; the removal SHALL stop at the first recorded directory that still exists and cannot be removed. When a removal fails for a reason other than the directory not being empty or no longer existing, the system SHALL write a line naming the directory and the reason to stderr. Removing those directories SHALL NOT change the error a failed write reports, and a directory that cannot be removed SHALL NOT make reversing the write fail.

After the write commits, the system SHALL ask Mail to upload the draft by toggling the draft's read status to unread and back to read. The upload request succeeds when that toggle completes without error. If it fails, the system SHALL reverse the write exactly and take the GUI path. If the write cannot be reversed because Mail has already uploaded the draft, the system SHALL report the draft as created and SHALL NOT take the GUI path. If it cannot be reversed for any other reason, the system SHALL report the draft as created with its upload pending, SHALL NOT claim that it was uploaded or when it will be, and SHALL NOT take the GUI path. Once the upload request has succeeded, the system SHALL NOT take the GUI path for that call, because doing so would create a second draft. A reversed direct write that continues on the GUI path is not a retry through a body-assigning path; Requirement: Runtime composing failures propagate without falling back continues to govern failures of the GUI path itself.

After the upload is confirmed, the system SHALL look at the draft's local read flag up to four times until it can be read. If a look shows the draft unread, the system SHALL re-assert its read status once and look again up to eight times. The tool result SHALL end with ` [note: the draft is uploaded but still shows as unread locally]` when no look after the re-assert shows it read but at least one shows it unread, and with ` [note: the draft is uploaded but its local read status could not be read]` when none of the four looks before any re-assert, or none of the eight looks after the re-assert, can read the flag. A look is not able to read the flag in exactly three cases: its query fails, its query works and finds no row for the draft, or its query works and finds the flag `NULL`. In the first case the look SHALL write a line naming `messages.read` and the cause to stderr; in the other two it SHALL NOT write to stderr.

The direct-write path SHALL NOT require Accessibility. It requires Full Disk Access, because it writes Mail's store, and Automation, because it toggles the draft's read status.

Whenever a `plain` call that is not a reply takes the GUI path after the direct write was attempted or found ineligible (other than the variable being unset), the tool result SHALL end with ` [experimental direct-write not used: <reason> — GUI path]`, where `<reason>` names the condition that failed.

#### Scenario: Variable unset leaves create_draft unchanged

- **WHEN** `create_draft` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` unset
- **THEN** the system SHALL NOT open the store for writing
- **AND** the tool result SHALL NOT contain `experimental direct-write`

#### Scenario: An ineligible call names its reason and writes nothing

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, no attachments, a non-empty `bcc`, and inputs the GUI path's preflight accepts
- **THEN** the system SHALL NOT open the store for writing
- **AND** the call SHALL take the GUI path once
- **AND** when that path returns a result, the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

#### Scenario: A failed upload request reverses the write

- **WHEN** the direct write commits and the request asking Mail to upload the draft fails before Mail has uploaded it
- **THEN** the system SHALL delete every row and the `.emlx` file the write created
- **AND** the system SHALL remove every directory the write created for the `.emlx` file that is still empty
- **AND** the draft SHALL be created through the GUI path

#### Scenario: No fallback after the upload request succeeds

- **WHEN** the upload request succeeds but the upload is not confirmed within the wait
- **THEN** the system SHALL NOT take the GUI path
- **AND** the tool result SHALL state that the draft is in Mail's Drafts with its upload pending

#### Scenario: A failed upload request that cannot be reversed is not reported as uploaded

- **WHEN** the upload request fails and reversing the write fails for a reason other than Mail having uploaded the draft
- **THEN** the system SHALL NOT take the GUI path
- **AND** the tool result SHALL state that the upload request failed and the write could not be reversed, and SHALL NOT state that the draft was uploaded

#### Scenario: Unreadable read status after the upload is reported as unknown

- **WHEN** the upload is confirmed, a look shows the draft unread, and every look after the re-assert fails to read the flag
- **THEN** the tool result SHALL end with ` [note: the draft is uploaded but its local read status could not be read]`

#### Scenario: A failed write removes the directories it created and keeps the rest

- **WHEN** the write fails after the `.emlx` file was placed, or while placing it after its directories were created
- **THEN** the system SHALL remove every directory level the write created for the file that is empty by then and can be removed, before it rolls the transaction back
- **AND** the system SHALL NOT remove a directory level that existed before the write, or that another process created first
- **AND** the error the call reports SHALL be the error of the failed step

##### Example: a new hash block is removed after a later step fails
- **GIVEN** a Drafts store whose `Data` directory exists, and the next message row id 20000, so the file goes to `Data/0/2/Messages/20000.emlx`
- **WHEN** the write places the file and then fails at a later step with the error `no WriteTransactionGeneration`
- **THEN** `Data/0`, `Data/0/2` and `Data/0/2/Messages` no longer exist, `Data` still exists, and the write reports `no WriteTransactionGeneration`

##### Example: a failure while placing the file removes the new directories
- **GIVEN** the same store and row id
- **WHEN** placing the file fails after `Data/0/2/Messages` was created and before the file was written
- **THEN** `Data/0` no longer exists and `Data` still exists

##### Example: the file and directories are gone before the write lock is released
- **GIVEN** the same store and row id
- **WHEN** the write places the file and then fails at a later step
- **THEN** `20000.emlx` and `Data/0` no longer exist at a moment when another connection still cannot take the store's write lock, and that connection can take it once the write has reported its error

##### Example: a directory that cannot be created names itself and leaves no level behind
- **GIVEN** the same store and row id, and another process that removes `Data/0/2` right after the write created it
- **WHEN** the write cannot create `Data/0/2/Messages`
- **THEN** the write reports `could not create`, the path of `Data/0/2/Messages` and the reason, `Data/0` no longer exists, and `Data` still exists

#### Scenario: A directory that is not empty is kept

- **WHEN** the write fails, or a committed write is reversed, and a directory the write created now holds a file the write did not place
- **THEN** the system SHALL remove the `.emlx` file it placed
- **AND** the system SHALL keep that directory and every directory above it, together with the other file
- **AND** reversing a committed write SHALL NOT report a failure because of that directory

##### Example: another file in the new Messages directory survives a failed write
- **GIVEN** the write created `Data/0/2/Messages` and placed `20000.emlx` in it, and another file `20001.emlx` appeared in that directory
- **WHEN** the write fails at a later step
- **THEN** `20000.emlx` is removed, and `20001.emlx`, `Data/0/2/Messages`, `Data/0/2` and `Data/0` remain

##### Example: another file in the new Messages directory survives a reversal
- **GIVEN** a committed write that created `Data/0/2/Messages`, and another file `20001.emlx` that appeared in that directory
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `20000.emlx` is removed, and `20001.emlx` and its directories remain

#### Scenario: Reversing a committed write removes the directories it created

- **WHEN** a committed write that created directories for its `.emlx` file is reversed
- **THEN** once the file is removed, the system SHALL remove every directory level the write created for the file that is empty by then and can be removed
- **AND** the system SHALL NOT remove a directory level that existed before the write, or that another process created first

##### Example: reversal removes only the levels the write created
- **GIVEN** a store where `Data/0` already exists, and a committed write that created `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`
- **WHEN** the write is reversed
- **THEN** `Data/0/2` no longer exists and `Data/0` still exists

##### Example: a level another process created first survives a reversal
- **GIVEN** a store without `Data/0`, and another process that creates `Data/0` after the write found it missing and before the write creates it
- **WHEN** the write commits and is then reversed
- **THEN** `Data/0/2` no longer exists and `Data/0` still exists, although it is empty

#### Scenario: A file already at the target path is not touched

- **WHEN** the write finds a file already at the path where its `.emlx` file would go
- **THEN** the write SHALL fail without writing any row
- **AND** the system SHALL NOT remove or change that file or its directory

##### Example: an existing 20000.emlx is left as it was
- **GIVEN** `Data/0/2/Messages/20000.emlx` already exists with other content
- **WHEN** the write for row id 20000 runs
- **THEN** the write fails, and the file keeps its content and its directory remains

#### Scenario: A recorded directory that no longer exists is skipped

- **WHEN** a committed write that created directories for its `.emlx` file is reversed, and another process has already removed the deepest of those directories
- **THEN** the system SHALL skip that directory, go on, and remove every directory level the write created for the file that is empty by then and can be removed
- **AND** reversing the write SHALL succeed

##### Example: a vanished Messages directory does not stop the cleanup
- **GIVEN** a committed write that created `Data/0`, `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`, and another process removed `20000.emlx` and then `Data/0/2/Messages`
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `Data/0/2` and `Data/0` no longer exist, and `Data` still exists

#### Scenario: A removal that fails for another reason is noted and stops the cleanup

- **WHEN** a committed write is reversed and removing a directory it created fails for a reason other than the directory not being empty or no longer existing
- **THEN** the system SHALL write a line naming that directory and the reason to stderr
- **AND** the system SHALL keep that directory and every directory above it
- **AND** reversing the write SHALL succeed

##### Example: a permission failure on Messages is noted on stderr
- **GIVEN** a committed write that created `Data/0`, `Data/0/2` and `Data/0/2/Messages` for `20000.emlx`, and `Data/0/2` made read-only so `Data/0/2/Messages` cannot be removed
- **WHEN** the write is reversed
- **THEN** the reversal succeeds, `20000.emlx` is removed, `Data/0/2/Messages`, `Data/0/2` and `Data/0` remain, and stderr has a line containing `could not remove created directory` and the path of `Data/0/2/Messages`

#### Scenario: A failed look at the read flag names its cause

- **WHEN** the system looks at the draft's local read flag and the read fails
- **THEN** the look SHALL count as not able to read the flag
- **AND** the system SHALL write a line naming `messages.read` and the cause to stderr

##### Example: a missing messages table is reported on stderr
- **GIVEN** a store in which the `messages` table cannot be read (renamed away)
- **WHEN** the system reads the read flag of draft row 1
- **THEN** the answer is "cannot tell", and stderr has a line containing `messages.read read failed`

#### Scenario: A draft row that is gone is not reported as a failed read

- **WHEN** the system looks at the draft's local read flag, the read works, and no row exists for the draft
- **THEN** the look SHALL count as not able to read the flag
- **AND** the system SHALL NOT write to stderr

##### Example: a deleted draft row reads as cannot tell without a log line
- **GIVEN** a store whose `messages` table has no row 999
- **WHEN** the system reads the read flag of draft row 999
- **THEN** the answer is "cannot tell", and nothing is written to stderr

#### Scenario: A server built with an account mapping answers the account gate from it

- **WHEN** the server was built with an account mapping and `create_draft` builds its direct-write path
- **THEN** the path's account lookup SHALL answer from that mapping alone, matching addresses without regard to case
- **AND** the path's signature lookup SHALL answer that the signature list cannot be read

##### Example: the injected mapping answers and the signature list is unreadable
- **GIVEN** a server built with the mapping `UUID-A` → `a@example.invalid`
- **WHEN** its direct-write path looks up `A@EXAMPLE.INVALID`, then `nobody@example.invalid`, then the signature list of `UUID-A`
- **THEN** the answers are `["UUID-A"]`, an empty list, and "cannot be read"

#### Scenario: Gate 3 reads the signature list as unreadable while iCloud signatures exist

- **WHEN** gate (3) looks up an account's signature list and Mail's iCloud `Signatures` folder exists
- **THEN** the lookup SHALL answer that the list cannot be read, whatever `AccountsMap.plist` lists
- **AND** when the folder does not exist, the lookup SHALL answer the list `AccountsMap.plist` holds for the account

##### Example: an empty local list becomes unreadable once iCloud signatures appear
- **GIVEN** an `AccountsMap.plist` whose account `A` lists no signatures, and no iCloud `Signatures` folder
- **WHEN** the signature list of `A` is looked up, then the folder is created and it is looked up again
- **THEN** the first answer is an empty list and the second is "cannot be read"

#### Scenario: Recipient forms decide eligibility

- **WHEN** `create_draft` is invoked with the variable set to `1` and every other condition met
- **THEN** a `to` or `cc` entry that is a bare address, a bare address in angle brackets, or a display name with an address SHALL be eligible
- **AND** an entry whose display name holds a control character, or an unquoted comma, SHALL be ineligible and name its condition

##### Example: recipient forms and their eligibility

| Field | Entry | Result |
| --- | --- | --- |
| `cc` | `c@example.invalid` | eligible |
| `to` | `Ann Lee <ann@example.invalid>` | eligible |
| `to` | `<ann@example.invalid>` | eligible |
| `cc` | `"Doe, Jane" <jane@example.invalid>` | eligible |
| `cc` | `Doe, Jane <jane@example.invalid>` | ineligible, condition 6 |
| `to` | `Ann\nBcc: x@example.invalid <ann@example.invalid>` (a line feed in the name) | ineligible, condition 5 |
| `bcc` | `b@example.invalid` | ineligible, condition 3 |

#### Scenario: Named To and Cc recipients are recorded as Mail records them

- **WHEN** the direct write creates a draft with named and bare `to` entries and a named `cc` entry
- **THEN** the `recipients` rows SHALL carry type 0 for the `to` entries and 1 for the `cc` entry, numbered from 0 across both
- **AND** each row SHALL point at the `addresses` row holding that address and that decoded display name

##### Example: rows for two To recipients and one Cc recipient
- **GIVEN** a store whose `addresses` table holds `(ann@example.invalid, '')`
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>", "bob@example.invalid"]` and `cc: ["王小明 <ming@example.invalid>"]`
- **THEN** the rows are `(type 0, position 0) → (ann@example.invalid, 'Ann Lee')`, `(type 0, position 1) → (bob@example.invalid, '')` and `(type 1, position 2) → (ming@example.invalid, '王小明')`, and the row `(ann@example.invalid, '')` is unchanged

##### Example: an address already known under the same name is reused
- **GIVEN** a store whose `addresses` table holds `(ann@example.invalid, 'Ann Lee')` as row 7
- **WHEN** the write records `to: ["Ann Lee <ANN@example.invalid>"]`
- **THEN** the recipient row points at row 7 and no `addresses` row is added

#### Scenario: To and Cc headers name the recipients

- **WHEN** the direct write builds the message for named and bare recipients
- **THEN** the `To:` and `Cc:` headers SHALL name them in order, with non-ASCII names as encoded words
- **AND** no header line SHALL exceed 998 octets

##### Example: headers for a named To and a non-ASCII Cc
- **GIVEN** `to: ["Ann Lee <ann@example.invalid>", "bob@example.invalid"]` and `cc: ["王小明 <ming@example.invalid>"]`
- **WHEN** the message is built
- **THEN** it has the line `To: Ann Lee <ann@example.invalid>, bob@example.invalid` and a `Cc:` header that decodes to `王小明 <ming@example.invalid>`

##### Example: a bare To with no Cc keeps its header
- **GIVEN** `to: ["a@example.invalid", "b@example.invalid"]` and no `cc`
- **WHEN** the message is built
- **THEN** it has the line `To: a@example.invalid, b@example.invalid` and no `Cc:` header

##### Example: a long Cc list folds one mailbox per line
- **GIVEN** a `cc` of 40 entries `Person Number NN <personNN@example.invalid>`
- **WHEN** the message is built
- **THEN** every line of the header block is at most 998 octets, and unfolding the `Cc:` header gives all 40 mailboxes in order

#### Scenario: The tool description names the pending live check

- **WHEN** a caller reads the `create_draft` tool description
- **THEN** it SHALL say that writing `cc` and display names directly has not yet run against a real Mail store, and SHALL name #480

##### Example: the create_draft description carries the #480 caveat
- **GIVEN** the registered `create_draft` tool
- **WHEN** its description is read
- **THEN** it contains `NOT YET RUN AGAINST A REAL MAIL STORE` and `#480`

#### Scenario: Recipient conditions are reported in their order

- **WHEN** conditions 1 to 4 pass, one `to` entry fails condition 6 and one `cc` entry fails condition 5
- **THEN** the reason reported SHALL be condition 5

##### Example: a control character in a Cc name outranks a bad To address
- **GIVEN** `to: ["Ann <not-an-address>"]` and `cc: ["Bob\u{7F} <bob@example.invalid>"]`
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with the display-name control-character reason, and the timing code is `not_attempted:displayNameControlCharacter`

#### Scenario: Display names survive the header round trip

- **WHEN** the direct write builds a `To:` header for a named recipient
- **THEN** unfolding the header and decoding it with an RFC 2047 decoder SHALL give back exactly the name and the address
- **AND** no line SHALL exceed 998 octets, and no line holding an encoded word SHALL exceed 76 characters

##### Example: hostile display names round-trip within the line limits
| Display name | Written as |
| --- | --- |
| `Ann Lee` | as given |
| `Doe, Jane` | quoted |
| `He said "hi" \ ok` | quoted with quoted-pairs |
| `=?utf-8?B?QW5u?=` | encoded words (holds `=?`) |
| `王小明` | encoded words |
| 300 ASCII characters | encoded words (over 200 octets) |
| 1,000 ASCII characters holding `=?utf-8?` | encoded words |
| `e` followed by 60 combining acute accents | encoded words, split between scalars |

##### Example: a short encoded name and a bare address go on separate lines
- **GIVEN** `cc: ["王小明 <ming@example.invalid>", "bob@example.invalid"]`
- **WHEN** the message is built
- **THEN** the `Cc:` header lines are `Cc: =?utf-8?B?546L5bCP5piO?=`, ` <ming@example.invalid>,` and ` bob@example.invalid`

#### Scenario: Recipient addresses are stored trimmed

- **WHEN** a `to` entry has whitespace around its address
- **THEN** the stored `addresses` row and the `To:` header SHALL carry the address without that whitespace

##### Example: a padded bare To is stored without its spaces
- **GIVEN** `to: ["  ann@example.invalid  "]`
- **WHEN** the recipients are prepared for the store
- **THEN** the recipient is `ann@example.invalid` with an empty display name, and the header is `To: ann@example.invalid`

##### Example: a quoted name with quoted-pairs is stored decoded
- **GIVEN** `to: ["\"He said \\\"hi\\\"\" <he@example.invalid>"]`
- **WHEN** the recipients are prepared for the store and the message is built
- **THEN** the stored display name is `He said "hi"` and the header is `To: "He said \"hi\"" <he@example.invalid>`

#### Scenario: A reversed named draft leaves no draft rows before the GUI path

- **WHEN** the direct write commits a draft with named `to` and `cc` entries and the upload request then fails before Mail has uploaded it
- **THEN** the draft's `messages`, `recipients` and other rows the reversal owns, and its `.emlx`, SHALL be gone before the GUI path starts
- **AND** `addresses` rows the write created are outside the reversal; #628 tracks them

##### Example: named To and Cc rows are gone when the GUI path starts
- **GIVEN** a call with `to: ["Ann Lee <ann@example.invalid>"]` and `cc: ["王小明 <ming@example.invalid>"]` whose upload request fails
- **WHEN** the GUI path starts
- **THEN** the store's draft row counts equal those before the call and no `.emlx` was left

#### Scenario: A Bcc call names the Bcc reason on the GUI path

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, no attachments, a non-empty `bcc`, and inputs the GUI path's preflight accepts
- **THEN** the GUI path SHALL run once, and the direct-write attempt SHALL NOT open the store for writing or write anything to it (the GUI save itself writes the draft)
- **AND** when the GUI path returns a result, the tool result SHALL end with ` [experimental direct-write not used: bcc is not written directly — GUI path]`

##### Example: a Bcc call ends with the Bcc fallback note
- **GIVEN** direct write enabled and `bcc: ["c@example.invalid"]`
- **WHEN** `create_draft` runs
- **THEN** the GUI path runs once, the store's draft row counts are unchanged, and the result ends with the Bcc fallback note

#### Scenario: Whitespace inside angle brackets is not part of the address

- **WHEN** a `to` or `cc` entry is a bare address in angle brackets with spaces inside the brackets
- **THEN** the call SHALL be eligible, and the stored address and the header SHALL carry the address without those spaces
- **AND** an entry with a line break inside the brackets SHALL take the GUI path (condition 6)

##### Example: a folded bare angle address takes the GUI path
- **GIVEN** `to: ["<\r\n ann@example.invalid>"]`
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with condition 6

##### Example: a padded bare angle address is eligible and written trimmed
- **GIVEN** `to: ["< ann@example.invalid >"]`
- **WHEN** eligibility is checked, the recipients are prepared for the store and the message is built
- **THEN** the call is eligible, the recipient is `ann@example.invalid` with an empty display name, and the header is `To: ann@example.invalid`

#### Scenario: Repeated spaces in a name survive a reader

- **WHEN** a display name that qualifies for plain rendering (printable ASCII, no `=?`, at most 200 octets) has two spaces in a row
- **THEN** the name SHALL be written as a quoted string, and an RFC 5322 reader SHALL get back the name with its spaces

##### Example: a name with two spaces is quoted
- **GIVEN** `to: ["\"Ann  Lee\" <ann@example.invalid>"]`
- **WHEN** the message is built and its `To:` header is parsed as an RFC 5322 mailbox
- **THEN** the header is `To: "Ann  Lee" <ann@example.invalid>` and the parsed name is `Ann  Lee`

#### Scenario: A store that compares names loosely makes the write take the GUI path

- **WHEN** the store refuses to insert the entry's address under its name, because its key compares `comment` without regard to case and a row holds the address under a name that differs only in case, and no row holds exactly that name
- **THEN** the write SHALL fail with `recipient address row missing` before the upload request, and the call SHALL take the GUI path

##### Example: a NOCASE comment column refuses a differently cased name
- **GIVEN** a store whose `addresses` table is `UNIQUE(address, comment)` with `comment COLLATE NOCASE`, holding `(ann@example.invalid, 'ANN LEE')`
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the write throws `recipient address row missing`, no draft row is left, and the existing row keeps `ANN LEE`

##### Example: a NOCASE comment column sends the call to the GUI path without an upload request
- **GIVEN** the same store behind the direct-write path, with direct write enabled
- **WHEN** `create_draft` runs with `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** no upload is requested, the GUI path runs once, and the store's draft row counts are unchanged

#### Scenario: The plain-name length limit is 200 octets

- **WHEN** a printable ASCII name without `=?` is 200 octets long, or 201
- **THEN** the 200-octet name SHALL be written as given and the 201-octet name SHALL be written as encoded words

##### Example: names of 200 and 201 octets
- **GIVEN** names of 200 and of 201 letters `a`
- **WHEN** each is written in a `To:` header
- **THEN** the first header holds the 200 letters as given and the second holds `=?utf-8?B?` words and not the letters

#### Scenario: An earlier condition outranks Bcc

- **WHEN** `create_draft` is invoked with the variable set to `1`, `format` plain, a non-empty `bcc`, and an attachment that cannot be written directly
- **THEN** the reason reported SHALL be condition 2 (attachments), not condition 3

##### Example: a Bcc call with an attachment names the attachment reason
- **GIVEN** `to: ["a@example.invalid"]`, `bcc: ["b@example.invalid"]` and the path of a file that does not exist
- **WHEN** eligibility is checked
- **THEN** the call is ineligible with the attachments reason

#### Scenario: An existing pair is reused in a store without a unique key

- **WHEN** the store's `addresses` table has no unique key and already holds the entry's exact address and name
- **THEN** the write SHALL point the recipient row at that row and SHALL NOT add another

##### Example: no duplicate address row without a unique key
- **GIVEN** a store whose `addresses` table has no unique key and holds `(ann@example.invalid, 'Ann Lee')` as row 7
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the recipient row points at row 7 and the table still holds one row for that pair

#### Scenario: Edge spaces in a name survive a reader

- **WHEN** a display name that qualifies for plain rendering (printable ASCII, no `=?`, at most 200 octets) starts or ends with a space
- **THEN** the name SHALL be written as a quoted string, and an RFC 5322 reader SHALL get back the name with that space

##### Example: a name with a trailing space is quoted
- **GIVEN** `to: ["\"Ann \" <ann@example.invalid>"]`
- **WHEN** the message is built and its `To:` header is parsed as an RFC 5322 mailbox
- **THEN** the header is `To: "Ann " <ann@example.invalid>` and the parsed name is `Ann ` with its trailing space

#### Scenario: A recipients key that would replace a row makes the write fail

- **WHEN** the store's `recipients` table would replace an earlier row of the same draft on a key conflict, and a `to` and a `cc` entry hold the same address
- **THEN** the write SHALL fail before the upload request, no row of the draft SHALL remain, and the call SHALL take the GUI path

##### Example: a REPLACE key on recipients fails the write
- **GIVEN** a store whose `recipients` table has `UNIQUE(message, address) ON CONFLICT REPLACE`
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["ann@example.invalid"]`
- **THEN** the write throws, and no `messages` or `recipients` row of the draft remains

##### Example: a failing Cc insert after the To insert leaves nothing
- **GIVEN** a store with a trigger that refuses inserting a `recipients` row of type 1
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws the trigger's error raised after it saw the draft's To row, no `messages` or `recipients` row of the draft remains, and the `.emlx` file is gone

#### Scenario: A line break at the edge of a named recipient's address takes the GUI path

- **WHEN** a named `to` or `cc` entry has a line break just inside its angle brackets
- **THEN** the call SHALL be ineligible with condition 6

##### Example: a named address with a line break inside the brackets
- **GIVEN** `cc: ["Ann <\r\nann@example.invalid>"]` and, separately, `to: ["Ann <ann@example.invalid\r\n>"]`
- **WHEN** eligibility is checked
- **THEN** both calls are ineligible with condition 6

#### Scenario: A silently skipped recipient row fails the write

- **WHEN** a store trigger silently skips the insert of a recipient row
- **THEN** the write SHALL fail before the upload request, no row of the draft and no `.emlx` file SHALL remain, and the call SHALL take the GUI path

##### Example: a trigger that ignores Cc rows fails the write
- **GIVEN** a store with a trigger that silently ignores inserting a `recipients` row of type 1
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: an ignored Cc row sends the call to the GUI path without an upload request
- **GIVEN** the same trigger in the store behind the direct-write path, with direct write enabled
- **WHEN** `create_draft` runs with `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** no upload is requested, the GUI path runs once, the store's draft row counts are unchanged, and no `.emlx` file was left

#### Scenario: The read-back checks types, the final state and the joined rows

- **WHEN** a recipient row of the draft holds a `NULL` `type` or `position`, or a later write of the transaction removes a recipient row, or a recipient's `addresses` row no longer holds the requested address and name
- **THEN** the write SHALL fail before the upload request, no row of the draft and no `.emlx` file SHALL remain, and the call SHALL take the GUI path

##### Example: a NULL type on the first To row fails the write
- **GIVEN** a store with a trigger that sets `type` to `NULL` after inserting a `recipients` row of type 0
- **WHEN** the write records `to: ["ann@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: a recipient removed by a later insert fails the write
- **GIVEN** a store with a trigger on `searchable_messages` that deletes the new draft's Cc row
- **WHEN** the write records `to: ["ann@example.invalid"]` and `cc: ["bob@example.invalid"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

##### Example: a rewritten address row fails the write
- **GIVEN** a store with a trigger that changes the `comment` of the `addresses` row a new `recipients` row points at
- **WHEN** the write records `to: ["Ann Lee <ann@example.invalid>"]`
- **THEN** the write throws `recipient rows differ from the expected rows`, and no `messages` or `recipients` row of the draft remains

#### Scenario: Recipients are ordered To first

- **WHEN** a caller builds a `Draft` with a Cc recipient before a To recipient
- **THEN** the `Draft` SHALL hold the To recipient first, and the write SHALL give it position 0

##### Example: Cc passed first still gets the later position
- **GIVEN** recipients `[cc: bob@example.invalid, to: ann@example.invalid]`
- **WHEN** the `Draft` is built and written
- **THEN** the `recipients` rows are `(type 0, position 0) → ann@example.invalid` and `(type 1, position 1) → bob@example.invalid`

#### Scenario: A rich body is written as a plain part and an HTML part

- **WHEN** the direct write builds the message for `format` `markdown` or `html`
- **THEN** the `text/plain` part SHALL carry the rendered plain text and the `text/html` part the rendered HTML

##### Example: Markdown gives strong text in HTML and its words in plain text
- **GIVEN** `format: "markdown"` and body `**Hi** there`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part contains `<strong>Hi</strong> there` inside the `<body>` element, and the `text/plain` part is `Hi there`

##### Example: HTML keeps the caller's markup and gets a plain alternative
- **GIVEN** `format: "html"` and body `<p>Hello <b>you</b></p>`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `<p>Hello <b>you</b></p>` and the `text/plain` part is `Hello you`

##### Example: a plain body keeps its layout
- **GIVEN** `format: "plain"` and body `a < b` and `c` on two lines
- **WHEN** the direct write builds the message
- **THEN** everything after the header block is, byte for byte, the empty `7bit` `us-ascii` `text/plain` part followed by the `7bit` `us-ascii` `text/html` part holding Mail's `<html>`/`<body>` shell around `a &lt; b<br>` and `c`, as before #477

##### Example: heading and list markers stay literal
- **GIVEN** `format: "markdown"` and body `# Title` and `- item` on two lines
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part holds `# Title` and `- item` as text, with no `<h1>` and no `<li>`

##### Example: CJK Markdown decodes to its text in both parts
- **GIVEN** `format: "markdown"` and body `**你好**`
- **WHEN** the direct write builds the message and both quoted-printable parts are decoded as UTF-8
- **THEN** the `text/plain` part is `你好` and the `text/html` part contains `<strong>你好</strong>`

#### Scenario: A rich body that cannot be rendered is ineligible

- **WHEN** `format` is `html` and a non-empty body has no visible text
- **THEN** eligibility SHALL report condition 1

##### Example: an image-only HTML body is ineligible
- **GIVEN** the direct write enabled, `format: "html"`, body `<img src="x">`, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: a Markdown body over the limit is ineligible
- **GIVEN** the direct write enabled, `format: "markdown"`, a body of 5,000,001 letters, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: Markdown whose rendered HTML exceeds the limit is ineligible
- **GIVEN** the direct write enabled, `format: "markdown"`, a body of `&` characters shorter than the limit whose escaped HTML is longer than it, and otherwise eligible inputs
- **WHEN** eligibility is checked
- **THEN** it reports the `format` reason

##### Example: a too-large Markdown source is refused before parsing
- **GIVEN** `format: "markdown"` and a body one octet longer than the IMAP draft body limit
- **WHEN** the body is rendered
- **THEN** rendering fails without calling the Markdown parser

##### Example: a disabled direct write does not render the body
- **GIVEN** the direct write disabled, `format: "html"` and a body that cannot be rendered
- **WHEN** eligibility is checked with a renderer that records its calls
- **THEN** it reports that the variable is not set, and the renderer was not called

#### Scenario: A rich call the direct write does not create fails without the GUI path

- **WHEN** `create_draft` is invoked with `format` `markdown` or `html` and the direct write does not create the draft
- **THEN** the GUI path SHALL NOT run
- **AND** the call SHALL fail naming the format and the direct write's reason

##### Example: a rich call with Bcc fails naming the Bcc reason
- **GIVEN** `format: "markdown"` and a direct-write attempt that reports `bcc is not written directly`
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, and the call fails with an invalid-parameter error naming `markdown`, `bcc is not written directly`, `format: "plain"` and `transport: "imap"`, without ` — GUI path]`

##### Example: a rich call whose upload request failed fails after the rollback
- **GIVEN** `format: "html"` and a direct-write attempt that wrote the draft, failed to ask Mail to upload it, and reversed the write
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, and the call fails naming `html`, saying the local write was reversed and an upload Mail may have begun is not ruled out, telling the caller to check the Drafts mailbox, and saying none of `did not create`, `Nothing was created` and `Nothing was written`

##### Example: a failed upload request reverses a rich write and fails
- **GIVEN** a synthetic store, `format: "html"`, and an upload request that fails before Mail uploads the draft
- **WHEN** `create_draft` runs
- **THEN** the store's row counts and files are as before the call, the GUI path is not called, and the error names `html`, says the local write was reversed, tells the caller to check the Drafts mailbox, and says none of `did not create`, `Nothing was written` and `Nothing was created`

##### Example: a body the renderer refuses is not sent to IMAP as a remedy
- **GIVEN** `format: "html"` and a direct-write attempt that reports condition 1
- **WHEN** `create_draft` runs
- **THEN** the error says `transport: "imap"` uses the same renderer and the body must be corrected

##### Example: an oversized HTML body is refused with the limit
- **GIVEN** a synthetic store, `format: "html"`, and a body with visible text one octet longer than the draft body limit
- **WHEN** `create_draft` runs
- **THEN** the error names the limit `5000000`, nothing is written, no upload is requested, the GUI path is not called, and the timing code is `not_attempted:format`

##### Example: the render reason wins over Bcc in the whole attempt
- **GIVEN** a synthetic store, `format: "html"`, body `<img src="x">` and a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error says HTML needs visible text and does not name Bcc, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a failed store write is rolled back before any upload request
- **GIVEN** a synthetic store whose trigger refuses recipient rows, and `format: "markdown"`
- **WHEN** `create_draft` runs
- **THEN** the store's row counts and files are as before the call, no upload is requested, the GUI path is not called, and the error says the write was rolled back and no upload was requested, without `Nothing was written` and without telling the caller to check the Drafts mailbox

##### Example: a renderable rich body with Bcc fails with the Bcc reason in the whole attempt
- **GIVEN** a synthetic store, `format: "markdown"`, body `**Hi** there` and a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error names `bcc is not written directly`, nothing is written, no upload is requested, the GUI path is not called, and the timing code is `not_attempted:bcc`

##### Example: Markdown that renders over the limit is refused with the limit
- **GIVEN** a synthetic store, `format: "markdown"` and a body of `&` characters shorter than the limit whose rendered HTML is longer than it
- **WHEN** `create_draft` runs
- **THEN** the error names the limit `5000000`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a failed write that leaves its file behind is not called rolled back
- **GIVEN** a store whose directory, after the `.emlx` file was placed, can in turn not be changed and not be searched, and a write that then fails
- **WHEN** the write fails for a `plain` call and for a reply
- **THEN** the writer reports that the write was not fully reversed, the GUI path is not called, and the error names that, `no upload was requested` and the Drafts mailbox, and does not say `rolled back`

##### Example: a store that refuses the write lock is not called rolled back
- **GIVEN** a synthetic store whose write lock another connection holds
- **WHEN** a reply is created
- **THEN** the error says that the store could not be opened for writing and that nothing was written, does not say `rolled back`, and the timing code is `not_attempted:writer_open`

#### Scenario: Characters 7bit cannot carry make the part quoted-printable

- **WHEN** a rich part holds a NUL or a carriage return not followed by a line feed
- **THEN** that part SHALL be `quoted-printable` `utf-8`

##### Example: a NUL in caller HTML makes the HTML part quoted-printable
- **GIVEN** `format: "html"` and body `<p>a` NUL `b</p>`
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `quoted-printable` and holds `=00`

##### Example: a bare CR is encoded and a CRLF line of 998 octets stays 7bit
- **GIVEN** `format: "html"`, one body that holds `a`, a carriage return and `b`, and another whose first line is 998 ASCII octets followed by CRLF and `x`
- **WHEN** the direct write builds each message
- **THEN** the first `text/html` part is `quoted-printable` and holds `=0D`, and the second is `7bit`

##### Example: a plain body holding a NUL is quoted-printable
- **GIVEN** `format: "plain"` and body `a` NUL `b`
- **WHEN** the direct write builds the message
- **THEN** the `text/plain` part is still empty and `7bit`, and the `text/html` part is `quoted-printable` and holds `=00`

##### Example: a plain line of 998 octets ending in a CR is 7bit
- **GIVEN** `format: "plain"` and a body of 998 ASCII letters and a carriage return
- **WHEN** the direct write builds the message
- **THEN** the `text/html` part is `7bit`, because the shell's line feed completes the line ending

#### Scenario: The whole attempt writes the rendered rich body

- **WHEN** a `markdown` call goes through the whole direct write and Mail confirms the upload
- **THEN** the `.emlx` written to the store SHALL carry the rendered plain part and HTML part

##### Example: a Markdown draft written through the whole attempt carries both parts
- **GIVEN** a synthetic store, `format: "markdown"`, body `**Hi** there`, and an upload request that Mail confirms
- **WHEN** `create_draft` runs
- **THEN** the GUI path is not called, the result says the draft was created, and the saved `.emlx` holds `<strong>Hi</strong> there` and a `text/plain` part `Hi there`


<!-- @trace
source: idd-479-fix17
updated: 2026-12-23
code:
  - Tests/CheAppleMailMCPTests/IMAPMIMEDraftTests.swift
  - plugin/rules/compose-wrapper-free.md
  - Sources/CheAppleMailMCP/DirectDraft/DirectDraftAttachment.swift
  - Tests/CheAppleMailMCPTests/DirectDraftAttachmentTests.swift
  - CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - README.md
  - Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift
  - plugin/CHANGELOG.md
  - Sources/CheAppleMailMCP/DirectTransport/AttachmentHomeRule.swift
  - Sources/CheAppleMailMCP/Server.swift
-->

---
### Requirement: Attachment paths must be regular files

When a composing tool validates its attachment paths (`compose_email`, `create_draft`, and `update_draft` for the replacement draft), the system SHALL first reject every path that has a `.` or `..` component, as `'<path>' rejected: contains a '.' or '..' path component`, because Mail receives the caller's text through the open panel's Go-to-folder field and only without such components do the textual and the physical reading of the path name the same file; a name that merely contains dots (such as `.hidden.txt`) is not such a component. Components are the bytes between slashes, as the filesystem reads them, and a path that holds a NUL byte SHALL be rejected as `'<path>' rejected: contains a NUL character` before that check, because the filesystem reads a path only up to its first NUL. The existence check SHALL use the caller's path with the kernel's lookup, so that a missing component or a trailing slash after a file is `not found`. For the remaining checks the system SHALL make a relative path absolute against the server's working directory and follow symbolic links, and the deny-list, the `MAIL_MCP_ATTACHMENT_ROOTS` allow-list and the type check SHALL all judge that one resolved path. The deny-list SHALL judge it by location and not by spelling: besides comparing the resolved text with each deny-listed directory, the system SHALL compare the device and inode of every prefix of the resolved path with those of each deny-listed directory that exists, and SHALL reject the path when a prefix is one of them, so that a spelling that resolution keeps (such as a root-level `/.nofollow` or `/.resolve/<n>` prefix, or a directory name that differs only in letter case) is refused like the plain path; a prefix or a deny-listed directory that cannot be examined SHALL reject the path rather than pass it, and a deny-listed directory that does not exist SHALL be skipped. The system SHALL reject every path that, after symlink resolution, is not a regular file: a directory (including a package directory such as `.rtfd` or `.app`), a FIFO, a socket, a character or block device, or a path whose final component is still a symbolic link after resolution. The type SHALL be read without following a final symbolic link, so a link that resolution could not remove is rejected rather than followed; a type that cannot be read SHALL be rejected as `type could not be read`. The rejection SHALL be added to the same aggregated invalid-parameter error as the existing checks (a missing path, the deny-list, the allow-list), as `'<path>' rejected: not a regular file (<kind>)`, and SHALL happen before any Mail operation, including the draft scans of `update_draft`. The system SHALL NOT open a path to decide its type. A regular file, and a symbolic link that resolves to a regular file, named by a path without `.` or `..` components, SHALL still be accepted. This is input validation, not an ineligibility reason of Requirement: Ineligible composing calls fail without side effects, and it does not extend that list.

#### Scenario: A FIFO is rejected without being opened

- **GIVEN** a named pipe created in a temporary directory, with no writer
- **WHEN** `validateAttachmentPaths` is called with its path
- **THEN** it throws an invalid-parameter error naming the path and `not a regular file (FIFO)`, returns without blocking, and no blocking reader opens the pipe

#### Scenario: A deny-listed directory is refused under any spelling

- **GIVEN** a temporary directory used as the deny-listed root, holding a regular file
- **WHEN** `validateAttachmentPaths` is called with that file named through a root-level `/.nofollow` or `/.resolve/<n>` prefix, or through a directory name that differs only in letter case
- **THEN** it throws an invalid-parameter error naming the sensitive directory, and a regular file outside the root named the same way is accepted

#### Scenario: A directory is rejected with the other failures

- **WHEN** `validateAttachmentPaths` is called with a directory and a missing path
- **THEN** one invalid-parameter error names both: the directory as `not a regular file (directory)` and the missing path as `not found`

#### Scenario: update_draft validates before scanning drafts

- **WHEN** `update_draft` is called with a directory among its attachments
- **THEN** it fails with `not a regular file (directory)` before any Mail script runs

##### Example: attachment path kinds

| Path | Result |
| --- | --- |
| a regular file in a temporary directory | accepted |
| a symbolic link to that regular file | accepted |
| a directory | rejected: not a regular file (directory) |
| a symbolic link to a directory | rejected: not a regular file (directory) |
| a package directory named `Note.rtfd` | rejected: not a regular file (directory) |
| a FIFO created with `mkfifo` | rejected: not a regular file (FIFO) |
| `/dev/null` | rejected: not a regular file (character device) |
| `a/L/../target.txt` (absolute or relative), L a link to `real/sub` | rejected: contains a '.' or '..' path component |
| `a/L/../pipe`, a FIFO at `real/pipe`, a regular decoy at `a/pipe` | rejected: contains a '.' or '..' path component |
| `./real/target.txt` | rejected: contains a '.' or '..' path component |
| `real/target.txt` (relative, no `.` or `..`) | accepted |
| `allowed/L/secret.txt` with `MAIL_MCP_ATTACHMENT_ROOTS` = `allowed`, L a link to `outside/inner` | rejected: outside MAIL_MCP_ATTACHMENT_ROOTS allow-list |
| `.hidden.txt`, `a..b.txt`, `...txt` (regular files) | accepted |
| a file in a deny-listed directory, named through a root-level prefix that resolution keeps, or through a directory name that differs from the deny-listed one only in letter case | rejected: resolves under sensitive directory |
| a file outside the deny-listed directories, named through such a root-level prefix | accepted |
| `report.txt/` (a trailing slash after a regular file) | rejected: not found |

##### Example: attachment type names

| Resolved path | Kind |
| --- | --- |
| a regular file | none (accepted) |
| a bound Unix-domain socket | socket |
| a symbolic link (the final component) | symbolic link |
| `/dev/null` | character device |
| `/dev/disk0` | block device |
| a path that does not exist | type could not be read |


<!-- @trace
source: idd-671-deny-list-by-location
updated: 2026-11-17
code:
  - SECURITY.md
  - CHANGELOG.md
-->

---
### Requirement: forward_email can save the forward as a draft

`forward_email` SHALL accept an optional boolean `save_as_draft`, default `false`; `false`, an omitted key and `null` SHALL all mean `false`, as for `reply_email`'s `save_as_draft`, and any other value that is not a boolean SHALL be rejected as an invalid parameter rather than read as `false`. When `save_as_draft` is `true` and a body is given, the system SHALL open the forward with Mail's native forward verb, paste the body at the cursor, set the recipients, and save the forward as a draft with the save keystroke instead of the send keystroke, so that nothing is sent; it SHALL report `Forward saved as draft (paste path)`. When `save_as_draft` is `true` and no body is given, the system SHALL refuse the call with an invalid-parameter error before any Mail operation, because the bodyless forward is Mail's native forward verb followed by a send, with no keystroke step that could save it; the error SHALL name that reason, #673, and both alternatives (pass a body with `save_as_draft: true`, or forward the message in Mail by hand), and SHALL say that the call created and sent nothing. This refusal is temporary and SHALL be removed when a bodyless draft mode exists (#673). When `save_as_draft` means `false`, the behaviour SHALL be unchanged: the forward is sent. A timeout or a post-dispatch failure on the send path SHALL keep the existing unknown-send-state handling exactly; on the draft path a timeout SHALL NOT be reported as an unknown send state. The tool description SHALL state that the call sends the forward unless `save_as_draft` is `true`, and SHALL advise reading a saved draft back, its To recipients and its body, before sending it. This refusal is a parameter refusal, not an ineligibility reason of Requirement: Ineligible composing calls fail without side effects, and it does not extend that list.

#### Scenario: A forward with a note is saved as a draft

- **WHEN** `forward_email` is called with a body and `save_as_draft: true`
- **THEN** the GUI script it runs dispatches with the save keystroke, contains neither the send keystroke nor an AppleScript `send` command, and reports `Forward saved as draft (paste path)`

#### Scenario: A bare forward cannot be saved as a draft yet

- **WHEN** `forward_email` is called without a body and with `save_as_draft: true`
- **THEN** it fails with an invalid-parameter error naming the reason, #673 and both alternatives, and no Mail script runs

#### Scenario: A draft-flow timeout is not an unknown send state

- **WHEN** the GUI script of a `save_as_draft: true` forward times out
- **THEN** the error is not the unknown-send-state error, while a timeout of a sending forward still is

##### Example: forward_email save_as_draft

| body | save_as_draft | Result |
| --- | --- | --- |
| `"FYI"` | `true` | paste path, save keystroke, no send keystroke, `Forward saved as draft (paste path)` |
| `"FYI"` | omitted | paste path, send keystroke (unchanged) |
| `"FYI"` | `false` | paste path, send keystroke (unchanged) |
| `"FYI"` | `null` | paste path, send keystroke (same as omitted) |
| none | `true` | refused before any Mail operation, naming the reason, #673 and both alternatives |
| none | omitted | native forward script ending in `send` (unchanged) |
| `"FYI"` | `"yes"` (a string) | refused: save_as_draft must be a boolean |

---
### Requirement: forward_email refuses a body that is not a string

`forward_email` SHALL treat its optional `body` as absent only when the key is missing. When `body` is present with any value that is not a string, an explicit `null` included, the system SHALL refuse the call with an invalid-parameter error that names `body` and the type it received (`null` for an explicit null), whether or not `save_as_draft` is set; it SHALL NOT read such a value as a missing body. This differs from the optional parameters that the server reads with `requireBool` and `optionalStringArray`, which take `null` as a missing key: here a missing body selects a different action (a forward that is sent without a note), so the only way to ask for it is to leave the key out. The check SHALL run after the message id has been validated and the required arguments (`mailbox`, `account_name`, `to`) have been checked for presence and outer type (the elements of `to` are not checked at that point), before the account is resolved and before any Mail operation. A string, including the empty string and one that parses as a `data:` URL, SHALL be handled as before.

#### Scenario: A number as the body does not become a bare forward

- **WHEN** `forward_email` is called with `body: 5` and no `save_as_draft`
- **THEN** the call fails with an invalid-parameter error naming `body` and `integer`, and no Mail script runs

#### Scenario: A missing body is still a bare forward

- **WHEN** `forward_email` is called without the `body` key, and `save_as_draft` is omitted or `false`
- **THEN** the native forward script runs, as before; with `save_as_draft: true` the same call is refused by Requirement: forward_email can save the forward as a draft

#### Scenario: An explicit null body is refused, not read as a missing body

- **WHEN** `forward_email` is called with `body: null`, with or without `save_as_draft`
- **THEN** the call fails with an invalid-parameter error naming `body` and `null`, and no Mail script runs

##### Example: forward_email body types

| body | save_as_draft | Result |
| --- | --- | --- |
| `5` | omitted | refused: `'body' must be a string, got: integer`; no Mail script |
| `1.5` | omitted | refused: `got: number`; no Mail script |
| `true` | omitted | refused: `got: boolean`; no Mail script |
| `["note"]` | omitted | refused: `got: array`; no Mail script |
| `{"text": "note"}` | omitted | refused: `got: object`; no Mail script |
| `5` | `true` | refused: `'body' must be a string, got: integer` (not the bare-forward draft refusal); no Mail script |
| `5`, with an `account_name` that matches two accounts | omitted | refused for the body (`got: integer`), not for the account; no Mail script |
| `"data:text/plain;base64,SGVsbG8="` | omitted | an ordinary body, handled as any other string |
| `null` | omitted | refused: `'body' must be a string, got: null`; no Mail script |
| `null` | `true` | refused: `'body' must be a string, got: null` (not the bare-forward draft refusal); no Mail script |
| missing | omitted | native forward script: Mail's `forward` verb, then `send fwdMsg`, no keystroke (unchanged) |
| missing | `true` | refused as a bare forward that cannot be saved as a draft (#673), with a message that says to pass a body; no Mail script |
| `"FYI"` | omitted | paste path: clipboard set to the body, then the paste keystroke, then the send keystroke (unchanged) |
| `""` | omitted | paste path: clipboard set to the body, then the paste keystroke, then the send keystroke (unchanged) |

---
### Requirement: Direct-write reply drafts

`create_draft` without `transport: "imap"` SHALL accept `reply_to_message_id`, the Message-ID of the original with or without angle brackets, when `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` equals `1`, and SHALL then accept the boolean `include_original`, default `true`. When the variable has any other value, or is unset, `reply_to_message_id` SHALL be refused by name before any Mail work, with an error that names `transport: "imap"` and the variable. `include_original` without `reply_to_message_id`, a `reply_to_message_id` that is not one Message-ID, an `include_original` that is not a boolean, and a reply whose `subject` holds a NUL character, which neither the store nor the header keeps, SHALL be refused as invalid parameters. A Message-ID here is printable ASCII without spaces or angle brackets that holds an `@` with text on both sides. These two parameters SHALL be checked before `format`, so that a reply without the variable is refused by `reply_to_message_id` in every format. The recipients and the subject SHALL be exactly the ones the caller gives: the system SHALL NOT infer a recipient from the original and SHALL NOT add `Re: `.

The original SHALL be looked up by its Message-ID in the local index, among messages not marked deleted. The sender of a message chooses its Message-ID, so several different messages can carry one id, and the index row that comes first says nothing about which of them the caller means. A message SHALL be used only from the account of `from_address`, and not from the Junk or Trash mailbox of that account or a mailbox under one of them; these two are the ones Mail confirms by its own objects (#376), never a mailbox with such a name. A message there is ignored, also when it carries the same Message-ID. Mail SHALL be asked first and the index read after it, at most 1000 rows with the id, and every remaining row SHALL be read before one is used. Under the write lock and before anything is written, the rows with the id that are not marked deleted SHALL be read once more, in one query, and the files of the copies SHALL be looked at once more: when a row was added, moved, deleted or given another date since, or when a file is gone or is not as it was before it was read (its device, inode, size, modification time or change time differ, or the complete file of a partial download is there), the call SHALL fail at gate (10) and ask to call again. This look stands after the lock is taken, because Mail can change a file while the call waits for the lock; it SHALL list no directory and open no file, so that the lock is held briefly. The lock is the store's and does not hold a file back: a change of a file after this look is not noticed, and the draft then quotes the text that was read. A row is a copy of the original when its `.emlx` carries the requested id in its `Message-ID` header and no other, of whatever length; a row whose file carries anything else is no copy and SHALL be passed over. The copies SHALL be one message: they SHALL agree in sender, date, subject, `In-Reply-To`, `References` and, where a copy is complete, in their text and HTML bodies, line endings aside. Nothing else is compared: messages that differ only in, say, recipients or attachments count as copies. The call SHALL fail at gate (10), with nothing written, with a reason that says which of these holds:

- no local message has the Message-ID;
- only another account has it (naming `from_address`);
- it stands only in Junk or Trash;
- the Junk and Trash mailboxes of the account could not be confirmed;
- more than 50 of these rows, or more than 1000 rows in all, have it;
- the file of a row is missing or unreadable, so that the copies cannot be compared;
- no file holds exactly the requested Message-ID;
- `include_original` is `true` and a copy is only partly downloaded (naming `include_original: false`);
- the copies are different messages (naming in what they differ).

The tool result SHALL name the row id, the sender and the date of the message the draft replies to and say whether it is quoted. The date is the one of the index, else the one of the `Date` header, else the result says that it is unknown. The sender is received text. Its address SHALL come first and whole, in lower case, read from the `From` header before the encoded words there are decoded: as it stands when it is printable ASCII without spaces, quotation marks, backslashes, brackets, commas, semicolons and colons, else between double quotes. Of a header with several senders it is the first, and the result SHALL say of how many: the entries of the header, readable or not. A quotation mark, comma or bracket in a comment or a domain literal (`@[…]`) of the header is text and separates or joins no senders. The header SHALL be read by Unicode scalar, so that a combining scalar next to a delimiter or at the start of a folded line hides nothing. When no address can be read, or it is longer than 320 octets or holds a control character, the result SHALL say that the address cannot be read. After it SHALL stand the display name, when there is one, or the whole header, when no address can be read, when there are several senders, or when the decoded header gives another address: labelled as received text, on one line, between double quotes, with a backslash before each double quote and each backslash in it. This text SHALL be cut to 200 Unicode scalars, and the label SHALL then say so.

The draft SHALL carry `In-Reply-To` with the original's Message-ID, and `References` with the original's reference chain followed by its Message-ID (RFC 5322 section 3.6.4): the ids of the original's `References` header, or, when it has none, the id of its `In-Reply-To` header when that holds exactly one id, of whatever length. An id taken from received mail SHALL be used only when it is such a Message-ID in angle brackets and stands outside a comment in parentheses and outside a quoted string; anything else in those headers SHALL be ignored, and a `<` that begins no such id SHALL NOT change how the comments and quoted strings after it are read. After a comment that is never closed, the rest of the header SHALL be read as the text of a comment is: quotes have no meaning there, a backslash escapes the next character, and a comment that is closed is still skipped. A repeated id SHALL be kept once, at its first place, and the original's own Message-ID SHALL stand last only. A chain longer than 100 ids SHALL be cut to its first id and its last 99. No line of these headers SHALL exceed 998 octets: an id in those headers that does not fit on a continuation line of its own (longer than 995 octets without its brackets) SHALL be ignored, without changing how what follows it is read, and a `reply_to_message_id` that does not SHALL be refused as an invalid parameter.

The store rows SHALL follow what Mail was observed to write for a reply draft it builds itself (#478, live observation of 2026-12-19): the draft has a conversation of its own, not the original's; `messages.root_status` is 0; and `message_references` holds one row for each id of `References`, in that order, whose `reference` is the same hash the index uses for a Message-ID and whose `is_originator` is 1 for the first and 0 for the others. When the subject begins with the four characters `Re: ` and any text follows, a combining mark included, `messages.subject_prefix` SHALL hold `Re: ` and the `subjects` row SHALL hold the rest; any other subject SHALL be stored whole without a prefix. The `Subject` header SHALL carry the whole subject in both cases. These rows SHALL be written in the same transaction as the draft. A reference row SHALL NOT replace an existing row: a store whose key would do that SHALL make the write fail. The draft's conversation and its link to the draft, `root_status`, the subject and its prefix, and the reference rows SHALL be read back after every write of the transaction and before the read-back of the recipients, which stays the last step before `COMMIT`; a difference SHALL make the write fail. The prefix is compared exactly, and the subject under the collation of the `subjects` column, as the lookup that reuses an existing row does; the `Subject` header always carries the caller's spelling. What Requirement: Direct-write draft path says of stores whose triggers Mail's schema does not have applies to these rows too. When the write is reversed the draft's reference rows SHALL be removed, and the reversal SHALL fail, changing nothing, when one of them remains. A call without `reply_to_message_id` SHALL write the rows it wrote before #478.

When `include_original` is `true`, the HTML part SHALL hold, after the caller's body and outside it, the quote markup Mail uses: a line break, a `div` of class `AppleOriginalContents`, and in it a `blockquote type="cite"` with an attribution line and the original's text. The quoted text SHALL be the original's plain text with its line endings normalized and without the line breaks at its end, or, when it has none, the plain-text alternative of its HTML; it and the attribution SHALL be escaped scalar by scalar, so that a `<`, `>` or `&` is escaped whatever combining scalar stands next to it, and no markup, image or link element of the original enters the draft. In an HTML body the quote SHALL stand before its `</body>`, else before its `</html>`, else at its end, and so after the body and outside every element of the caller. How a browser repairs irregular HTML is not followed; the call SHALL read only the closed form below, and SHALL fail at gate (10) with a reason that names `include_original: false` for a body outside it. The form is: text; `<!doctype …>`; comments that hold neither `<!--` nor `--!>` and do not begin with `>` or `->`; the elements without an end tag `base`, `br`, `col`, `hr`, `img`, `link`, `meta` and `wbr`; `style` and `title` with their end tags; and the elements `a`, `abbr`, `address`, `article`, `aside`, `b`, `bdi`, `bdo`, `big`, `blockquote`, `caption`, `center`, `cite`, `code`, `colgroup`, `dd`, `del`, `details`, `dfn`, `div`, `dl`, `dt`, `em`, `figcaption`, `figure`, `font`, `footer`, `h1` to `h6`, `head`, `header`, `i`, `ins`, `kbd`, `li`, `main`, `mark`, `nav`, `ol`, `p`, `pre`, `q`, `s`, `samp`, `section`, `small`, `span`, `strike`, `strong`, `sub`, `summary`, `sup`, `table`, `tbody`, `td`, `tfoot`, `th`, `thead`, `time`, `tr`, `tt`, `u`, `ul` and `var`, each closed by its own end tag in order. `html` and `body` may stand once each, outside every other element, with or without their end tags, and after `</body>` or `</html>` only white space, comments and `</html>` may follow. Each attribute stands after white space, its name begins with a letter and holds letters, digits, `-`, `.`, `:` and `_`, and its value, when it has one, follows `=` directly, in quotes or without white space, quotes, `<`, `=`, `>` and backquotes. No other construct is in the form, and this list SHALL NOT be extended by similarity. A `plain` or `markdown` body is always rendered in this form. Whether the caller's own styles hide the quote is not checked. The quoted text SHALL keep its spaces and its line breaks when shown. With `format` `markdown` or `html`, the `text/plain` part SHALL end with the attribution line and then the quoted text, each line of the quoted text prefixed with `>`; with `format` `plain` the `text/plain` part SHALL stay empty. The attribution line SHALL name the sender's display name, or the address when there is none, and the time the original was sent, in the local time zone; it SHALL be written in Traditional Chinese when that is the system's first preferred language (by its script, or by its region when it names none) and in English otherwise. An original without any text, or whose text exceeds the draft body limit, SHALL make the call fail at gate (10) with a reason that names `include_original: false`.

Until #480 records a live check, the `create_draft` tool description SHALL say that a reply written directly has not been run against a real Mail store, SHALL say that the rows for a reply inside a longer thread and the look of the draft in Mail's conversation view were not observed, and SHALL name #480.

#### Scenario: A reply names the original and its chain

- **WHEN** the direct write builds a reply
- **THEN** `In-Reply-To` and `References` SHALL be those of RFC 5322 section 3.6.4

##### Example: reference chains
- **GIVEN** originals with Message-ID `<p@x>` and these headers

| Original's `References` | Original's `In-Reply-To` | `References` of the reply |
|---|---|---|
| none | none | `<p@x>` |
| `<a@x> <b@x>` | `<b@x>` | `<a@x> <b@x> <p@x>` |
| none | `<a@x>` | `<a@x> <p@x>` |
| none | `<a@x> <b@x>` | `<p@x>` |
| `<a@x> <p@x> <a@x> <b@x>` | none | `<a@x> <b@x> <p@x>` |
| `<a@x> junk <b x@x> <c@x` | none | `<a@x> <p@x>` |
| `(see <c@x>) <a@x> "<d@x>" <not-an-id>` | none | `<a@x> <p@x>` |
| `<broken (see <c@x>) "<d@x>" <a@x>` | none | `<a@x> <p@x>` |
| `(unfinished (see <c@x>) <a@x>` | none | `<a@x> <p@x>` |

- **WHEN** the reply's headers are built
- **THEN** `In-Reply-To` is `<p@x>` and `References` is the last column

##### Example: a long chain is cut and folded
- **GIVEN** an original whose `References` holds 150 ids of 60 octets each
- **WHEN** the reply's headers are built
- **THEN** `References` holds 100 ids, the first of the original's chain first and the original's own last, and no line exceeds 998 octets

##### Example: an id too long for a line is dropped alone
- **GIVEN** an original whose `References` holds an id of 995 octets, an id of 1000 octets that contains `(`, and `<ok@x> ) <next@x>`
- **WHEN** the reply's headers are built
- **THEN** `References` holds the first id, `<ok@x>`, `<next@x>` and the original's own, and no line exceeds 998 octets

#### Scenario: A reply is stored the way Mail stores its own

- **WHEN** a reply is written to the store
- **THEN** its rows SHALL be the observed ones

##### Example: rows of a reply in a one-message thread
- **GIVEN** a synthetic store with an original `<p@x>` in a conversation of its own, and a reply with subject `Re: Plan`
- **WHEN** the reply is written
- **THEN** the draft's `conversation_id` differs from the original's, `root_status` is 0, `subject_prefix` is `Re: `, its `subject` is the original's `subjects` row `Plan`, and `message_references` holds exactly one row for it, with the hash of `p@x` and `is_originator` 1

##### Example: rows of a reply inside a longer thread
- **GIVEN** a reply whose `References` is `<a@x> <b@x> <p@x>`
- **WHEN** the reply is written
- **THEN** `message_references` holds three rows in that order, with `is_originator` 1, 0 and 0

##### Example: a subject without Re is stored whole
- **GIVEN** a reply with subject `Plan B`
- **WHEN** the reply is written
- **THEN** `subject_prefix` is `NULL`, the `subjects` row is `Plan B`, and the header is `Subject: Plan B`

##### Example: a draft that is not a reply is stored as before
- **GIVEN** a direct write without `reply_to_message_id` and with subject `Re: Plan`
- **WHEN** the draft is written to a store without a `message_references` table
- **THEN** it is created, `root_status` is 1 and `subject_prefix` is `NULL`

##### Example: a reference row that a trigger changes fails the write
- **GIVEN** a store whose trigger sets `is_originator` to 0
- **WHEN** a reply is written
- **THEN** the write fails, and no row of the draft remains

##### Example: reversing a reply removes its reference rows
- **GIVEN** a synthetic store and an upload request that fails
- **WHEN** a reply is created
- **THEN** every table that reversing a direct write restores (#628 names what it leaves) and `message_references` hold the rows they held before, the original's conversation is unchanged, and the GUI path is not called

##### Example: a reference row that would replace another fails the write
- **GIVEN** a store whose `message_references` key on `reference` replaces on conflict, with a row of another message for the hash of `a@x`
- **WHEN** a reply whose `References` begins with `<a@x>` is written
- **THEN** the write fails, the other message's row is unchanged, and no row or file of the draft remains

##### Example: a reply row that a trigger changes fails the write
- **GIVEN** stores whose triggers change, in turn, the draft's `root_status`, its `subject_prefix`, its `subject`, its `conversation_id`, its `message_id`, and the row that links its conversation to it
- **WHEN** a reply is written
- **THEN** each write fails, and no row of the draft remains

##### Example: a reversal that leaves a reference row fails
- **GIVEN** a written reply in a store that ignores deletes from `message_references`
- **WHEN** the write is reversed
- **THEN** the reversal fails, and the draft's rows and file are still there

#### Scenario: The original is quoted as text

- **WHEN** `include_original` is `true`
- **THEN** the original's text SHALL stand in the quote markup, escaped

##### Example: the HTML of a plain reply
- **GIVEN** body `My answer`, an original sent by `Ann Lee <ann@x>` on 2026-12-19 14:27 local time with the text `1 < 2` and `bye` on two lines, and English as the first preferred language
- **WHEN** the reply's HTML part is built
- **THEN** after `My answer` it holds `<br id="lineBreakAtBeginningOfMessage"><div class="AppleOriginalContents" style="direction: ltr;"><br><blockquote type="cite"><div>On 2026-12-19 14:27, Ann Lee wrote:</div><br class="Apple-interchange-newline"><div style="white-space: pre-wrap;">1 &lt; 2<br>bye</div></blockquote></div><br>`, and the `text/plain` part is empty

##### Example: attribution lines
- **GIVEN** the sender and time of the previous example
- **WHEN** the attribution line is built with Traditional Chinese as the first preferred language, then in English without a known time, then in English for the sender `ann@x`
- **THEN** it is `Ann Lee 於 2026-12-19 14:27 寫道：`, then `Ann Lee wrote:`, then `On 2026-12-19 14:27, ann@x wrote:`

##### Example: an HTML original is quoted without its markup
- **GIVEN** an original with only an HTML body `<p>Hi <img src="https://x/t.gif"><b>you</b></p></blockquote>`
- **WHEN** it is quoted
- **THEN** the quoted text is `Hi you`, and the draft holds neither `t.gif` nor a second `</blockquote>`

##### Example: a Markdown reply quotes in both parts
- **GIVEN** `format: "markdown"`, body `**Yes**`, and an original with the text `a`, an empty line and `b`
- **WHEN** the message is built
- **THEN** the `text/plain` part is `Yes`, an empty line, the attribution line, `> a`, `>` and `> b`, and the HTML part holds `<strong>Yes</strong>` before the quote

##### Example: the quote goes inside the body element of an HTML reply
- **GIVEN** `format: "html"` and body `<html><body><p>Yes</p></BODY></html>`
- **WHEN** the message is built
- **THEN** the quote stands between `<p>Yes</p>` and `</BODY></html>`

##### Example: include_original false quotes nothing
- **GIVEN** a reply with `include_original: false` to an original that is only partly downloaded
- **WHEN** the reply is created
- **THEN** the draft carries `In-Reply-To` and `References`, and holds neither `blockquote` nor `AppleOriginalContents`

##### Example: the quote goes before the end tag of the body, not before its look-alikes
- **GIVEN** `format: "html"` and, in turn, the bodies `<body><p>Yes</p></body><!-- </body> -->`, `<p>Yes</p><!-- </body> -->`, `<p title="</body>">Yes</p>` and `<style></body></style><p>Yes</p>`
- **WHEN** the message is built
- **THEN** the quote stands before `</body><!--` in the first and at the end of the other three

##### Example: an HTML body outside the closed form
- **GIVEN** `format: "html"` and, in turn, the bodies `<p>Yes</p><!-- open`, `<div hidden><p>Yes</p>`, `<body><div>Yes</body>`, `<b><i>Yes</b></i>`, `<li>Yes`, `<b><li>Yes</b>`, `<!-- note --!><div hidden>Yes<!-- tail -->`, `<body>Yes</body><div>More</body>`, `<div ="><div hidden>">Yes</div>`, `<svg></svg>`, `<noscript></noscript>`, `<template></template>`, `<script></script>` and `1 < 2 </`
- **WHEN** a reply that quotes its original is built
- **THEN** each fails with a reason that names `include_original: false`

##### Example: the whitespace of a plain-text original
- **GIVEN** an original with the text of two spaces and `code`, a line end, `x`, and two line ends
- **WHEN** it is quoted
- **THEN** the quoted text is two spaces and `code`, a line end, and `x`

##### Example: the first preferred languages that are Traditional Chinese
- **GIVEN** the first preferred language `zh-Hant-TW`, `zh-TW`, `zh-HK`, `zh-MO` or `zh-Hant`, and then `zh-Hans-MO`, `zh-CN`, `zh`, `ja-JP` or `en-TW`
- **WHEN** the language of the attribution line is chosen
- **THEN** it is Traditional Chinese for the first five and English for the others

##### Example: received markup next to combining scalars
- **GIVEN** an original whose text and sender hold `<`, `>`, `&` and `"`, each followed by U+0301 and by U+FE0F, and `<` after U+0600, and one whose HTML body spells `<script>` with character references
- **WHEN** it is quoted
- **THEN** no raw `<` or `>` of the original stands in the HTML part, every other scalar of the text is kept, and a `"` after a Markdown link's address cannot end the attribute

#### Scenario: The original must be found and usable

- **WHEN** a reply's original cannot be used
- **THEN** the call SHALL fail at gate (10), write nothing, and not take the GUI path

##### Example: unusable originals
- **GIVEN** a synthetic store and, in turn: no message with the Message-ID; a message marked deleted; a partly downloaded message; a message whose file is missing; a message whose file carries another Message-ID; a message whose file carries the Message-ID and a second one; a message whose file carries another Message-ID and the requested one only in a comment; a message without any text; a message whose text is one octet over the draft body limit
- **WHEN** `create_draft` is called as a reply with `include_original` `true`
- **THEN** each call fails with a reason naming its case, the timing code is `not_attempted:reply_original`, no row or file is written, no upload is requested, and the GUI path is not called

##### Example: copies of one message
- **GIVEN** the same message in two mailboxes of the account of `from_address`, once with CRLF and once with LF line endings, a row there whose file holds another Message-ID, and another text under the same Message-ID in Junk, in a mailbox under Trash and in another account
- **WHEN** a reply to it is created
- **THEN** the draft is created, quotes the text of the two copies, and the result names the first copy's row id, `ann@example.invalid`, the display name `Ann Lee` and the date

##### Example: two messages with one Message-ID
- **GIVEN** two messages in the account of `from_address` with the same Message-ID that differ, in turn, in sender, in date, in subject, in text, in HTML, in `References` and in `In-Reply-To`, in either order of their rows; and, with `include_original: false`, two that differ in sender where one is only partly downloaded, and two complete ones that differ in text after a partial one
- **WHEN** a reply to that id is created
- **THEN** each call fails with a reason that names the difference, the timing code is `not_attempted:reply_original`, no row or file is written, no upload is requested, and the GUI path is not called

##### Example: an original that may not be used
- **GIVEN** in turn: the message only in another account, also in a mailbox whose path holds `://` and the identifier of the account of `from_address`; only in Junk; only in a mailbox under Trash; once in the account and 1000 times in others; in the Inbox, while Mail names no Junk mailbox, and while Mail does not confirm the Trash mailbox; 51 copies; a complete copy next to one that is only partly downloaded, and next to one without a file
- **WHEN** `create_draft` is called as a reply with `include_original` `true`
- **THEN** each call fails with a reason naming its case, nothing is written, no upload is requested, and the GUI path is not called

##### Example: the copies change while the reply is prepared
- **GIVEN** an original, and a different message with the same Message-ID that is added while Mail is asked for the Junk and Trash mailboxes; then, in turn, after the copies were read, a row with the id that is added, moved to another mailbox, marked deleted or given another date, a file that is replaced, and a partial download that completes
- **WHEN** a reply to it is created
- **THEN** the first call fails because the messages differ, the others because the messages with the id changed, and for each no row or file is written, no upload is requested, and the GUI path is not called

##### Example: the date of the original in the result
- **GIVEN** an original without a date in the index, once with a `Date` header and once with one that cannot be read
- **WHEN** a reply to it is created
- **THEN** the result names the date of the header, then says that the date is unknown

##### Example: the sender in the result
- **GIVEN** originals with these `From` headers, where `N` stands for 200 times `n`

| `From` | Sender in the result |
|---|---|
| `Ann Lee <Ann@x.example>` | `ann@x.example (display name, received text: "Ann Lee")` |
| `<ann@x.example>` | `ann@x.example` |
| `NN <ann@x.example>` | `ann@x.example (display name, received text, cut to its first 200 characters: "N")` |
| `"x <real@bank.example>" <evil@x.example>` | `evil@x.example (display name, received text: "x <real@bank.example>")` |
| `=?utf-8?Q?x_=3Creal=40bank.example=3E=2C?= <evil@x.example>` | `evil@x.example (From header, received text: "x <real@bank.example>, <evil@x.example>")` |
| `=?utf-8?Q?5=22?= <ann@x.example>` | `ann@x.example (From header, received text: "5\" <ann@x.example>")` |
| `A <a@x.example>, B <b@x.example>` | `a@x.example, the first of 2 senders (From header, received text: "A <a@x.example>, B <b@x.example>")` |
| `evil@x.example ("), (") <real@bank.example>` | `evil@x.example, the first of 2 senders (From header, received text: "evil@x.example (\"), (\") <real@bank.example>")` |
| `evil@["], "\"" <real@bank.example>` | `"evil@[\"]", the first of 2 senders (From header, received text: "evil@[\"], \"\\\"\" <real@bank.example>")` |
| `A <a@x.example>, B <b@x.example>, broken` | `a@x.example, the first of 3 senders (From header, received text: "A <a@x.example>, B <b@x.example>, broken")` |
| `Ann <"a ] b"@x.example>` | `"\"a ] b\"@x.example" (display name, received text: "Ann")` |
| `evil@[Z"], "\"" <real@bank.example>`, where `Z` stands for U+0308 | `"evil@[Z\"]", the first of 2 senders (From header, received text: "evil@[Z\"], \"\\\"\" <real@bank.example>")` |
| `Ann` | `a sender whose address cannot be read (From header, received text: "Ann")` |
| none | `a sender whose address cannot be read` |

- **WHEN** a reply to each is created
- **THEN** the result names the sender as in the last column, followed by the date

#### Scenario: The reply parameters are checked before any Mail work

- **WHEN** `create_draft` parses `reply_to_message_id` and `include_original`
- **THEN** unusable values SHALL be refused as invalid parameters

##### Example: reply parameters
- **GIVEN** a `create_draft` call without `transport`
- **WHEN** it carries, in turn, `reply_to_message_id: "<p@x>"` with the variable unset; `"p@x"` with the variable set; `"<a@x> <b@x>"`; `"p@x\r\nBcc: c@x"`; `"not-an-id"`; a number; `include_original: false` without `reply_to_message_id`; `include_original: "no"` with it; and a `subject` with a NUL character with it
- **THEN** the first is refused naming `transport=imap` and `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`, the second is accepted as `p@x`, and the others are refused naming the parameter

##### Example: a rich reply without the variable is refused by its reply parameter
- **GIVEN** a `create_draft` call with `format: "markdown"` and `reply_to_message_id: "<p@x>"`, and the variable unset
- **WHEN** the server runs the tool
- **THEN** the error names `reply_to_message_id`, `transport=imap` and `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`

#### Scenario: A reply that is not created names its alternatives

- **WHEN** the direct write does not create a reply
- **THEN** the error SHALL name the reply, the reason and the alternatives, except that after a write that could not be fully reversed it SHALL name no alternative and SHALL tell the caller to check the Drafts mailbox first

##### Example: a plain reply with Bcc
- **GIVEN** a plain reply with a Bcc recipient
- **WHEN** `create_draft` runs
- **THEN** the error names `reply_to_message_id`, `bcc is not written directly`, `transport: "imap"` and `reply_email`, and the GUI path is not called

#### Scenario: The tool description names what was not observed

- **WHEN** the `create_draft` tool description is inspected
- **THEN** it SHALL carry the caveat of this requirement

##### Example: the reply caveat of create_draft
- **GIVEN** the `create_draft` tool in the server's tool list
- **WHEN** its description is read
- **THEN** it contains `reply_to_message_id`, `longer thread`, `conversation view` and `#480`, and no longer says `this tool sets no In-Reply-To/References`

<!-- @trace
source: idd-478-fix13
updated: 2026-12-23
code:
  - Tests/MailSQLiteTests/EmailAddressCanonicalTests.swift
  - Sources/MailSQLite/RFC822Parser.swift
  - Sources/MailSQLite/EmailAddress.swift
  - Tests/MailSQLiteTests/RFC822LineBoundaryTests.swift
  - Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift
  - Tests/CheAppleMailMCPTests/DirectDraftReplyOutcomeTests.swift
  - CHANGELOG.md
-->

---
### Requirement: Direct-write attachments

The direct write of Requirement: Direct-write draft path SHALL write the files named in `attachments` into the draft, whatever the script of their names. A file SHALL be written only when all of the following hold; this list is closed, and the list of files is accepted or refused as a whole, and a file that fails one makes the call ineligible by condition 2 of that requirement with a reason that says why:

1. There are at most 50 paths.
2. The path is absolute and shorter than the system's limit, holds no control character and no line or paragraph separator (U+2028, U+2029), and its last component has 1 to 255 octets and holds no backslash, no colon, no bidirectional control, and not both `=?` and `?=`, which some readers would decode.
3. It names a regular file on a volume of this computer, with its data downloaded, reached without a symbolic link, with one hard link.
4. It is at most 10 MiB, and all files together are at most 15 MiB, before encoding.
5. It passes the check that every composing tool applies to attachment paths (Requirement: Attachment paths must be regular files, with its refused and allowed directories).
6. It is not in the closed part of the home directory: `Library`, and every entry whose name begins with a dot. Two places in `Library` are open: `Library/CloudStorage`, and iCloud Drive, `Library/Mobile Documents/com~apple~CloudDocs`. A directory that `MAIL_MCP_ATTACHMENT_ROOTS` names and that itself stands in the closed part is open too; one that only contains the closed part, such as the home directory, opens nothing there. These directories of `Library`, which macOS protects and this process may read, stay closed whatever is configured: `Mail`, `Containers/com.apple.mail`, `Messages`, `Safari`, `Containers/com.apple.Safari`, `Application Support/AddressBook`, `Calendars`, `Group Containers/group.com.apple.calendar`.

Condition 6 SHALL be judged by the place a path leads to, as the system names it: every link is followed, also one whose target does not exist, a file given by its number (`/.vol/<device>/<inode>`) has the name the system gives it, the letter case is that on disk, and a name that does not exist counts as it is written. It SHALL be judged for every path before the other conditions and before the other conditions of Requirement: Direct-write draft path; once more for the directory that was reached, when the file is examined, before it is opened and after its last octet, except that a link found there is refused as a link by condition 3; and once more for every path before a call goes on to the GUI path, whatever the reason and also after a reversed write. A path that fails it, that has no name in the file system (such as `/dev/fd/3`), or whose place cannot be examined, SHALL end the call in every format: nothing is written, the GUI path is not taken, and the error SHALL give the number of the path and SHALL NOT name the file, say whether it exists, or name another way to create the draft. A change found by the last look SHALL be reported with the stage the call had reached, as Requirement: Direct-write draft path states for a file that changed. When the variable that enables the direct write is unset, the call is that of the GUI path, which this requirement does not change.

The paths SHALL be checked on every call against the files as they are then. The reason SHALL name the condition that failed and, where one file failed it, the file by its name, or by its number in the list when the path itself cannot be used. Each path SHALL be followed from the root, one directory at a time and through no link, and each directory on the way, the root and the last one before the name included, SHALL be compared by identity with the directories of conditions 5 and 6; what is reported about a file SHALL come from a look inside the directory reached that way. This SHALL be done for every path before anything is reported about any of them. One finding SHALL be reported for the list, the first in this order, and within one kind the one of the first path:

- a directory of conditions 5 and 6 on the way, by its identity or because the path is written under it, or a directory that cannot be examined: by the number of the path, without its name or anything about the file;
- a path or a file name that cannot be used as it is written: by its number;
- a path outside the directories the configuration allows (`MAIL_MCP_ATTACHMENT_ROOTS`): by its number;
- a path whose last directory that exists is on a volume that is not of this computer, whether or not the file exists;
- what a file is like: a link on the way, its existence, kind, links, data and size.

The name of a file SHALL NOT keep its directories from being compared. The bytes SHALL be read after the pre-write gates and before the write begins, each file through one descriptor, opened the same way from the root, and refused when it is not on a volume of this computer; after the last octet the directories passed on the way SHALL be compared once more with the directories of conditions 5 and 6 as they are then; when the identity, size or times of a file differ from the check, or it cannot be read in full, the call SHALL end by condition 2 with nothing written and without the GUI path. A call that is cancelled before the write begins, during or after the reading of its files, an empty file included, SHALL end the same way and SHALL NOT say that a file changed, also when one did. Source files SHALL NOT be changed.

The message SHALL have the layout Mail was observed to write for a draft with attachments (#479, live observation of 2026-12-19): `multipart/alternative` with the `text/plain` part and a `multipart/related` with `type="text/html"`, which holds the `text/html` part and then one part per file in the order given. Each file SHALL be `base64` in lines of at most 76 characters, with `Content-Disposition: attachment`, a `Content-Id` of its own, and the media type macOS knows for its extension, or `application/octet-stream` when it knows none or the type is `message/*` or `multipart/*`. A name made only of ASCII letters, digits, `.`, `_` and `-` SHALL be written as `filename=` and `name=` as it is; one that also holds spaces, `(`, `)`, `,`, `+`, `@`, `&` or `=`, and neither begins nor ends with a space, in quotes; every other name as `filename*=utf-8''` with percent-encoded octets (RFC 2231) and as `name=` with RFC 2047 encoded words. A reader SHALL decode exactly the octets of the last path component: no Unicode normalization is applied.

The `text/html` part SHALL hold, after the caller's body and, in a reply, before the quote, one reference per file in the same order: `<span class="Apple-string-attachment"><object type="application/x-apple-msg-attachment" width="64" data="cid:ID"></object></span>`, where `ID` is the `Content-Id` without its brackets. They SHALL stand at the place Requirement: Direct-write reply drafts defines for a quote, so an `html` body outside its closed form has no place for them and makes the call ineligible by condition 2. The `text/plain` part SHALL NOT mention the files.

`messages.flags`, and the flags in the `.emlx` file, SHALL carry `0x400` when the draft has at least one attachment, whatever the number, and `messages.size` SHALL count the files. The write SHALL add no row to the `attachments` table and no file under Mail's `Attachments` directory. The tool result SHALL name the number of files written into the draft and their size in octets. A call without attachments SHALL write the message and the rows it wrote before #479.

Until #480 records a live check, the `create_draft` tool description SHALL say that a draft with attachments written directly has not been run against a real Mail store; SHALL name what was not observed: that Mail lists it without a restart and opens it as an editable draft, that the server keeps it as a draft with its headers, body and files unchanged and without a quote wrapper other than the quote of a reply, that the store passes an integrity check, sending it from Mail, and Mail's own copy of each file, which is not written; SHALL say that an `html` body must be in the strict form to carry attachments; and SHALL name #480.

#### Scenario: The files are written in the observed layout

- **WHEN** the direct write builds a message with attachments
- **THEN** a MIME reader SHALL find the files with their names and octets

##### Example: one ASCII file and one Chinese file
- **GIVEN** `format: "plain"`, body `See files`, the file `probe.txt` with `hello` and a line end, and the file `申請書（最終版）.pdf` with the 256 octets 0 to 255
- **WHEN** the message is built
- **THEN** it is `multipart/alternative` with an empty `text/plain` and a `multipart/related; type="text/html"`; the first file is `text/plain` with `filename=probe.txt`; the second is `application/pdf` with `filename*=utf-8''%E7%94%B3`…; both decode to their octets; and the HTML holds two references after `See files`, whose `cid:` values are the two `Content-Id` values in order

##### Example: file names
- **GIVEN** the names `a b.txt`, `a;b"c.txt`, `a%b'c*.txt`, ` lead.txt`, `報告.pdf`, an NFC and an NFD spelling of `é.txt`, and a name of 85 Chinese characters (255 octets)
- **WHEN** each is written and read back
- **THEN** the octets of the name are unchanged, only the first is written in quotes without encoding, and no header line exceeds 998 octets

##### Example: media types
- **GIVEN** files named `x.pdf`, `x.png`, `x.eml`, `x` and `x.unknownext`
- **WHEN** they are written
- **THEN** the types are `application/pdf`, `image/png`, and `application/octet-stream` for the other three

#### Scenario: The store names the attachment

- **WHEN** a draft with attachments is written
- **THEN** its rows SHALL be those of a draft without, except for the flag and the size

##### Example: flag and size
- **GIVEN** a synthetic store
- **WHEN** drafts with no file, one file and two files are written
- **THEN** `flags` has `0x400` clear, set and set; `size` is the octet count in the first line of the `.emlx`; no other bit of `flags` differs; and no file appears under an `Attachments` directory

##### Example: a failed upload request removes a draft with attachments
- **GIVEN** a synthetic store, one attachment and an upload request that fails
- **WHEN** a `plain` draft is created
- **THEN** the tables and files are as before the call, the source file is unchanged, and the GUI path runs once

#### Scenario: Files of the closed part of the home directory are not attached

- **WHEN** a path of the list leads into the closed part of the home directory
- **THEN** the call SHALL end without a draft on any path

##### Example: files of the home directory
- **GIVEN** a home directory with files in `Documents`, `Documents/.git`, `Library`, `Library/Preferences`, `Library/Messages`, `Library/CloudStorage/Dropbox/.x`, `Library/Mobile Documents/com~apple~CloudDocs/a`, `Library/Mobile Documents/iCloud~x/Documents` and `.config/x`, a file `.netrc`, links in `Documents` to `.config`, to a file in `Library/Preferences`, to `.none/f.txt` and `.config/none`, which do not exist, and to the last of these links
- **WHEN** each file, each link, `.none/f.txt`, `Library/none.txt`, `Documents/../.netrc`, and on a volume that ignores letter case `LIBRARY/Preferences/f.txt` and `.CONFIG/x/f.txt`, and `.netrc` and `Library/Messages/f.txt` by their numbers, is attached to a `plain` draft, a `plain` draft with a Bcc recipient, a `markdown` draft and an explicit IMAP draft
- **THEN** the files in `Documents`, `Documents/.git`, `Library/CloudStorage` and iCloud Drive are attached; every other call fails with the number of the path and without its name, the timing code of the direct write is `not_attempted:attachments`, nothing is written, and the GUI path is not called

##### Example: an allowed directory inside a closed one
- **GIVEN** the same home directory and `MAIL_MCP_ATTACHMENT_ROOTS` set, in turn, to `.config`, `Library/Preferences`, `Library`, `Library/Messages`, the home directory and `.none`
- **WHEN** files are checked
- **THEN** `.config/x/f.txt` and `Library/Preferences/f.txt` are accepted when the directory named is `.config`, `Library/Preferences` or `Library` and holds them; `Library/Messages/f.txt` is refused under each; and with the home directory named, `Documents/f.txt` is accepted and `.netrc` and `Library/Preferences/f.txt` are refused

##### Example: a directory that becomes a link into a closed one
- **GIVEN** a call with one file in a folder that is moved into `.config`, with a link left in its place, while the list is checked, in a `plain` and in a `markdown` call, after a `plain` call's list was accepted and before a gate stops it, and when its upload request fails
- **WHEN** the call goes on
- **THEN** each fails, says that the attachment stands in a closed folder and names no other way, the GUI path is not called, the store is as before, and only the last says that an upload may already have begun

##### Example: a directory that moves into a closed one
- **GIVEN** a `plain` call with one accepted file whose directory belongs to the closed part once the file was read
- **WHEN** the call goes on
- **THEN** it fails and says that the file changed or became unreadable, nothing is written, and the GUI path is not called

#### Scenario: A file that cannot be written directly makes the call ineligible

- **WHEN** a file fails the closed list
- **THEN** the direct write SHALL write nothing, and the reason SHALL be condition 2; a `plain` call that is not a reply then takes the GUI path, which checks the paths itself, except after condition 6

##### Example: files that are refused
- **GIVEN** in turn: a relative path; a missing file; a directory; a symbolic link; a file with two hard links; a file of 10 MiB and one octet; two files of 8 MiB; a file under a refused directory, named with other letter case; a file over the size limit, a missing file and a directory, each under a refused directory; a missing file before one under a refused directory; a relative path before one under a refused directory; a name with a colon, and one with a line separator, under a refused directory; a missing file before a path written under a refused directory that is a link; a missing file before one on a network volume; a missing directory on a network volume; a path that ends in a slash after a refused directory written with two slashes; an existing and a missing file outside the allowed directories; a path through a link into a refused directory; a file on a network volume; and 51 paths
- **WHEN** `create_draft` runs as a `markdown` draft
- **THEN** each call fails with a reason that names its case, the timing code is `not_attempted:attachments`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a file that changes before it is read
- **GIVEN** a file that passes the check and is replaced before the bytes are read
- **WHEN** a `plain` call and a `markdown` call go on
- **THEN** each fails and says that the file changed, the timing code is `not_attempted:attachments`, nothing is written, and the GUI path is not called

##### Example: a file that becomes shorter while it is read
- **GIVEN** a `plain` call with one file that is cut off after it was opened
- **WHEN** the call goes on
- **THEN** it ends with `not_attempted:attachments`, nothing is written, no upload is requested, and the GUI path is not called

##### Example: a file name that the GUI path refuses after an upload request
- **GIVEN** a `plain` call with one file named `申請書.pdf`, whose upload request fails and whose write is reversed, and the same call stopped at the version gate
- **WHEN** the GUI path refuses the name, or a script of it fails
- **THEN** the errors give that reason; the first also says that an upload Mail may already have begun is not ruled out and to check the Drafts mailbox, and the second does not

##### Example: a file that changes before the GUI path
- **GIVEN** an accepted list, a file of it that is replaced afterwards, and, in turn, a Bcc recipient, a failed pre-write gate, a write that fails and is rolled back, and an upload request that fails after the bytes were read
- **WHEN** a `plain` call goes on
- **THEN** each call fails, says how far it got and that the file changed, the GUI path is not called, and the store is as before; with the file unchanged, each takes the GUI path once

##### Example: a refused directory that takes the place of a checked one
- **GIVEN** a file that passes the check, and a refused directory that did not exist then and is the directory of the file by the time the bytes are read
- **WHEN** the file is read, with the refused directory in place before the read, and then only after the last octet
- **THEN** both reads fail and no octet is returned

##### Example: an html body without a place for the references
- **GIVEN** `format: "html"`, the body `<div>Yes` and one attachment
- **WHEN** `create_draft` runs
- **THEN** the call fails with a reason that names the attachments and the strict form of HTML, and nothing is written

##### Example: a call that is cancelled while its files are read
- **GIVEN** a `plain` call with one file, cancelled before the first octet, before the first octet of a file that was also replaced, after the last one, with an empty file, and when the message is complete
- **WHEN** the call goes on
- **THEN** each ends with `not_attempted:attachments` and says that it was cancelled, nothing is written, no upload is requested, and the GUI path is not called

#### Scenario: Attachments go with every kind of body

- **WHEN** a Markdown draft, an HTML draft or a reply has attachments
- **THEN** the references SHALL stand after the caller's body and before the quote

##### Example: a reply with an attachment
- **GIVEN** a reply with body `My answer` to an original with the text `Their question`, and one attachment
- **WHEN** it is written
- **THEN** the HTML holds `My answer`, then the reference, then the quote, and the draft carries `In-Reply-To`, the attachment flag and the file

##### Example: Markdown and HTML bodies with an attachment
- **GIVEN** `format: "markdown"` with `**Yes**`, and `format: "html"` with `<html><body><p>Yes</p></body></html>`, each with one attachment
- **WHEN** the drafts are created and their message files are read
- **THEN** the reference stands after `Yes` and before `</body>`, the `text/plain` part is `Yes`, and the file is there with the `Content-Id` the reference names

#### Scenario: The result and the description say what was done and what was not observed

- **WHEN** the tool result and the `create_draft` description are read
- **THEN** they SHALL name the files written and the open checks

##### Example: the attachment caveat of create_draft
- **GIVEN** the `create_draft` tool in the server's tool list, and a draft created with two files of 6 and 256 octets
- **WHEN** the description and the result are read
- **THEN** the description names `#479`, `#480`, `10 MiB`, `15 MiB`, the strict form of HTML and each open check, and the result names 2 attachments and 262 octets

<!-- @trace
source: idd-479-fix18
updated: 2026-12-23
code:
  - Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift
  - CHANGELOG.md
  - README.md
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift
  - Sources/CheAppleMailMCP/Server.swift
  - Tests/CheAppleMailMCPTests/DirectDraftAttachmentTests.swift
  - Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift
  - SECURITY.md
  - Sources/CheAppleMailMCP/DirectTransport/AttachmentHomeRule.swift
-->

---
### Requirement: create_draft opens Mail when it is not running

A `create_draft` call on the Mail transport needs Mail: the direct write asks Mail for the Drafts mailbox and requests the upload, and the GUI path drives Mail's compose window. When Mail is not running, the system SHALL open it, without bringing it to the front. It SHALL then wait until Mail has finished launching and Apple Events find it, for at most 20 seconds in all, and SHALL NOT start, during that wait, a check that does not return while Mail is still launching. A running Mail SHALL NOT be opened again, and one that is still launching SHALL be waited for in the same way; an empty running-application list SHALL be read again, as the Automation probe does (#499), before Mail counts as not running. One call SHALL request at most one launch: a Mail that closes again after the call opened it SHALL count as not usable.

The system SHALL open Mail only when the call reaches the first step that needs it. For the direct write that is after the eligibility conditions and pre-write gates (1) to (4) of Requirement: Direct-write draft path have passed and before gate (5); when Mail started while the call waited, whoever opened it, gates (2) and (3) SHALL be judged again, because Mail may rewrite the files they read while it starts. For the GUI path it is after every refusal of Requirement: Ineligible composing calls fail without side effects that is judged before the first script, and before that script; a named signature is looked up by asking Mail, so that refusal comes after Mail was opened. A call refused before that point SHALL NOT open Mail.

When Mail started while the call waited, whoever opened it, and the call goes on in the GUI path, the system SHALL wait, before the compose script, until Mail's list of windows has not changed for 3 seconds. It SHALL begin no further look 10 seconds after the first one began, and a look that fails or takes longer than 10 seconds SHALL end the wait and not the call: Mail brings windows of its last session back after it has started, some of them late, and an old compose window with the same subject has to be back before the script looks for one (it then refuses, as for any such window). A window that comes back later still is not covered.

When Mail does not become usable within the limit, or macOS cannot open it, the call SHALL fail in every format with an error that gives the reason. When nothing was written, the error SHALL say so and SHALL ask the caller to make sure that Mail is open and ready and to call again; for a call that is only written directly (`format` `markdown` or `html`, or a reply) it SHALL also name `transport: "imap"`, which needs no Mail for an account set up for it. A direct write that ends this way SHALL NOT take the GUI path. When the GUI path ends this way after a direct write was rolled back or reversed, the error SHALL NOT say that nothing was written: it SHALL say that the write was rolled back and that no upload was requested, or, after an upload request, give the statements of that stage in Requirement: Direct-write draft path and not ask for a retry by itself. This outcome is neither one of the closed eligibility conditions or pre-write gates of the direct write nor one of the closed ineligibility reasons of the GUI path, and it does not change them; for the error text only this paragraph applies.

When the call opened Mail, its result SHALL contain ` [Mail was not running, so it was opened]`, whichever path created the draft. An error raised after Mail became usable SHALL carry the same note when the error carries a message of its own; a script timeout is reported unchanged.

No other tool SHALL open Mail this way: a tool that needs a running Mail SHALL keep refusing, and the Automation probe and the permission reports SHALL NOT open Mail. `open_mailto`, whose purpose is to open a compose window, is outside this requirement. With `CHE_MAIL_APP_ACCESS=never` the call is refused before this step, as before. The system SHALL NOT quit Mail afterwards.

#### Scenario: Mail is not running

- **WHEN** `create_draft` reaches a step that needs Mail while Mail is not running
- **THEN** the system opens Mail in the background, waits for it, and continues with the call

##### Example: a running Mail is not opened again

- **GIVEN** Mail is running
- **WHEN** `create_draft` reaches the step
- **THEN** no launch is requested and the result does not mention opening Mail

##### Example: the direct write opens a closed Mail and says so

- **GIVEN** the direct write is enabled, the call is eligible, and Mail is not running
- **WHEN** the draft is created
- **THEN** the result contains ` [Mail was not running, so it was opened]`

##### Example: the GUI path opens a closed Mail before its first script

- **GIVEN** the direct write is not enabled and Mail is not running
- **WHEN** `create_draft` is called with inputs the GUI path accepts
- **THEN** Mail is opened before the first script runs

##### Example: a Mail that does not start ends the call

- **GIVEN** the direct write is enabled and Mail does not finish starting within 20 seconds
- **WHEN** `create_draft` is called with `format` `plain` or `markdown`
- **THEN** the call fails, says that nothing was written, and does not take the GUI path; the store is unchanged

##### Example: a refused call does not open Mail

- **GIVEN** the direct write is enabled and Mail is not running
- **WHEN** `create_draft` is called with an empty `subject`
- **THEN** the direct write is found ineligible and Mail is not opened by it

##### Example: the tool result and a later error both say that Mail was opened

- **GIVEN** the direct write is not enabled and Mail is not running
- **WHEN** `create_draft` opens Mail, and the script that follows returns or fails with a message
- **THEN** the result, or the error, contains ` [Mail was not running, so it was opened]`

##### Example: a Mail stuck in its launch does not outlast the limit

- **GIVEN** Mail appears in the running-application list and never finishes launching
- **WHEN** `create_draft` waits for it
- **THEN** the call fails after 20 seconds, and the Apple Event permission was never asked during the wait

##### Example: a write reversed before Mail closed is not reported as nothing written

- **GIVEN** the direct write was reversed after its upload request failed, and Mail is no longer running and does not start
- **WHEN** the call goes on to the GUI path
- **THEN** the error does not say that nothing was written and tells the caller to check the Drafts mailbox

##### Example: an old window that comes back late is waited for

- **GIVEN** the call opened Mail, and Mail brings an old window back two seconds later
- **WHEN** the GUI path prepares to open its compose window
- **THEN** the compose script starts three seconds after that window came back

<!-- @trace
source: idd-887-create-draft-opens-mail
updated: 2026-12-25
code:
  - mcpb/manifest.json
  - CHANGELOG.md
  - Sources/CheAppleMailMCP/Server.swift
  - Tests/CheAppleMailMCPTests/DirectDraftPathOutcomeTests.swift
  - Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift
  - Sources/CheAppleMailMCP/MailLauncher.swift
  - Tests/CheAppleMailMCPTests/MailLauncherTests.swift
  - Sources/CheAppleMailMCP/AppleScript/MailController.swift
-->