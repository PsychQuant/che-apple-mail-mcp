# permission-check Specification

## Purpose

A user needs one answer to "which permissions does this install have, and so which compose paths will my drafts take". The binary prints a combined report of its Full Disk Access, Automation and Accessibility states with the compose paths they allow, and a plugin command runs it on both installs (Claude Code and Claude Desktop) and says whose states they are.

## Requirements

### Requirement: The binary prints a combined permission report

The binary SHALL accept the flag `--print-tcc-path`. When it is present the binary SHALL NOT start the stdio MCP server; it SHALL print one report and exit with status 0. `--print-tcc-path` SHALL take precedence over `--setup`, `--check-fda` and `--version`, and SHALL NOT be selected when the command line is one of the direct-transport commands, which keep their exact-argument rules. The report SHALL name the path of the running binary and the state of Full Disk Access, Automation for Mail and Accessibility as this run sees them, using only the existing non-prompting probes. Producing the report SHALL NOT show an authorization prompt, open System Settings, or launch Mail.

#### Scenario: The flag selects the report

- **WHEN** the binary is started with `--print-tcc-path`, alone or together with `--setup`, `--check-fda` or `--version`
- **THEN** the run mode is the permission report and the stdio server does not start

##### Example: Flag wins over setup

- **GIVEN** the arguments `bin --setup --print-tcc-path`
- **WHEN** the run mode is parsed
- **THEN** the run mode is the permission report, not the setup window

#### Scenario: Unrelated flags keep the server

- **WHEN** the binary is started without `--print-tcc-path`
- **THEN** the run mode is the one it was before this change

##### Example: Direct-transport command keeps its rule

- **GIVEN** the arguments `bin --direct-transport-forget <id> --print-tcc-path`
- **WHEN** the run mode is parsed
- **THEN** the run mode is the usage error the direct-transport command gives for extra arguments

---
### Requirement: The report maps each grant to a state and each compose path to its availability

The report SHALL map each grant to exactly one of `granted`, `not granted` or `cannot tell`: Full Disk Access `granted` → granted, `denied` → not granted, `noMailData` and `undetermined` → cannot tell; Automation `granted` → granted, `denied` → not granted, `notDetermined`, `targetNotRunning` and any unknown status → cannot tell; Accessibility `granted` → granted, `denied` → not granted, `unsupported` → cannot tell. Each compose path SHALL be `not available` when any grant it needs is not granted, naming those grants; otherwise `cannot tell` when any grant it needs is cannot tell, naming those grants; otherwise `available`. The direct-write draft path needs Full Disk Access and Automation; the GUI compose path needs Accessibility and Automation; `open_mailto` needs no grant and SHALL always be reported `available`. The report SHALL state the conditions it cannot see from this run: the direct-write draft path also needs `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` and a `CHE_MAIL_APP_ACCESS` other than `never` in the server's environment and a call that meets the direct-write conditions; every path is refused when the server's `CHE_MAIL_APP_ACCESS` is `never`.

#### Scenario: Everything granted

- **WHEN** all three grants are granted
- **THEN** all three compose paths are available

##### Example: All paths available

- **GIVEN** Full Disk Access `granted`, Automation `granted`, Accessibility `granted`
- **WHEN** the report is built
- **THEN** the direct-write draft, GUI compose and `open_mailto` lines each read `available`

#### Scenario: A missing grant blocks only the paths that need it

- **WHEN** one grant is not granted
- **THEN** each path that needs it is not available and names it, and the other paths keep their availability

##### Example: Accessibility denied

- **GIVEN** Full Disk Access `granted`, Automation `granted`, Accessibility `denied`
- **WHEN** the report is built
- **THEN** GUI compose reads `not available` naming Accessibility, the direct-write draft reads `available`, and `open_mailto` reads `available`

#### Scenario: A state that cannot be read is not a denial

- **WHEN** a needed grant is cannot tell and no needed grant is not granted
- **THEN** the path is cannot tell, naming the grant, never not available

##### Example: Mail not running

