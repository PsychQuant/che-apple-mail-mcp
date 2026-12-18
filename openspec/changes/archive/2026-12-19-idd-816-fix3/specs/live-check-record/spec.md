## MODIFIED Requirements

### Requirement: A completed run is recorded with LiveChecksTool record

`swift run LiveChecksTool record` SHALL take one `column=value` argument for each of the thirteen header columns, each exactly once (an empty value is written `column=`), and SHALL refuse any other argument. It SHALL build the row, delete every `not run` row of the row's subject when the row's `result` is not `not run`, refuse a `not run` row for a subject that already has a row (naming the lines of its rows), refuse any row whose subject is not in `MailLiveChecks.expectedSubjects` (a run or a `not run` row alike), and append the row. `MailLiveChecks.expectedSubjects` SHALL list the expected subjects, and the guard test SHALL check that it equals the route-derived expected subjects. `LiveChecksTool record` and `LiveChecksTool page` SHALL hold an exclusive lock on the `docs` directory from reading the record to writing the page, so two recordings never lose a row, and when the record is written but the page is not, it SHALL say that the record was saved and that `swift run LiveChecksTool page` regenerates the page. It SHALL write the record and regenerate `docs/live-checks.md` only when the new record has no problem; otherwise it SHALL print the problems (lines and columns, never values) and write nothing. After writing, it SHALL print the tools every expected subject of which has a `passed` latest row, which `LiveCheckCaveat.toolsWithPassedLiveResult` must equal.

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

---
### Requirement: The checker compares by Unicode scalars and keeps every copy's rules

The checker SHALL compare header names and subject values by their Unicode scalars, not by canonical equivalence. An `input_scale` word SHALL hold no character that Python's `str.isspace()` treats as whitespace, U+001C to U+001F included. Under a repeated shared header name, every physical copy SHALL keep its column's rules on its own: a filled copy is checked against the column's format (also when it is reported as filled in a `not run` row) and for `@` (except `evidence`) and surrounding whitespace, and an empty copy is reported when the column must be filled in the row: `when` and `result` always, `issue` unless `result` is `passed`, and the run cells unless `result` is `not run` or `unknown` (an invalid result is checked as a run; repeated `result` copies that disagree but are all `failed` or invalid apply the run cells' and `issue`'s rules). Column names SHALL be used in problems only when the header row has no problem and is in the project's order; otherwise columns are named by number. The project's columns `variant` and `account_type` SHALL be checked in every row where their column can be identified (its header name appears once and has no problem), by column number when the row's width or the header's order is wrong. The record SHALL be read from its bytes as strict UTF-8, so a byte order mark at the start is seen and reported.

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
