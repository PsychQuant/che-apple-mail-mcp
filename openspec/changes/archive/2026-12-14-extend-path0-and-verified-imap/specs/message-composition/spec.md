## MODIFIED Requirements

### Requirement: Composing tools accept a format parameter

The Mail-backed operations of `compose_email`, `create_draft`, `reply_email` and `forward_email` SHALL accept an optional `format`. Mail accepts only `plain` and treats omission or null as plain. It SHALL reject HTML and Markdown by name without assigning body content via AppleScript. The format scenarios below refer to Mail-backed operations.

Only `create_draft` with explicit `transport: "imap"` SHALL also accept HTML and inline Markdown. It SHALL build MIME according to the imap-mime-drafts capability, without invoking the Mail composer, GUI fallback, local store writer or Mail signature selection. It SHALL default to plain text on omission and reject null or unsupported formats.

The requirements for Mail windows, AX recipient fields, clipboard use, Mail receipts, and the experimental local direct-write path apply only to Mail-backed operations. An explicit IMAP draft SHALL take precedence over `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT`. The direct transport rules for MIME recipients, attachment checks and the APPEND receipt apply to that request.

#### Scenario: Format parameter omitted defaults to plain

- **WHEN** a caller invokes `compose_email` with body `"Hi\n\n*Regards*"` and no `format` argument
- **THEN** the body SHALL be delivered verbatim, with `*Regards*` appearing literally

#### Scenario: Markdown is rejected with a named reason

- **WHEN** a caller invokes any composing tool with `format: "markdown"`
- **THEN** the tool SHALL fail with an error naming `markdown` as removed and directing the caller to `"plain"`
- **AND** no draft SHALL be created and no mail SHALL be sent

#### Scenario: HTML is rejected with a named reason

- **WHEN** a caller invokes any composing tool with `format: "html"`
- **THEN** the tool SHALL fail with an error naming `html` as removed and directing the caller to `"plain"`
- **AND** no draft SHALL be created and no mail SHALL be sent

#### Scenario: Invalid format value is rejected

- **WHEN** a caller invokes any composing tool with `format: "rtf"`
- **THEN** the tool SHALL fail with a validation error naming the permitted value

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

### Requirement: Signature preservation is out of scope

Mail-backed composing tools SHALL reject HTML and Markdown before invoking the editor. Existing Mail signature selection rules apply to native plain-text operations. An explicit IMAP draft SHALL accept only an omitted signature or mode `none` and SHALL NOT select, copy or add a Mail signature.

#### Scenario: Markdown-mode compose does not claim signature preservation

- **WHEN** a caller invokes `compose_email` with `format: "markdown"`
- **THEN** the tool refuses the format before signature selection or delivery
- **AND** an explicit IMAP draft with Markdown and a requested Mail signature also fails before connecting

### Requirement: Composing tools input schema exposes format parameter

Each composing tool SHALL expose optional `format` and SHALL NOT expose `require_wrapper_free`. Mail-only tools SHALL advertise exactly `["plain"]`. The `create_draft` schema SHALL advertise `["plain", "html", "markdown"]` and identify explicit IMAP as the only transport supporting the additional formats.

#### Scenario: Schema advertises the single permitted format

- **WHEN** a Mail-only composing tool's schema is inspected
- **THEN** `format` SHALL be present with enum `["plain"]`
- **AND** `require_wrapper_free` SHALL be absent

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

#### Scenario: The direct-write source is unavailable to the other composing tools

- **WHEN** `compose_email`, `reply_email`, or `forward_email` is invoked with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` set
- **THEN** the tool SHALL obtain its body from Mail's own editor exactly as it does with the variable unset
