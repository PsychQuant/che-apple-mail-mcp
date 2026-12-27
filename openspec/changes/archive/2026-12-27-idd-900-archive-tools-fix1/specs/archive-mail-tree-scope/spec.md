## MODIFIED Requirements

### Requirement: One confirmation and one report cover the tree

A run over the tree SHALL show at most one preview, with the thresholds of a single-target run applied to all candidates together. `confirmation: skip` SHALL skip that preview only when the user has adopted it for every target that would be written to, the root included. `--no-confirm` SHALL skip it only when the user gave the flag to `/archive-mail`; `/archive-mail-tree` SHALL NOT take the flag. The report SHALL say when the flag skipped the preview. The preview and the report SHALL list the number of messages for each target, the messages that stay in an intake with the reason, and each skipped target with its reason and the number of withheld messages. A run that stops before the plan was made SHALL say that this number was not determined.

Once the snapshot has succeeded, the run SHALL give the report however it ends: with mail written, with nothing to write, after the user cancels, or after a later step stops it. When the target the user stands in is skipped, the preview and the report SHALL say so first, with the reason and the place that describes the repair. A report that names a skipped target SHALL say that the number of withheld messages is a lower bound, that mail which belongs to that target only through thread expansion can go to another target, and that mail already archived there can be archived again elsewhere when neither its index nor its Markdown can be read.

#### Scenario: Seven messages for three targets

- **WHEN** a run finds seven new messages for three targets
- **THEN** one preview lists the count of each target and asks once

#### Scenario: One small target skips confirmation

- **WHEN** seven new messages go to three targets and only one of them has `confirmation: skip`
- **THEN** the preview is shown

#### Scenario: A quiet run with a broken target

- **WHEN** a run finds no new mail and child A is skipped
- **THEN** the report lists every target with zero messages and names A with the reason

#### Scenario: The skipped target is the one the user stands in

- **WHEN** `/archive-mail` runs without arguments in child A, whose index cannot be read
- **THEN** the first line of the report says that A received nothing, why, and where the repair is described

#### Scenario: The flag that skips the preview

- **WHEN** `/archive-mail --no-confirm` runs in a registered target and finds seven new messages
- **THEN** no preview is shown and the report names the flag, while `/archive-mail-tree <target-id> --no-confirm` stops and says that the command has no flags

### Requirement: A run with a filter keeps its own routing and authorisation

In a run with a filter, a target SHALL count as matched only when a confirmed classification rule selects the message, and a message without one SHALL stay in the intake of the root. A filter hit or a shared display name SHALL NOT decide the destination by itself. The run SHALL obtain authorisation for the mail and its destinations before it writes, and an approval for one workspace SHALL NOT extend to another. It SHALL ask about every destination outside the current target, whatever the number of messages, and neither `--no-confirm` nor another condition that skips a confirmation SHALL cover such a destination. The intake of the root, which every message passes through on its way, SHALL NOT count as a destination; the preview SHALL name it.

#### Scenario: Destinations of a run with a filter

- **WHEN** `/archive-mail person@example.invalid` finds two messages and the configuration of a sibling target selects one of them
- **THEN** the user is asked and nothing is written to the sibling before that destination is authorised, also with `--no-confirm`

### Requirement: An unreadable target is left out together with its mail

A run over the tree SHALL call `--archive-registry` with `--skip-unreadable`; a run with a filter SHALL NOT, so that any unreadable target stops it.

With `--skip-unreadable`, `--archive-registry` SHALL leave out a target other than the root whose index or registered folders cannot be read, or whose index has an entry that is not valid, SHALL name it in `skipped_targets`, and SHALL keep the other targets. A skipped target SHALL NOT be searched or written to. The reason SHALL be a fixed code and the name of the field, without text of the index and without a path. An index or a configuration that is not a regular file SHALL count as unreadable and SHALL NOT be opened. An index folder that cannot be listed SHALL count as an unreadable index. A key that no text can hold SHALL NOT count as a Message-ID.

A new message SHALL be planned as `withheld`, and SHALL NOT be written to any target, when a skipped target matches it, when the index of a skipped target can still be parsed and lists its Message-ID, with or without the angle brackets, or when its destination is a skipped target. A Message-ID found in the Markdown files of a skipped target SHALL count as matched by that target.

