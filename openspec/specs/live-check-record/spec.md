# live-check-record Specification

## Purpose

`docs/live-checks.csv` is the single record of this server's live (runtime) check results, one row per run, in the shared format of the `live-checks` plugin (capability `live-check-record` of PsychQuantAgent/claude-code-logos at f24cb45). A guard test keeps the record consistent with the registered tools and their descriptions, and a page in `docs/` is generated from it.

## Requirements

### Requirement: The record follows the shared live-check format

The checker in the `LiveChecks` library SHALL apply the shared format exactly: the ten shared columns (`when`, `duration_s`, `environment`, `result`, `evidence`, `issue`, `input_scale`, `difficulty`, `paths`, `steps`) and the project's subject columns, each exactly once in the header row, every header name non-empty, unique, without surrounding whitespace, `@`, line break or control character (Unicode categories Cc, Zl, Zp); UTF-8 without a byte order mark and RFC 4180 quoting, a `"` in a cell that is not enclosed in quotes being an error; the cell formats of the shared spec; the closed result set `passed`, `failed`, `unknown`, `not run`; a `not run` row with `when` and `issue` filled and the seven run cells empty; a `passed` or `failed` row with `environment`, `evidence`, `input_scale`, `difficulty`, `paths` and `steps` filled; a `not run` row being the only row of its subject; no two rows of one subject at the same instant; and no `@` in any cell other than `evidence`. Every problem SHALL name the physical line on which its row starts and SHALL NOT repeat the value of a cell. A header or width problem SHALL NOT stop the checks of the cells that can still be placed under a shared column. The latest row of a subject SHALL be the row with the greatest `when`, compared as an instant with its offset.

#### Scenario: The shared example record is clean

- **WHEN** the checker reads the example record shipped by the shared plugin, with the subject columns `tool` and `account_type`, the default tiers, the paths `local`, `imap` and `smtp`, the build component `app` and the operating system `macOS`
- **THEN** it reports no problem

##### Example: the shared example record has no problem

- **GIVEN** the example record of the shared plugin at f24cb45, vendored as a test fixture
- **WHEN** the checker reads it with the shared example's lists
- **THEN** it returns an empty list of problems, and the result column holds each of the four values

#### Scenario: Header rows are checked

- **WHEN** the checker reads a header row
- **THEN** it reports each missing shared or subject column, and the column number of each header name that repeats, has surrounding whitespace, is empty, holds `@` or holds a line break or control character

##### Example: header rows of the shared spec

| Header row | Expected |
| ---------- | -------- |
| tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps | no problem |
| tool,account_type,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths | steps is missing |
| tool,account_type,when,when,duration_s,environment,result,evidence,issue,input_scale,difficulty,paths,steps | the header name in column 4 appears twice |
| the twelve names, then `note` followed by a space | the header name in column 13 has surrounding whitespace |
| the twelve names, then a name holding U+2028 | the header name in column 13 holds a line break or control character |
| the twelve names, then `someone@example.org` | the header name in column 13 contains @ |

#### Scenario: Cells are checked against their formats

- **WHEN** the checker reads a row whose `result` is not `not run`
- **THEN** it reports each shared cell that does not match its format

##### Example: cell formats of the shared spec

| Column | Cell | Expected |
| ------ | ---- | -------- |
| when | 2026-12-18T15:22:00.250-05:00 | no problem |
| when | 2026-12-18T15:22:00Z | when |
| when | 2026-12-18T15:22:00-00:00 | when |
| when | 2016-12-31T23:59:60+00:00 | when |
| duration_s | .5 | duration_s |
| environment | macOS 27.0; app 6.0.0 (unknown) | no problem |
| environment | macOS 27.0; app 6.0.0 | environment |
| evidence | https://example.org:65536/log | evidence |
| issue | #012 | issue |
| input_scale | 120 mail  messages | input_scale |
| steps | 03 | steps |
| result | Passed | result |

