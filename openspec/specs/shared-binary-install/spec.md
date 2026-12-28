# shared-binary-install Specification

## Purpose

Which server binary runs, and how it gets there, when several Claude Code sessions with different plugin versions share one installation in `~/bin`.

## Requirements

### Requirement: A session never replaces a newer binary with an older one

With an explicit `binary_version` pin, the wrapper SHALL keep an installed version that is a higher `x.y.z` than its pin, run it, download nothing, and name both versions on stderr. An installed version that is lower, missing or not three plain numbers SHALL be replaced by the pin as before. Right before the downloaded file is put in place, the wrapper SHALL look again and drop the download when a newer version was installed meanwhile. When the pin is missing upstream and the last release is older than the installed version, the installed one SHALL be kept. The session-start hook SHALL NOT stop a server whose version the wrapper would keep.

The installed version is the one in the sidecar file. When the last server reported another one, the report made after the binary was last replaced SHALL count, and the sidecar otherwise; two values that are both newer than the pin keep the binary.

Two cases SHALL be decided by their own rules instead. When the wrapper has a marker for this very pin (the pin was missing upstream or failed its checksum), or the last server ran as the stand-in of this pin, the retry rule of the marker applies. When the manifest carries `binary_rollback_from`, installed versions up to and including that one SHALL be replaced by the pin, and later ones kept.

#### Scenario: Sessions with different plugin versions share one binary

- **WHEN** the wrapper of a session starts
- **THEN** the installed version and the pin of that session decide which binary runs

##### Example: which binary runs

| Installed | Pin of the session | Runs |
| --------- | ------------------ | ---- |
| 2.100.0 | 2.99.0 | 2.100.0, nothing downloaded |
| 2.9.0 | 2.99.0 | 2.99.0 |
| no version recorded | 2.99.0 | 2.99.0 |
| 3.0 | 2.99.0 | 2.99.0 |

##### Example: a withdrawn release

- **GIVEN** a plugin with `binary_version` 2.99.0 and `binary_rollback_from` 2.100.0
- **WHEN** 2.100.0 is installed, and in another case 2.100.1
- **THEN** 2.100.0 is replaced by 2.99.0, and 2.100.1 is kept

##### Example: a newer version arrives during the download

- **GIVEN** 2.98.0 is installed and a session whose pin is 2.99.0 is downloading
- **WHEN** another session installs 2.100.0 before the download ends
- **THEN** 2.100.0 stays and runs

##### Example: the pin is missing and the last release is older

- **GIVEN** 2.100.0 is installed, the pin 2.101.0 has no release, and the last release is 2.99.0
- **WHEN** the wrapper starts
- **THEN** 2.100.0 runs, and the missing pin is asked for again after the time of the marker

##### Example: the two records disagree

| Sidecar | Last server | Later on disk | Pin | Runs |
| ------- | ----------- | ------------- | --- | ---- |
| 2.99.0 | 2.100.0 | its report | 2.99.0 | the installed file |
| 2.100.0 | 2.99.0 | the binary | 2.99.0 | the installed file |
| 2.100.0 | 2.99.0 | its report | 2.99.0 | 2.99.0, downloaded |

##### Example: a newer server at session start

- **GIVEN** a running server of version 2.100.0 and a session whose pin is 2.99.0
- **WHEN** the session starts
- **THEN** the server is not stopped

---
### Requirement: A download does not depend on the client that started it

When a binary has to be downloaded, the wrapper SHALL do it in an update process that goes on, installs the verified file and removes its temporary files after the wrapper is ended, also with SIGKILL to the wrapper's process group.

With an installed binary, the wrapper SHALL wait at most 20 seconds for the update process, then start the installed one and name both versions on stderr. With none, it SHALL wait until the update process ends, and exit with an error when nothing was installed.

One update process SHALL work at a time; another one SHALL wait for it and then decide again. When the pin is installed by then, it SHALL download nothing. When an update for the same pin failed since its wrapper started, and a binary is installed, it SHALL keep that binary and leave the next attempt to a later start. An update process that was killed SHALL NOT stop a later one. Where the lock cannot be used, the update SHALL go on without it, because every install is one rename of a verified file.

A start after an update that was finished in the background SHALL run the new binary without another download. For a binary that an update process installed and that is still in place, the version it recorded SHALL count, and the pin it stands in for, whatever a server reported. While an update process is at work, the session-start hook SHALL NOT stop a server.

An update process SHALL remove the temporary files of this wrapper in the install folder that are older than one day. A name counts as temporary when it ends in six letters or digits that are not all letters of one case.

#### Scenario: A client starts the wrapper while the pin is not installed

- **WHEN** the wrapper starts and its pin has to be downloaded
- **THEN** the binary is installed whether or not the client waits for it

##### Example: the client gives up during the download

| Installed | What the client does | Afterwards |
| --------- | -------------------- | ---------- |
| 2.98.0 | SIGKILL during the download of 2.99.0 | 2.99.0 is installed, no temporary file |
| nothing | SIGKILL during the download of 2.99.0 | 2.99.0 is installed, no temporary file |

##### Example: a download that takes long

- **GIVEN** 2.98.0 is installed and the pin is 2.99.0
- **WHEN** the download is not done after the waiting time
- **THEN** 2.98.0 runs in this session, the session-start hook leaves it alone, and the next start runs 2.99.0 without another download

##### Example: two versions are asked for

- **GIVEN** 2.98.0 is installed and an update process is downloading 2.99.0
- **WHEN** a session with the pin 2.99.1 starts, and starts 2.98.0 after its waiting time
- **THEN** 2.99.1 is installed after 2.99.0

##### Example: three sessions start together

| Download | Requests for the binary | All three run |
| -------- | ----------------------- | ------------- |
| works | 1 | 2.99.0 |
| fails with HTTP 503 | 1 | 2.98.0, the installed one |

<!-- @trace
source: idd-913-download-outlives-client
updated: 2026-12-28
code:
  - plugin/hooks/session-start.sh
  - plugin/bin/che-apple-mail-mcp-wrapper.sh
-->