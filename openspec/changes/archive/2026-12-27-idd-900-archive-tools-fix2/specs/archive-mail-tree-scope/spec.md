## MODIFIED Requirements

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

### Requirement: Mail that the tree already holds is not a candidate

In a run over the tree, a message SHALL NOT be a candidate, whichever target found it, when its Message-ID is in the history of a readable target, in a Markdown file in the `output_dir` of a readable target, or in one of the extra sources that `/archive-mail` reads for any target: the `distributed_archives` outside the tree and the linked folders below an `output_dir`. The Markdown files are read to the depth that `/archive-mail` uses for those sources. In the folder of a target only a file whose first line opens the frontmatter SHALL count. A file whose real place is in a folder `archive-stage-*`, in an attachment folder of any target, or in the `output_dir` of a skipped target SHALL NOT count, whichever target or link leads to it. The report SHALL name where the message is.

#### Scenario: Mail that is already in a folder but not in its index

- **WHEN** the folder of target B holds a message that no index lists, and the search of the root finds that message
- **THEN** the message is not archived again, and the report names the folder of B

#### Scenario: A Markdown attachment in the folder of a target

- **WHEN** an attachment below the `output_dir` of B, or a file in a leftover `archive-stage-*` folder, has a `message_id` line of a message that was never archived
- **THEN** the message stays a candidate

### Requirement: The executor refuses a plan whose skipped targets changed

`--archive-distribution execute` SHALL accept a plan that lists skipped targets and SHALL NOT write withheld messages. It SHALL refuse a plan made with `--skip-unreadable` as stale, before writing any archive file, when the set of unreadable targets differs from the plan, also when the plan lists none, and also when the set changes while the staged mail is copied. It SHALL refuse a bundle, before writing any archive file, when something is already in the place of one of its files, or when one path is both a file and the folder of another. It SHALL refuse a file at the path of the workspace, the configuration, the index, or the `threads.json` of a skipped target. It SHALL refuse a file at or below the `output_dir`, an attachment root, or the index folder of a skipped target, except when the closest registered folder around that path is the `workspace`, the `output_dir`, or an attachment root of a readable target. The result of `execute` and of `resume` SHALL list the skipped targets and the withheld Message-IDs of such a plan. The `resume` of such a plan SHALL NOT stop because the folders of another tree cannot be inspected.

#### Scenario: Skipped target unchanged

- **WHEN** a plan lists child A as skipped and A is still unreadable
- **THEN** the messages of the other targets are distributed, nothing under A changes, and the result names A and the withheld messages

#### Scenario: Skipped target repaired after planning

- **WHEN** the index of A becomes readable after the plan was made
- **THEN** `execute` fails with `stale plan` and writes no archive file

#### Scenario: A target breaks after a plan that skipped nothing

- **WHEN** a plan made with `--skip-unreadable` lists no skipped target and the index of A breaks afterwards
- **THEN** `execute` fails with `stale plan` and writes no archive file

#### Scenario: Skipped target repaired while mail is copied

- **WHEN** the index of A becomes readable after `execute` began and before the first archive file is written
- **THEN** `execute` fails with `stale plan` and writes no archive file

#### Scenario: An attachment path inside a skipped target

- **WHEN** an attachment of a captured message has a path in the `output_dir`, an attachment root, or the index folder of the skipped target A, or the exact path of a missing folder of A
- **THEN** `execute` fails before writing any archive file, while a path in the workspace of a readable target nested in that folder is accepted

#### Scenario: A job beside an unreadable tree

- **WHEN** a job of a plan made with `--skip-unreadable` was interrupted, and the index folder of the root of another tree cannot be inspected
- **THEN** `resume` finishes the job, and a job id that is found nowhere fails with the name of that root
