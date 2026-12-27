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

- **WHEN** the binary is started with neither `--print-tcc-path` nor `--check-installs`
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

---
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

The home folder SHALL be `$HOME` when its first byte is `/` (the home the wrapper and the plugin command use), otherwise the user's home directory. The Claude Code install is `CheAppleMailMCP` in the resolved `~/bin` folder; the folder SHALL be opened without following a link and the file's identity read through that descriptor without following a link; the file SHALL NOT be a symbolic link and SHALL be a regular executable file. A Claude Desktop install is an entry of `~/Library/Application Support/Claude/Claude Extensions/`, read with an error-checked directory read, whose name ends with `.che-apple-mail-mcp`, whose resolved path is a directory directly under the resolved extensions folder, whose `manifest.json`, opened without blocking, is a regular file of at most 1 MB that parses as JSON with a `name` exactly equal to `che-apple-mail-mcp`, and whose `server/CheAppleMailMCP` is a regular executable file reached from that folder by descriptors that never follow a link: the extension folder opened with `O_NOFOLLOW`, `server` opened from it as a folder with `O_NOFOLLOW`, and the binary's identity read from `server` with `AT_SYMLINK_NOFOLLOW`. A `server` or binary that is a symbolic link SHALL NOT be run, even if it would resolve inside the extension. An entry that does not meet the name or manifest rules SHALL be skipped. A missing `~/bin`, extensions folder or entry SHALL count as absent, but one that exists as a symbolic link that cannot be resolved SHALL be a search failure; any other error reaching or reading them SHALL be reported as a search failure, and the check SHALL go on with the other entries and installs; an error while the extensions folder is being read SHALL be a search failure and the entries read before it SHALL still be checked. Paths SHALL be compared as bytes, never as text with canonical equivalence: the folder of an entry is directly under the extensions folder when the bytes up to its last `/` equal the folder's, and a binary is inside its extension when its bytes start with the folder's bytes followed by `/`. A resolved path or an entry name that is not valid UTF-8 SHALL NOT be decoded with replacement characters; a resolved path that is not valid UTF-8 is a search failure, and so are entry names ending in `.che-apple-mail-mcp` that are not valid UTF-8.

For each install the identity (device, inode, size, and modification and change times as seconds and nanoseconds) SHALL be read with `lstat` when it is resolved; a failed read SHALL make the install an error and SHALL NOT establish a match (only identities that were read are compared). Immediately before running an install the binary SHALL resolve it again and SHALL run it only when the path and identity are the ones first read, and the path that will be executed, opened in one lookup that refuses a symbolic link in any component (`O_NOFOLLOW_ANY`), is that file by `fstat` identity; otherwise it SHALL report that the binary changed. The window between that check and the spawn is not closed: macOS cannot start an open file descriptor.

Whether another install is run SHALL depend only on evidence read from its executable: the binary SHALL open the file without following a final symbolic link and without blocking, check with `fstat` that it is the file whose identity was read, and run it only when the file, of which at most 512 MB is read (no read asks for more than one byte past that budget, and a file that grows past it while it is read is not run), contains the capability marker `che-apple-mail-mcp/check-installs/1`, which every binary that has `--check-installs` compiles in and prints in its JSON. A file without the marker SHALL NOT be run and SHALL be reported as needing an update; a file that cannot be read or is not the one resolved SHALL NOT be run and SHALL be reported as not run. A declared version (the Claude Desktop manifest's `version`, or the wrapper's `.CheAppleMailMCP.version`) is not evidence, because the wrapper replaces the binary and that file separately; it SHALL only be shown, and only when it is a plain version `x.y.z`: the manifest's value exactly, the sidecar's after trimming leading and trailing ASCII whitespace (space, tab, line feed, vertical tab, form feed, carriage return) and dropping one leading `v`, the whole sidecar read (at most 64 bytes).

