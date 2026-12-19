## MODIFIED Requirements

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
