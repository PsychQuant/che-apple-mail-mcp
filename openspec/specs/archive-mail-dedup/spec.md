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

`merge_rows` SHALL merge the Step 3 result sets, keeping the first row of each Message-ID. Rows with the same account and `id` SHALL be one row. A dropped row whose bare sender address, received instant and bare subject equal the kept row's SHALL be merged without a report line. A dropped row that differs in any of them SHALL be counted, once per distinct mail, and Step 7 SHALL show the total and at most 20 of them (`id`, subject, and the `id` of the kept row). When the kept row is not archived by this run either, its line SHALL say so and why (the Message-ID is archived already, or refinement dropped its thread). A row that does not pass the strategy's date boundary SHALL NOT take the place of a row that does, and SHALL NOT be listed. A row without a usable Message-ID SHALL NOT be merged with a row of another `id`.

#### Scenario: A mailer with a constant Message-ID

- **WHEN** two rows share a Message-ID, sender and second, with subjects `Invoice A` and `Invoice B`
- **THEN** the first is kept and the second is listed in the report

#### Scenario: The kept row is not archived either

- **WHEN** an earlier run under `index` archived `Invoice A`, and this run finds `Invoice B` and then `Invoice A` with the same Message-ID
- **THEN** the line for `Invoice A` says that the kept `Invoice B` is not archived by this run either, because the Message-ID is archived already

#### Scenario: An older mail with the same id is found first

- **WHEN** a row before the `last_archived` boundary and a different mail after it share a Message-ID that no archived file has
- **THEN** the mail after the boundary is in `new_emails`

---
### Requirement: A different mail under an archived Message-ID is reported

Under `index` and `both`, a row left out because its Message-ID is archived SHALL be compared with the index entry of that Message-ID, by bare subject and by date. A row whose subject differs SHALL be listed in the Step 4.5 preview and the Step 7 report, at most 20 with the total, with the archived file's name. A row whose subject does not differ but whose date is more than two days away SHALL be counted in one line. Such a row, or one whose entry has nothing to compare, SHALL be listed when the same run also found a different mail under that Message-ID. None of these rows SHALL be archived.

#### Scenario: The archived mail is no longer in the results

- **WHEN** the index entry of a Message-ID has the subject `Invoice A`, and the run finds only `Invoice B` with that Message-ID
- **THEN** `Invoice B` is not archived, and the report lists it with the file name of the archived mail

#### Scenario: The archived mail itself

- **WHEN** the row's bare subject equals the entry's and its received time is within two days of the entry's date
- **THEN** the report has no line for it

---
### Requirement: A row without a usable Message-ID is held out, not archived

A Message-ID is usable when it is a string that is not blank. `step4` SHALL decide every row without raising, for each `dedup_strategy`. A row that refinement keeps and that passes the strategy's date boundary SHALL be in exactly one of three lists: `held_out` when it has no usable Message-ID (a row that is not an object included), `already` when its Message-ID counts as archived, and `new_emails` otherwise. Only `new_emails` SHALL be archived. The Step 4.5 preview and the Step 7 report SHALL show the number of held-out rows, at most 20 of them with `id`, bounded subject and whether the mail has no Message-ID or it could not be read, in a block marked as data, and, when a held-out row has a readable date, the latest date-only `last_archived` that still finds the earliest of them (`last_safe_day`). The reference value for `last_archived` that Step 8.5 shows SHALL NOT be later than that day.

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

---
### Requirement: Steps 3d, 4.0 and 4.1 run as one program on files

The SOP SHALL give one command that runs the shipped recipes on one JSON input file and prints one JSON result. The program SHALL read the index itself through `load_email_index`, the sibling-archive ids from the file that Step 2.1 writes, and the boundary from the text of `last_archived`. An input key that the strategy needs and that is missing, an unreadable ids file, an unreadable boundary or an `output_dir` that is not the absolute path of an existing directory SHALL end the program with a non-zero status and no result; an index error SHALL be the result's `error`. The result SHALL have the new rows whole, the report lines, `last_safe_day`, and separate counts for merged, new, already archived, held-out, before-boundary and refinement-dropped mail. A registered archive SHALL run the same program per target, with the registry's index file and all ids of the tree's history, and its report SHALL show the same lines. In a run over the whole tree (#884) the boundary SHALL be null, after it was checked and before the search, a skipped target SHALL be given the path of an index that does not exist, and the new mail of all targets SHALL go through the program once more together, so that two different mails with one Message-ID that different targets found are reported.

#### Scenario: Two runs under last_archived

- **WHEN** the command runs under `last_archived`, the new mail is written to the top level of `output_dir`, and the command runs again on the same rows
- **THEN** the second result has no new mail

#### Scenario: Step 2.1 did not write the ids

- **WHEN** the strategy is `index` and the ids file does not exist
- **THEN** the program ends with a non-zero status, and no mail is taken as new

#### Scenario: output_dir is wrong

- **WHEN** the strategy is `last_archived` and `output_dir` is null, empty, relative, or a directory that does not exist
- **THEN** the program ends with a non-zero status, and no mail is taken as new
