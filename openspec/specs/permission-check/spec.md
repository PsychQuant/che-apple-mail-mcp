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

---
### Requirement: The binary checks every install with --check-installs

The binary SHALL accept the flag `--check-installs`, which SHALL take precedence over every other onboarding flag (`--print-tcc-path`, `--setup`, `--check-fda`, `--version`); the direct-transport commands keep their exact-argument rules. It SHALL print one JSON object and exit 0.

The Claude Code install is `CheAppleMailMCP` in the resolved `~/bin` folder; it SHALL be checked with `lstat`, SHALL NOT be a symbolic link, and SHALL be a regular executable file. A Claude Desktop install is an entry of `~/Library/Application Support/Claude/Claude Extensions/`, read with an error-checked directory read, whose name ends with `.che-apple-mail-mcp`, whose resolved path is a directory directly under the resolved extensions folder, whose `manifest.json`, opened without blocking, is a regular file of at most 1 MB that parses as JSON with a `name` exactly equal to `che-apple-mail-mcp`, and whose `server/CheAppleMailMCP` resolves to a regular executable file inside that folder. An entry that does not meet the name or manifest rules SHALL be skipped. A missing `~/bin`, extensions folder or entry SHALL count as absent; any other error reaching or reading them SHALL be reported as a search failure, and the check SHALL go on with the other entries and installs.

For each install the identity (device, inode, size, and modification and change times as seconds and nanoseconds) SHALL be read with `lstat` when it is resolved; a failed read SHALL make the install an error, never a match. Immediately before running an install the binary SHALL resolve it again and SHALL run it only when the path and identity are the ones first read; otherwise it SHALL report that the binary changed. The window between that check and the spawn is not closed: macOS cannot start an open file descriptor.

Each install's declared version SHALL be read without running it: the Claude Desktop manifest's `version`, and for Claude Code the wrapper's `.CheAppleMailMCP.version` file beside the binary (whitespace trimmed, one leading `v` dropped), read without blocking and without following a final symbolic link. The declared version SHALL be part of what is compared immediately before the run. An install that declares no plain version `x.y.z` SHALL NOT be run and SHALL be reported as not run; an install that declares a version not greater than `6.0.0` SHALL NOT be run and SHALL be reported as needing an update with that version, because a release that old may treat an unknown flag as a request to start the server.

The running binary SHALL report itself in process. Every other install SHALL be run once as `<binary> --version --print-tcc-path` through a supervisor that starts it with `posix_spawn` in a new process group, standard input from `/dev/null`, standard output and standard error in new files capped at 64 KiB while written, and a deadline of 20 seconds on the monotonic clock computed before the spawn. The supervisor SHALL kill the process group when the leader's exit is observed, at the deadline, and when the binary receives an interrupt, termination, hang-up, alarm or quit signal; a signal that arrives before the group exists SHALL be acted on as soon as the group is known, and the binary SHALL then exit with status 130. An outer `alarm` set before the binary was executed survives the exec, which is why the alarm signal is covered. A timeout SHALL be reported apart from the exit status.

An install whose run exits 0 with an empty standard error and one line holding a plain version `x.y.z` not greater than `6.0.0` SHALL be reported as needing an update with that version. An install whose run exits 0 with a report whose `Grants:` section holds each grant once with a state and code pair that `PermissionReport` can produce, and whose `Compose paths:` section holds each compose path once with an availability, SHALL be reported with those values. Any other result SHALL be reported as a failed run with its reason. Every string in the JSON SHALL have control characters (U+0000 to U+001F and U+007F to U+009F), U+2028 and U+2029 escaped.

#### Scenario: The flag selects the install check

- **WHEN** the binary is started with `--check-installs`, alone or together with `--version` or `--print-tcc-path`
- **THEN** the run mode is the install check

##### Example: Check-installs wins over version

- **GIVEN** the arguments `bin --version --check-installs`
- **WHEN** the run mode is parsed
- **THEN** the run mode is the install check, not the version

#### Scenario: Old and new installs

- **WHEN** an install answers `--version --print-tcc-path` with a bare version or with a report
- **THEN** the install is classified from that one run

##### Example: An old binary is reported as needing an update

