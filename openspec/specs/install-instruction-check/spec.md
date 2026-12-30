# install-instruction-check Specification

## Purpose

How the documented installation of the plugin is checked: the plugins that the README installs are still listed in the marketplaces it names, and no installation command stands in the README in a form that the check does not read. The rules are Swift code in the `Tools` package (#900).

## Requirements

### Requirement: Documented plugins are confirmed in their marketplaces

`ReleaseTool check-install` SHALL read the fenced installation commands of the README and SHALL pass only when each `claude plugin install PLUGIN@MARKETPLACE` names a plugin that is listed exactly once in the marketplace of that name, and that marketplace was added above it by `claude plugin marketplace add`. The name of a marketplace SHALL be the one its `.claude-plugin/marketplace.json` states. An accepted command SHALL stand on one line of a fence whose language is empty, `bash`, `sh`, `shell`, `zsh`, `console` or `shellsession`, may start with a `$` prompt, may be written `/plugin …`, and may end with a comment; a source SHALL be `OWNER/REPO` or `https://github.com/OWNER/REPO` with or without `.git`. The check SHALL NOT run a command of the README.

#### Scenario: Every documented plugin is in the marketplace it names

- **WHEN** the README adds a marketplace and installs a plugin from it
- **THEN** the check passes only if the manifest of that repository states the name and lists the plugin

##### Example: A listed plugin

- **GIVEN** a README that adds `other/aggregator` and installs `mail@external`, and a manifest named `external` that lists `mail`
- **WHEN** it is checked
- **THEN** the manifest of `other/aggregator` is read and `mail@external via other/aggregator` is resolved

##### Example: A plugin that is gone

- **GIVEN** the same README, and a manifest without `mail`, or named `renamed`, or an install line above the line that adds the marketplace
- **WHEN** it is checked
- **THEN** it is refused, and the message names the plugin or the marketplace

---
### Requirement: Installation commands are recognized in other forms and refused

A line that holds an installation command in a form the check does not accept SHALL be refused and SHALL NOT be skipped: in a fence, with options, redirections, operators, wrappers, continued lines, quotes that do not pair, or in a fence of another language; outside a fence, in any form. In a fence the line SHALL be read as shell words. Outside a fence it SHALL be read as one sequence of words in which the program, `plugin`, and `install` or `marketplace add` follow each other with only options and up to 8 words of their values, expansions or redirections between them; quote characters and backticks SHALL NOT end the sequence, and the number of apostrophes in a line SHALL NOT change the answer. A README with control characters other than tab and line end, with a line over 64 KiB or over 1 MiB in all SHALL be refused.

#### Scenario: A command in another form is refused

- **WHEN** a README that passes gets a line with an installation command in another form
- **THEN** the check fails

##### Example: A fenced command

- **GIVEN** `claude plugin >/dev/null install removed@external`, `claude --debug plugin install removed@external`, `sh -c "(claude plugin install removed@external)"` and the same words over two lines with a backslash
- **WHEN** one of them is added in a shell fence
- **THEN** the README is refused

##### Example: A command in the text

- **GIVEN** `claude plugin install removed@external`, `/plugin marketplace add other/removed` and the same commands with options, substitutions, quoted parts and code spans
- **WHEN** one of them stands outside a fence, also behind a quote mark, a list mark, an HTML tag or an apostrophe
- **THEN** the README is refused

#### Scenario: Prose about plugins passes

- **WHEN** a sentence outside a fence uses the words of a command without being one
- **THEN** the check passes

##### Example: The words of a command in a sentence

- **GIVEN** "Claude Code's plugin list shows it; to install the plugin again is not needed." with none, one or two apostrophes more
- **WHEN** it is added to a README that passes
- **THEN** the README passes

---
### Requirement: What cannot be found out never passes

The check SHALL exit 0 only when every plugin is confirmed, 1 when the README or a marketplace is wrong, and 2 when that could not be found out; it SHALL print the resolved lines only on exit 0. A manifest whose name, plugin list or needed entry cannot be read SHALL count as not found out. A download SHALL use HTTPS only, SHALL be limited to 1 MiB, 10 seconds an attempt and three attempts, and all downloads together to 90 seconds; HTTP 404 and 410 SHALL count as wrong at once, and 403, 408, 425, 429, 500, 502, 503, 504 and failures of the network SHALL be tried again.

#### Scenario: What could not be found out is no pass

- **WHEN** a marketplace cannot be read
- **THEN** the check fails and says whether it is wrong or unknown

##### Example: The exit codes

- **GIVEN** a server that answers with the manifest, with HTTP 404, or with a manifest without a name
- **WHEN** `ReleaseTool check-install` runs
- **THEN** it exits 0, 1 with `INSTALL_RESOLUTION_INVALID`, and 2 with `INSTALL_RESOLUTION_UNCERTAIN`; only the first prints a resolved line

##### Example: A network that fails

- **GIVEN** three answers in a row that are HTTP 429, timeouts, or curl failures
- **WHEN** a manifest is downloaded
- **THEN** the result is uncertain and there is no fourth attempt

---
### Requirement: The checkout stands for its own repository only

With `--checkout-repo OWNER/REPO` the manifest of that repository SHALL come from the checkout, compared without regard to case, and every other repository SHALL still be read from GitHub. Without the option every repository SHALL be read from GitHub. GitHub Actions SHALL give the option on pull requests only.

#### Scenario: A pull request reads its own marketplace from the checkout

- **WHEN** a pull request renames a plugin in the README and in its own marketplace together
- **THEN** the check passes before the change is published

##### Example: A coordinated rename

- **GIVEN** a README that installs `new@new-market` from `owner/self`, and a checkout manifest that lists it
- **WHEN** the check runs with `--checkout-repo Owner/Self`, and without the option
- **THEN** it passes with it, and reads `owner/self` from GitHub and fails without it
