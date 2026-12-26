## MODIFIED Requirements

### Requirement: List attachments via SQLite

The system SHALL list email attachments by querying the `attachments` table in the Envelope Index, joined with `messages`. The system SHALL NOT use AppleScript for listing attachments.

#### Scenario: List attachments for an email

- **WHEN** `list_attachments` is called with a message `id`
- **THEN** the system queries the `attachments` table for rows where `message` equals the ROWID, returning attachment `name` and `attachment_id`

#### Scenario: Attachment savability is reported when the `.emlx` is parseable

- **WHEN** `list_attachments` cross-validates the SQLite rows against a parseable `.emlx` envelope
- **THEN** each returned attachment entry SHALL additionally carry a `savable` boolean — `true` when the attachment binary is retrievable from the local Mail store (the part's inline body carries content — i.e. has a non-whitespace byte — or a matching file exists in Apple Mail's external `Attachments/<rowId>/` cache, by its name, by the part id of its row, or under the conditions of Requirement: Damaged attachment names in the local cache in `emlx-parser`), `false` when it is in neither place (a `.partial.emlx` whose binary was never fetched)
- **WHEN** the `.emlx` cannot be parsed and the system falls back to unvalidated SQLite metadata
- **THEN** the `savable` field SHALL be omitted; an absent `savable` means "unknown" and callers SHALL NOT treat it as `false`