The command SHALL fail when the root cannot be read or when the configuration file of any target cannot be read. A run over the tree SHALL also stop when a configuration cannot be parsed, and when it needs the `threads.json` of a target that is not skipped and that file is damaged; it SHALL name the target. It SHALL NOT read the `threads.json` of a skipped target for this.

Without the flag, any unreadable target SHALL fail the command before anything is written, a registered folder that cannot be listed included, and the output SHALL have no field about skipped targets.

#### Scenario: A broken child index

- **WHEN** the index of child A is not valid JSON and `plan --skip-unreadable` receives one message matched by A and one matched by B
- **THEN** the first is `withheld` with A named, the second is captured for B, and `skipped_targets` lists A with the reason

##### Example: planned actions with target A skipped

| Matched targets | In the history of a readable target | In the index of A, which still parses | Action |
| --- | --- | --- | --- |
| A | no | no | `withheld` |
| A, B | no | no | `withheld` |
| B | no | no | `capture` to B |
| B | no | yes | `withheld` |
| A | yes | yes | `already_archived` |
| two children of A | no | no | `withheld` |

#### Scenario: A child folder without permission

- **WHEN** the index folder or the `output_dir` of child A cannot be read for lack of permission
- **THEN** A is skipped, `match` still answers for the other targets, and `execute` distributes their mail

#### Scenario: Hostile text in a broken index

- **WHEN** the index of child A holds random damage or text that a sender chose
- **THEN** the command succeeds with A either read or skipped, and the reason is one of the fixed codes

#### Scenario: The root or a configuration file is unreadable

- **WHEN** the root index is missing, or the configuration file of child A is missing or cannot be read
- **THEN** the command fails even with `--skip-unreadable`

#### Scenario: An unreadable target in a run with a filter

- **WHEN** `/archive-mail person@example.invalid` runs in a tree with an unreadable target
- **THEN** the run stops and nothing is written, also when the only damage is a folder that cannot be listed

#### Scenario: A key without angle brackets in the index of a skipped target

- **WHEN** the index of the skipped target A has the key `id@example.invalid` and target B matches the message `<id@example.invalid>`
- **THEN** the message is `withheld` with A named

#### Scenario: A damaged thread index

- **WHEN** a run over the tree needs the known participants of target B and the `threads.json` of B is damaged
- **THEN** the run stops and names B, while a damaged `threads.json` of a skipped target does not stop it

#### Scenario: A target that is repaired during the search

- **WHEN** the snapshot skipped A, A is repaired while the other targets are searched, and the plan no longer skips A
- **THEN** the run starts again with a new snapshot, because A was not searched

### Requirement: One unreadable target does not hide the others

`--archive-registry match` SHALL answer for a registered folder whatever the other targets of the registry look like, and the answer SHALL include the `config_file` of the target. When no target matches and the `output_dir` of some target could not be compared with the folder, it SHALL fail and name that target, and SHALL NOT answer that the folder is unregistered. When every `output_dir` could be compared, it SHALL answer that the folder is unregistered, also when the index folder of another target cannot be inspected. It SHALL answer that there is no registry only when nothing has the name of the registry file.

`--archive-registry list` SHALL show every target and SHALL mark a target whose registered paths cannot be read with the path that is the reason. `validate` fails on any such target, so a run over the tree SHALL NOT use it as a gate.

#### Scenario: The folder above another target is locked

- **WHEN** a folder above the `output_dir` of target A cannot be searched and `/archive-mail` runs in target B
- **THEN** `match` answers with B

#### Scenario: The folder of the run may be the one that cannot be compared

- **WHEN** target A is registered through a link in a folder that cannot be read, and the run starts at the real path of A
- **THEN** `match` fails and names A

#### Scenario: An unregistered folder beside an unreadable index folder

- **WHEN** the index folder of target A cannot be read, its `output_dir` can, and `/archive-mail` runs in a folder that is not registered
- **THEN** `match` answers that the folder is unregistered

#### Scenario: A registry behind a link that leads nowhere

- **WHEN** `archives.json` is a link to a file on a volume that is not there, and `/archive-mail` runs in a registered folder
- **THEN** `match` fails, and the folder is not taken for an unregistered one

#### Scenario: The list with an unreadable target

- **WHEN** the configuration, the index, the index folder or the `output_dir` of target A cannot be read
- **THEN** `list` succeeds with every target, and only A has an error, which names the field
