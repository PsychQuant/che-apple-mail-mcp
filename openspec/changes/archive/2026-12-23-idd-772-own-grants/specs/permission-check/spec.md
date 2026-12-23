## Purpose

The binary chooses at start-up whose permissions it runs with, and its report names the process macOS checks.

## ADDED Requirements

### Requirement: The server uses its own grants only when that loses none

macOS judges Full Disk Access, Accessibility and Automation for the responsible process, which depends on how the session was started. At start-up, before anything is read from standard input, a run that reads grants (the stdio server, `--setup`, `--check-fda`, `--print-tcc-path`, `--check-installs`) SHALL decide whose grants it uses. It SHALL replace its image with the same binary and arguments as its own responsible process, keeping its pid and open descriptors, when another process is responsible for it and one of these holds: `CHE_MAIL_OWN_GRANTS` is `always`; the mode is `--setup` or `--check-installs`, which are about the binary's own grants; or at least one of the three grants is granted to the binary itself and not to the responsible process, every grant the responsible process has is granted to the binary itself, and Automation is granted to the binary itself or known not to be granted to the responsible process. Automation that macOS would still ask about SHALL count as not granted. Automation for System Events SHALL NOT be compared, and the README SHALL say so.

Each of the two sets SHALL be read by a child process that holds none of the server's descriptors and is stopped after a time limit of at most 3 seconds; the child that reads the binary's own states SHALL be its own responsible process and SHALL NOT be started when the responsible process has every grant. A reading made for the wrong one of the two SHALL be discarded. `CHE_MAIL_OWN_GRANTS` accepts `auto` (also when unset or empty), `always` and `never`; `never` SHALL prevent the replacement in every mode, and any other value SHALL be reported on standard error and treated as `auto`. `--check-installs` SHALL start every other install as its own responsible process, so that the report shows that install's own grants and a file found on disk never runs with this binary's; when that is not possible the install SHALL NOT be run and SHALL be reported as a failed run. A run SHALL replace its image at most once. When the responsible process, either set of states or the replacement is not available, the run SHALL continue as it was started. When the binary has a grant the responsible process lacks but would lose another, or Automation could not be read because Mail is closed, the run SHALL say on standard error what to do, and `check_fda`, `check_accessibility` and `check_automation` SHALL repeat it when they report a grant that is not granted.

#### Scenario: Comparing the two sets of grants

- **WHEN** another process is responsible for the server and its grants are incomplete
- **THEN** the server switches to its own grants only when that adds a grant and loses none

##### Example: Gains a permission and loses none

- **GIVEN** the responsible process has only Automation, and the binary has Automation and Accessibility
- **WHEN** the server starts
- **THEN** it switches to its own grants

##### Example: Would lose Full Disk Access

- **GIVEN** the responsible process has Full Disk Access and Automation, and the binary has Automation and Accessibility
- **WHEN** the server starts
- **THEN** it keeps the grants of the responsible process and names Full Disk Access on standard error

##### Example: Mail is closed

- **GIVEN** Mail is not running, the responsible process has nothing else, and the binary has Full Disk Access and Accessibility
- **WHEN** the server starts
- **THEN** it keeps the grants of the responsible process and says to open Mail and reconnect

#### Scenario: Replacing the image

- **WHEN** the binary switches to its own grants
- **THEN** macOS holds the binary itself responsible for the run, which keeps its pid

##### Example: The switch makes the binary its own responsible process

- **GIVEN** `CHE_MAIL_OWN_GRANTS=always` and the argument `--print-tcc-path`
- **WHEN** the binary is started
- **THEN** the report's `Responsible process:` line names the binary and ends with `(this binary)`

## MODIFIED Requirements

### Requirement: The report says whose states it shows

The report SHALL state that its states are the ones macOS gives to this run, that Full Disk Access, Automation and Accessibility are judged for the process macOS holds responsible for the run (often the app that started it, and this binary only when it is its own responsible process), that a server started by Claude Code or Claude Desktop can see different states, and that a running server's own states are read by calling `check_fda`, `check_automation` and `check_accessibility` through that server. The report SHALL NOT state that the responsible process is never this binary. When the responsible process can be read, the report SHALL name its path on a line `Responsible process: <path>`, with control characters escaped as in the binary line, followed by ` (this binary)` when it is the running binary.

#### Scenario: Attribution lines

- **WHEN** the report is built for any states
- **THEN** it contains the attribution of the grants and the pointer to the three `check_*` tools

##### Example: Report names the check tools

- **GIVEN** any combination of states
- **WHEN** the report text is built
- **THEN** it contains `check_fda`, `check_automation` and `check_accessibility`, and does not say that Automation is this binary's own grant

##### Example: Responsible process is not ruled out

- **GIVEN** any combination of states
- **WHEN** the report text is built
- **THEN** the attribution says `this binary only when it is its own responsible process` and the text does not contain `not this binary`

##### Example: Report names the responsible process

- **GIVEN** a responsible process at `/Applications/H\nost`, with a newline in its path
- **WHEN** the report text is built
- **THEN** it has the line `Responsible process: /Applications/H\u{000A}ost`
