## MODIFIED Requirements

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

### Requirement: The executor refuses a plan whose skipped targets changed

`--archive-distribution execute` SHALL accept a plan that lists skipped targets and SHALL NOT write withheld messages. It SHALL refuse a plan made with `--skip-unreadable` as stale, before writing any archive file, when the set of unreadable targets differs from the plan, also when the plan lists none, and also when the set, the registry, or the mail that a skipped target lists changes while the staged mail is copied. It SHALL refuse a bundle, before writing any archive file, when something is already in the place of one of its files or on the way there, when a file would take the place of a `threads.json`, or when one path is both a file and the folder of another. It SHALL refuse a file at the path of the workspace, the configuration, the index, or the `threads.json` of a skipped target. It SHALL refuse a file at or below the `output_dir`, an attachment root, or the index folder of a skipped target, except when the closest registered folder around that path is the `workspace`, the `output_dir`, or an attachment root of a readable target. The result of `execute` and of `resume` SHALL list the skipped targets and the withheld Message-IDs of such a plan. The `resume` of such a plan SHALL NOT stop because the folders of another tree cannot be inspected.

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

- **WHEN** the index of A becomes readable, or lists a message of the plan and stays unreadable, after `execute` began and before the first archive file is written
- **THEN** `execute` refuses the plan and writes no archive file

#### Scenario: An attachment path inside a skipped target

- **WHEN** an attachment of a captured message has a path in the `output_dir`, an attachment root, or the index folder of the skipped target A, or the exact path of a missing folder of A
- **THEN** `execute` fails before writing any archive file, while a path in the workspace of a readable target nested in that folder is accepted

#### Scenario: A job beside an unreadable tree

- **WHEN** a job of a plan made with `--skip-unreadable` was interrupted, and the index folder of the root of another tree cannot be inspected
- **THEN** `resume` finishes the job, and a job id that is found nowhere fails with the name of that root