#### Scenario: Not run rows and subjects are checked

- **WHEN** a `not run` row has a run cell filled, or a subject has a `not run` row and another row, or two rows of a subject share an instant
- **THEN** the checker reports it, naming lines and not values

##### Example: not run and tie problems of the shared spec

- **GIVEN** the shared example record with two more rows: a second `move_email` / `Exchange` row at the same instant as the first, and a `passed` row for `create_smart_mailbox` / `Gmail`, whose subject already has a `not run` row
- **WHEN** the checker reads the whole record
- **THEN** it reports "two rows of one subject at the same instant: lines 4, 7" and "a not run row is not the only row of its subject: lines 5, 8", and no cell value

##### Example: a problem after a quoted line break names the physical line

- **GIVEN** the shared example record whose first data row's tool cell holds a quoted line break and whose second data row has `steps` set to `0`
- **WHEN** the checker reads the whole record
- **THEN** it reports "line 4: steps"

##### Example: a header problem does not stop the cell checks

- **GIVEN** the shared example record with a 13th header name `note` followed by a space, an empty 13th cell in every row, and `steps` set to `0` in the first data row
- **WHEN** the checker reads the whole record
- **THEN** it reports "the header name in column 13 has surrounding whitespace" and "line 2: column 12: steps"

##### Example: the latest row is chosen by instant

| when values of one subject's rows, in file order | Expected |
| ------------------------------------------------ | -------- |
| 2026-12-18T10:00:00+08:00, 2026-12-18T09:00:00+00:00 | latest is 2026-12-18T09:00:00+00:00 |
| 2026-12-18T10:00:00+08:00, 2026-12-18T02:00:00+00:00 | two rows of one subject at the same instant |

---
### Requirement: The project's lists are written once in the LiveChecks library

The `LiveChecks` library SHALL hold this project's lists in one place, which the guard test and the tool read: the subject columns `tool` and `variant`; the project column `account_type`, which is not a subject column; the header order `tool`, `variant`, `account_type`, then the ten shared columns; the build component `che-apple-mail-mcp`; the operating-system list `macOS`; this project's own closed tier list `no-account` (no account and one step), `single` (one account and one step), `several` (several accounts or several steps) and `across` (across servers, or recovering from a failure), where a run takes the highest tier that applies (`across` above `several` above `single` above `no-account`); the paths `path0`, `path1`, `path2a`, `path2b`, `path3`, `path4` and `no-path`; the variants `default`, `mail`, `imap` and `direct-write`; and the account types `Gmail`, `iCloud`, `Exchange`, `other IMAP` and `none`. A row's `account_type` SHALL be empty in a `not run` row and one of the account types in every other row.

#### Scenario: Project columns are checked

- **WHEN** the checker reads a row with this project's lists
- **THEN** it reports a `variant` outside the variants, an `account_type` outside the account types, a filled `account_type` in a `not run` row and an empty `account_type` in a run row

##### Example: project column cells and their outcomes

| Row | Expected |
| --- | -------- |
| a not run row with variant `default` and an empty account_type | no problem |
| a not run row with account_type `iCloud` | account_type is filled in a not run row |
| a passed row with an empty account_type | account_type |
| a passed row with account_type `Yahoo` | account_type |
| a not run row with variant `smtp` | variant |
| a passed row with account_type `none` and difficulty `no-account` | no problem |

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
### Requirement: A tool whose latest result is not passed carries a caveat

A subject whose latest row is not `passed` SHALL have a tracking issue in that row. The server SHALL append a space and the sentence "Live check: a variant of this tool has no passed latest run in the record (docs/live-checks.csv in the repository)." to the registered description of every tool listed in `LiveCheckCaveat.caveatedTools`, and of no other tool. The guard test SHALL check that `caveatedTools` equals the set of tools that have a subject whose latest row is not `passed`, and that `LiveCheckCaveat.toolsWithPassedLiveResult` equals the set of registered tools all of whose expected subjects have a `passed` latest row. The caveat set SHALL be written in the server's code, never derived from the record at run time.

