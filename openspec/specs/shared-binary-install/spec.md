# shared-binary-install Specification

## Purpose

TBD - created by archiving change 'idd-845-keep-newer-binary'. Update Purpose after archive.

## Requirements

### Requirement: A session never replaces a newer binary with an older one

With an explicit `binary_version` pin, the wrapper SHALL keep an installed version that is a higher `x.y.z` than its pin, run it, download nothing, and name both versions on stderr. An installed version that is lower, missing or not three plain numbers SHALL be replaced by the pin as before. The session-start hook SHALL NOT stop a server whose version the wrapper would keep.

Two cases SHALL be decided by their own rules instead. When the wrapper has a marker for this very pin (the pin was missing upstream or failed its checksum), the retry rule of the marker applies. When the manifest carries `binary_rollback_from`, installed versions up to and including that one SHALL be replaced by the pin, and later ones kept.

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

##### Example: a newer server at session start

- **GIVEN** a running server of version 2.100.0 and a session whose pin is 2.99.0
- **WHEN** the session starts
- **THEN** the server is not stopped
