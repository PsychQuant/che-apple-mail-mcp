## MODIFIED Requirements

### Requirement: A completed run is recorded with LiveChecksTool record

`swift run LiveChecksTool record` SHALL take one `column=value` argument for each of the thirteen header columns, each exactly once (an empty value is written `column=`), and SHALL refuse any other argument. It SHALL build the row, delete every `not run` row of the row's subject when the row's `result` is not `not run`, refuse a `not run` row for a subject that already has a row (naming the lines of its rows), refuse any row whose subject is not in `MailLiveChecks.expectedSubjects` (a run or a `not run` row alike), and append the row. `MailLiveChecks.expectedSubjects` SHALL list the expected subjects, and the guard test SHALL check that it equals the route-derived expected subjects. `LiveChecksTool record` and `LiveChecksTool page` SHALL hold an exclusive lock on the `docs` directory from reading the record to writing the page, so two recordings never lose a row, and when the record is written but the page is not, it SHALL say that the record was saved and that `swift run LiveChecksTool page` regenerates the page. It SHALL write the record and regenerate `docs/live-checks.md` only when the new record has no problem; otherwise it SHALL print the problems (lines and columns, never values) and write nothing. As soon as the record is written, before the page, it SHALL print and flush to standard output the tools every expected subject of which has a `passed` latest row, which `LiveCheckCaveat.toolsWithPassedLiveResult` must equal.

#### Scenario: A first run replaces the subject's not run row

- **WHEN** a run of a subject that has only a `not run` row is recorded
- **THEN** the new record has the run row and no `not run` row for that subject, and the other rows are unchanged

##### Example: recording a passed run replaces the placeholder

- **GIVEN** a record with `not run` rows for `list_accounts`/`default` and `list_mailboxes`/`default`
- **WHEN** a `passed` run of `list_accounts`/`default` with account_type `none`, difficulty `no-account` and paths `path0` is recorded
- **THEN** the record holds the `list_mailboxes` `not run` row and the new `passed` row, in that order, and the tools whose every subject passed are `list_accounts`

##### Example: a malformed run writes nothing

- **GIVEN** a record with a `not run` row for `list_accounts`/`default`
- **WHEN** a `passed` run with `steps=0`, an unknown column, or a missing column is recorded
- **THEN** the recorder returns problems naming the line and the column (or the argument), never the value, and no new record

##### Example: the recorder refuses a subject the record does not hold

- **GIVEN** a record with a `not run` row for `list_accounts`/`default` only
- **WHEN** a `passed` run of `list_accounts`/`imap` is recorded, or a `not run` row for `list_accounts`/`default`
- **THEN** the first is refused because the subject has no row in the record, and the second is refused naming line 2

##### Example: the recorder works from the expected subjects

- **GIVEN** a record that holds every expected subject as `not run`
- **WHEN** a `not run` row for `list_accounts`/`imap` is recorded, or `passed` runs of `create_draft`/`mail` and `create_draft`/`imap` only
- **THEN** the first is refused because the subject is not expected, and after the second the passed tools do not include `create_draft`

##### Example: a run fills a missing subject and the list is printed first

- **GIVEN** a record without a row for the expected subject `list_mailboxes`/`default`
- **WHEN** a `passed` run of it is recorded
- **THEN** the run is written as that subject's first row, and the passed-tools list is printed before the page is written

---
### Requirement: The checker compares by Unicode scalars and keeps every copy's rules

The checker SHALL compare header names and subject values by their Unicode scalars, not by canonical equivalence. An `input_scale` word SHALL hold no character that Python's `str.isspace()` treats as whitespace, U+001C to U+001F included. A row's `when` or `result` SHALL be taken from repeated copies only when every copy agrees and no copy's header has a problem of its own (a quoting problem included); otherwise nothing is inferred and the header errors refuse the record. Under a repeated shared header name, every physical copy SHALL keep its column's rules on its own: a filled copy is checked against the column's format (also when it is reported as filled in a `not run` row) and for `@` (except `evidence`) and surrounding whitespace, and an empty copy is reported when the column must be filled in the row: `when` and `result` always, `issue` unless `result` is `passed`, and the run cells unless `result` is `not run` or `unknown` (an invalid result is checked as a run). When repeated `result` copies do not agree, `issue` SHALL be required when no copy is `passed`, and the run cells when no copy is `not run` or `unknown`, each rule on its own. Column names SHALL be used in problems only when the header row has no problem and is in the project's order; otherwise columns are named by number. The project's columns `variant` and `account_type` SHALL be checked in every row where their column can be identified (its header name appears once and has no problem), by column number when the row's width or the header's order is wrong; the row's result for the `account_type` rule comes only from a unique `result` column with no problem; it is never inferred from repeated or malformed `result` columns (such a header is refused by the shared header checks), and then a filled `account_type` is checked against the account types only. Every row whose `tool` and `variant` can be identified, with a valid `variant`, and whose subject is not in `MailLiveChecks.expectedSubjects` SHALL be reported by its line as "line N: the subject is not one of the expected subjects", never by its values. The record SHALL be read from its bytes as strict UTF-8, so a byte order mark at the start is seen and reported.

