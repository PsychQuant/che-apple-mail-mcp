# imap-mime-drafts Specification

## Purpose

Prepare an editable message in the configured server's drafts mailbox without a compose window and leave submission as a separate decision.

## Requirements

### Requirement: Compose MIME drafts without Mail

Explicit IMAP `create_draft` SHALL validate a configured sender, To, Cc and Bcc recipients, display names, subject and body. It SHALL support plain text and HTML, encode names and non-ASCII data correctly, reject injected headers, reject unknown arguments and refuse unsupported signature choices. An explicit reply Message-ID SHALL create threading headers without inferring recipients. The generated MIME SHALL carry no Mail draft marker.

#### Scenario: A named recipient and reply reference

- **WHEN** a verified sender creates a draft with a named recipient, a Cc recipient and a valid reply Message-ID
- **THEN** the decoded recipients and content match the request, the threading headers include the parent, and no SMTP or GUI operation occurs

##### Example: Named Cc round trip

- **GIVEN** Cc is `李同學 <cc@x.example>` and the parent ID is `<parent@x.example>`
- **WHEN** the draft is appended to the synthetic Drafts mailbox
- **THEN** the decoded Cc matches the input and both In-Reply-To and References contain `<parent@x.example>`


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
### Requirement: Validate attachments before direct append

The new draft route SHALL apply existing outbound file restrictions before accessing attachment bytes and SHALL enforce regular files, bounded sizes and safe MIME filenames. Invalid data SHALL stop before connecting. The server SHALL issue at most one APPEND, retain the existing outcome semantics and return the generated Message-ID. It SHALL leave `append_draft` and the separate `send_draft` protections intact.

#### Scenario: A draft has an attachment

- **WHEN** an allowed file is attached to a direct draft
- **THEN** its MIME part round-trips the filename and bytes
- **AND** a denied file causes no connection or draft while an uncertain append causes no second write

##### Example: Binary and empty files

- **GIVEN** `data.bin` contains the byte range 0 through 255 and `empty.txt` contains zero bytes
- **WHEN** a draft with an HTML alternative includes both attachments
- **THEN** the decoded parts retain both filenames and preserve the 256 bytes and the empty file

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
### Requirement: The plain-text alternative leaves out comments and hidden elements

The plain-text alternative that explicit IMAP `create_draft` derives from an HTML body SHALL NOT contain the text of an HTML comment, of a `script` or `style` element, of a `head` element or of a `template` element, and SHALL keep the visible text that follows them. A comment SHALL end at the first `-->` after its opening, whatever characters it holds, and a comment without an end SHALL hide the rest of the input. The content of a `script` or `style` element SHALL end at that element's end tag, whatever `<`, `>` and quote characters it holds. A `template` element inside another SHALL end only its own nesting level. Element names SHALL be matched without regard to ASCII letter case. A `>` inside a quoted attribute value SHALL NOT end the tag.

#### Scenario: A comment holds a greater-than sign or an apostrophe

- **WHEN** the HTML body has a comment that holds `>` or a single apostrophe, followed by visible text
- **THEN** the alternative holds the visible text and nothing of the comment

##### Example: HTML to plain alternative

| HTML body | Plain-text alternative |
| --- | --- |
| `<p>a</p><!-- x > y -->b` | `a` then a line break then `b` |
| `<!-- don't -->visible` | `visible` |
| `<template><p>secret</p></template>shown` | `shown` |
| `<template><template>a</template>b</template>c` | `c` |
| `<TEMPLATE>x</Template>y` | `y` |
| `<templates>x</templates>` | `x` |
| `<script>if (a < b) { x("</p>") }</script>ok` | `ok` |
| `<style>p > a { content: "'" }</style>ok` | `ok` |
| `<script>s = "<a"; t = 1</script>ok` | `ok` |
| `<script>a</scripts>b</SCRIPT >ok` | `ok` |
| `<head><title>t</title><script>x = "</head>"</script></head>body` | `body` |
| `a<!-- b` | `a` |
| `<!-->x` | `x` |
| `<p title="a > b">c</p>` | `c` |
| `1 < 2 and 3 > 2` | `1 < 2 and 3 > 2` |
| `<!DOCTYPE html><p>x</p>` | `x` |

- **WHEN** the plain-text alternative is derived from the HTML body in the row
- **THEN** it is the text in the second column
