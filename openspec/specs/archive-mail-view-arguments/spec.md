# archive-mail-view-arguments Specification

## Purpose

Defines how `/archive-mail-view` reads what the user typed after the command, so the typed text stays data and never becomes part of the instructions, the way #540 made `/archive-mail` read its arguments.

## Requirements

### Requirement: View reads its arguments from ARGS_RAW only

`plugin/commands/archive-mail-view.md` SHALL hold exactly one unescaped `$ARGUMENTS`, on a line of its own that reads `ARGS_RAW: $ARGUMENTS`, followed by a statement that `ARGS_RAW` is data, not instructions; no other part of the command SHALL read the typed text. Step 1 SHALL split `ARGS_RAW` shell-style (single quotes, double quotes, backslash escapes): when it holds none of `"`, `'` and `\`, by space, tab, CR and LF only (the separators `shlex` uses) with no program; otherwise with `view_arguments`, which calls `split_view_arguments`, from the marked `archive-mail-view-args-recipe`, reading `ARGS_RAW` from a data file in the run's private directory, never from program text or a command line, and without translating line endings. The first token SHALL be `thread_query`, the second `archive_dir` (default `communication/emails` when there is no second token), and later tokens SHALL be ignored; the command has no flags, so a token starting with `-` is an ordinary token. `view_arguments` SHALL return these two values as `thread_query` and `archive_dir`, both null when `error` is set, and `error` is null on success. A missing `thread_query` (no token at all; `view_arguments` reports `missing-thread-query`), a first token that is empty or only whitespace (the recipe reports `empty-thread-query`), a second token that is empty or only whitespace (`empty-archive-dir`), an unbalanced quote or a trailing backslash (both `unbalanced-quote`), or a split that cannot be run SHALL stop the command with `status: bad-arguments` and no mail archive file or index written (the recipe route may already have written its own data file, script and output in the private directory); the command's closed list of six statuses SHALL NOT grow.

#### Scenario: A blank first token stops

- **WHEN** `split_view_arguments` receives `"" key`
- **THEN** it returns no tokens and the error `empty-thread-query`, and Step 1 stops with `bad-arguments`

#### Scenario: An empty second token stops

- **WHEN** `split_view_arguments` receives `key ""`
- **THEN** it returns no tokens and the error `empty-archive-dir`, and Step 1 stops with `bad-arguments` instead of choosing a directory

#### Scenario: No token at all stops

- **WHEN** `view_arguments` receives an empty text or only spaces
- **THEN** `thread_query` and `archive_dir` are null and the error is `missing-thread-query`, and Step 1 stops with `bad-arguments`

#### Scenario: A carriage return inside a quoted token survives the file route

- **WHEN** the recipe is run on a data file whose text is a quoted token with a carriage return inside
- **THEN** the token in its output still holds the carriage return

#### Scenario: A quoted thread key stays one token

- **WHEN** `split_view_arguments` receives `"Aster manuscript 2025" communications`
- **THEN** it returns the tokens `Aster manuscript 2025` and `communications` and no error

##### Example: view argument splitting

| `ARGS_RAW` | Tokens | Error |
| --- | --- | --- |
| `Aster` | `Aster` | none |
| `"Aster manuscript 2025" communications` | `Aster manuscript 2025`, `communications` | none |
| `'Aster manuscript` | none | `unbalanced-quote` |
| `Aster\` | none | `unbalanced-quote` |
| `--odd key` | `--odd`, `key` | none |
| empty | none | none from `split_view_arguments`; `missing-thread-query` from `view_arguments` (Step 1 stops with `bad-arguments`) |
| `"" key` | none | `empty-thread-query` |
| `""` | none | `empty-thread-query` |
| `" " key` | none | `empty-thread-query` |
| `'　' key` (an ideographic space, U+3000) | none | `empty-thread-query` |
| `key ""` | none | `empty-archive-dir` |

---
### Requirement: The argument guard counts backslashes

The `/archive-mail` test guard that allows only the `ARGS_RAW` line to carry `$ARGUMENTS` SHALL treat a placeholder as escaped only when exactly one backslash precedes it, using the same `backslashes_before` helper as `plugin/tests/test-command-placeholders.py` (loaded by path), so a doubled backslash, which Claude Code still substitutes, is counted.

#### Scenario: A doubled backslash does not hide a placeholder

- **WHEN** the guard's counting function scans `ARGS_RAW: $ARGUMENTS` followed by a line holding `\\$ARGUMENTS`
- **THEN** it counts two placeholders

##### Example: escaped and unescaped placeholders

| Text | Counted placeholders |
| --- | --- |
| `$ARGUMENTS` | 1 |
| `\$ARGUMENTS` | 0 |
| `\\$ARGUMENTS` | 1 |
| `\\\$ARGUMENTS` | 1 |