#### Scenario: The comparisons are exact

- **WHEN** two subject values differ only in Unicode normalisation, or an `input_scale` word holds U+001C
- **THEN** the subjects are two subjects, and the `input_scale` cell is reported

##### Example: scalar comparisons and separators

| Input | Expected |
| ----- | -------- |
| two rows of one tool at the same instant, one `tool` cell composed (`caf\u00e9`) and the other decomposed (`cafe\u0301`) | no tie |
| input_scale `1 mail\u001cmessages` | input_scale |

##### Example: every copy of a repeated column keeps its rules

- **GIVEN** the shared example record with a repeated `issue` header whose copies are both empty in the `not run` row, or a repeated `when` header whose copies hold the same invalid moment
- **WHEN** the checker reads the record
- **THEN** it reports each empty `issue` copy and each invalid `when` copy by its column number

##### Example: each physical copy is checked on its own

- **GIVEN** the shared example record with a repeated `result` header whose second copy is empty beside `passed`, with a repeated `tool` copy holding `@` that agrees with the first, or with `result` `skipped` and empty repeated `steps`
- **WHEN** the checker reads the record
- **THEN** it reports the empty `result` copy, the `@` in each copy and the empty `steps` copies by column number

##### Example: a header out of the project's order names columns by number

- **GIVEN** this project's header with `tool` and `variant` swapped and `steps` set to `0` in the first data row
- **WHEN** the project checker reads the record
- **THEN** it reports "the header row is not in the project's order" and the `steps` problem as "line 2: column 13: steps"

##### Example: a byte order mark in the file is reported

- **GIVEN** a record file whose first bytes are EF BB BF
- **WHEN** it is read and checked
- **THEN** the checker reports "the file starts with a byte order mark"

##### Example: project cells in malformed rows are still checked

- **GIVEN** this project's header and a `not run` row with variant `smtp` and one extra trailing cell, or the header with `tool` and `variant` swapped and variant `smtp`
- **WHEN** the project checker reads the record
- **THEN** it reports the variant by column number, "line 2: column 2: variant" and "line 2: column 1: variant"

##### Example: copies that need a run keep the run rules

- **GIVEN** the shared example record with a repeated `steps` header whose copy holds `0` in the `not run` row, or with a repeated `result` header whose copies hold `skipped` and `cancelled` beside empty `issue` and `steps` cells
- **WHEN** the checker reads the record
- **THEN** the `0` copy is reported both as filled in a not run row and against the steps format, and the empty `issue` and `steps` cells are reported

##### Example: disagreeing result copies keep each rule on its own

| Repeated `result` copies, with empty `issue` and `steps` | Expected |
| --- | --- |
| `failed` and empty | the empty `result` copy, `issue` and `steps` |
| `passed` and `failed` | `steps` only |
| `unknown` and `failed` | `issue` only |

##### Example: the account type is not checked by an inferred result

- **GIVEN** this project's header with a repeated `result` column whose copies both hold `not run` and an `account_type` of `iCloud`, or copies that disagree and an `account_type` of `Yahoo`
- **WHEN** the project checker reads the record
- **THEN** it reports "the header name in column 14 appears twice", no filled account type for the first record, and the unknown account type of the second by column number

##### Example: an unregistered subject is named by its line

- **GIVEN** a record whose line 3 names the tool `mail.example.org` with variant `default`
- **WHEN** the project checker reads it, and `LiveChecksTool page` is run on it
- **THEN** it reports "line 3: the subject is not one of the expected subjects" and no cell of that row, and the page is not written

##### Example: a misquoted copy stops the inference