- **GIVEN** Full Disk Access `granted`, Automation `targetNotRunning`, Accessibility `granted`
- **WHEN** the report is built
- **THEN** the direct-write draft and GUI compose read `cannot tell` naming Automation, and `open_mailto` reads `available`

##### Example: Denial outranks cannot tell

- **GIVEN** Full Disk Access `denied`, Automation `notDetermined`, Accessibility `granted`
- **WHEN** the report is built
- **THEN** the direct-write draft reads `not available` naming Full Disk Access only

---
### Requirement: The report says whose states it shows

The report SHALL state that its states are the ones macOS gives to this run, that Full Disk Access and Accessibility are judged for the process macOS holds responsible for the run (often the app that started it, and this binary only when it is its own responsible process), that Automation is this binary's own grant, that a server started by Claude Code or Claude Desktop can see different states, and that a running server's own states are read by calling `check_fda`, `check_automation` and `check_accessibility` through that server. The report SHALL NOT state that the responsible process is never this binary.

#### Scenario: Attribution lines

- **WHEN** the report is built for any states
- **THEN** it contains the attribution of each grant and the pointer to the three `check_*` tools

##### Example: Report names the check tools

- **GIVEN** any combination of states
- **WHEN** the report text is built
- **THEN** it contains `check_fda`, `check_automation` and `check_accessibility`, and a line saying Automation is this binary's own grant

##### Example: Responsible process is not ruled out

- **GIVEN** any combination of states
- **WHEN** the report text is built
- **THEN** the Full Disk Access and Accessibility attribution says `this binary only when it is its own responsible process` and the text does not contain `not this binary`

---
### Requirement: The plugin command checks both installs without running an old binary's server

The plugin SHALL provide the command `check-tcc`. Its locate-and-run step SHALL be one program that passes every path it checked to the run unchanged, byte for byte. Immediately before each run, in the child process and before `exec`, the step SHALL resolve the install again with the same rules and SHALL run the binary only when the resolved path is the one it checked and the file at that path, not following a final symbolic link, has the same device, inode, size, and modification and change times at full precision; otherwise it SHALL report that the binary changed and SHALL NOT run it. The window between that check and `exec` is not closed: macOS cannot execute an open file descriptor. It SHALL run every binary through a supervisor that starts it in its own process group, set by both the parent and the child while interrupt, termination and hang-up signals are blocked, with standard input closed, its standard output and standard error written to new files for that run and limited to 64 KB while they are written, and a fixed time limit measured on a monotonic clock (10 seconds for `--version`, 20 seconds for `--print-tcc-path`). The supervisor SHALL treat a run that has not ended by the limit as timed out, including one that ends after the limit, and SHALL report a timeout separately from the binary's own exit status; SHALL kill the whole process group when the leader exits and when the limit passes, without signalling the reaped leader's process id; SHALL NOT block waiting for a killed process; and SHALL kill the supervised process group when the step receives an interrupt, termination or hang-up signal.

The step SHALL list the extensions directory `~/Library/Application Support/Claude/Claude Extensions/` and SHALL report the search as failed when the directory exists but cannot be reached, listed or searched, when reading its entries fails, or when a listed entry that qualifies by name cannot be resolved for a reason other than having disappeared; an entry that cannot be resolved SHALL NOT stop the step from checking the other entries. It SHALL consider as the Claude Desktop install only a listed entry whose name ends with `.che-apple-mail-mcp`, whose resolved path is a directory directly under the resolved extensions directory (checked before its manifest is read), whose `manifest.json` is a regular file of at most 1 MB, opened without blocking, that parses as JSON with a `name` exactly equal to `che-apple-mail-mcp`, and whose `server/CheAppleMailMCP` resolves, after every symbolic link is followed, to a regular executable file inside that resolved directory; it SHALL run that resolved path and no other file. The Claude Code install is `~/bin/CheAppleMailMCP` when it is a regular executable file that is not a symbolic link; a symbolic link there SHALL be reported and not run.

