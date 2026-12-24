# archive-mail-dedup Specification

## Purpose

Defines how `/archive-mail` Steps 3 and 4 decide which mail is new: where the Message-ID of a search row comes from, how the result sets are merged, what happens to a row without a usable Message-ID, and what counts as archived under each `dedup_strategy`. Message-ID is the archive's identity key, so every mail the run leaves out for lack of one, or because another mail carries the same one, is reported.

## Requirements

### Requirement: Step 3 asks search_emails for the Message-ID

Every `search_emails` call of `/archive-mail` Step 3 SHALL pass `include_message_id: true`, so that each row carries the three-state `message_id` of capability `sqlite-query-engine`: a non-empty string is the Message-ID, `""` means the mail has none, and a missing key means unknown. The SOP SHALL NOT invent a Message-ID and SHALL NOT call `get_email_headers` per row to obtain one. When no row of a non-empty corpus carries a string `message_id` (a binary older than 5.0.0 ignores the parameter; the AppleScript fallback never fills the field), the run SHALL archive nothing, SHALL NOT stop with an error, and its report SHALL name both causes.

#### Scenario: A binary that ignores the parameter

- **WHEN** Step 3 returned two rows and neither has a `message_id` key
- **THEN** `new_emails` is empty, both rows are held out, and the first report line says that none of the 2 rows has a `message_id`

---
### Requirement: One row per Message-ID, and a different mail under the same id is named

`merge_rows` SHALL merge the Step 3 result sets, keeping the first row of each Message-ID. Rows with the same account and `id` SHALL be one row. A dropped row whose bare sender address, received instant and bare subject equal the kept row's SHALL be merged without a report line. A dropped row that differs in any of them SHALL be counted, once per distinct mail, and Step 7 SHALL show the total and at most 20 of them (`id`, subject, and the `id` of the kept row). A row without a usable Message-ID SHALL NOT be merged with a row of another `id`.

#### Scenario: A mailer with a constant Message-ID

- **WHEN** two rows share a Message-ID, sender and second, with subjects `Invoice A` and `Invoice B`
- **THEN** the first is kept and the second is listed in the report

---
### Requirement: A row without a usable Message-ID is held out, not archived

A Message-ID is usable when it is a string that is not blank. `step4` SHALL decide every row without raising, for each `dedup_strategy`. A row that refinement keeps and that passes the strategy's date boundary SHALL be in exactly one of three lists: `held_out` when it has no usable Message-ID (a row that is not an object included), `already` when its Message-ID counts as archived, and `new_emails` otherwise. Only `new_emails` SHALL be archived. The Step 4.5 preview and the Step 7 report SHALL show the number of held-out rows, at most 20 of them with `id`, bounded subject and whether the mail has no Message-ID or it could not be read, in a block marked as data, and, when a held-out row has a readable date, the latest date-only `last_archived` that still finds the earliest of them.

#### Scenario: The key is missing or null

- **WHEN** a row has no `message_id` key, or its value is null, under `index`, `last_archived` or `both`
- **THEN** no exception is raised, the row is held out, and the report lists it as a Message-ID that could not be read

#### Scenario: The mail has no Message-ID

- **WHEN** a row's `message_id` is `""`
- **THEN** the row is held out and the report lists it as a mail without a Message-ID

---
### Requirement: Under last_archived the top-level files say what is archived

Under `index` and `both` the archived Message-IDs SHALL be the index keys and the sibling-archive ids of Step 2.1, and `output_dir` SHALL NOT be scanned for them. Under `last_archived` they SHALL be the Message-IDs of the `usable` entries of one `scan_report(output_dir)`; files listed as `unparseable` or `synthetic_placeholder`, and files outside the top level, SHALL add nothing. The report SHALL state how many mails after the boundary were left out for this reason (0 included), how many top-level files were scanned and how long that took, and SHALL list at most 20 of those mails. When the scan fails, the run SHALL go on with no archived ids and the report SHALL name the exception's type, never its message.

#### Scenario: A mail with an unreadable date is written once

- **WHEN** a run under `last_archived` archived a mail whose date cannot be read, and the next run finds the mail again
- **THEN** the mail is not in `new_emails` on that next run, and the report lists it as already in the top level