The running binary SHALL report itself in process only when the identity of its file, read when the check starts (after the signal handling is set up), is the identity found for the install at the same path, and the install, resolved again after the readings were taken, is still that file; otherwise the install SHALL be reported as changed. The window between the exec of the running binary and that first read is not closed. Every other install SHALL be run once as `<binary> --version --print-tcc-path` through a supervisor that starts it with `posix_spawn` in a new process group, standard input from `/dev/null`, standard output and standard error in files the binary created through the private folder's descriptor on descriptors above 2, unlinked through that descriptor (only the files it created, as `openat` reported, even when moving the descriptor above 2 failed; each removal attempted on its own; one that fails means the install is not run) and keeps open (read back through those descriptors, never reopened by path), a soft file-size limit of 64 KiB inherited by the child (a stricter inherited limit is kept, a limit that cannot be read or set means the install is not run, and a child can raise its own soft limit, so the read back is also bounded), and a deadline of 20 seconds on the monotonic clock computed before the identity check; the identity check SHALL be made again after the spawn is prepared, outside the lock (it does filesystem work, and a signal handler never waits on it), and the deadline SHALL be checked under the lock right before `posix_spawn`, so an install whose identity changed or whose deadline passed during preparation is not started; the outcome of a run SHALL be the exit or signal observed by `waitid`, so a later failure to reap does not turn it into a timeout; an exit first observed after the deadline SHALL be reported as a timeout, the clock being read together with the `waitid` observation. The supervisor SHALL kill the process group when the leader's exit is observed, at the deadline, and when the binary receives an interrupt, termination, hang-up, alarm or quit signal. Those five signals SHALL be handled by one owner: each is ignored at the process level only after its dispatch source has finished registering, and they are delivered to a handler on one serial queue that takes the same lock the supervisor holds while it checks the deadline, spawns and publishes the group, while it observes the leader with `waitid`, and while it kills the group and takes the number back; the handler kills the published group, if any, and the binary exits with status 130. The group number SHALL be published only while the leader is unreaped; when the leader can no longer be waited for, the number SHALL be taken back in the same critical section as that observation, the group SHALL NOT be signalled, and the run SHALL be reported as failed. Other signals keep their default action. The binary SHALL reset `SIGCHLD` to its default action, so an ignored `SIGCHLD` inherited from the caller cannot make children be reaped automatically.

Capture files are created without the lock, so a handled signal can end the check at once while they are being created and leave the private capture folder behind, with the empty capture files when it arrives between creating and unlinking them. A handled signal cannot interrupt the `posix_spawn` call itself: the handler waits for it to return, then kills the new group, so an outer time limit can be exceeded by a `posix_spawn` that stalls. No executable check: these sentences above have no test, because the state they cover cannot be produced reliably from a test: a signal that arrives while no child is being started or before a source finishes registering, or on another thread while the group is taken back; a leader that can no longer be waited for; a file-size limit that cannot be read or set; a capture file or folder that cannot be removed; a `stat` that fails after `realpath` succeeded; a folder read that stops with an error; a component swapped for a link between `realpath` and the descriptor walk; an exit first observed after the deadline; and a path that is not valid UTF-8 (APFS does not store such names). An outer `alarm` set before the binary was executed survives the exec, which is why the alarm signal is covered. A timeout SHALL be reported apart from the exit status.

An install whose run exits 0 with a report whose first line names a plain version, whose `Grants:` and `Compose paths:` headers each appear once, whose `Grants:` section holds each grant once and whose `Compose paths:` section holds each compose path once SHALL be reported with that version and those values only when the codes are ones `PermissionReport` prints (an unknown Automation status in its canonical decimal form) and the states and path availabilities are exactly the ones `PermissionReport` prints for those codes. Any other result SHALL be reported as a failed run with its reason. Every string in the JSON SHALL have control characters (U+0000 to U+001F and U+007F to U+009F), U+2028 and U+2029 escaped.

#### Scenario: The flag selects the install check

- **WHEN** the binary is started with `--check-installs`, alone or together with `--version` or `--print-tcc-path`
- **THEN** the run mode is the install check

##### Example: Check-installs wins over version

