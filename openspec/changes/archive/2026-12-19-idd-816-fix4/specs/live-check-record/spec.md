## MODIFIED Requirements

### Requirement: The checker compares by Unicode scalars and keeps every copy's rules

The checker SHALL compare header names and subject values by their Unicode scalars, not by canonical equivalence. An `input_scale` word SHALL hold no character that Python's `str.isspace()` treats as whitespace, U+001C to U+001F included. Under a repeated shared header name, every physical copy SHALL keep its column's rules on its own: a filled copy is checked against the column's format (also when it is reported as filled in a `not run` row) and for `@` (except `evidence`) and surrounding whitespace, and an empty copy is reported when the column must be filled in the row: `when` and `result` always, `issue` unless `result` is `passed`, and the run cells unless `result` is `not run` or `unknown` (an invalid result is checked as a run). When repeated `result` copies do not agree, `issue` SHALL be required when no copy is `passed`, and the run cells when no copy is `not run` or `unknown`, each rule on its own. Column names SHALL be used in problems only when the header row has no problem and is in the project's order; otherwise columns are named by number. The project's columns `variant` and `account_type` SHALL be checked in every row where their column can be identified (its header name appears once and has no problem), by column number when the row's width or the header's order is wrong; the row's result for the `account_type` rule comes from a unique `result` column or from repeated copies that agree, and when it cannot be recovered a filled `account_type` outside the account types is still reported. The record SHALL be read from its bytes as strict UTF-8, so a byte order mark at the start is seen and reported.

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

##### Example: the account type is checked under a repeated result

- **GIVEN** this project's header with a repeated `result` column whose copies both hold `not run` and an `account_type` of `iCloud`, or copies that disagree and an `account_type` of `Yahoo`
- **WHEN** the project checker reads the record
- **THEN** it reports the filled account type of the first record and the unknown account type of the second, by column number
