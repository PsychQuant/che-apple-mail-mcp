## MODIFIED Requirements

### Requirement: Select Mail access once at server startup

The MCP server SHALL read `CHE_MAIL_APP_ACCESS` once. Absence and the exact value `auto` select local-first access with existing application-dependent operations available. The exact value `never` disables application control. Every other value SHALL fail startup before tool registration with an error naming the setting and supported values without echoing the input, and before the server writes any file, the wrapper's runtime state file included. A tool argument SHALL NOT change this policy. Independent server instances SHALL NOT share mutable policy state.

Production startup, initialization, and tool discovery SHALL NOT request new mail, start an AppleScript, attempt a native identity refresh, open a URL or connect to a mail server. The local index provider SHALL retain its initial open and recovery behavior. Explicit synchronization tools in `auto` SHALL remain available. The internal startup-sync test option SHALL default to false and SHALL be ineffective in `never`.

#### Scenario: Start without any mail applications

- **WHEN** a client initializes and lists tools with the setting absent, set to `auto`, or set to `never`
- **THEN** the server retains the same tool names and MCP access annotations and starts no Mail or transport work
- **AND** an unavailable Envelope Index does not prevent the handshake

#### Scenario: Version warning without a startup sync

- **WHEN** the running binary is older than the version in its local sidecar at startup
- **THEN** the existing restart warning reaches standard error independently of Mail, without an Automation preflight
- **AND** a matching version stays silent and a later mismatch can still trigger the existing one-time warning

##### Example: A newer binary has been installed

- **GIVEN** the running version is `5.0.0` and the adjacent version file contains `99.0.0`
- **WHEN** the server starts in `never`
- **THEN** standard error names the installed version and advises restarting, without calling a script

#### Scenario: Invalid value

- **WHEN** the setting is empty, misspelled or mixed case
- **THEN** the server refuses startup without falling back to a more permissive value

##### Example: Typo in a restricted configuration

- **GIVEN** the environment contains `CHE_MAIL_APP_ACCESS=nevre`
- **WHEN** the server is constructed
- **THEN** the error names `CHE_MAIL_APP_ACCESS`, `auto` and `never`, omits `nevre`, and no tool is registered

##### Example: a refused start leaves no runtime state file
- **GIVEN** the plugin's wrapper starts the server with `CHE_MAIL_APP_ACCESS=nevre`
- **WHEN** the process exits with status 2
- **THEN** `~/bin` holds no `.CheAppleMailMCP.runtime.json` written by that start

#### Scenario: Explicit startup work in the controlled stdio probe

- **WHEN** the test probe requests startup sync in `auto` and blocks its fake runner for six seconds
- **THEN** the existing initialization and shutdown deadlines remain effective
- **AND** in `never` even the explicit startup request does not enter the runner
