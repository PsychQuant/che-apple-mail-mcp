# archive-mail-tree-scope Specification

## Purpose

Defines which mail one `/archive-mail` run covers when its target is registered in the archive registry, which target owns each message, and what happens when a target of the tree cannot be read. It exists so that one run in any registered folder leaves no mail of a related folder behind.

## Requirements

### Requirement: A run without a filter covers the registered tree

A run over the tree is `/archive-mail` without a positional argument in a registered target, or `/archive-mail-tree <target-id>` without a filter. It SHALL cover every target of the registered tree, starting from the root, and each target SHALL use the `filters` and `subject_keywords` of its own configuration. The run SHALL NOT ask whether to widen the scope. An invocation whose only argument is `--no-confirm` gives no positional argument. A target with neither field, the one the user stands in included, SHALL NOT stop the run: it is not searched, matches no mail, and is reported with no match. As an intake it can still receive mail, and the report SHALL count that mail.

When the invocation gives a filter, the run SHALL keep that filter and SHALL NOT search the configurations of the other targets.

When a run without arguments finds no registry and the configuration sets `distributed_archives`, the report SHALL say that only this target was searched and SHALL name `/archive-mail-registry`. When that configuration has no `filters`, the run stops with an error, and the error SHALL name the command instead.

#### Scenario: Zero arguments in a child target

- **WHEN** `/archive-mail` runs without arguments in a registered child target
- **THEN** the root, the child, and the siblings are each searched with their own filters, and no question about widening the scope is asked

#### Scenario: An explicit filter

- **WHEN** `/archive-mail person@example.invalid` runs in the same target
- **THEN** only that filter is searched

#### Scenario: A target without selecting fields

- **WHEN** `/archive-mail` runs without arguments in a registered target whose configuration has neither `filters` nor `subject_keywords`
- **THEN** the other targets are searched, and that target is reported with no match and the reason

#### Scenario: No registry yet

- **WHEN** `/archive-mail` runs without arguments, no registry exists, and the configuration sets `distributed_archives`
- **THEN** the report, or the error when the configuration has no `filters`, names `/archive-mail-registry`, and a run with a filter in the same place does not

---
### Requirement: A target owns the mail its own configuration selects

In a run over the tree, a message SHALL count as matched by a target when the filters or `subject_keywords` of that target select it by the search rules of `/archive-mail`, thread expansion included, and it passes the refinement fields of that target. The selection is made from everything the run found, and the refinement of the target SHALL run once, on that selection: not on everything found, and not on one message at a time. A message that `subject_excludes` of a target drops SHALL NOT count as matched by that target. The date bound of a target SHALL limit only what is searched and SHALL NOT decide ownership: an older message that another target found takes part in the selection and in the refinement like any other. A shared display name SHALL NOT count as a match. A destination that the user names in the preview SHALL replace the other matches of that message; when a skipped target matches it too, the message SHALL stay withheld.

A message that no target matches, because the refinement of every target that found it dropped it, SHALL NOT be written to any target and SHALL appear only in the refinement summary. `--archive-registry plan --skip-unreadable` SHALL refuse a candidate without a matched target.

#### Scenario: One target excludes what another selects

- **WHEN** target A drops a message through `subject_excludes` and target B selects the same message
- **THEN** the message is matched by B only and is written to B

#### Scenario: Mail that every finder excludes

- **WHEN** the only targets that found a message drop it through their refinement fields
- **THEN** the message is written to no target, the intake of the root included, and a plan that lists it without a target fails

#### Scenario: Mail older than the date bound of its owner

- **WHEN** a message is found only by the root search because it is older than `last_archived` of target B, and the filters of B select it
- **THEN** the message is matched by B

#### Scenario: Two sibling targets select the same message

- **WHEN** two targets that are not ancestor and descendant both match a message
- **THEN** the message stays in the intake of their nearest common ancestor

#### Scenario: A thread that refinement drops as a whole

- **WHEN** target B excludes a sender, selects a new message, and selects through thread expansion an older reply of that sender that only the root search found
- **THEN** the refinement of B judges both messages together and drops the thread, so B matches neither

#### Scenario: The user names a destination

- **WHEN** B matches a message, or two targets match it, and the user names target C in the preview
- **THEN** the message is written to C, and it is withheld instead when a skipped target matches it

---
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

---
### Requirement: The executor refuses a plan whose skipped targets changed

`--archive-distribution execute` SHALL accept a plan that lists skipped targets and SHALL NOT write withheld messages. It SHALL refuse a plan made with `--skip-unreadable` as stale, before writing any archive file, when the set of unreadable targets differs from the plan, also when the plan lists none, and also when the set, the registry, the place that a registered path leads to, or the mail that a skipped target lists changes while the staged mail is copied. A run that stops before this check was made SHALL NOT be resumed into the archives. It SHALL refuse a bundle, before writing any archive file, when something is in the place of one of its files or on the way there, also when it came there while the staged mail was copied, when no file can have one of the names, when a file or its folder would take the place of a `threads.json`, or when one path is both a file and the folder of another. It SHALL refuse a file at the path of the workspace, the configuration, the index, or the `threads.json` of a skipped target. It SHALL refuse a file at or below the `output_dir`, an attachment root, or the index folder of a skipped target, except when the closest registered folder around that path is the `workspace`, the `output_dir`, or an attachment root of a readable target. The result of `execute` and of `resume` SHALL list the skipped targets and the withheld Message-IDs of such a plan. The `resume` of such a plan SHALL NOT stop because the folders of another tree cannot be inspected.

#### Scenario: Skipped target unchanged