#### Scenario: The caveat follows the record

- **WHEN** the guard test reads the record and the registered tools
- **THEN** every tool with a non-passed latest subject has the caveat at the end of its description, and every other tool has no caveat

##### Example: every caveated tool ends with the caveat

- **GIVEN** the registered tools and `docs/live-checks.csv`
- **WHEN** the guard test compares them
- **THEN** `caveatedTools` equals the tools with a non-passed latest subject, each of their descriptions ends with the caveat sentence, and no other description contains it

##### Example: a non-passed latest row needs its issue

- **GIVEN** a record whose latest row of a subject is `failed` with an empty `issue`
- **WHEN** the checker reads it
- **THEN** it reports `issue` on that row

##### Example: the stored passed set is compared directly

- **GIVEN** `LiveCheckCaveat.toolsWithPassedLiveResult` and the record
- **WHEN** the guard test compares them
- **THEN** the set equals the tools whose expected subjects all have a `passed` latest row, so a misspelled or unregistered name fails the test

---
### Requirement: The page is generated from the record

`swift run LiveChecksTool page` SHALL write `docs/live-checks.md` from `docs/live-checks.csv`. The page's first line SHALL be `<!-- Generated from docs/live-checks.csv by swift run LiveChecksTool page. Do not edit by hand. -->`. The page SHALL hold a count of subjects per latest result, a table of the latest row of each subject sorted by tool and variant, and a table of every run row (or the sentence "No run is recorded yet." when there is none). The two record tables SHALL be HTML tables whose cells are HTML-escaped (`&`, `<`, `>` and `"`) with each line break (LF, CRLF or a bare CR) turned into one space and every other control character (Unicode category Cc) shown as `[U+XXXX]`, so every cell shows the recorded text and no cell is read as Markdown. The page SHALL hold no text other than the generator's fixed text and the cells of the record. The guard test SHALL regenerate the page and compare its UTF-8 bytes with the file's bytes.

#### Scenario: The committed page matches the generator

- **WHEN** the guard test generates the page from the record
- **THEN** the result equals `docs/live-checks.md` byte for byte

##### Example: the page first line and the comparison

- **GIVEN** `docs/live-checks.csv` and `docs/live-checks.md`
- **WHEN** the generator runs on the record
- **THEN** its output starts with the generated-file line and its UTF-8 bytes equal the committed page's bytes

##### Example: cell text shows as recorded in the page

- **GIVEN** a record whose input_scale cell holds `2 a\|b **c** [d](e) <f>`
- **WHEN** the page is generated
- **THEN** the cell appears inside a `<td>` as `2 a\|b **c** [d](e) &lt;f&gt;` and no record table is a Markdown table

##### Example: a control character shows as its code point

- **GIVEN** a record whose input_scale cell holds `1 a`, U+0000 and `b`
- **WHEN** the page is generated
- **THEN** the cell shows `1 a[U+0000]b`

##### Example: a CRLF in a cell becomes one space

- **GIVEN** a record whose input_scale cell holds `1 a`, CR, LF and `b`
- **WHEN** the page is generated
- **THEN** the cell shows `1 a b`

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

---
### Requirement: A completed run is recorded with LiveChecksTool record

