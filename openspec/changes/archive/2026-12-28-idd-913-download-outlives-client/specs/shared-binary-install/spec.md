## ADDED Requirements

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
