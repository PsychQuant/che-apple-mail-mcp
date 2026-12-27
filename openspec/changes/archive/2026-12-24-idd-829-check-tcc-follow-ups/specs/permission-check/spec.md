## MODIFIED Requirements

### Requirement: The plugin command renders the binary's install check

The plugin command `check-tcc` SHALL run nothing when `HOME` is not an absolute path, and SHALL otherwise run `~/bin/CheAppleMailMCP --version --check-installs` with standard input closed and an outer time limit of 120 seconds (which a `posix_spawn` that stalls in the binary can exceed, and the command SHALL say so), only after checking that the path is a regular executable file that is not a symbolic link and that the file contains the capability marker `che-apple-mail-mcp/check-installs/1`, found by a scan of the opened file with unbuffered reads (`sysread`) that reads at most 512 MB (no read asks for more than one byte past that), finds the marker across read boundaries, and stops after 30 seconds. Before either limit is armed, `SIGALRM` SHALL be set back to its default action and unblocked, because an ignored or blocked `SIGALRM` inherited from the caller survives `exec` and would switch the limit off. In the scan, a file that cannot be opened or read, or passes the budget, counts as not containing the marker. Otherwise it SHALL NOT run the binary and SHALL print one line starting with `check-tcc:` that says which check failed; a binary without the marker, or one that cannot be read, needs an update. A symbolic link or anything else at that path that is not a regular file SHALL be reported as not run, never as missing, and the next step SHALL say that restarting Claude Code alone may not replace it, because the wrapper keeps an executable it finds there; a missing file or a regular file that is not executable SHALL be reported as missing. The wrapper's version file SHALL NOT be used as evidence. The command SHALL render the table only from a JSON object that has `capability`, an `installs` array and a `search_failures` array, and from its fields only, showing strings that come from the file system as they appear in the JSON, quotation marks and escapes kept, in inline code with a table delimiter escaped, so that no cell spans lines and no Markdown or HTML in them takes effect; any other output is a check that did not finish. It SHALL say that the Claude Desktop extension was not found only when there is no Claude Desktop row and no search failure. The command SHALL NOT preapprove `Bash` in its `allowed-tools`. The command's own check of `~/bin/CheAppleMailMCP` looks only at the last path component and cannot close the window between its check and the exec, and the binary's check of another install narrows that window without closing it; the command SHALL say so.

#### Scenario: The command calls the flag

- **WHEN** the command's call is run against a stub binary
- **THEN** the stub receives `--version --check-installs` with standard input closed

#### Scenario: The command does not run an old binary

- **WHEN** the binary does not contain the capability marker
- **THEN** the binary is not run and the command prints a `check-tcc:` line

##### Example: The command does not run a binary without the marker

- **GIVEN** a home folder whose `~/bin/CheAppleMailMCP` does not contain the marker, with a version file holding `6.0.1`
- **WHEN** the command's call runs
- **THEN** the binary is not run and the output holds `check-tcc: needs-update:`

##### Example: The command finds the marker across a read boundary

- **GIVEN** a `~/bin/CheAppleMailMCP` whose marker starts a few bytes before the end of the first 1 MiB read
- **WHEN** the command's call runs
- **THEN** the binary is run once with `--version --check-installs`

##### Example: A relative home runs nothing

- **GIVEN** `HOME` set to a relative path under which a recording binary exists
- **WHEN** the command's call runs
- **THEN** the binary is not run and the output holds `check-tcc: missing: HOME is not an absolute path`

##### Example: A path that is not a regular file is not called missing

- **GIVEN** a home folder whose `~/bin/CheAppleMailMCP` is a folder, or a symbolic link to nowhere
- **WHEN** the command's call runs
- **THEN** nothing is run and the output holds `check-tcc: not-run:`

##### Example: An inherited SIGALRM state does not switch off the scan's limit

- **GIVEN** the command's marker scan with its limit shortened to one second, a file whose read never returns, and `SIGALRM` ignored or blocked by the caller
- **WHEN** the scan runs
- **THEN** `SIGALRM` ends it

##### Example: The limit on the check is armed before the exec

- **GIVEN** the command's `exec` with its limit shortened to one second, a program that sleeps for 30 seconds, and `SIGALRM` ignored or blocked by the caller
- **WHEN** it runs
- **THEN** `SIGALRM` ends the program

No executable check for the rendering rules (the table, the next steps and whose states they are): the model applies them to the JSON; the tests cover the call and the output it gets.

##### Example: The command passes both flags with stdin closed

- **GIVEN** a home folder whose `~/bin/CheAppleMailMCP` records its arguments and whether standard input is readable
- **WHEN** the command's call runs
- **THEN** the stub was given `--version --check-installs` once and read nothing from standard input

##### Example: Command does not preapprove Bash

- **GIVEN** `plugin/commands/check-tcc.md`
- **WHEN** its `allowed-tools` line is read
- **THEN** it contains no `Bash`
