## MODIFIED Requirements

### Requirement: The plugin command checks both installs without running an old binary's server

The plugin SHALL provide the command `check-tcc`. Its locate-and-run step SHALL run every binary through a supervisor that starts it in its own process group with standard input closed and its output written to a new file for that run and limited to 64 KB while it is written, waits at most a fixed time measured on a monotonic clock (10 seconds for `--version`, 20 seconds for `--print-tcc-path`), kills the whole process group when the leader exits and when the time is up, and does not wait for any process to close an output pipe.

The step SHALL list the extensions directory `~/Library/Application Support/Claude/Claude Extensions/` with an error-checked directory read. It SHALL consider as the Claude Desktop install only an entry whose name ends with `.che-apple-mail-mcp`, whose resolved path is a directory directly under the resolved extensions directory, whose `manifest.json` parses as JSON with a `name` exactly equal to `che-apple-mail-mcp`, and whose `server/CheAppleMailMCP` resolves, after every symbolic link is followed, to a regular executable file inside that resolved directory; it SHALL NOT run any other file. The Claude Code install is `~/bin/CheAppleMailMCP` when it is a regular executable file that is not a symbolic link; a symbolic link there SHALL be reported and not run.

For each binary the step SHALL run `--version` first and SHALL run `--print-tcc-path` only when `--version` exited with status 0 and its whole output is at most 32 bytes, exactly one line, and a plain version `x.y.z` (decimal numbers without leading zeros, no pre-release or build part) greater than `6.0.0`; otherwise it SHALL report that the binary needs updating, with the version it read or `unreadable`. A `--print-tcc-path` run that exits 0 without a line for each of the three grants and each of the three compose paths SHALL be reported as failed.

When the extensions directory cannot be reached or listed for any reason other than not existing, the step SHALL report the search as failed and SHALL NOT report that no install was found. When no binary is found and no search failed it SHALL say that no install was found. The command SHALL NOT preapprove `Bash` in its `allowed-tools`. When presenting the results, a report that failed or timed out SHALL be shown as `cannot tell` for the three grants and the two paths that need grants; a change in System Settings SHALL be suggested only after the failing server's own `check_fda`, `check_automation` or `check_accessibility` result, following the candidates that tool's guidance names; a granted state SHALL be said to need no permission change; `available` SHALL be shown with the limits the report states (GUI compose also needs Automation for System Events, which is not read; the direct-write draft also needs the opt-in and an eligible call); and the advice for a binary that needs updating SHALL say to update the plugin, which pins the binary version.

#### Scenario: Both installs found

- **WHEN** both binaries exist and are newer than `6.0.0`
- **THEN** the step runs `--print-tcc-path` on each and prints each report under its install's name

##### Example: Both installs reported

- **GIVEN** a home directory holding a Claude Desktop extension binary and `~/bin/CheAppleMailMCP`, both reporting version `6.1.0` and printing a complete report
- **WHEN** the locate-and-run step runs
- **THEN** its output contains both reports, each labelled with its install

#### Scenario: Old binary

- **WHEN** a binary reports a version that is not greater than `6.0.0`
- **THEN** the step does not run `--print-tcc-path` on it and reports that it needs updating

##### Example: 6.0.0 is not run

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.0.0` and records every argument it is given
- **WHEN** the locate-and-run step runs
- **THEN** the binary was never given `--print-tcc-path` and the output says it needs updating

#### Scenario: A version that is not a plain version

- **WHEN** `--version` exits with a non-zero status, prints more than one line or more than 32 bytes, or prints anything other than a plain `x.y.z`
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

#### Scenario: A binary that does not finish, or leaves a helper

- **WHEN** a binary, or a child in its process group, keeps running past the limit or after the binary exits
- **THEN** the step kills the process group and goes on to the next install

##### Example: Hanging helper does not stall the next install

- **GIVEN** the Claude Desktop extension binary starts a child that holds its output open and both sleep for a minute, and `~/bin/CheAppleMailMCP` reports version `6.1.0`
- **WHEN** the locate-and-run step runs
- **THEN** it finishes within 40 seconds, reports the Desktop binary as needing an update with version `unreadable`, and prints the Claude Code report

##### Example: Helper left by an exited leader is killed

- **GIVEN** `~/bin/CheAppleMailMCP` answers `--version` by starting a child that sleeps for a minute and records its process id, prints `6.0.0` and exits
- **WHEN** the locate-and-run step has finished
- **THEN** the recorded child process no longer exists

#### Scenario: A report that is not complete

- **WHEN** `--print-tcc-path` exits 0 without every grant and path line
- **THEN** the step reports the run as failed

##### Example: Exit 0 without a report is run-failed

- **GIVEN** `~/bin/CheAppleMailMCP` reports version `6.1.0` and prints nothing for `--print-tcc-path`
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

##### Example: Manifest name with a trailing newline is not run

- **GIVEN** a qualifying extension directory whose `manifest.json` has `name` equal to `che-apple-mail-mcp` followed by a newline
- **WHEN** the locate-and-run step runs
- **THEN** its binary was never run

##### Example: Symlinked Claude Code binary is not run

- **GIVEN** `~/bin/CheAppleMailMCP` is a symbolic link to an executable that records its arguments
- **WHEN** the locate-and-run step runs
- **THEN** that executable was never run and the output says the path is a symbolic link

#### Scenario: Search failure

- **WHEN** the extensions directory exists but cannot be reached or listed
- **THEN** the step reports the search as failed and does not say no install was found

##### Example: Unreadable extensions directory is reported

- **GIVEN** an extensions directory without read permission and no `~/bin/CheAppleMailMCP`
- **WHEN** the locate-and-run step runs
- **THEN** the output contains `search-failed` and not `no-install`

##### Example: Untraversable ancestor is reported

- **GIVEN** the `Claude` folder above the extensions directory without search permission, and no `~/bin/CheAppleMailMCP`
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
