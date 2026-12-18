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

The plugin SHALL provide the command `check-tcc`. Its locate-and-run step SHALL run every binary through a supervisor that starts it in its own process group with standard input closed and its output written to a file, waits at most a fixed time (10 seconds for `--version`, 20 seconds for `--print-tcc-path`), kills the whole process group when the time is up, and does not wait for any process to close an output pipe. The step SHALL consider as the Claude Desktop install only a directory directly under `~/Library/Application Support/Claude/Claude Extensions/` whose name ends with `.che-apple-mail-mcp` and whose `manifest.json` has `name` equal to `che-apple-mail-mcp`, with a regular executable file at `server/CheAppleMailMCP`; it SHALL NOT run any other file. The Claude Code install is the regular executable file `~/bin/CheAppleMailMCP`. For each binary it SHALL run `--version` first and SHALL run `--print-tcc-path` only when `--version` exited with status 0 and printed exactly one line that is a complete Semantic Versioning version (optional prerelease and build metadata) whose major, minor and patch numbers are newer than `6.0.0`; otherwise it SHALL report that the binary needs updating, with the version it read or `unreadable`. When the extensions directory exists but cannot be listed, the step SHALL report the search as failed and SHALL NOT report that no install was found. When no binary is found and no search failed it SHALL say that no install was found. The command SHALL NOT preapprove `Bash` in its `allowed-tools`. When presenting the results, a report that failed or timed out SHALL be shown as `cannot tell` for the three grants and the two paths that need grants; a change in System Settings SHALL be suggested only after the failing server's own `check_fda`, `check_automation` or `check_accessibility` result, following the candidates that tool's guidance names; `available` SHALL be shown with the limits the report states (GUI compose also needs Automation for System Events, which is not read; the direct-write draft also needs the opt-in and an eligible call); and the advice for a binary that needs updating SHALL say to update the plugin, which pins the binary version.

#### Scenario: Both installs found

- **WHEN** both binaries exist and are newer than `6.0.0`
- **THEN** the step runs `--print-tcc-path` on each and prints each report under its install's name

##### Example: Both installs reported

- **GIVEN** a home directory holding a Claude Desktop extension binary and `~/bin/CheAppleMailMCP`, both reporting version `6.1.0`
- **WHEN** the locate-and-run step runs
- **THEN** its output contains both reports, each labelled with its install

#### Scenario: Old binary

- **WHEN** a binary reports a version that is not newer than `6.0.0`
- **THEN** the step does not run `--print-tcc-path` on it and reports that it needs updating

##### Example: 6.0.0 is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.0.0` and records every argument it is given
- **WHEN** the locate-and-run step runs
- **THEN** the binary was never given `--print-tcc-path` and the output says it needs updating

#### Scenario: A version that was not read cleanly

- **WHEN** `--version` exits with a non-zero status, prints more than one line, or prints something that is not a complete version
- **THEN** the step does not run `--print-tcc-path` on that binary

##### Example: Version printed then failure is not run

- **GIVEN** `~/bin/CheAppleMailMCP` prints `6.1.0` for `--version` and then exits with status 3
- **WHEN** the locate-and-run step runs
- **THEN** the binary was only given `--version`

##### Example: Prerelease with build metadata is run

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0-rc.1+build.7`
- **WHEN** the locate-and-run step runs
- **THEN** the binary is given `--print-tcc-path`

##### Example: Malformed version is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports `6.1.0-..`
- **WHEN** the locate-and-run step runs
- **THEN** the binary is not given `--print-tcc-path`

#### Scenario: A binary that does not finish

- **WHEN** a binary, or a child that inherited its output, keeps running past the limit
- **THEN** the step kills it and goes on to the next install

##### Example: Hanging helper does not stall the next install

- **GIVEN** the Claude Desktop extension binary starts a child that holds its output open and both sleep for a minute, and `~/bin/CheAppleMailMCP` reports version `6.1.0`
- **WHEN** the locate-and-run step runs
- **THEN** it finishes within 40 seconds, reports the Desktop binary as needing an update with version `unreadable`, and prints the Claude Code report

#### Scenario: Only the real extension is run

- **WHEN** another extension directory holds a `server/CheAppleMailMCP`
- **THEN** the step does not run it

##### Example: Lookalike extension is not run

- **GIVEN** an extension directory `local.mcpb.someone.che-apple-mail-mcp-tools` and one whose manifest names another extension, each with a `server/CheAppleMailMCP` that records its arguments
- **WHEN** the locate-and-run step runs
- **THEN** neither file was run

#### Scenario: Search failure

- **WHEN** the extensions directory exists but cannot be listed
- **THEN** the step reports the search as failed and does not say no install was found

##### Example: Unreadable extensions directory is reported

- **GIVEN** an extensions directory without read permission and no `~/bin/CheAppleMailMCP`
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