- **GIVEN** the arguments `bin --version --check-installs`
- **WHEN** the run mode is parsed
- **THEN** the run mode is the install check, not the version

#### Scenario: Old and new installs

- **WHEN** an install answers `--version --print-tcc-path`
- **THEN** the install is classified from that one run

##### Example: A newer declaration beside a binary without the marker is not run

- **GIVEN** a Claude Desktop install whose manifest declares `6.0.1` and whose binary does not contain the marker
- **WHEN** the installs are checked
- **THEN** the binary was never run, and the install needs an update with version `6.0.1`

##### Example: A binary with the marker is run whatever it declares

- **GIVEN** a Claude Desktop install whose manifest has no `version` and whose binary contains the marker and prints a report for `6.1.0`
- **WHEN** the installs are checked
- **THEN** it was run once with `--version --print-tcc-path` and is reported as checked with version `6.1.0`

##### Example: A declared version is parsed strictly

- **GIVEN** the manifest values `v6.0.1`, `6.0.1` followed by a newline and `6.0. 1`, and the sidecar texts `6.0. 1` and `  v6.0.1` followed by CR LF
- **WHEN** they are parsed
- **THEN** the manifest values and the first sidecar give no version, and the second sidecar gives `6.0.1`

##### Example: A new binary's report is read

- **GIVEN** an install that prints a complete report with every grant granted and every path available
- **WHEN** its run is classified
- **THEN** it is reported with three granted grants and three available paths

##### Example: A contradictory pair is a failed run

- **GIVEN** an install whose report reads `Accessibility: granted [denied] — x.`
- **WHEN** its run is classified
- **THEN** it is a failed run

##### Example: A repeated section header is a failed run

- **GIVEN** a complete report with a second `Grants:` header before its Accessibility line
- **WHEN** its run is classified
- **THEN** it is a failed run

##### Example: A path that the grants cannot give is a failed run

- **GIVEN** a report with Accessibility denied whose `GUI compose` line reads `available`, and one whose `open_mailto` line reads `not available`
- **WHEN** each run is classified
- **THEN** both are failed runs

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

##### Example: An extension entry resolving outside the extensions folder is not run

- **GIVEN** an entry of the extensions folder that is a symbolic link to a valid extension folder outside it, with a recording binary
- **WHEN** the installs are checked
- **THEN** the binary was never run and the install is reported as not run, outside the extensions folder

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
- **THEN** the read is an error and no identity is compared

#### Scenario: The supervisor bounds each run

- **WHEN** a run outlives its deadline, leaves a helper, exits with 124 or writes more than 64 KiB
- **THEN** the outcome reported is the one that happened and no process of its group is left

##### Example: A timeout kills the group

- **GIVEN** a binary that starts a helper and both sleep for a minute, with a deadline of one second
- **WHEN** it is supervised
- **THEN** the outcome is a timeout and the helper no longer exists

##### Example: An alarm kills the supervised group

- **GIVEN** the built binary checking a home whose Claude Desktop install starts a helper and waits for it, and the helper has written its process number
- **WHEN** the check receives SIGALRM
- **THEN** the binary exits with status 130 and the helper no longer exists

##### Example: An inherited alarm ends the check with status 130

- **GIVEN** the built binary started through `perl -e 'alarm 2; exec ...'` with `--version --check-installs`, checking an install that sleeps for a minute
- **WHEN** the alarm set before the exec fires
- **THEN** the binary exits with status 130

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
- **THEN** its captured output is exactly 64 KiB, the binary was started, and the run did not end with exit status 0

##### Example: A closed standard input does not take the capture

- **GIVEN** the built binary started through `perl -e 'close STDIN; exec ...'` with `--version --check-installs` in a home whose Claude Desktop install carries the marker and prints a complete report
- **WHEN** the installs are checked
- **THEN** the Claude Desktop install is reported as checked

##### Example: A stricter inherited limit is kept

