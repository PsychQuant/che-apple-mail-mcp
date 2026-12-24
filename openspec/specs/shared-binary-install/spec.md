# shared-binary-install Specification

## Purpose

TBD - created by archiving change 'idd-845-keep-newer-binary'. Update Purpose after archive.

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