`swift run LiveChecksTool record` SHALL take one `column=value` argument for each of the thirteen header columns, each exactly once (an empty value is written `column=`), and SHALL refuse any other argument. It SHALL build the row, delete every `not run` row of the row's subject when the row's `result` is not `not run`, refuse a `not run` row for a subject that already has a row (naming the lines of its rows), refuse any row whose subject is not in `MailLiveChecks.expectedSubjects` (a run or a `not run` row alike), and append the row. `MailLiveChecks.expectedSubjects` SHALL list the expected subjects, and the guard test SHALL check that it equals the route-derived expected subjects. `LiveChecksTool record` and `LiveChecksTool page` SHALL hold an exclusive lock on the `docs` directory from reading the record to writing the page, so two recordings never lose a row, and when the record is written but the page is not, it SHALL say that the record was saved and that `swift run LiveChecksTool page` regenerates the page. It SHALL write the record and regenerate `docs/live-checks.md` only when the new record has no problem; otherwise it SHALL print the problems (lines and columns, never values) and write nothing. As soon as the record is written, before the page, it SHALL print and flush to standard output the tools every expected subject of which has a `passed` latest row, which `LiveCheckCaveat.toolsWithPassedLiveResult` must equal. When standard output cannot be written (its reader has closed), `record` SHALL NOT end before the page: it SHALL print that list to standard error and go on to write the page.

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

##### Example: the passed list reaches the caller before the page is written

- **GIVEN** a directory in which `docs/live-checks.md` cannot be written, and one pipe for standard output and standard error
- **WHEN** `LiveChecksTool record` records a `passed` run of `list_accounts`/`default` there
- **THEN** it exits 1, the record holds the run, and the pipe holds the passed-tools list before the message that the run is saved and the page is not

##### Example: a closed standard output does not stop the recording

- **GIVEN** `LiveChecksTool record` whose standard output is a pipe that nobody reads
- **WHEN** it records a `passed` run of `list_accounts`/`default`, in a directory where the page can be written and in one where it cannot
- **THEN** no signal ends it, the passed-tools list is on standard error, and it writes the page and exits 0, or exits 1 with the message that the run is saved and the page is not

---
### Requirement: The checker compares by Unicode scalars and keeps every copy's rules

The checker SHALL compare header names and subject values by their Unicode scalars, not by canonical equivalence. An `input_scale` word SHALL hold no character that Python's `str.isspace()` treats as whitespace, U+001C to U+001F included. A row's `when` or `result` SHALL be taken from repeated copies only when every copy agrees and no copy's header has a problem of its own (a quoting problem included); otherwise nothing is inferred and the header errors refuse the record. Under a repeated shared header name, every physical copy SHALL keep its column's rules on its own: a filled copy is checked against the column's format (also when it is reported as filled in a `not run` row) and for `@` (except `evidence`) and surrounding whitespace, and an empty copy is reported when the column must be filled in the row: `when` and `result` always, `issue` unless `result` is `passed`, and the run cells unless `result` is `not run` or `unknown` (an invalid result is checked as a run). When repeated `result` copies do not agree, `issue` SHALL be required when no copy is `passed`, and the run cells when no copy is `not run` or `unknown`, each rule on its own. A copy whose header is misquoted counts as a copy here, so it can keep a cell from being required; when every copy's header is misquoted, neither is required. Column names SHALL be used in problems only when the header row has no problem and is in the project's order; otherwise columns are named by number. The project's columns `variant` and `account_type` SHALL be checked in every row where their column can be identified (its header name appears once and has no problem), by column number when the row's width or the header's order is wrong; the row's result for the `account_type` rule comes only from a unique `result` column with no problem; it is never inferred from repeated or malformed `result` columns (such a header is refused by the shared header checks), and then a filled `account_type` is checked against the account types only. Every row whose `tool` and `variant` can be identified, with a valid `variant`, and whose subject is not in `MailLiveChecks.expectedSubjects` SHALL be reported by its line as "line N: the subject is not one of the expected subjects", never by its values. The record SHALL be read from its bytes as strict UTF-8, so a byte order mark at the start is seen and reported.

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

##### Example: a misquoted result copy keeps a cell from being required

| `result` and the 13th header name `"res"ult`, with empty `issue` and `steps` | Problems of the row |
| --- | --- |
| `failed` and `passed` | `steps` only |
| `failed` and `unknown` | `issue` only |
| `passed` and `not run` | none |
| `failed` and `failed` | `issue` and `steps` |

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