It SHALL run `--version` first and SHALL run `--print-tcc-path` only when `--version` exited with status 0, wrote nothing to standard error, and its standard output is at most 32 bytes, exactly one line, and a plain version `x.y.z` (decimal numbers without leading zeros, no pre-release or build part) greater than `6.0.0`; it SHALL print that version before the report run. Otherwise it SHALL report that the binary needs updating, with the version it read or `unreadable`, and SHALL say whether the version is a known release up to `6.0.0`, which would start the stdio server, or support for the flag could not be confirmed. A `--print-tcc-path` run SHALL be reported as failed when it does not exit 0, or when its standard output does not hold, exactly once each, a grant line under `Grants:` for each of the three grants whose state and code are an allowed pair (Full Disk Access: `granted [granted]`, `not granted [denied]`, `cannot tell [no-mail-data]`, `cannot tell [undetermined]`; Automation: `granted [granted]`, `not granted [denied]`, `cannot tell [not-determined]`, `cannot tell [mail-not-running]`, `cannot tell [unknown <status>]`; Accessibility: `granted [granted]`, `not granted [denied]`, `cannot tell [unsupported]`) and a path line under `Compose paths:` with an availability for each of the three compose paths. For a valid report the step SHALL print one `result:` line per grant and path built from the validated fields; it SHALL print the binary's own output only with a prefix on every line, and file names and output with control characters escaped.

When no binary is found and no search failed the step SHALL say that no install was found. The command SHALL NOT preapprove `Bash` in its `allowed-tools`. When presenting the results, the table SHALL take the grant and path values from the `result:` lines only; a report that failed or timed out SHALL be shown as `cannot tell` for the three grants and the two paths that need grants; a change in System Settings SHALL be suggested only after the failing server's own `check_fda`, `check_automation` or `check_accessibility` result, following the candidates that tool's guidance names; a granted state SHALL be said to need no permission change; `available` SHALL be shown with the limits the report states (GUI compose also needs Automation for System Events, which is not read; the direct-write draft also needs the opt-in and an eligible call); and the advice for a binary that needs updating SHALL describe the Claude Code install, whose binary version the plugin pins, separately from the Claude Desktop extension, which is installed on its own.

#### Scenario: Both installs found

- **WHEN** both binaries exist and are newer than `6.0.0`
- **THEN** the step runs `--print-tcc-path` on each and prints each report under its install's name

##### Example: Both installs reported

- **GIVEN** a home directory holding a Claude Desktop extension binary and `~/bin/CheAppleMailMCP`, both reporting version `6.1.0` and printing a complete report
- **WHEN** the locate-and-run step runs
- **THEN** its output contains both reports, each labelled with its install, and the line `version: 6.1.0` before each report

#### Scenario: Old binary

- **WHEN** a binary reports a version that is not greater than `6.0.0`
- **THEN** the step does not run `--print-tcc-path` on it and reports that it needs updating

##### Example: 6.0.0 is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.0.0` and records every argument it is given
- **WHEN** the locate-and-run step runs
- **THEN** the binary was never given `--print-tcc-path` and the output says it needs updating

#### Scenario: A version that is not a plain version

- **WHEN** `--version` exits with a non-zero status, writes to standard error, prints more than one line or more than 32 bytes, or prints anything other than a plain `x.y.z`
- **THEN** the step does not run `--print-tcc-path` on that binary

##### Example: Version printed then failure is not run

- **GIVEN** `~/bin/CheAppleMailMCP` prints `6.1.0` for `--version` and then exits with status 3
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

##### Example: Pre-release version is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0-rc.1`
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

##### Example: Leading zero is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.01.0`
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

##### Example: Long version output is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0` followed on the same line by 40 spaces
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

##### Example: Standard error from --version is not accepted

- **GIVEN** `~/bin/CheAppleMailMCP` prints `6.1.0` on standard output and a line on standard error for `--version`
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

#### Scenario: A binary that does not finish, leaves a helper, or is cancelled

- **WHEN** a binary, or a child in its process group, keeps running past the limit, after the binary exits, or after the step is cancelled
- **THEN** the supervised process group is killed and the step goes on to the next install or ends

##### Example: Hanging helper does not stall the next install