- **GIVEN** the shared example record with a 13th header name `"wh"en`, which decodes to `when` with a quoting problem, and in the `move_email` row a 13th cell that differs from its first `when`, plus a second `move_email` / `Exchange` row at the first one's instant
- **WHEN** the checker reads the record
- **THEN** it reports the header's quoting problem and no tie built from the first `when` alone

---
### Requirement: Every registered subject has a row

The expected subjects SHALL come from the server's code, never from the record: one subject (`tool`, `default`) for every tool in `MailToolRoute`, except that each tool of the `mailOrIMAP` route has the subjects (`tool`, `mail`) and (`tool`, `imap`) instead, and `create_draft` also has (`create_draft`, `direct-write`). The guard test SHALL stop when the record has a problem, and its caveat check SHALL stop when an expected subject has no row, before it compares any set; report every expected subject without a row, and report every row whose subject is not expected by its line, never by its values. No guard assertion message SHALL hold a cell of the record or text of the page. The record SHALL start with one `not run` row per expected subject.

#### Scenario: Expected subjects come from the routes

- **WHEN** the expected subjects are listed
- **THEN** every registered tool appears, the six transport tools with `mail` and `imap`, and `create_draft` also with `direct-write`

##### Example: the expected subjects of three tools

- **GIVEN** the expected subjects
- **WHEN** the subjects of `list_accounts`, `move_email` and `create_draft` are read
- **THEN** they are `list_accounts`/`default`; `move_email`/`mail` and `move_email`/`imap`; and `create_draft`/`mail`, `create_draft`/`imap` and `create_draft`/`direct-write`

##### Example: the record covers exactly the expected subjects

- **GIVEN** `docs/live-checks.csv`
- **WHEN** the guard test compares its subjects with the expected subjects
- **THEN** no expected subject lacks a row and no row names an unexpected subject, and the checker reports no problem for the record

##### Example: unexpected rows are named by line

- **GIVEN** a record whose rows 3 and 5 name a tool that is not registered
- **WHEN** the guard's coverage check reads it
- **THEN** it reports lines 3 and 5 and no value of those rows

##### Example: a coverage gap stops the caveat check first

- **GIVEN** a record in which `create_draft`/`mail` and `create_draft`/`imap` passed and `create_draft`/`direct-write` has no row
- **WHEN** the guard's caveat check reads it
- **THEN** it reports the missing subject and compares neither the caveat set nor the passed set

##### Example: the page command refuses an unregistered subject

- **GIVEN** a directory whose `docs/live-checks.csv` holds a row for the unregistered tool `mail.example.org` on line 3
- **WHEN** `LiveChecksTool page` runs there
- **THEN** it exits 1, its output names line 3 and not the tool, and `docs/live-checks.md` is not written

---
### Requirement: The open-issue check runs before a release

`swift run LiveChecksTool open-issues` SHALL read `docs/live-checks.csv`, take the latest row of every subject, and for every one that is not `passed` ask `gh` for the state of its tracking issue (`#N` in this repository, or `owner/repo#N`), always on the host `github.com` (`--repo github.com/<owner>/<repo>`). Each issue SHALL be asked once after `#N` is resolved to this repository. It SHALL exit 0 when every such issue is open, and exit 1 naming each issue that is not open or could not be read. `scripts/release.sh` SHALL run it before it creates the tag, and SHALL stop when it fails.

#### Scenario: A closed tracking issue stops the release

- **WHEN** a subject's latest row is not `passed` and its tracking issue is closed
- **THEN** `open-issues` exits 1 naming that issue, and `scripts/release.sh` stops before tagging

##### Example: the issues to ask about

- **GIVEN** a record whose subjects' latest rows are `not run` with `#900`, `passed` with no issue, and `failed` with `owner/repo#5`
- **WHEN** the tool lists the tracking issues to ask about
- **THEN** the list is `#900` in this repository and `owner/repo#5`, each once, and the `gh` arguments name `github.com/PsychQuant/che-apple-mail-mcp` and `github.com/owner/repo`

##### Example: release.sh runs the check before tagging

- **GIVEN** `scripts/release.sh`
- **WHEN** its text is read
- **THEN** it runs `LiveChecksTool open-issues` before the line that creates the git tag, and the branch taken when the check fails calls `die` before any `else`

##### Example: one issue under two spellings is asked once

- **GIVEN** a record whose not run rows name `#834` and `PsychQuant/che-apple-mail-mcp#834`
- **WHEN** the tool lists the tracking issues to ask about
- **THEN** the list holds one entry for issue 834