- **GIVEN** an install that prints `6.0.0` and exits 0
- **WHEN** its run is classified
- **THEN** it needs an update, with version `6.0.0`

##### Example: An install declaring 6.0.0 is not run

- **GIVEN** a Claude Code install whose version file holds `6.0.0`
- **WHEN** the installs are checked
- **THEN** it is not run, and it is reported as needing an update with version `6.0.0`

##### Example: An install without a declared version is not run

- **GIVEN** a Claude Desktop install whose manifest has no `version`
- **WHEN** the installs are checked
- **THEN** it is not run, and it is reported as not run

##### Example: A new binary's report is read

- **GIVEN** an install that prints a complete report with every grant granted and every path available
- **WHEN** its run is classified
- **THEN** it is reported with three granted grants and three available paths

##### Example: A contradictory pair is a failed run

- **GIVEN** an install whose report reads `Accessibility: granted [denied] — x.`
- **WHEN** its run is classified
- **THEN** it is a failed run

#### Scenario: Only the real installs are run

- **WHEN** a candidate is a symbolic link, resolves outside its extension, or does not name this extension
- **THEN** it is not run

##### Example: A symlinked Claude Code binary is not run

- **GIVEN** `~/bin/CheAppleMailMCP` is a symbolic link to an executable that records its arguments
- **WHEN** the installs are checked
- **THEN** that executable was never run and the Claude Code install is reported as a symbolic link

##### Example: A binary resolving outside the extension is not run

- **GIVEN** a qualifying extension whose `server/CheAppleMailMCP` is a symbolic link to an executable outside it that records its arguments
- **WHEN** the installs are checked
- **THEN** that executable was never run and the install is reported as outside its extension

##### Example: A lookalike extension is skipped

- **GIVEN** an entry `local.mcpb.someone.che-apple-mail-mcp-tools` and an entry ending in `.che-apple-mail-mcp` whose manifest names another extension, each with a recording `server/CheAppleMailMCP`
- **WHEN** the installs are checked
- **THEN** neither file was run and no Claude Desktop install is reported

#### Scenario: The file run is the file checked

- **WHEN** the install's file changes after it was resolved, or its identity cannot be read
- **THEN** it is not run

##### Example: A replaced binary is not run

- **GIVEN** an install whose file is replaced at the same path after it was resolved
- **WHEN** it is about to be run
- **THEN** it is reported as changed and the new file was never run

##### Example: An identity read failure is not a match

- **GIVEN** a path whose `lstat` fails
- **WHEN** its identity is read and compared with another failed read
- **THEN** the read is an error and the two are not equal

#### Scenario: The supervisor bounds each run

- **WHEN** a run outlives its deadline, leaves a helper, exits with 124 or writes more than 64 KiB
- **THEN** the outcome reported is the one that happened and no process of its group is left

##### Example: A timeout kills the group

- **GIVEN** a binary that starts a helper and both sleep for a minute, with a deadline of one second
- **WHEN** it is supervised
- **THEN** the outcome is a timeout and the helper no longer exists

##### Example: An outer alarm kills the supervised group

- **GIVEN** the built binary started through `perl -e 'alarm 2; exec ...'` with `--version --check-installs` in a home whose Claude Desktop install declares `6.0.1` and starts a helper, both sleeping for a minute
- **WHEN** the alarm fires while that install runs
- **THEN** the binary exits with status 130 and the helper no longer exists

##### Example: A helper left by an exited leader is killed

- **GIVEN** a binary that starts a helper sleeping for a minute and exits at once
- **WHEN** it is supervised
- **THEN** the outcome is its exit status and the helper no longer exists

##### Example: Exit status 124 is an exit status

- **GIVEN** a binary that exits 124 at once
- **WHEN** it is supervised
- **THEN** the outcome is an exit with status 124, not a timeout

##### Example: Output past 64 KiB is cut

- **GIVEN** a binary that writes 80 KiB to standard output
- **WHEN** it is supervised
- **THEN** its captured output is at most 64 KiB and the run did not end with exit status 0

#### Scenario: Search failures are reported

- **WHEN** the extensions folder or a candidate folder cannot be read
- **THEN** a search failure is reported and other installs are still checked

##### Example: An unreadable extensions folder is a search failure

