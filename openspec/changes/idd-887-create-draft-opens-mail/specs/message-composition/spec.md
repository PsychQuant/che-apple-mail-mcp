## ADDED Requirements

### Requirement: create_draft opens Mail when it is not running

A `create_draft` call on the Mail transport needs Mail: the direct write asks Mail for the Drafts mailbox and requests the upload, and the GUI path drives Mail's compose window. When Mail is not running, the system SHALL open it, without bringing it to the front, and SHALL wait until Mail is in the running-application list and Apple Events find it, for at most 20 seconds from the launch request. A Mail that is running SHALL NOT be opened again; an empty running-application list SHALL be read again, as the Automation probe does (#499), before Mail counts as not running. The launch SHALL be requested once per call.

The system SHALL open Mail only when the call reaches the first step that needs it. For the direct write that is after the eligibility conditions and pre-write gates (1) to (4) of Requirement: Direct-write draft path have passed and before gate (5); for the GUI path it is after every refusal of Requirement: Ineligible composing calls fail without side effects and before the first script. A call refused before that point SHALL NOT open Mail.

When Mail does not become ready within the limit, or macOS cannot open it, the call SHALL fail in every format with an error that says so, that nothing was written, and to open Mail and call again. A direct write that ends this way SHALL NOT take the GUI path. This step is not one of the closed eligibility conditions or pre-write gates of the direct write, and does not change them.

When the call opened Mail, its result SHALL contain ` [Mail was not running, so it was opened]`, whichever path created the draft. An error raised after Mail was opened SHALL carry the same note when the error carries a message of its own; a script timeout is reported unchanged.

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

- **GIVEN** the direct write is enabled and Mail does not become ready within 20 seconds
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