- **GIVEN** a soft file-size limit of 1024 bytes in the checking process, and a binary that writes 8 KiB
- **WHEN** it is supervised
- **THEN** its captured output is 1024 bytes and the checking process's limit is unchanged afterwards

##### Example: A precheck that outlives the deadline starts nothing

- **GIVEN** a deadline of 0.2 seconds and an identity check that takes 0.4 seconds
- **WHEN** a binary that records its runs is supervised
- **THEN** the outcome is a timeout and the binary never ran

##### Example: The capture leaves nothing on disk

- **GIVEN** a binary that writes one line to standard output and one to standard error
- **WHEN** it is supervised
- **THEN** both lines are captured and no capture folder is left in the temporary folder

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

##### Example: A dangling search root is a search failure

- **GIVEN** a home whose `~/bin` and extensions folder are symbolic links to nowhere
- **WHEN** the installs are checked
- **THEN** the result holds a search failure for each and no installs

##### Example: Paths are compared as bytes

- **GIVEN** an extension folder spelled with a composed `é` and a binary path spelled with `e` and a combining acute
- **WHEN** the binary is checked to be inside the folder
- **THEN** it is not inside, although the two spellings are equal as Swift strings; and the parent of `/root/` followed by a combining acute and `x` is `/root`

##### Example: A name that is not UTF-8 is not decoded

- **GIVEN** the name bytes `a`, `0xFF`, `b`
- **WHEN** they are decoded
- **THEN** there is no name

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

##### Example: The marker is found across a read boundary

- **GIVEN** a file whose marker starts five bytes before the end of the first read
- **WHEN** it is scanned
- **THEN** the marker is found

##### Example: A running binary replaced while another install runs is reported as changed

- **GIVEN** a Claude Code install that is the running binary, and a Claude Desktop install whose run replaces the Claude Code file
- **WHEN** the installs are checked
- **THEN** the Claude Code install is reported as changed and not in process

##### Example: A running binary replaced while its readings are taken is reported as changed

- **GIVEN** a Claude Code install that is the running binary, replaced while the running binary takes its readings
- **WHEN** the installs are checked
- **THEN** the install is reported as changed without grants

##### Example: A symlinked server folder is not run, even inside the extension

- **GIVEN** a qualifying extension whose `server` is a symbolic link to a folder inside the same extension holding a recording binary
- **WHEN** the installs are checked
- **THEN** the binary was never run and the install is reported as not run

##### Example: A server folder replaced by a link to the moved original is not run

- **GIVEN** a Claude Desktop install whose `server` folder is moved out of the extension and replaced by a symbolic link to it, after `server` is opened and before the binary's identity is read during the recheck
- **WHEN** the install is about to be run
- **THEN** it is reported as changed and the binary was not run, although it is the same file

##### Example: The home is the one the wrapper uses

- **GIVEN** `HOME` set to `/tmp/somewhere`, then to a relative path, then unset
- **WHEN** the home folder is chosen
- **THEN** it is `/tmp/somewhere`, then the user's home directory twice

##### Example: A server folder replaced after it is opened is not run

- **GIVEN** a Claude Desktop install whose `server` folder is renamed and replaced by a symbolic link to an outside folder holding a recording binary, after `server` is opened and before the binary's identity is read during the recheck
- **WHEN** the install is about to be run
- **THEN** it is reported as changed and the outside binary was never run

##### Example: A looser limit is restored after the run

- **GIVEN** a soft file-size limit of 10 MB in the checking process, and a binary that writes 80 KiB
- **WHEN** it is supervised
- **THEN** its captured output is 64 KiB and the checking process's limit is 10 MB again afterwards

##### Example: A replaced running binary is reported as changed

- **GIVEN** a Claude Code install whose file was replaced after the check read its identity
- **WHEN** the installs are checked with that identity
- **THEN** the install is reported as changed and is neither reported in process nor run

##### Example: The running binary reports itself in process

- **GIVEN** a Claude Code install whose resolved path is the running binary
- **WHEN** the installs are checked
- **THEN** that install is reported from the running process without spawning it

---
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