- **GIVEN** the Claude Desktop extension binary starts a child that holds its output open and both sleep for a minute, and `~/bin/CheAppleMailMCP` reports version `6.1.0`
- **WHEN** the locate-and-run step runs
- **THEN** it finishes within 40 seconds, reports the Desktop binary as needing an update with version `unreadable`, and prints the Claude Code report

##### Example: Helper left by an exited leader is killed

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` by starting a child that sleeps for a minute and records its process id, prints `6.0.0` and exits
- **WHEN** the locate-and-run step has finished
- **THEN** the recorded child process no longer exists

##### Example: Cancelled run leaves no helper

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` by starting a child that sleeps for a minute and records its process id, then sleeps itself
- **WHEN** the step's process group receives a termination signal while the binary runs
- **THEN** the recorded child process no longer exists

#### Scenario: A binary replaced between its runs

- **WHEN** the binary's file changes after it passed the version check
- **THEN** the step does not run `--print-tcc-path`

##### Example: Replaced binary is not given the flag

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` with `6.1.0` and, before exiting, moves a different file into its own place
- **WHEN** the locate-and-run step runs
- **THEN** neither file was given `--print-tcc-path` and the output says the binary changed

#### Scenario: A binary moved, relinked or rewritten after its check

- **WHEN** the file a run would start is no longer the one that passed the checks
- **THEN** the step does not run it

##### Example: Binary moved out of the extension is not given the flag

- **GIVEN** the Claude Desktop extension binary answers `--version` with `6.1.0`, moves itself outside the extension and leaves a symbolic link to the moved file at its old path
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version` and the output says it changed

##### Example: Claude Code binary turned into a symbolic link is not given the flag

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` with `6.1.0`, moves itself away and leaves a symbolic link to the moved file at `~/bin/CheAppleMailMCP`
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version` and the output says it changed

##### Example: Same-size rewrite is seen

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` with `6.1.0` and overwrites one byte of itself in place, keeping its size and inode
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version` and the output says it changed

#### Scenario: Supervisor outcomes and limits

- **WHEN** a binary exits with a status the supervisor also uses, or writes output near the 64 KB limit
- **THEN** the outcome reported is the one that happened

##### Example: Exit status 124 is not a timeout

- **GIVEN** `~/bin/CheAppleMailMCP` exits 124 at once for `--version`
- **WHEN** the locate-and-run step runs
- **THEN** the output says `--version exited 124` and does not say it timed out

##### Example: A 48 KiB report is read

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0` and prints 48 KiB of padding followed by a complete report
- **WHEN** the locate-and-run step runs
- **THEN** the output does not contain `run-failed`

##### Example: An 80 KiB report is cut

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0` and prints 80 KiB of padding followed by a complete report
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `run-failed`

##### Example: Contradictory state and code are run-failed

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0` and prints a complete report whose Accessibility line reads `granted [denied]`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `run-failed`

##### Example: An unresolvable entry does not hide a valid extension

- **GIVEN** a dangling symbolic link `a.che-apple-mail-mcp` and a valid Claude Desktop extension in the extensions directory
- **WHEN** the locate-and-run step runs
- **THEN** the valid extension's binary is given `--print-tcc-path` and the output contains `search-failed`

#### Scenario: A report that is not complete

- **WHEN** `--print-tcc-path` exits 0 without every grant line with its state and code, or every path line with its availability, on standard output
- **THEN** the step reports the run as failed

##### Example: Exit 0 without a report is run-failed

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.1.0` and prints nothing for `--print-tcc-path`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `run-failed`

