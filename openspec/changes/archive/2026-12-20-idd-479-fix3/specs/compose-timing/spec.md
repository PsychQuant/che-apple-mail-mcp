## MODIFIED Requirements

### Requirement: Direct-write path marks

When `create_draft` attempts the direct-write path with timing enabled, the system SHALL record a swift mark with `path` `direct` when the attempt starts (`enter`) and when each of these steps completes successfully, in this order: `eligibility` (eligibility passed), `version_gate` (Mail/macOS version accepted), `drafts_resolved` (the account identified and its Drafts mailbox matched to a path in the index), `writer_opened` (store opened for writing and the schema accepted), `inserted` (write committed), `trigger_spawn` (the upload request is about to be handed to the osascript transport), `trigger_sent` (upload request succeeded), `uploaded` (upload confirmed), `read_ensured` (the draft observed as read locally — a read status that cannot be read is not a confirmation). It SHALL always record a final `returned` mark when the attempt ends. A step that does not complete SHALL produce no row. `window_delay` and `step_delay` SHALL be empty, and `from_address_set` SHALL be `true` when `from_address` is non-empty and `false` otherwise.

With timing enabled, the upload-request script SHALL itself log these marks, which the system SHALL record with `source` `script` and `path` `direct` in the same segment, in this order: `trigger_script_start` (the script began running inside Mail), `trigger_listed` (Mail listed the new draft), `trigger_unread` (the draft's read status was set to unread), `trigger_read` (the draft's read status was set back to read). A script mark whose step does not complete SHALL produce no row. The system SHALL move these marks out of the process-wide capture buffer into the direct segment as soon as the upload request returns or fails, before recording `trigger_sent` or reversing the write, and SHALL leave marks with other labels in that buffer. Script marks reach the buffer only when the transport reads the script's stderr: when the request times out or its output pipes do not close, no script mark is captured and none of them produces a row. Within one server process, a mark logged by one call MAY be taken by another call that runs osascript at the same time; the shared buffer is not partitioned by caller. The only line the marks add between the two read-status changes SHALL be the `trigger_unread` mark; no `delay` and no control flow SHALL be added there. With timing disabled, the upload-request script SHALL be byte-for-byte identical to the script generated without timing support.

The `outcome` of every direct-write row SHALL be one of the following values. It says how the direct attempt itself ended; a `plain` call that then does not take the GUI path because an attachment changed (#479) keeps the value. This list is closed:

- `created` — the draft was written and Mail has it: the upload was confirmed, or the upload request failed but reversing the write showed that Mail had already uploaded the draft.
- `created:upload_pending` — the draft was written and is in Mail's Drafts, but its upload was not confirmed: the request succeeded and the wait ran out, or the request failed and the write could not be reversed.
- `fell_back:trigger` — the upload request failed and the write was reversed.
- `write_not_reversed` — the write failed before any upload request, and undoing it failed or could not be confirmed, so something of it may be left behind.
- `not_attempted:<code>` — the attempt ended without the draft reaching Mail and with nothing it wrote left behind (for `insert`, the write was begun and rolled back; for `writer_open`, the store could not be opened for writing or refused to begin the write), where `<code>` is one of `format`, `attachments`, `bcc`, `noRecipient`, `displayNameControlCharacter`, `unsupportedAddress`, `emptySubject`, `missingFromAddress`, `fromNotBare`, `signature`, `version`, `account`, `account_signature`, `index`, `drafts_unidentified`, `drafts_unmatched`, `writer_open`, `schema_drift`, `mailbox`, `sender`, `reply_original`, `insert`.

When `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT` is not `1`, the system SHALL record no `direct` rows.

The codes `bcc` and `displayNameControlCharacter` replaced `ccOrBcc` and `displayName` when the direct write began writing Cc recipients and display names (#476); a CSV recorded before that change can hold the old codes.

#### Scenario: An ineligible call records two direct rows

- **WHEN** `create_draft` is invoked with direct write enabled, timing enabled, `format` plain, no attachments, and a non-empty `bcc`
- **THEN** the call's `direct` rows SHALL be exactly `enter` and `returned`, in that order, each with `outcome` `not_attempted:bcc`

##### Example: a bcc call records enter and returned with the bcc code
- **GIVEN** direct write and timing enabled
- **WHEN** `create_draft` is invoked with `to: ["a@example.org"]` and `bcc: ["c@example.org"]`
- **THEN** the direct segment's marks are `enter` and `returned`, and its outcome is `not_attempted:bcc`

##### Example: a reply whose original is not found records the reply_original code
- **GIVEN** direct write and timing enabled, and no local message with the requested Message-ID
- **WHEN** `create_draft` is invoked with `reply_to_message_id`
- **THEN** the direct segment's marks are `enter`, `eligibility`, `version_gate`, `drafts_resolved`, `writer_opened` and `returned`, and its outcome is `not_attempted:reply_original`

#### Scenario: A confirmed direct write records the trigger's sub-steps

- **WHEN** `create_draft` takes the direct-write path with timing enabled, the upload request succeeds and the upload is confirmed
- **THEN** the call's `direct` rows SHALL include, in time order, `inserted`, `trigger_spawn`, `trigger_script_start`, `trigger_listed`, `trigger_unread`, `trigger_read`, `trigger_sent` and `uploaded`
- **AND** the rows `trigger_script_start`, `trigger_listed`, `trigger_unread` and `trigger_read` SHALL have `source` `script`

#### Scenario: A draft Mail never lists records no later script marks

- **WHEN** the upload-request script ends with an error because Mail did not list the new draft
- **THEN** the call's `direct` rows SHALL include `trigger_spawn` and `trigger_script_start`
- **AND** SHALL include none of `trigger_listed`, `trigger_unread`, `trigger_read` or `trigger_sent`
- **AND** no mark labelled `trigger_` SHALL remain in the capture buffer after the attempt

#### Scenario: Timing disabled leaves the upload-request script unchanged

- **WHEN** the upload-request script is generated with timing disabled
- **THEN** it SHALL be byte-for-byte identical to the script generated without timing support
- **AND** it SHALL contain no `CHE_MAIL_TIMING|` mark

##### Example: a failed write that was not undone has its own outcome
- **GIVEN** a direct write that fails after placing its `.emlx` file, in a directory that then cannot be changed
- **WHEN** the attempt ends
- **THEN** every `direct` row of the call has the outcome `write_not_reversed`

No executable check: the sentence on a changed attachment states that the recorded value stays what the examples above check; nothing new is recorded.
