# archive-mail-tree-scope Specification

## Purpose

Defines which mail one `/archive-mail` run covers when its target is registered in the archive registry, which target owns each message, and what happens when a target of the tree cannot be read. It exists so that one run in any registered folder leaves no mail of a related folder behind.

## Requirements

### Requirement: A run without a filter covers the registered tree

When the target of `/archive-mail` is registered and the invocation gives no positional argument, the run SHALL cover every target of the registered tree, starting from the root, and each target SHALL use the filters of its own configuration. The run SHALL NOT ask whether to widen the scope. When the invocation gives a filter, the run SHALL keep that filter and SHALL NOT search the configurations of the other targets. An invocation whose only argument is `--no-confirm` gives no positional argument.

#### Scenario: Zero arguments in a child target

- **WHEN** `/archive-mail` runs without arguments in a registered child target
- **THEN** the root, the child, and the siblings are each searched with their own filters, and no question about widening the scope is asked

#### Scenario: An explicit filter

- **WHEN** `/archive-mail person@example.invalid` runs in the same target
- **THEN** only that filter is searched

---
### Requirement: A target owns the mail its own configuration selects

A message SHALL count as matched by a target when the filters or `subject_keywords` of that target select it by the search rules of `/archive-mail`, thread expansion included, and it passes the refinement fields of that target. A message that `subject_excludes` of a target drops SHALL NOT count as matched by that target. The date bound of a target SHALL limit only what is searched and SHALL NOT decide ownership. A shared display name SHALL NOT count as a match.

#### Scenario: One target excludes what another selects

- **WHEN** target A drops a message through `subject_excludes` and target B selects the same message
- **THEN** the message is matched by B only and is written to B

#### Scenario: Mail older than the date bound of its owner

- **WHEN** a message is found only by the root search because it is older than `last_archived` of target B, and the filters of B select it
- **THEN** the message is matched by B

#### Scenario: Two sibling targets select the same message

- **WHEN** two targets that are not ancestor and descendant both match a message
- **THEN** the message stays in the intake of their nearest common ancestor

---
### Requirement: An unreadable target is left out together with its mail

With `--skip-unreadable`, `archive_registry.py` SHALL leave out a target other than the root whose index or folders cannot be read, SHALL name it with the reason in `skipped_targets`, and SHALL keep the other targets. A new message matched by a skipped target, or whose destination is a skipped target, SHALL be planned as `withheld` and SHALL NOT be written to any target. The command SHALL fail when the root cannot be read or when the configuration file of any target is missing. Without the flag, any unreadable target SHALL fail the command.

#### Scenario: A broken child index

- **WHEN** the index of child A is not valid JSON and `plan --skip-unreadable` receives one message matched by A and one matched by B
- **THEN** the first is `withheld` with A named, the second is captured for B, and `skipped_targets` lists A with the reason

##### Example: planned actions with target A skipped

| Matched targets | In the history of a readable target | Action |
| --- | --- | --- |
| A | no | `withheld` |
| A, B | no | `withheld` |
| B | no | `capture` to B |
| A | yes | `already_archived` |
| two children of A | no | `withheld` |

#### Scenario: The root or a configuration file is unreadable

- **WHEN** the root index is missing, or the configuration file of child A is missing
- **THEN** the command fails even with `--skip-unreadable`

---
### Requirement: The executor refuses a plan whose skipped targets changed

`archive_distribution.py execute` SHALL accept a plan that lists skipped targets, SHALL NOT write withheld messages, and SHALL refuse the plan as stale before writing any file when the set of unreadable targets differs from the plan.

#### Scenario: Skipped target unchanged

- **WHEN** a plan lists child A as skipped and A is still unreadable
- **THEN** the messages of the other targets are distributed and nothing under A changes

#### Scenario: Skipped target repaired after planning

- **WHEN** the index of A becomes readable after the plan was made
- **THEN** `execute` fails with `stale plan` and writes no archive file

---
### Requirement: One confirmation and one report cover the tree

A run over the tree SHALL show at most one preview, with the thresholds of a single-target run applied to all candidates together. The preview and the report SHALL list the number of messages for each target, the messages that stay in an intake with the reason, and each skipped target with its reason and the number of withheld messages.

#### Scenario: Seven messages for three targets

- **WHEN** a run finds seven new messages for three targets
- **THEN** one preview lists the count of each target and asks once
