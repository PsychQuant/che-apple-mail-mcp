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

The plain-text alternative that explicit IMAP `create_draft` derives from an HTML body SHALL NOT contain the text of an HTML comment, of a `script`, `style` or `title` element, of a `head` element or of a `template` element, and SHALL keep the visible text that follows them. A comment SHALL end at the first `-->` whose two hyphens may be the hyphens of the comment's own opening, so that `<!-->` and `<!--->` are empty comments, whatever other characters the comment holds; a comment without an end SHALL hide the rest of the input. The content of a `script`, `style` or `title` element SHALL NOT be read as markup and SHALL end at the first end tag of that element, whatever `<`, `>`, comment openings and quote characters it holds; the name in that end tag SHALL be followed by an HTML space character, `/` or `>`. The legacy form in which an end tag inside a comment-wrapped `script` does not end the element is not recognised: the content ends at the first end tag. The self-closing form is not recognised: a `script`, `style`, `title` or `template` start tag written with `/>` starts the element as any other start tag does, also inside `svg` and `math`, so the scanner hides rather than shows where it cannot tell. A tag's name SHALL end at an HTML space character, `/` or `>`. The hiding of a `head` element that was not closed SHALL end at the first start tag that cannot stand in `head`, that is any start tag other than `head`, `html`, `title`, `meta`, `link`, `style`, `script`, `base`, `noscript` and `template`: HTML lets an author leave out `</head>` and `<body>`. A quote character SHALL open an attribute value only directly after `=`, HTML space characters allowed between them. Any other character there starts an unquoted value, which runs to the next HTML space character or `>`: a quote character and a further `=` inside it are part of the value. A declaration (`<!…>` other than a comment, and `<?…>`) is not a start tag: it shows nothing and does not end the hiding of a `head` element. The content of a `textarea` element SHALL NOT be read as markup: it ends at the `<` of that element's first end tag, or at the end of the input when there is none (an end tag that never reaches a `>` outside a quoted value is not one; a `>` inside a quote left open at the end of the input does not count), and is shown as written, unless it stands in a hidden element. A `template` element SHALL hide its content also inside a `head` element or another `template`, and an end tag SHALL end only the innermost hidden element of that name. The scan SHALL take time linear in the length of the body: an end tag that does not end is not searched for again from each later position. Element names SHALL be matched without regard to ASCII letter case. A `>` inside a quoted attribute value SHALL NOT end a tag, an end tag included. An HTML body that is not empty and has no visible text SHALL be refused before any credential is read and before any connection is opened; the checks of the sender and of the attachments come first.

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
| `<style>p > a { content: "'" } a<b {}</style>ok` | `ok` |
| `<script>s = "<a"; t = 1</script>ok` | `ok` |
| `<script>a</scripts>b</SCRIPT >ok` | `ok` |
| `<head><title>t</title><script>x = "</head>"</script></head>body` | `body` |
| `a<!-- b` | `a` |
| `<!-->x` | `x` |
| `<p title="a > b">c</p>` | `c` |
| `1 < 2 and 3 > 2` | `1 < 2 and 3 > 2` |
| `<!DOCTYPE html><p>x</p>` | `x` |
| `<!--->x` | `x` |
| `<head><title>Using <script> tags</title></head><body>Visible</body>` | `Visible` |
| `<head><title>Notes <!-- draft</title></head>visible` | `visible` |
| `<head><title>x </head>hidden</title></head>shown` | `shown` |
| `<title>t</title>shown` | `shown` |
| `<style>p{}</style data-note="a > b">shown` | `shown` |
| `<head><template></head>hidden</template></head>shown` | `shown` |
| `a<svg><style data-note=x/>p{}</style></svg>shown` | `ashown` |
| `a<svg><style/>p{}</svg>hidden` | `a` |
| `a<svg><template/></svg>hidden` | `a` |
| `<template>a</template` then U+000B then `>b</template>shown` | `shown` |
| `<head><title>t</title><body>shown</body>` | `shown` |
| `<script><!--<script></script>rest` | `rest` |

- **WHEN** the plain-text alternative is derived from the HTML body in the row
- **THEN** it is the text in the second column

##### Example: Omitted tags, unquoted values and textarea

| HTML body | plain alternative |
| --------- | ----------------- |
| `<html><head><title>Notes</title><p>Visible</p></html>` | `Visible` |
| `<head><meta charset=utf-8><link rel=x><style>p{}</style><div>Shown</div>` | `Shown` |
| `<p data-note=O'Reilly>Visible</p>` | `Visible` |
| `<a href=x title=it's>Link</a> after` | `Link after` |
| `<p title='a>b'>kept</p>` | `kept` |
| `<template><textarea></template></textarea>secret</template>shown` | `shown` |
| `<textarea>a </b> c</textarea> end` | `a </b> c end` |
| `<textarea>a </b> c` | `a </b> c` |
| `<textarea>A</textarea data-note="</b>"> end` | `A end` |
| `<p data-note=a='b>Visible</p>` | `Visible` |
| `<p data-note=x='>Visible</p>` | `Visible` |
| `<p a = 'x>y' b=c>kept</p>` | `kept` |
| `<head><!DOCTYPE html><meta charset=utf-8>head-only</head>Shown` | `Shown` |
| `<head><?xml version=1?>hidden</head>Shown` | `Shown` |
| `<textarea>A </textarea unfinished` | `A </textarea unfinished` |
| `<textarea>A </textarea data-note=">` | `A </textarea data-note=">` |
| `<head><linK>Shown</linK>` (KELVIN SIGN, not the letter k) | `Shown` |

#### Scenario: The HTML body has no visible text

- **WHEN** the HTML body holds only hidden content
- **THEN** the draft is refused and no connection is opened

##### Example: Bodies without visible text

| HTML body |
| --- |
| `<template>preview</template>` |
| `<!-- only a comment -->` |
| `<head><title>t</title></head>` |

- **WHEN** `create_draft` runs with `transport: "imap"`, `format: "html"` and the body in the row
- **THEN** the call is refused, no credential is read and no connection is opened

<!-- @trace
source: idd-777-fix5
updated: 2026-12-18
code:
  - .spectra.yaml
-->