- **WHEN** a plan lists child A as skipped and A is still unreadable
- **THEN** the messages of the other targets are distributed, nothing changes in the `output_dir`, the attachment roots and the index folder of A outside the folders of a readable target nested in them, and the result names A and the withheld messages

#### Scenario: Skipped target repaired after planning

- **WHEN** the index of A becomes readable after the plan was made
- **THEN** `execute` fails with `stale plan` and writes no archive file

#### Scenario: A target breaks after a plan that skipped nothing

- **WHEN** a plan made with `--skip-unreadable` lists no skipped target and the index of A breaks afterwards
- **THEN** `execute` fails with `stale plan` and writes no archive file

#### Scenario: Skipped target repaired while mail is copied

- **WHEN** the index of A becomes readable, or lists a message of the plan and stays unreadable, after `execute` began and before the first archive file is written
- **THEN** `execute` refuses the plan and writes no archive file

#### Scenario: A place taken while mail is copied

- **WHEN** a file appears at the destination of an attachment or a message after its staged copy was made and before the first archive file is written
- **THEN** `execute` fails, writes no archive file, and the next run can start

#### Scenario: An attachment path inside a skipped target

- **WHEN** an attachment of a captured message has a path in the `output_dir`, an attachment root, or the index folder of the skipped target A, or the exact path of a missing folder of A
- **THEN** `execute` fails before writing any archive file, while a path in the workspace of a readable target nested in that folder is accepted

#### Scenario: A job beside an unreadable tree

- **WHEN** a job of a plan made with `--skip-unreadable` was interrupted, and the index folder of the root of another tree cannot be inspected
- **THEN** `resume` finishes the job, and a job id that is found nowhere fails with the name of that root

---
### Requirement: One confirmation and one report cover the tree

A run over the tree SHALL show at most one preview for a plan, with the thresholds of a single-target run applied to all candidates together. `confirmation: skip` SHALL skip that preview only when the user has adopted it for every target that would be written to, the root included. `--no-confirm` SHALL skip it only when the user gave the flag to `/archive-mail`; `/archive-mail-tree` SHALL NOT take the flag. The report SHALL say when the flag skipped the preview. The preview and the report SHALL list the number of messages for each target, the messages that stay in an intake with the reason, and each skipped target with its reason and the number of withheld messages. A run that stops before the plan was made SHALL say that this number was not determined.

When `execute` refuses the plan as stale, the run SHALL say so and SHALL preview the new plan; the confirmation of the stale one SHALL NOT count for it.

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

---
### Requirement: A run with a filter keeps its own routing and authorisation

In a run with a filter, a target SHALL count as matched only when a confirmed classification rule selects the message, and a message without one SHALL stay in the intake of the root. A filter hit or a shared display name SHALL NOT decide the destination by itself. The run SHALL obtain authorisation for the mail and its destinations before it writes, and an approval for one workspace SHALL NOT extend to another. It SHALL ask about every destination outside the current target, whatever the number of messages, and neither `--no-confirm` nor another condition that skips a confirmation SHALL cover such a destination. The intake of the root, which every message passes through on its way, SHALL NOT count as a destination; the preview SHALL name it.

#### Scenario: Destinations of a run with a filter

- **WHEN** `/archive-mail person@example.invalid` finds two messages and the configuration of a sibling target selects one of them
- **THEN** the user is asked and nothing is written to the sibling before that destination is authorised, also with `--no-confirm`

---
### Requirement: Mail that the tree already holds is not a candidate

In a run over the tree, a message SHALL NOT be a candidate, whichever target found it, when its Message-ID is in the history of a readable target, in a Markdown file in the `output_dir` of a readable target, or in one of the extra sources that `/archive-mail` reads for any target: the `distributed_archives` outside the tree and the linked folders below an `output_dir`. The Markdown files are read to the depth that `/archive-mail` uses for those sources. In the folder of a target only a file whose first line opens the frontmatter SHALL count. A file whose real place is in a folder `archive-stage-*`, in an attachment folder of any target that is not an `output_dir` itself, or in the `output_dir` of a skipped target SHALL NOT count, whichever target or link leads to it. The report SHALL name where the message is.

#### Scenario: Mail that is already in a folder but not in its index

- **WHEN** the folder of target B holds a message that no index lists, and the search of the root finds that message
- **THEN** the message is not archived again, and the report names the folder of B

#### Scenario: A Markdown attachment in the folder of a target

- **WHEN** an attachment below the `output_dir` of B, or a file in a leftover `archive-stage-*` folder, has a `message_id` line of a message that was never archived
- **THEN** the message stays a candidate

---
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

---
### Requirement: The archive helpers are tools of the server binary

The commands of the plugin SHALL call the helpers `--archive-registry` and `--archive-distribution` through `scripts/mail-tool.sh`. When the installed binary does not have them, a command SHALL stop, show the message, and SHALL NOT read or write the registry, an index or a journal in their place. `/archive-mail` SHALL go on in that case only when `~/.claude/.mail/archives.json` does not exist, as in a workspace that is not registered.

`resume` SHALL finish a job that the earlier Python helper left unfinished.

#### Scenario: The installed binary is too old

- **WHEN** `/archive-mail` looks for the target of its folder, the registry file exists, and the message starts with `MAIL_TOOL_UNAVAILABLE:`
- **THEN** the run stops before it searches, and the folder is not taken for an unregistered one

#### Scenario: A job of the Python helper

- **WHEN** the Python helper stopped after it wrote an index, and the server binary resumes the job
- **THEN** the job is finished, because the journal and the indexes are read and written in the same form
