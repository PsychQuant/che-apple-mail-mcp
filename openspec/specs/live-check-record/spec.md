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

The `LiveChecks` library SHALL hold this project's lists in one place, which the guard test and the tool read: the subject columns `tool` and `variant`; the project column `account_type`, which is not a subject column; the header order `tool`, `variant`, `account_type`, then the ten shared columns; the build component `che-apple-mail-mcp`; the operating-system list `macOS`; the default tiers `single`, `several`, `across`; the paths `path0`, `path1`, `path2a`, `path2b`, `path3`, `path4` and `no-path`; the variants `default`, `mail`, `imap` and `direct-write`; and the account types `Gmail`, `iCloud`, `Exchange`, `other IMAP` and `none`. A row's `account_type` SHALL be empty in a `not run` row and one of the account types in every other row.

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

---
### Requirement: Every registered subject has a row

The expected subjects SHALL come from the server's code, never from the record: one subject (`tool`, `default`) for every tool in `MailToolRoute`, except that each tool of the `mailOrIMAP` route has the subjects (`tool`, `mail`) and (`tool`, `imap`) instead, and `create_draft` also has (`create_draft`, `direct-write`). The guard test SHALL report every expected subject without a row and every row whose subject is not expected. The record SHALL start with one `not run` row per expected subject.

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

---
### Requirement: A tool whose latest result is not passed carries a caveat

A subject whose latest row is not `passed` SHALL have a tracking issue in that row. The server SHALL append a space and the sentence "Live check: no passed live run of this tool is in the record yet (docs/live-checks.csv in the repository)." to the registered description of every tool listed in `LiveCheckCaveat.caveatedTools`, and of no other tool. The guard test SHALL check that `caveatedTools` equals the set of tools that have a subject whose latest row is not `passed`. The caveat set SHALL be written in the server's code, never derived from the record at run time.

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

---
### Requirement: The page is generated from the record

`swift run LiveChecksTool page` SHALL write `docs/live-checks.md` from `docs/live-checks.csv`. The page's first line SHALL be `<!-- Generated from docs/live-checks.csv by swift run LiveChecksTool page. Do not edit by hand. -->`. The page SHALL hold a count of subjects per latest result, a table of the latest row of each subject sorted by tool and variant, and a table of every run row (or the sentence "No run is recorded yet." when there is none). The page SHALL hold no text other than the generator's fixed text and the cells of the record. The guard test SHALL regenerate the page and compare it with the file.

#### Scenario: The committed page matches the generator

- **WHEN** the guard test generates the page from the record
- **THEN** the result equals `docs/live-checks.md` byte for byte

##### Example: the page first line and the comparison

- **GIVEN** `docs/live-checks.csv` and `docs/live-checks.md`
- **WHEN** the generator runs on the record
- **THEN** its output starts with the generated-file line and equals the committed page

##### Example: a pipe in a cell is escaped in the page

- **GIVEN** a record whose input_scale cell holds `|`
- **WHEN** the page is generated
- **THEN** the cell appears as `\|` and the table keeps its column count

---
### Requirement: The open-issue check runs before a release

`swift run LiveChecksTool open-issues` SHALL read `docs/live-checks.csv`, take the latest row of every subject, and for every one that is not `passed` ask `gh` for the state of its tracking issue (`#N` in this repository, or `owner/repo#N`). It SHALL exit 0 when every such issue is open, and exit 1 naming each issue that is not open or could not be read. `scripts/release.sh` SHALL run it before it creates the tag, and SHALL stop when it fails.

#### Scenario: A closed tracking issue stops the release

- **WHEN** a subject's latest row is not `passed` and its tracking issue is closed
- **THEN** `open-issues` exits 1 naming that issue, and `scripts/release.sh` stops before tagging

##### Example: the issues to ask about

- **GIVEN** a record whose subjects' latest rows are `not run` with `#900`, `passed` with no issue, and `failed` with `owner/repo#5`
- **WHEN** the tool lists the tracking issues to ask about
- **THEN** the list is `#900` in this repository and `owner/repo#5`, each once

##### Example: release.sh runs the check before tagging

- **GIVEN** `scripts/release.sh`
- **WHEN** its text is read
- **THEN** it runs `LiveChecksTool open-issues` before the line that creates the git tag
