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

The report SHALL state that its states are the ones macOS gives to this run, that Full Disk Access and Accessibility are judged for the process macOS holds responsible for the run (usually the app that started it, not the binary), that Automation is this binary's own grant, that a server started by Claude Code or Claude Desktop can see different states, and that a running server's own states are read by calling `check_fda`, `check_automation` and `check_accessibility` through that server.

#### Scenario: Attribution lines

- **WHEN** the report is built for any states
- **THEN** it contains the attribution of each grant and the pointer to the three `check_*` tools

##### Example: Report names the check tools

- **GIVEN** any combination of states
- **WHEN** the report text is built
- **THEN** it contains `check_fda`, `check_automation` and `check_accessibility`, and a line saying Automation is this binary's own grant

---
### Requirement: The plugin command checks both installs without running an old binary's server

The plugin SHALL provide the command `check-tcc`. Its locate-and-run step SHALL look for the Claude Desktop extension binary (`server/CheAppleMailMCP` under a `che-apple-mail-mcp` extension directory in `~/Library/Application Support/Claude/Claude Extensions/`) and the Claude Code wrapper binary `~/bin/CheAppleMailMCP`. For each binary found it SHALL read `--version` first, with standard input closed and a time limit, and SHALL NOT run `--print-tcc-path` on a binary whose version is not newer than `6.0.0` or cannot be read, reporting that the binary needs updating instead. Every other binary SHALL be run with `--print-tcc-path`, standard input closed and a time limit. When no binary is found it SHALL say so. The command SHALL present the results as one table with the next step for each state, and SHALL say whose states they are.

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

#### Scenario: No install

- **WHEN** neither binary exists
- **THEN** the step says that no install was found

##### Example: Empty home

- **GIVEN** a home directory without either binary
- **WHEN** the locate-and-run step runs
- **THEN** the output says no install was found
