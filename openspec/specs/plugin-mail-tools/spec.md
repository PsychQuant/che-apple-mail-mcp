# plugin-mail-tools Specification

## Purpose

How a command of the plugin runs a command-line tool of the server binary that the plugin downloads, and what happens when the installed binary does not have that tool (#900).

## Requirements

### Requirement: The plugin runs a tool of the server binary only when the binary has it

A command of the plugin that needs a tool of the server binary SHALL call it through `scripts/mail-tool.sh --NAME [ARGUMENT...]`. The script SHALL run `~/bin/CheAppleMailMCP` only when that path itself is a regular file that can be read and run, not a symbolic link, that contains the marker `che-apple-mail-mcp/NAME/1` with no further digit; otherwise it SHALL run nothing, name the reason on standard error after `MAIL_TOOL_UNAVAILABLE:` and exit with 69. It SHALL pass the arguments unchanged, close the standard input and end with the status of the tool. A name with anything but lower-case letters and hyphens, or no name, SHALL exit with 64.

#### Scenario: A binary without the tool

- **WHEN** the binary is missing, is no regular executable file, or does not contain the marker of the tool
- **THEN** nothing is run, the message says what is wrong, and the status is 69

##### Example: No binary, or one of an earlier version

- **GIVEN** a home without the binary, or with one that holds only the marker of another tool or of another version of this tool
- **WHEN** `mail-tool.sh --draft-review prepare` is run
- **THEN** the status is 69 and the binary was not started

##### Example: A path that is no plain file

- **GIVEN** a binary with the marker that is not executable, or a symbolic link to such a binary
- **WHEN** `mail-tool.sh --draft-review` is run
- **THEN** the status is 69 and the binary was not started

#### Scenario: A binary with the tool

- **WHEN** the binary contains the marker
- **THEN** it is run with the same arguments, without a standard input, and its status is returned

##### Example: Arguments and status

- **GIVEN** a binary with the marker that ends with 2
- **WHEN** `mail-tool.sh --draft-review compare` is run with arguments that hold spaces, shell characters or nothing
- **THEN** the binary gets each argument as it was written, and the status is 2
