## ADDED Requirements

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