- **GIVEN** an extensions folder without read permission
- **WHEN** the installs are checked
- **THEN** the result holds a search failure for the extensions folder

##### Example: An unsearchable candidate folder is a search failure

- **GIVEN** a qualifying entry whose folder has no search permission, and a valid Claude Code install
- **WHEN** the installs are checked
- **THEN** the result holds a search failure for that entry and still reports the Claude Code install

##### Example: An empty home has no installs

- **GIVEN** a home folder without `~/bin` or an extensions folder
- **WHEN** the installs are checked
- **THEN** the result has no installs and no search failures

#### Scenario: Output is safe to render

- **WHEN** a path or report holds control characters or Unicode line separators
- **THEN** the JSON escapes them

##### Example: Line separators are escaped in the JSON

- **GIVEN** a result whose reason holds a newline, U+0085 and U+2028
- **WHEN** it is encoded
- **THEN** the JSON text holds none of those characters unescaped

##### Example: The running binary reports itself in process

- **GIVEN** a Claude Code install whose resolved path is the running binary
- **WHEN** the installs are checked
- **THEN** that install is reported from the running process without spawning it

---
### Requirement: The plugin command renders the binary's install check

The plugin command `check-tcc` SHALL run `~/bin/CheAppleMailMCP --version --check-installs` with standard input closed and an outer time limit of 120 seconds, only after checking that the path is a regular executable file that is not a symbolic link and that the wrapper's version file `~/bin/.CheAppleMailMCP.version`, a regular file that is not a symbolic link, holds a plain version `x.y.z` (whitespace trimmed, one leading `v` dropped, at most 32 characters, no leading zeros) greater than `6.0.0`. Otherwise it SHALL NOT run the binary and SHALL print one line starting with `check-tcc:` that says which check failed: a version not greater than `6.0.0` needs an update, and a missing or unreadable version is reported as such. The command SHALL render the table from the JSON fields only; any other output is a check that did not finish. The command SHALL NOT preapprove `Bash` in its `allowed-tools`. The command's own check of `~/bin/CheAppleMailMCP` looks only at the last path component and cannot close the window between its check and the exec; the command SHALL say so.

#### Scenario: The command calls the flag

- **WHEN** the command's call is run against a stub binary
- **THEN** the stub receives `--version --check-installs` with standard input closed

#### Scenario: The command does not run an old binary

- **WHEN** the version file is missing, not plain, or not greater than `6.0.0`
- **THEN** the binary is not run and the command prints a `check-tcc:` line

##### Example: The command does not run a binary that declares 6.0.0

- **GIVEN** a home folder whose version file holds `6.0.0`
- **WHEN** the command's call runs
- **THEN** the binary is not run and the output holds `check-tcc: needs-update:` and `6.0.0`

##### Example: The command does not run a binary without a version file

- **GIVEN** a home folder with `~/bin/CheAppleMailMCP` and no version file
- **WHEN** the command's call runs
- **THEN** the binary is not run and the output holds `check-tcc: no-version:`

##### Example: The command passes both flags with stdin closed

- **GIVEN** a home folder whose `~/bin/CheAppleMailMCP` records its arguments and whether standard input is readable
- **WHEN** the command's call runs
- **THEN** the stub was given `--version --check-installs` once and read nothing from standard input

##### Example: Command does not preapprove Bash

- **GIVEN** `plugin/commands/check-tcc.md`
- **WHEN** its `allowed-tools` line is read
- **THEN** it contains no `Bash`

---
### Requirement: The report's binary line carries no control characters

The `Binary:` line of the `--print-tcc-path` report SHALL show the path with control characters (U+0000 to U+001F and U+007F to U+009F), U+2028, U+2029 and the backslash escaped, so that the report stays one line per field.

#### Scenario: Escaped binary path

- **WHEN** the running binary's path holds a newline
- **THEN** the report's `Binary:` line holds the escape and no line break

##### Example: A newline in the binary path is escaped

- **GIVEN** a report built for the path `/opt/a\nb/CheAppleMailMCP` with a newline in it
- **WHEN** its text is built
- **THEN** the `Binary:` line reads `/opt/a\u{000A}b/CheAppleMailMCP` with the escape written out, and the text has no line starting with `b/`