##### Example: Labels without values are run-failed

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.1.0` and prints the six labels with nothing after them for `--print-tcc-path`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `run-failed`

#### Scenario: Only the real extension is run

- **WHEN** another extension directory holds a `server/CheAppleMailMCP`, or a qualifying entry leads outside the extension through a symbolic link
- **THEN** the step does not run that file

##### Example: Lookalike extension is not run

- **GIVEN** an extension directory `local.mcpb.someone.che-apple-mail-mcp-tools` and one whose manifest names another extension, each with a `server/CheAppleMailMCP` that records its arguments
- **WHEN** the locate-and-run step runs
- **THEN** neither file was run

##### Example: Symlinked binary out of the extension is not run

- **GIVEN** a qualifying extension whose `server/CheAppleMailMCP` is a symbolic link to an executable outside the extension that records its arguments
- **WHEN** the locate-and-run step runs
- **THEN** that executable was never run

##### Example: Resolved path ending in a newline is run as checked

- **GIVEN** a qualifying extension whose `server/CheAppleMailMCP` links to an executable inside `server` whose name ends with a newline, and a symbolic link in `server` with the same name without the newline pointing to an executable outside the extension
- **WHEN** the locate-and-run step runs
- **THEN** the executable inside the extension was run and the one outside was never run

##### Example: Manifest name with a trailing newline is not run

- **GIVEN** a qualifying extension directory whose `manifest.json` has `name` equal to `che-apple-mail-mcp` followed by a newline
- **WHEN** the locate-and-run step runs
- **THEN** its binary was never run

##### Example: FIFO manifest does not stall the search

- **GIVEN** a qualifying extension directory whose `manifest.json` is a named pipe with no writer, and `~/bin/CheAppleMailMCP` reporting `6.1.0`
- **WHEN** the locate-and-run step runs
- **THEN** it finishes within 30 seconds and prints the Claude Code report

##### Example: Symlinked Claude Code binary is not run

- **GIVEN** `~/bin/CheAppleMailMCP` is a symbolic link to an executable that records its arguments
- **WHEN** the locate-and-run step runs
- **THEN** that executable was never run and the output says the path is a symbolic link

#### Scenario: Search failure

- **WHEN** the extensions directory exists but cannot be reached, listed or searched
- **THEN** the step reports the search as failed and does not say no install was found

##### Example: Unreadable extensions directory is reported

- **GIVEN** an extensions directory without read permission and no `~/bin/CheAppleMailMCP`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `search-failed` and not `no-install`

##### Example: Untraversable ancestor is reported

- **GIVEN** the `Claude` folder above the extensions directory without search permission, and no `~/bin/CheAppleMailMCP`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `search-failed` and not `no-install`

##### Example: Readable but unsearchable extensions directory is reported

- **GIVEN** an extensions directory with read but without search permission, holding a qualifying entry, and no `~/bin/CheAppleMailMCP`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `search-failed` and not `no-install`

#### Scenario: No install

- **WHEN** neither binary exists
- **THEN** the step says that no install was found

##### Example: Empty home

- **GIVEN** a home directory without either binary
- **WHEN** the locate-and-run step runs
- **THEN** the output says no install was found

#### Scenario: No shell preapproval

- **WHEN** the command's front matter is read
- **THEN** its `allowed-tools` has no `Bash` entry

##### Example: Command does not preapprove Bash

- **GIVEN** `plugin/commands/check-tcc.md`
- **WHEN** its `allowed-tools` line is read
- **THEN** it contains no `Bash`

---
### Requirement: Each grant line names the probe result

Each grant line of the report SHALL carry, in square brackets after the state, a code for the probe's own result: Full Disk Access `granted`, `denied`, `no-mail-data` or `undetermined`; Automation `granted`, `denied`, `not-determined`, `mail-not-running` or `unknown <status>`; Accessibility `granted`, `denied` or `unsupported`. Two results that map to the same state SHALL have different codes, so that a reader can give each its own next step.

#### Scenario: Codes tell apart results with the same state

- **WHEN** two probe results both map to cannot tell
- **THEN** their grant lines carry different codes

##### Example: Unexpected open error is not missing Mail data

- **GIVEN** Full Disk Access `undetermined` in one report and `noMailData` in another
- **WHEN** the reports are built
- **THEN** the Full Disk Access lines read `cannot tell [undetermined]` and `cannot tell [no-mail-data]`

##### Example: Mail not running has its own code

- **GIVEN** Automation `targetNotRunning`
- **WHEN** the report is built
- **THEN** the Automation line reads `cannot tell [mail-not-running]`
