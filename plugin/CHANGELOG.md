# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

本檔是 plugin shell 的版本沿革單一來源；目前版本與 binary pin 見
`plugin/.claude-plugin/plugin.json`，binary/server 沿革見根目錄 `CHANGELOG.md`。

稽核 fixture 的固定歷史範圍為 2.3.0 至 2.48.0，共 65 個在 manifest 歷史觀察到的版本。2.46.1（含）以前取自
`PsychQuant/psychquant-claude-plugins`，其後取自本 repository。日期採該版本首次出現之
manifest commit 的 committer timestamp，換算 Asia/Taipei；它不是可獨立證明的發布時間。
原始 commit、路徑、時間與 `binary_version` 欄位值保存在
`Tests/Fixtures/plugin-release-history.json`，供歷史完整性測試與核對使用；該固定範圍的
證據不需要隨每次新 release 重寫。更早的版本不在此範圍。

下方「機械重建」條目提供精簡摘要並連到原始 manifest。舊 description 仍可從 Git 查閱；
不能因摘要較短就說原始敘事已遺失。首次觀察 commit 未有 `binary_version` 欄位時，其 binary 版本
描述只表示當時的敘事，不是 machine-readable pin 的證據。

## [Unreleased]

## [7.0.1] - 2026-12-28

- `binary_version` 6.4.0 → 7.0.1. The plugin and the server have the same number from now on; the server itself has no change since 6.4.0.
- An update is installed even when the download takes longer than Claude Code waits ([#913](https://github.com/PsychQuant/che-apple-mail-mcp/issues/913)). Claude Code ends a server that has not answered after 30 seconds, and the wrapper downloads about 90 MB. On a slow connection the wrapper was ended every time, nothing was installed, and each attempt left the whole file in `~/bin`. The download now runs in a process of its own. When it takes longer than 20 seconds, the installed version starts, and the next start uses the new one. A first installation still has to wait: Claude Code may give up, and the server is there after `/mcp` reconnects it. Sessions that start together download once, and the session-start hook does not stop the installed version while its successor is being downloaded. Leftover temporary files older than a day are removed.
- A session that started under an older plugin version no longer puts its older binary back ([#845](https://github.com/PsychQuant/che-apple-mail-mcp/issues/845)). `~/bin/CheAppleMailMCP` is shared by every session; the wrapper now keeps an installed version that is newer than its own pin and says so on stderr, and the session-start hook no longer stops such a server. A release can still be withdrawn: a plugin with a lower `binary_version` and `"binary_rollback_from": "<withdrawn version>"` replaces installed versions up to that one, although a session that still has the withdrawn plugin puts it back until that session is restarted. A download that finishes after another session installed a newer version is dropped. Wrappers already loaded by running sessions keep the old rule until those sessions are restarted.

## [7.0.0] - 2026-12-28

- Major version because of the **BREAKING** change under Changed: `/archive-mail` without arguments in a registered target writes to the other targets of the same tree too ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)).
- `binary_version` 6.3.0 → 6.4.0, which has the helpers that used to be Python scripts of this plugin ([#900](https://github.com/PsychQuant/che-apple-mail-mcp/issues/900)). The full list is the server CHANGELOG's [6.4.0].

### Changed

- **BREAKING** `/archive-mail` without arguments in a registered target now covers the whole registered tree ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). Each target is searched with its own configuration and receives its own mail, after one preview for the whole tree and without a question about widening the scope. Before, only the current target was searched, so mail of a related folder was missed until someone ran the command there. `/archive-mail-tree <target-id>` without a filter works the same way. A run with a filter keeps its scope and its routing. Unregistered targets keep their workflow, and a run without arguments now says when a registry would help.
- In a run over the tree, a target owns a message when its own `filters` or `subject_keywords` select it and it passes the target's refinement fields, which run once on the mail that the target selects; the date bound no longer decides ownership ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). Mail that two sibling targets select stays in the intake above them. A destination that you name in the preview replaces the other matches. Mail that is excluded by every target that found it is not archived. Mail that is already in the folder of a readable target, or in a `distributed_archives` folder of any target, is not archived again, whichever target found it.
- A registered target no longer needs `filters` of its own to start a run over the tree ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)).
- `confirmation: skip` skips the one preview of a run over the tree only when every target that would be written to has it ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). `--no-confirm` skips it when you give the flag to `/archive-mail`, and the report says so; `/archive-mail-tree` does not take the flag.
- A run with a filter in a registered target asks before it writes to any other target, also for a single message and with `--no-confirm` ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). The shared thresholds used to let fewer than five messages through without a question.
- `/archive-mail-registry validate`, `snapshot`, `plan` and `execute` stop when a registered folder of the tree cannot be listed ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). Before, mail was captured first, and the job then stayed open and blocked the next run. With `--skip-unreadable` such a target is left out instead.
- The helpers of `/archive-mail-registry`, `/archive-mail-tree` and `/archive-mail` are tools of the server binary (`--archive-registry`, `--archive-distribution`), called through `scripts/mail-tool.sh`; `archive_registry.py` and `archive_distribution.py` are gone ([#900](https://github.com/PsychQuant/che-apple-mail-mcp/issues/900)). `/archive-mail-registry` allows itself those two calls instead of every `python3` program. They need a binary that has them and stop with a message when the installed one is older; `/archive-mail` goes on only when there is no registry file. The answers are the same, with these exceptions: an index with a key that no text can hold is always `index-bad-entry`; a configuration or an index without read permission, and an index folder that cannot be listed, are named by `list` and `validate`; a bundle is refused before anything is written when a place is taken, when two of its paths collide, also only in case or in the form of an accent, and when what the plan rests on changes while the staged mail is copied; JSON files are read as UTF-8 only, and an index at most 200 levels deep; an option and its value are two words. A job that the Python helper left unfinished can be resumed.
- `/review-draft-render` runs the server binary (`--draft-review`) through the new `scripts/mail-tool.sh`; the Python helper is gone ([#900](https://github.com/PsychQuant/che-apple-mail-mcp/issues/900)). The command allows itself that one call instead of every `python3` program. It needs a binary that has the tool and says so when the installed one is older. A review prepared by the Python helper has to be prepared again.

### Added

- The registry helper takes `--skip-unreadable` for `snapshot` and `plan` ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). One target with a broken index used to stop the whole tree. With the flag, a target whose index or folders cannot be read is left out and named in `skipped_targets` with a fixed reason code; `/archive-mail-registry` lists the codes and the repairs. New mail that belongs to it, or that its index still lists, is planned as `withheld` instead of falling into the intake above, where it could be archived twice. The root and any target whose configuration file cannot be read still stop the command. With the flag, `plan` refuses a message without a matched target.
- `execute` accepts such a plan. It refuses the plan as stale when the set of unreadable targets has changed, refuses a file that would land in a folder of a skipped target, and names the skipped targets and the withheld mail in its result ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)).

### Fixed

- The first step of `/archive-mail`, which looks for the target of the folder, answers when another target of the registry sits in a folder that cannot be read ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). It used to stop, and every `/archive-mail` run with it. When it cannot tell whether the folder is that target, it stops and names the target. The answer now includes `config_file`.
- `/archive-mail-registry list` shows all targets when one of them cannot be read, and names the path in the `errors` of that target ([#884](https://github.com/PsychQuant/che-apple-mail-mcp/issues/884)). It used to stop.

## [6.3.0] - 2026-12-26

- `binary_version` 6.2.0 → 6.3.0, so the plugin ships the server that does nothing while idle, that speaks MCP 2026-07-28, and whose `create_draft` opens Mail when it is not running ([#891](https://github.com/PsychQuant/che-apple-mail-mcp/issues/891), [#887](https://github.com/PsychQuant/che-apple-mail-mcp/issues/887)). The full list is the server CHANGELOG's [6.3.0].

## [6.2.0] - 2026-12-23

- `binary_version` 6.1.0 → 6.2.0, so the plugin ships the binary that uses its own permissions when that adds one and loses none ([#772](https://github.com/PsychQuant/che-apple-mail-mcp/issues/772)), and that has reply drafts and attachments on the opt-in direct write. The full list is the server CHANGELOG's [6.2.0].
- `rules/compose-wrapper-free.md` names reply drafts on the opt-in direct write of `create_draft` ([#478](https://github.com/PsychQuant/che-apple-mail-mcp/issues/478)): what such a draft carries, that only the direct write creates it, and that a write which could not be fully undone takes no other path. It describes a server newer than 6.1.0.
- `rules/compose-wrapper-free.md` names attachments on the opt-in direct write ([#479](https://github.com/PsychQuant/che-apple-mail-mcp/issues/479)): file names that are not ASCII can be attached there, and files in `~/Library` and hidden folders of the home directory are refused. It describes a server newer than 6.1.0.

## [6.1.0] - 2026-12-19

- `binary_version` 6.0.0 → 6.1.0, so the plugin ships the binary that has `--check-installs` (used by `/check-tcc`) and the direct write of Cc, display names, Markdown and HTML. The full list is the server CHANGELOG's [6.1.0].
- The wrapper reads its binary pin in a form `/harness-devtools:plugin-update` can read ([#818](https://github.com/PsychQuant/che-apple-mail-mcp/issues/818)). The `version` fallback moved from the `else` of `if [[ -n "$DESIRED_VERSION" ]]` to its own `if [[ -z "$DESIRED_VERSION" ]]` block, the form che-keychain's wrapper uses (leading `DESIRED_VERSION=""`, reads inside `if [[ -f "$PLUGIN_JSON" ]]`); plugin-update's pin reader reported the old form as unreadable, so it never proposed a pin bump after a release. The wrapper behaves as before: `binary_version` first, `version` when it is absent or empty, and no pin when `plugin.json` is missing or not a regular file. `plugin/tests/test-wrapper-download.sh` snapshots the block (Case 48) and covers an empty `binary_version` (Case 47), a missing `plugin.json` (Case 49) and a `plugin.json` that is not a regular file (Case 50: a symbolic link to `/dev/stdin` fed by a pipe). Installed copies get the new wrapper with the next plugin version.

### Added

- `/check-tcc` runs `~/bin/CheAppleMailMCP --version --check-installs` with standard input closed and a 120 s outer limit, after checking that the path is an executable regular file and not a symbolic link and that the file contains the `--check-installs` capability marker, looked for in the opened file by a perl scan that reads at most 512 MB within 30 s (older releases are not run: some start the server on an unknown flag, and 2.1.0 to 6.0.0 ask Mail to check for mail at startup; the wrapper's version file is not used, because the binary and that file are replaced separately), and presents the binary's JSON as one table of the Full Disk Access, Automation and Accessibility states and the compose paths they allow, per install, with the next step per state and whose states they are ([#817](https://github.com/PsychQuant/che-apple-mail-mcp/issues/817)). Finding the installs, checking each one's file identity, the time limit and the cleanup of child processes are in the binary (`--check-installs`, Swift, unit-tested); the command only calls it and renders the table. The case with Mail closed has not been run on a real machine ([#819](https://github.com/PsychQuant/che-apple-mail-mcp/issues/819)). The command does not preapprove Bash, and suggests a System Settings change only after the failing server's own `check_*` result. With an installed binary of 6.0.0 or older, the command reports that the binary needs an update. The call is tested by `plugin/tests/test-check-tcc-command.py` with a stub binary.

## [6.0.0] - 2026-12-18

- `binary_version` 5.0.0 → 6.0.0, so the plugin ships the binary that knows `transport: "imap"` and `CHE_MAIL_APP_ACCESS` ([#780](https://github.com/PsychQuant/che-apple-mail-mcp/issues/780)). The full list is the server CHANGELOG's [6.0.0].
- 同步撰寫與簽名規則，說明如何確認執行檔支援 `transport: "imap"`，以及如何處理禁止操作 Mail 或伺服器結果不明的情形。

## [5.0.0] - 2026-11-23

- `binary_version` 4.0.0 → 5.0.0. What the binary brings: `send_draft`, which sends an existing draft over SMTP without Mail ([#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742)), and `append_draft`, which creates a draft on the mail server over IMAP ([#744](https://github.com/PsychQuant/che-apple-mail-mcp/issues/744)), both for accounts set up in `direct-transport.json`. `send_draft` refuses a draft Mail saved ([#745](https://github.com/PsychQuant/che-apple-mail-mcp/issues/745)), finds the drafts and sent mailboxes on a server that does not mark them ([#748](https://github.com/PsychQuant/che-apple-mail-mcp/issues/748)), and finds a draft by `message_id` on iCloud ([#752](https://github.com/PsychQuant/che-apple-mail-mcp/issues/752)). Also: `search_emails` can return each row's Message-ID ([#682](https://github.com/PsychQuant/che-apple-mail-mcp/issues/682)), `forward_email` can save the forward as a draft ([#599](https://github.com/PsychQuant/che-apple-mail-mcp/issues/599)), `get_mail_log_events` can filter by event name ([#466](https://github.com/PsychQuant/che-apple-mail-mcp/issues/466)), and the `.mcpb` install can set the destination policy ([#574](https://github.com/PsychQuant/che-apple-mail-mcp/issues/574)). The full list is the server CHANGELOG's [5.0.0].
- Major version because of the **BREAKING** changes in the binary: it requires macOS 26, and macOS 13 to 15 stay on 4.x ([#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742)); `reply_email` refuses `attachments` until they go through Mail's editor ([#534](https://github.com/PsychQuant/che-apple-mail-mcp/issues/534)).

### Fixed

- `/archive-mail-view` reads what the user typed from one `ARGS_RAW: $ARGUMENTS` line, as `/archive-mail` and `/archive-mail-migrate` do ([#651](https://github.com/PsychQuant/che-apple-mail-mcp/issues/651)). Step 1 used to put the typed text in the middle of an instruction sentence and leave the split to the model. It now states that `ARGS_RAW` is data, splits it shell-style (`split_view_arguments` in the marked `archive-mail-view-args-recipe`; text without a quote or backslash is split on ASCII whitespace with no program), takes the first token as the thread key and the second as the archive directory, and has no flags. An unbalanced quote, a trailing backslash, a missing thread key, a first token that is empty or only whitespace (`"" key`; the recipe reports `empty-thread-query`), or a split that cannot be run stops with `bad-arguments`, so the list of six statuses does not grow. The `/archive-mail` test guard now counts a placeholder as escaped only when exactly one backslash precedes it, using the same helper as `test-command-placeholders.py`, so a doubled backslash is no longer read as escaped. `plugin/README.md` names the Claude Code version the argument handling was tested with (2.1.316) and the two behaviours it relies on; it is not a minimum, and no manifest field can declare one.
- `/archive-mail`, `/archive-mail-rebuild-threads` and `/archive-mail-view` place a message whose date has a zone name the recipe refuses (a bare `CST`, `KST` and similar) by the day it names, instead of after every readable message ([#644](https://github.com/PsychQuant/che-apple-mail-mcp/issues/644)). `parse_archive_date` cannot read such a value, so `thread_sort_key` sorted it last, which could put a June mail after a December one; `to_ymd` can still read the day, and the value now sits at the start of that day, like a date-only value. A value with no readable day still sorts last. `thread_order` still lists every value `parse_archive_date` cannot read, so rebuild and view still name them, and `thread_bounds` still uses only readable values, so `first_message` / `last_message` keep their meaning. The recipe, rebuild and view now say that the order within about a day cannot be recovered for date-only, zone-less and zone-unknown values, and that an RFC `-0000` time sorts at its UTC time. Running `/archive-mail-rebuild-threads` can reorder existing threads that contain such dates.
- `/archive-mail` commands now name what they treat as untrusted, where their scripts go, and how rebuild and view end ([#635](https://github.com/PsychQuant/che-apple-mail-mcp/issues/635)). The Trust boundary adds four sources: file names already in the archive, frontmatter values read back from disk, the `Date` header, and tool error strings. That list is a floor, so a source it omits is not thereby trusted. Scripts and data files go in a private directory made by `mktemp -d` for this invocation, instead of the fixed paths the text used to leave open. `mktemp` is not pre-approved; when the host refuses it, Python's `tempfile.mkdtemp()` does the same job, so a refused `mktemp` is not a new way to stop. `/archive-mail-rebuild-threads` and `/archive-mail-view` each have a closed status table, and every exit the text defines names its status. A tool failure such as a failed write reports the tool's error, with no status word. No recipe changed.
- `/archive-mail` recipes no longer raise or misbehave on malformed input ([#634](https://github.com/PsychQuant/che-apple-mail-mcp/issues/634)). `matches_special` returns false for a non-string mailbox or name, and `classify_mailboxes` counts such rows in `unreadable`, shown by the Step 4.5 preview and Step 7; the drop-set does not drop them, and keep-only-Sent does not keep them. A blank or non-string `exclude_mailboxes` entry is still ignored, and both places now count it. `INBOX` compares without case on the full path, so `Inbox` matches it. Every other name stays case-sensitive, the other role names included, because a top-level `junk` can be a user folder. A refinement field reads a string as one entry and ignores blanks and non-strings; a field left empty that way is inactive, as `[]` is, instead of dropping every thread, and the report counts ignored entries. Under `--no-confirm` that note comes after the run. `to`, `cc`, `subject` and `sender` of any shape no longer raise: unreadable fields read as empty, as `None` already did, so an includes filter can still drop the thread, and such rows are counted in `malformed_messages`. `reverse_inventory` prefers an exact file name, and reports `file-name-ambiguous` when several names fold to one key and none is exact, instead of comparing against the first.
- `plugin/tests/test-fda-assist-lifecycle.py` no longer fails when the 2.0 s probe deadline beats its fixture under CPU load ([#624](https://github.com/PsychQuant/che-apple-mail-mcp/issues/624)). Both reported symptoms were captured under load. In each, Python had not started when the deadline expired, and the product correctly killed the group and kept the offer. `FileNotFoundError` on `pids`: the timeout tests now wait a bounded time for the file, and with no pid recorded they check that the full deadline passed and that no process carrying the fixture's path survives. `0 != 12`: this was not a test budget, as first thought, because every `--version` probe had expired and the hooks had exited. The concurrent test now stops polling once the hooks have gone, and skips by name only if no hook reached the barrier and every hook reported the `--version` timeout after the full deadline. Anything else still fails, with the hooks' stderr when they have all exited; one run was seen in which eleven hooks timed out at the barrier and the twelfth never ran the fixture, and its cause is not known. Polls for a fixture to reach a known point use a 10 s constant. The elapsed-time assertions and the 2.0 s deadline do not change, so they can still fail under heavy CPU load. Test-only change.
- `/archive-mail` Step 8.5 now has one fixed directory-scan recipe instead of "a fixed scanning program" that did not exist ([#604](https://github.com/PsychQuant/che-apple-mail-mcp/issues/604), with [#559](https://github.com/PsychQuant/che-apple-mail-mcp/issues/559)'s input). `archive-mail-scan-recipe` (`scan_top_level`, `classify_scan`, `scan_report`, used with the date recipe) is the single source for the top-level Markdown inventory and the `unparseable`, `synthetic_placeholder` and `duplicate_message_id` lists, and it gives the read-only `last_archived` branch its date audit; the `index` / `both` branch keeps auditing every index entry, tombstones and entries whose file left the top level included, and does not use the scan's `date_audit`, which sees only usable top-level files. Both branches call `scan_report`; it returns per-file `{file, message_id}` records (`files`, the input of the #559 reverse inventory) and the usable `{file, message_id, date}` records (`usable`, for the verified / orphan decision), and duplicate Message-IDs are reported in both branches. It lists only the top level (dotfiles skipped like the shell glob), opens files with `O_NOFOLLOW` and checks the descriptor, reads only the frontmatter block, stopping at its closing marker (the 64 KiB cap counts that block, not the file, so a long mail or a bad byte in the body has no effect, and only a block with no closing marker inside the cap is `frontmatter-too-large`), and never uses a YAML loader. The frontmatter reader follows what the batch writer (`EmailMarkdownRenderer.yamlQuoted`) actually stores: it strips the outer quotes and does not decode escapes (the writer turns inner double quotes into single quotes and never escapes a backslash), each key is read on its own and its first occurrence wins, so a bad `date` (`null`, empty, an unterminated quote) leaves a valid `message_id` usable and the file is only excluded by the date audit. The exclusion order is fixed (unparseable, then synthetic, then duplicates among the rest; kept: the first file name by code point). Behaviour change: a file whose `date` is unreadable used to be unparseable as a whole in an earlier draft of this change and is now usable. Pinned by recipe tests on temp-directory fixtures.
- `/archive-mail` Step 4.1 compares instants, not strings, for `dedup_strategy: last_archived` and `both` ([#600](https://github.com/PsychQuant/che-apple-mail-mcp/issues/600)). The check was `email["date"] <= LAST_ARCHIVED` on text: `search_emails` returns UTC `...Z` times, and a boundary written with an offset (`2026-01-01T00:00:00+08:00`) made mail a few minutes after the boundary look archived, silently. The date recipe gains `watermark_instant` and `is_after_watermark`: a date-only boundary is read as 00:00 in the machine's local zone (the server's rule for a date-only `date_from`, so on a UTC+8 machine the old text check also dropped mail on the boundary day), an offset or `Z` value as that instant. Only the forms the server's `date_from` reads are accepted; any other value, including a zone-less datetime or an RFC 822 date, stops the run by name, because the server would ignore it and Step 3 would search with no boundary. The boundary is computed and checked in Step 1.6, before Step 3 searches, and an unreadable boundary stops the run naming `last_archived`. The pseudo-code now reads `date_received` with `date` as the fallback, since the default `full` projection has no `date`. A datetime boundary without a time zone (`2026-06-30T10:00:00`) is refused with a named stop that says to add `Z` or an offset or to use a date only, because the server's `date_from` parser drops it and Step 3 would search with no boundary (the first draft read it as local time, which disagreed with the server). **Behaviour change**: such a value used to run, so a config that has one now stops until it is rewritten; this error and the missing-field error name the same accepted forms. An unreadable mail date counts as later and is kept; with `both` the index still stops an already archived mail, but with `last_archived` there is no index, so such a mail is fetched and written again on every run (a `-N` duplicate), a known cost that Step 7 reports as a count. The Step 8.5 note on the reference value for advancing `last_archived` no longer says the comparison is a string comparison. Pinned by recipe tests on the issue's example, a UTC+8 date-only boundary and the field fallback.
- `/archive-mail-migrate` Step 5 no longer puts a disk-derived name into Python source ([#602](https://github.com/PsychQuant/che-apple-mail-mcp/issues/602)). The index check ran `python3 -c "... open('${INDEX_DIR}/email_index.json')"`, and `INDEX_DIR` comes from a directory name found on disk, so a directory name containing a quote could end the string literal and run as Python. The path is now passed in argv (`python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "${INDEX_DIR}/email_index.json"`, without a literal `$1`, which Claude Code would substitute). A new test fails when `INDEX_DIR`, `SLUG`, `NAMESPACE_DIR` or `archive_dir` appears inside the program text of a `python3 -c` in the command, with a planted-line positive control. The permission prompt for `python3` was never a mitigation to rely on.
- `/archive-mail-repair-synthetic-ids`: the closed status table gains `completed-residue-unknown` ([#566](https://github.com/PsychQuant/che-apple-mail-mcp/issues/566)), for the case where the planned operations were applied and committed but the post-write `residue-report` cannot run (no Python, authorization denied, program error, unexpected output shape). Before, no word fit: `lookup-unavailable` is pre-write with `repaired: 0`, `apply-incomplete` means operations did not finish, and `completed` would claim a residue of 0 that was never computed. The heading is now "only these 7", the report has its own template (`residue-report: not computed`, the completed operations, the recipe's actual error), the executor must not guess `completed` or `completed-with-residue`, and `/archive-mail-rebuild-threads` is not suggested until the residue is checked. Maintainer-undecided vocabulary question; the Diagnosis's recommended option 1 (a new word) was taken as the unattended default. The pins, the report-template field list and three mutation checks were updated.
- `/archive-mail` Step 8.5 gains a read-only reverse inventory, index to file ([#559](https://github.com/PsychQuant/che-apple-mail-mcp/issues/559)). The gate only walked top-level Markdown to the index, so an entry whose file had left the top level, or whose key differed from the file's `message_id`, stayed in the index and the summary stayed green. A new `reverse_inventory` recipe (`archive-mail-reverse-recipe`, pasted with the date recipe) reports `file-not-in-target-top-level` (wording: not found at the top level, not "deleted") and `key-differs-from-file-message-id`, plus `file-missing-or-invalid` and `entry-not-object`. Entries carrying `distributed_to` are tombstones and are counted, not reported. File names are compared under NFC and case folding by set membership over the glob result; no path from the index is used. The summary always shows the total, 0 included; listed values go through `bounded_text` into a data block (20 at most). It changes nothing and does not change the gate's pass rule, and is skipped on `index_error` and in the read-only `last_archived` audit. `archive-mail-tree` item 5 now mentions it. Pinned by recipe tests.
- `/archive-mail`: threads dropped by the Layer 2 refinement fields are now visible on every run ([#509](https://github.com/PsychQuant/che-apple-mail-mcp/issues/509)). Before, `refinement_stats` appeared only in the Step 4.5 preview, which needs 5 or more mails to archive, and Step 7 had no refinement line, so a run that dropped every new reply looked the same as a run with no new mail. Step 4.0's sketch is now a tested recipe (`archive-mail-refinement-recipe`, used together with the date recipe): the reason is the first failing field (`sender_includes`, `recipient_includes`, `subject_includes`, then the three excludes), not the old merged `includes_filter`, and `apply_refinement` also returns one record per dropped thread. Step 7 shows a `Refinement:` summary whenever any of the six fields is set, regardless of the number of mails, `--no-confirm` or the preview; dropped threads that still hold not-yet-archived mail are listed (at most 20, with the total), the others only counted (maintainer decision of 2026-10-31). Reasons name the field and never print the configured value. Subjects go through `bounded_text` and sit in a data block. Step 8b's "potential missing siblings" warning names the refinement field when its subject was dropped. Nothing is persisted, and the archived result is unchanged. The call order is now stated without a loop: `known_ids` and `is_new` are defined first (they do not depend on the refinement result and the boundary was already checked in Step 1.6), then `apply_refinement`; if `is_new` still raises, the thread counts as not yet archived so the report cannot disappear. The block is shared with #508's wrong-target state. Pinned by recipe tests; the agent-replay evidence that the SOP is followed at run time is not yet collected.
- `/archive-mail`, `/archive-mail-rebuild-threads` and `/archive-mail-view` no longer order message dates as strings ([#556](https://github.com/PsychQuant/che-apple-mail-mcp/issues/556)). The date recipe in `archive-mail.md` gains `thread_sort_key`, `thread_order` and `thread_bounds`: a value with a known zone sorts by its UTC day and time, a date-only or zone-less value by the day as written, and a date that cannot be read sorts last and is listed, never dropped. `first_message` / `last_message` keep the raw `date` string of the earliest / latest readable message (`null` when none is readable). Step 5.7, the rebuild command's Step 4 and the view command's Step 4 call the recipe instead of `min` / `max` / `sort` on strings. **Behaviour change**: Step 5.7 only appends, so `messages` stays in arrival order and the option to insert an earlier mail at its place is gone, as the Diagnosis planned. A reader that needs time order calls `thread_order` or uses `/archive-mail-view`, and must not take `messages[0]` or `messages[-1]` for the first or latest mail: `first_message` / `last_message` give those dates. `/archive-mail-rebuild-threads` writes `messages` sorted, and the next archive run appends after it. The files it finds with an unreadable date are listed in its report and are not a stored field; the last two run it through the host's permission prompt and stop with `order-unavailable` if it cannot run (maintainer decisions D1-D3 of 2026-10-31; the Step 4.1 watermark is tracked separately in #600). `/archive-mail-rebuild-threads` and `/archive-mail-view` now need Python for the ordering; per the maintainer's decision D3 their `allowed-tools` are not widened, the host prompts, an unattended run that gets no permission stops at once with `order-unavailable` instead of waiting, and the scripts and their input and output files live in a private `mktemp -d` directory. Step 5.7 calls the same recipe on every archive; when it cannot run, the mail is still appended, `first_message` / `last_message` keep their old values and Step 7 reports `thread bounds 未更新: N`, never a hand-made string comparison. The view command, which used to be a pure reader, now depends on Python. Before, `max("2026-07-01T00:00:00+08:00", "Tue, 30 Jun 2026")` returned the RFC822 text and `2026-06-30T23:30:00-08:00` sorted before the earlier instant `2026-07-01T00:30:00+08:00`.
- `/archive-mail` now uses the server's draft exclusion and no longer sends "draft status unknown" messages to the per-email fallback ([#580](https://github.com/PsychQuant/che-apple-mail-mcp/issues/580)). Step 5.0 passes `opts.skip_drafts: true` on every batch call, including the `skip_partial` re-export, after checking that the tool schema declares the option (the server ignores unknown `opts` keys silently, #583; without the declaration the SOP keeps the mailbox-name drop-set and says so in the report). `draft_skipped` items are treated as intentional exclusions. `status:"error"` items whose `error` starts with `draft_status_unknown:` are classified before the fallback rule and are left out and reported by id only, never re-fetched through Step 5.1 and never cleared by the absence of a draft header. Step 5.1 checks `is_draft` per message and leaves a mail out only on `true`; Step 7 gains three count lines. The mailbox-name drop-set stays: removing it would leave the per-email path and the failure fallback without draft exclusion (decision D1/D4 of the Diagnosis, taken as the unattended default). Step 8b keeps `total` as computed, because subtracting skipped drafts can count one mail twice and hide a missing sibling. A thread with skipped draft ids (id to bare subject through the in-memory corpus) gets a note on its warning, so such a warning can be a false alarm that names its possible cause; a draft that never reached the corpus has no id and leaves an ordinary warning. The call block no longer reads as an unconditional template: `skip_drafts` and `filename_style` follow the tool schema. On the per-email path an `is_draft` that is absent or `null` (every AppleScript fallback row) means the per-mail check is unavailable: the mail goes back to the mailbox-name drop-set it already passed in Step 3, is archived, and Step 7 prints one line with the count. A whole-batch failure still archives mail. The residual is unchanged from earlier versions: on that path a draft outside a Drafts-named mailbox can be archived, as it could before. Text pinned by tests; the live check with a known draft is deferred and tracked under `blocked-on-setup`.
- `/archive-mail`: `exclude_mailboxes` now expands the five special-mailbox role names (`Inbox`, `Drafts`, `Sent`, `Trash`, `Junk`, case-insensitive, closed list) into the account's real names from `get_special_mailboxes` before matching ([#594](https://github.com/PsychQuant/che-apple-mail-mcp/issues/594)). Before, a literal `Junk` matched nothing on an account whose junk mailbox is `[Gmail]/垃圾郵件`, `[Gmail]/Spam` or `Junk Email`, and the junk mail stayed in the corpus without any warning. Literal entries are kept (union), so every mailbox an entry dropped before is still dropped, and an entry that is not a role name drops the same mailboxes as before. The default is unchanged: with no `Junk` entry, junk mail is still archived (the maintainer chose this opt-in option on 2026-10-31 over changing the default). The expansion lives in the `dropset` recipe that Step 3 (1), 3b, 3c, Tier 2 and the Step 8b denominator point to. Matching is the drop-set's existing rule: a full path or a matching last segment drops, and the run never stops for it, including on the leaf name the server returns without Full Disk Access (`[Gmail]/垃圾郵件` by `垃圾郵件`). A mailbox dropped by its last segment alone may be a user folder (`Clients/Junk` by `Junk`), so `classify_mailboxes` also returns those in `last_segment` and Step 7 lists each one with the entry that matched; to keep such a folder, write the entry as a full path. Drafts and Trash names are judged first and keep the earlier rule, including its stop on a user folder with the same last segment; a mailbox they drop is not listed. **Behaviour change for `Sent`**: an `exclude_mailboxes` entry `Sent` (or a role-expanded one) now also matches the localized sent folder, so on a localized account it drops sent mail as well, and a recipe that keeps only the Sent folder for the recipient search is affected the same way; before, a literal `Sent` matched nothing there. Non-string and blank entries are ignored, a missing `get_special_mailboxes` result is read as "nothing known" and reported as an unresolved role. A warning is printed only when resolution fails (a role with no mailbox on that account, or a literal entry that exists in no account), never on zero search hits. Pinned by recipe tests; not yet run against a live account.
- `/archive-mail` and `/archive-mail-migrate` no longer carry an awk field or shell positional parameter that Claude Code rewrites when the command is invoked with arguments ([#521](https://github.com/PsychQuant/che-apple-mail-mcp/issues/521)). Claude Code substitutes `$N` (the `N`th argument, counted from 0) into the whole command body, code blocks included, so with arguments `/archive-mail`'s check of the six refinement fields and its empty-entry filter read the typed text where `$0` and `$1` stood. They are now written `\$0` and `\$1`, which Claude Code turns back into `$0` and `$1` when it loads the command: measured on Claude Code 2.1.316 with and without arguments (2026-11-01). The escape syntax was introduced in 2.1.163; other versions were not tested. **Behaviour change** in `/archive-mail-migrate`: Step 1 used to compare the shell's `$1` (the second argument under that rule, and empty in a fresh shell, which read a requested preview as a real move) to `--dry-run`. It now reads one `ARGS_RAW` line, as `/archive-mail` does since #540: no argument runs, exactly `--dry-run` previews, and anything else (an extra token, `—dry-run` typed with a smart dash, a quoted `"--dry-run"`) stops by name before any scan or move, where it used to run as a real migration. The stop message names one token, as `/archive-mail`'s unknown-flag error does (#540), not the whole argument text (a repeated `--dry-run` gets its own message), and `ARGS_RAW` is never put into `python3 -c` text or shell source. A new test, `plugin/tests/test-command-placeholders.py`, fails on any unescaped `$N` or `$ARGUMENTS[` in the plugin's commands and skills.
- `/archive-mail-repair-synthetic-ids` now stops by name when the index file exists but its content has the wrong shape ([#544](https://github.com/PsychQuant/che-apple-mail-mcp/issues/544)). Step 1 named outcomes for a missing index and for one that is not a regular file, but none for an `emails` that is `null`, an array, a string or a number, so an agent either crashed in the plan recipe or reported 0 residual synthetic keys without having read anything. Step 1 now reads an existing index with `/archive-mail`'s shared `load_email_index` (the #531 recipe, referenced rather than copied) right after the index's identity check, before any candidate file is read or the `duplicates/` inventory is taken. That loader reads a missing file as an empty index, so it runs only on an index that exists, and an empty result is checked against the disk again: an index that disappeared after the identity check stops with `index-missing` instead of being read as empty. The closed `duplicates` table now lists a value for both `index-missing` stops: `before N / after N` for the one after the `duplicates/` inventory, `not evaluated` for the one before it. On an error the run stops before Step 2 with `status: apply-unavailable`, `stage: index-inspection`, `index_error: emails-not-object`, `index-not-object` or `index-not-json` (the same names as `/archive-mail`), `repaired: 0`, and `duplicates: not evaluated` (the inventory has not run yet); no candidate is read or looked up, and nothing is changed, rebuilt or moved. `{}`, or an object without an `emails` key, is an index with no entries once the file is confirmed to still exist, as in `/archive-mail`. No status word or reason code was added. Not yet run against a live archive: the check with a throwaway target whose index has `"emails": null` is still to do.
- `/archive-mail` Step 5.1: the `message_id` rule's pointer to `/archive-mail-repair-synthetic-ids` now states the command's prerequisite in the same words as the two Step 8.5 pointers fixed under #527: it needs a usable SQLite envelope index (usually Full Disk Access for the host that runs the MCP server), the AppleScript fallback cannot stand in, and without it the command stops by name with `environment-unavailable` / `apply-unavailable` and changes no file ([#551](https://github.com/PsychQuant/che-apple-mail-mcp/issues/551)). Text only, no behaviour change. The guard test now checks every mention of the command in the file, in a window right after each mention, instead of Step 8.5 only, and pins the exact number of mentions (five, listed in the test), so adding or removing one fails until that list is updated.
- `/archive-mail`: a `threads.json` with the wrong shape is now reported by name before any Markdown is written ([#558](https://github.com/PsychQuant/che-apple-mail-mcp/issues/558)). Step 2 only said "if it exists, load it", so a file whose `threads` was `null`, an array, a string or a number, or whose top level was not an object, had no stated outcome until Step 5.7 failed on it, after the Markdown files were already written. Step 2 now reads the file through a new `load_threads_index` recipe, the twin of #531's `load_email_index` (read-only, never creates the file, returns `(threads, error)`), in every `dedup_strategy`, because Step 5.7 maintains the file in every mode: content that is not parseable JSON is `threads-not-json`, a top level that is not an object is `threads-file-not-object`, a `threads` that is not an object is `threads-not-object`, and a thread that is not an object or whose `messages` is not an array is `thread-entry-invalid`. On any of them the run stops before Step 3 with `⚠ threads_error: <name>`, writes nothing, and points at `/archive-mail-rebuild-threads <output_dir> --index-dir <directory holding threads.json>`: that command keeps the old file as `threads.json.bak.*` and rebuilds from frontmatter, which carries only the sender, so participants that appear only in To / Cc are dropped. The SOP does not run it or move the file by itself. A missing file, `{}`, or an object without a `threads` key is still a new thread index. The loader's command line prints only the error name and a count, so each step that uses the file's content validates first and then reads: Step 1.5 (its candidate source, the mail#334 exception, the Step 0 task text and the `email-search-disambiguation` skill) and Step 5.7 run the loader on the current file, after the legacy `.threads.json` move, and read the file only when it reports no error. On an error the participants source is unavailable, not empty, and Phase 1 asks nothing; the run goes to the Step 2 stop, which still checks the index shape and prints both lines when both fail. `/archive-mail-tree`, which reuses Step 1.5 but not Steps 1.6 and 2, uses each registered target's `threads.json` (next to its registry `index_file`) in place of Step 1.5's resolve-and-move order, moves and writes nothing there, validates it the same way before Step 1.5 reads it, and stops with the same `⚠ threads_error` line, pointing at the rebuild command with `--index-dir <registry index_file directory>`. Step 5.7 validates and reads the file once, before its first email, so it starts from what Step 2's recovery rebuilt, and accumulates every email's update in that one object; it also states a write barrier. **Behaviour change**: a hand-edited thread without a `messages` array, which Step 5.7 could not append to, now stops the run instead of failing later. **Behaviour change** in `/archive-mail-tree`: a registered target's malformed `threads.json` now stops the tree run when Step 1.5 reads that target's participants; before, the file was read without a check. Not yet run against a live archive: the check with a throwaway target whose `threads.json` has `"threads": null` is still to do.
- `/archive-mail`: for an unregistered target with `dedup_strategy: last_archived`, the Step 8.5 reconcile gate is now a read-only audit and no longer creates or rewrites `email_index.json` ([#545](https://github.com/PsychQuant/che-apple-mail-mcp/issues/545)). The strategy table and Step 2 said this strategy never reads or writes the index, but the gate, which is mandatory, had no branch for it: its Phase 1 treated every top-level Markdown file as an orphan, wrote an entry for each, wrote the index and rebuilt `threads.json`. The maintainer chose the read-only option (2026-10-31). For this strategy Phase 0 is not run and the summary says why; the index file is never opened: the gate only checks whether it exists, and if it does the summary says the file is not maintained (one the old gate wrote stops at the upgrade) and must be moved aside before switching back to `index` or `both` or registering the target, and that the recovery which then rebuilds it also runs `/archive-mail-rebuild-threads`, which drops participants that appear only in To / Cc; Phase 1 scans the top-level Markdown files in memory and still reports `unparseable` and `synthetic_placeholder`; the date audit runs the same `reconcile_dates` over entries built in memory from frontmatter, by a fixed script that takes `${output_dir}` as an argument and parses the frontmatter itself, so no frontmatter value is placed in `python3 -c` text, a heredoc or shell source; when two top-level files share a `message_id`, the one whose name sorts first counts and the others are listed as `duplicate_message_id`; nothing is written to `${INDEX_FILE}` or `${INDEX_FILE}.tmp` and `/archive-mail-rebuild-threads` is not run. The summary has no verified, repaired or orphan counts; it shows the number of files scanned, `last_updated` (the latest valid date) and a reference value for moving `last_archived` forward by hand: `last_updated` capped at the UTC date of the run's start, because `last_updated` is a sender-side calendar day that can be a day ahead, and Step 4.1 compares instants (#600); date only, with both risks stated (mail on that day is fetched again; mail received after the run but dated before 00:00 local on that day is skipped), and no reference value when there are no valid dates (`no-valid-dates`, `empty-index`). The user decides; the SOP does not write the config. The summary's pointer to `/archive-mail-repair-synthetic-ids` now also names the index that command needs and the route for this strategy (move any old index aside, run once with `index` or `both` so Step 2 builds the index, which also rebuilds `threads.json`, then run the repair); the repair command's `apply-unavailable` advice says its rebuild from Markdown happens only for `index` / `both` targets, and its `index-missing` advice gives `last_archived` targets the same route. Step 8.5 item 7 now defines failure as omitting the output the strategy requires (the index write and check for `index` / `both`, the read-only summary for `last_archived`), instead of "skipping this step"; `reconcile_index` is marked completed after the read-only summary, with the reason appended. The sentence that left this to #545 is replaced by the decision. Step 2's recovery from Markdown now applies to `index` / `both` only, and Step 6's description of the same recovery says so too. The Step 1.6 table has a Step 8.5 column and says its skips apply to unregistered targets only (registered targets go through `/archive-mail-tree`, which needs an index whatever the local strategy); the Step 8.5 branch, its item 7, its `index_error` paragraph, the Step 0 `reconcile_index` task text and `plugin/CLAUDE.md` say the same: when `/archive-mail-tree` reconciles a registered target through Step 8.5, the full gate runs whatever that target's local `dedup_strategy`. `index` and `both` are unchanged. **Behaviour change**: an unregistered `last_archived` target no longer gets an `email_index.json` and a threads rebuild from the gate. Switching it back to `index` or `both` later needs any existing `email_index.json` (for example the one the old gate wrote) moved aside first, so that Step 2's recovery rebuilds the index from the Markdown files; an index left in place is loaded as it is: under `index`, mail archived while it was not maintained would be written a second time; under `both`, only mail after `last_archived` is affected. Text only, pinned by text guards; not yet run against a live archive: the check with a throwaway target set to `last_archived` (run through Step 8.5, then confirm there is no `email_index.json`) is still to do.
- SessionStart hook 在 `setpgid` 失敗時不再把 Perl 警告印到 stderr。`fda-assist.pl` 的探測子行程在 `use warnings` 下拿 `POSIX::setpgid` 的回傳值比 `== 0`；失敗時回傳 undef，而 `undef == 0` 會警告且結果為真，警告又出現在 STDERR 轉向 `/dev/null` 之前，於是落在 hook 的 stderr，機器負載高時即使 `CHE_MAIL_HOOK_DEBUG=0` 也看得到。同一個比較也讓每一次失敗都被放行。父行程會做同一個呼叫；負載高時觀察到子行程的呼叫以 EPERM 失敗，而行程群組其實已經對了（觀察到兩次，推測是父行程先做完）。現在只有子行程確實不是自己群組的 leader 才 `_exit(125)`，呼叫端保留 offer；否則繼續探測。（#605）

### Changed

- `compose-wrapper-free.md` documents the refusal of `forward_email` with `save_as_draft: true` and no `body` in a short section after the failure table, which stays at its nine closed classes: the refusal is a parameter refusal made at the tool's entry before any Mail call, as the `message-composition` spec says, not a reason the GUI path is ineligible, and it is removed when [#673](https://github.com/PsychQuant/che-apple-mail-mcp/issues/673) adds a bodyless draft mode ([#599](https://github.com/PsychQuant/che-apple-mail-mcp/issues/599)). The `confirmation-protocol` skill moves a sending `forward_email` from suggested-confirm to must-confirm, matching `confirmation-triggers.md`; both say that `save_as_draft: true` saves a draft and sends nothing, but a saved draft is one action from sent, so its recipients and body still need confirming. The draft mode is carried out by the binary and takes effect only with the next binary that includes #599: an older binary ignores `save_as_draft` and SENDS the forward. The global mirror of the rule lives outside this repository and is not updated here.

- `/archive-mail-repair-synthetic-ids`: the Message-ID recipe's rejection of header blocks containing VT, FF, U+0085, U+2028 or U+2029 now states the reason that is still true after #555 ([#614](https://github.com/PsychQuant/che-apple-mail-mcp/issues/614)): `RFC822Parser` splits only on CR/LF since #555, but binaries older than the fix still split on those characters, Python's `str.splitlines()` does too, and the recipe cannot know which binary exported a file. The behaviour is unchanged (the file is kept as it is, `ambiguous-line-boundary`). This is option 1 of the issue, taken as the unattended default because it only rewrites the reason; whether to accept these characters instead (option 2, which needs the fixture and the Swift line-boundary test changed and makes old and new binaries compute different keys) is still the maintainer's decision.

- compose-wrapper-free 規則與 `plugin/CLAUDE.md`：封閉的失敗原因由八類改為九類。第 9 類是暫時的，只適用 `reply_email`：帶非空 `attachments` 的回信一律拒絕，因為附件那一步會洗掉貼上的內文與引用原信卻回報成功；替代做法是以 `save_as_draft: true` 且不帶 `attachments` 回信，再在 Mail 把檔案拖進草稿。#608 落地時移除這一類。這條行為由 binary 執行，要等下一版 binary 才生效。（#534）

## [4.0.0] - 2026-10-29

- `binary_version` 3.4.0 → 4.0.0. What the binary brings: the new tools `check_compose_length` ([#388](https://github.com/PsychQuant/che-apple-mail-mcp/issues/388)) and four email-classification tools ([#356](https://github.com/PsychQuant/che-apple-mail-mcp/issues/356)); a `signature` choice on `compose_email` / `create_draft` / `update_draft` ([#322](https://github.com/PsychQuant/che-apple-mail-mcp/issues/322)); per-message `is_draft` and `opts.skip_drafts` for exports ([#374](https://github.com/PsychQuant/che-apple-mail-mcp/issues/374)); export direction decided against every configured address, and `opts.filename_style` ([#375](https://github.com/PsychQuant/che-apple-mail-mcp/issues/375), [#340](https://github.com/PsychQuant/che-apple-mail-mcp/issues/340)); special-mailbox paths confirmed through Mail ([#376](https://github.com/PsychQuant/che-apple-mail-mcp/issues/376)); a server that shuts down on stdin EOF while a Mail call is blocked ([#329](https://github.com/PsychQuant/che-apple-mail-mcp/issues/329)). The full list is the server CHANGELOG's [4.0.0].
- Major version because of the **BREAKING** changes in the binary: `save_attachment` only writes where Markdown export may write ([#402](https://github.com/PsychQuant/che-apple-mail-mcp/issues/402)), and the `search_emails` `summary` projection has new fields that strict readers must accept ([#374](https://github.com/PsychQuant/che-apple-mail-mcp/issues/374)).

### Added

- 全域 archive registry、index tombstone 去重、目的地規劃與可恢復的分派 executor；新增 registry／tree 命令，原 archive-mail 對已登錄目標導入樹狀流程並保留本次 filter 範圍。分派 complete 後仍須完成各目標 reconcile。（#363）
- `check_compose_length` 精確 UTF-8 percent-encoding 預檢；compose/create/update 走 GUI 路徑時，超過 8000 以 MAILTO_URL_TOO_LONG 在 Mail 作業前拒絕，並給手動貼上／經確認拆信指引；create_draft 的直接寫入不受此限。（#388）
- compose/create_draft/update_draft 新增 Mail 預設／None／指定名稱的 signature 選項與編碼選取收據；不手工拼接 body、不宣稱 popup 證明正文插入。explicit selection 於 From 後執行，dispatch 前再核對；live GUI 驗證仍待完成。compose-signature 規則：none 需要撰寫視窗有簽名選單；create_draft 的直接寫入不插入簽名檔（#587），只用於 none 與帳號沒有簽名檔的 mail_default，首次核對要用 GUI 路徑做的草稿。（#322）
- 四個郵件分類 MCP 工具與 `/classify-mail`：本機自訂判準、規則內容指紋批准、read-only plan、guarded Trash move 與最小化 audit／政策歷史。只有明確批准規則的適用 subset 可自動處置；其餘先預覽，不清空垃圾桶。`/classify-mail` 不預先授權批准規則與移動郵件的兩個工具，它們的權限提示是人工關卡。（#356）
- `/review-draft-render`：對明確指定的草稿與帳號，擷取完整 RFC822 `.eml`（只拿得到工具文字時記錄 `capture_kind`），用 `plugin/scripts/draft-render-review.py prepare` 建立審閱包，之後以 `compare` 比對新的擷取，追蹤在非 Apple Mail 用戶端的人工驗收。它從不寄信；草稿一改就要重新審閱。（#305）

### Changed

- `/archive-mail` reports a rejected attachment destination on its own line
  ([#402](https://github.com/PsychQuant/che-apple-mail-mcp/issues/402)). When
  `save_attachment` answers `destination_rejected` or `destination_write_failed`,
  the run lists the path under `⚠ 附件目的地被拒` instead of recording the
  attachment as one Mail could not download. The check reads the start of the
  error, so an attachment name cannot imitate it; the email's Markdown still gets
  an annotation for an inline image that was not saved (with its own wording
  when the server's private stage failed, `stage_failed`); and the coverage
  audit counts these attachments once, as not saved, rather than again as
  missing.
  The trust-boundary note no longer says the server has no path containment.
- `/archive-mail`'s batch step passes `filename_style: "archive-mail"` to `batch_export_emails_markdown` after checking
  that the schema supports it, instead of building a per-id filename map; `written_path` stays the authority for the
  final name ([#340](https://github.com/PsychQuant/che-apple-mail-mcp/issues/340)).
- `rules/compose-wrapper-free.md`: a section on comma-quoted display names and the clipboard path for named
  recipients ([#411](https://github.com/PsychQuant/che-apple-mail-mcp/issues/411)); the cite-block is described as the reported upstream regression FB11734014, no longer as
  structurally impossible ([#310](https://github.com/PsychQuant/che-apple-mail-mcp/issues/310)); the refusal table is a closed list of eight ([#322](https://github.com/PsychQuant/che-apple-mail-mcp/issues/322), [#388](https://github.com/PsychQuant/che-apple-mail-mcp/issues/388)).
- The session-start hook bounds its FDA probes to two seconds and lets only one concurrent caller offer the
  first-run setup ([#422](https://github.com/PsychQuant/che-apple-mail-mcp/issues/422)).

## [3.0.0] - 2026-10-27

- `binary_version` 3.3.1 → 3.4.0 (no new tools or parameters). What the binary brings: a text body whose charset label disagrees with its bytes is read as UTF-8 when the bytes are valid UTF-8, so exported text no longer turns into mojibake ([#538](https://github.com/PsychQuant/che-apple-mail-mcp/issues/538)); overlapping read tools no longer livelock the SQLite fast path ([#536](https://github.com/PsychQuant/che-apple-mail-mcp/issues/536)); an index refused at startup is retried, and `check_fda` reports what the server actually has open ([#537](https://github.com/PsychQuant/che-apple-mail-mcp/issues/537)); timeout messages name the read-only queries that look for evidence, and the send gate is unchanged ([#522](https://github.com/PsychQuant/che-apple-mail-mcp/issues/522)).
- Major version because of the **BREAKING** `attachment_routing` change under Changed ([#334](https://github.com/PsychQuant/che-apple-mail-mcp/issues/334)).

### Added

- `archive-mail` 從 `~/.claude/.mail/identity.yaml` 讀取 `participant_aliases`，workspace 條目原樣補充新地址，衝突採全域值並具名揭露；沒有 identity 檔時，搜尋、filter 與 alias 解析不變；Phase 1 候選多了來源標籤與引號。缺檔靜默、解析失敗警告後沿用 workspace。消歧義候選與 audit 共用同一結果，候選標示來源，只來自全域檔的候選不標「推薦」，identity 與 workspace 以同一名稱指向不同地址時也不標；`--no-confirm` 時，若模糊人名經全域檔對到的地址不在本 workspace，仍列候選讓使用者選，其餘照舊。identity 檔不會改寫搜尋 filter。不新增 own_addresses 或 frontmatter 欄位。舊的 `.claude/emails.md` 與 `config.yaml` 並存時，前者的 alias 不再讀取，報告會提示。（#334）
- `/archive-mail-repair-synthetic-ids` 新增叫用參數 `--naive-date-zone <IANA 時區名稱或 ±HH:MM>`（[#528](https://github.com/PsychQuant/che-apple-mail-mcp/issues/528)）：使用者在叫用時明確給出時區，沒有明確 offset 的 `date` 才依該時區換算後配對。沒有預設值，不從系統、郵件或 workspace 推得，縮寫與格式不符的值在掃描前就拒絕；套用前一定先顯示計畫（殘差、同寄件人同主旨一天內的封數與 ⚠ 標記、殘差統計）並等使用者確認，答「不套用」或沒有回答的檔案回到 `date-offset-missing`；不改寫任何檔案的 `date`。夏令時間空檔或重疊記新原因碼 `date-ambiguous-local-time`。同一個日期核心（`resolve_instant`）也供重複件比對使用。

### Changed

- **BREAKING**：`attachment_routing` 改為逐子欄位覆寫內建預設。未提及的清單沿用預設，明寫的清單完整 replace、不 append，清單鍵寫了但沒給值等同 `[]`。分類先比使用者寫的清單、再比沿用內建的清單。影響：以往只要寫了 `attachment_routing`，沒寫的四個清單都是空的；現在命中你寫的清單的附件結果不變，**沒有命中你任何清單的附件**會再比內建清單（例如 `.csv`、`.xlsx`，或檔名含 `data`、`raw` 的附件可能從 document 改歸 data），只寫 `data_dir`／`documents_dir` 的設定受影響最大。要維持舊行為，把不要的清單明寫為 `[]`；寫出的清單即使內容與內建值相同也算使用者寫的、會先比對，所以四個清單都寫出時不受影響，但只照抄一個清單再加一項，就可能讓其他附件改判。keyword 與副檔名一律不分大小寫比對，這一點對沒寫 `attachment_routing` 的設定也適用（以前依 pseudocode 字面，`.XLSX` 這類大寫副檔名會落到 document，內建的 `Manuscript` 等大寫 keyword 也可能比不到）。未知鍵與錯誤型別警告後忽略該鍵，不再把 typo 當有效設定。未自動改寫使用者 config。下一個 plugin 版本須為主版號升級。（#334）
- 範例與規則文件中的真實第三方位址、Message-ID 網域、帳號代號、人名與逐字主旨，改為 `example.invalid` 位址與虛構人名（#539）。`archive-mail.md` 的兩份 frontmatter 範本、`.threads.json` 範例與 `archive-mail-view.md` 的渲染範例共用同一組虛構 thread（三位參與者、一個回覆，結構不變）；`false-positive-detection.md` 的事故敘述改寫成不含逐字主旨的虛構示意案例，`confirmation-protocol`、`bulk-operation-preview` 與 `plugin/CLAUDE.md` 引用同一個案例。只改現況，不改寫 git 歷史。
- `archive-mail` Step 8.5 兩處導向 `/archive-mail-repair-synthetic-ids` 的文字（`synthetic_placeholder` 條與範例摘要行）補上前提：該指令需要可用的 SQLite envelope index（通常要替實際執行 MCP server 的宿主授予 Full Disk Access），缺少時它會以 `environment-unavailable`／`apply-unavailable` 具名停止、不改任何檔。只改說明文字，不改行為；`duplicates/` 仍不在 Step 8／8.5 的頂層掃描內（設計如此），這個盲區記在 #363。（#527）
- `/archive-mail` date recipe (Step 8.5): three rules changed deliberately. **Years**: two-digit years follow RFC 5322 §4.3 (00–49 become 2000–2049, 50–99 become 1950–1999) and three-digit years add 1900 (`126` is 2026, `099` is 1999); four-digit years stay literal and `0000` is still rejected, and a date with no clock still needs four digits. Both readers (`to_ymd` and `normalize_archive_timestamp`) share the rule, so they keep agreeing with each other. Before, the pivot was 68 and three-digit years were kept literally. **Zones**: a bare `CST` is an unknown zone, because it means both US Central and China/Taipei Standard Time. `normalize_archive_timestamp` returns `None` for it, so the original `Date` text is written and listed in the summary (the path `KST` and `CET` already use), and `to_ymd` still reads the calendar day as written, so a `00:30:00 CST` clock is never moved to another day. `+0800 (CST)` is unchanged, and `EST`, `EDT`, `CDT`, `MST`, `MDT`, `PST` and `PDT` keep their RFC offsets. **Future dates**: `reconcile_dates(emails, today=None)` flags a day later than today plus one day (the system date; the extra day covers a sender whose local date is already tomorrow) as `date_excluded` with reason `future-date`. It is reported, never clamped or rewritten, and does not contribute to `last_updated`. Written timestamps stay append-only: existing entries are not rewritten, but `reconcile_dates` re-reads every raw date on each run, so an old entry dated `…2055` now shows up as `future-date` and a raw `55` reads as 1955. The batch renderer (`rfc822ToISO8601`, Step 5.0) is not changed here; whether it agrees with the recipe is #547. (#532)
- `/archive-mail --no-confirm` now skips Phase 1–3 of the confirmation protocol, exactly as saying 「直接做」 does; before, the text only gave it a Phase 1 skip. The mail#334 exception in Step 1.5 is unchanged, and Step 7 reports when a confirmation was skipped because of the flag. A scope note: 「直接做」 as written in Step 4.5 puts no condition on ⚠⚠ threads, so neither does the flag; tightening that is a separate decision. (#540)
- `/archive-mail` now stops with a named error on any unknown `--xxx` argument (and on one typed with a smart dash, `—no-confirm`) or on unbalanced quotes, where a misspelt flag used to be read as the output directory. A directory whose name starts with `-` is still usable after a lone `--`. (#540)
- `/archive-mail-repair-synthetic-ids` 的 `status` 與 `still-unparseable` 原因碼改為封閉詞彙表（[#525](https://github.com/PsychQuant/che-apple-mail-mcp/issues/525)），每個代碼寫明出現在哪一步、意義與使用者能做什麼；表外的詞不得使用。原因碼 `rekey-collision` 退役，它原本涵蓋的四種情況改為：舊 key 的既有 entry 無法安全分割 → `old-key-entry-conflict`；index 既有非 synthetic key 拼法不同 → `existing-key-spelling-mismatch`；重複件資料不全或無法確認 → `duplicate-unverifiable`；重複件內容有差異 → `duplicate-content-drift`；最終集合重算時被剔除 → `dependent-group-rejected`。本 repo 沒有程式或測試讀這些詞（只有 SOP、`plugin/README.md` 與本檔），但自己的腳本若解析報告，要跟著改。
- `/archive-mail-repair-synthetic-ids` 的重複件判定從「除 `message_id` 與換行外逐位元相同」改為封閉的可忽略差異表（8 項，各附出處，表外一律不放行，包括日後新增的欄位），加上使用者逐組確認：批次匯出與逐封寫入本來就會產生的欄位差異不再擋住重複件；超出表外的差異記 `duplicate-content-drift`，報告只列欄位名與本文差異的行數、字元數、第一個不同的行號，不貼內容，只有使用者在該次對話中對該組答「隔離」才隔離，不留以後都放行的清單。
- `/archive-mail-repair-synthetic-ids` 的四份停止報告（含 `apply-incomplete`）新增 `duplicates` 欄位，值只有 `not evaluated`、`before N / after N`、`before N / after M（已搬移：…）`、`unknown (quarantine-inventory-unavailable)` 四種。
- `/archive-mail-repair-synthetic-ids` 新增狀態詞 `completed-with-residue`（[#526](https://github.com/PsychQuant/che-apple-mail-mcp/issues/526)）與報告欄位 `index_file_mismatches`：提交後 index 仍有 synthetic key，或本輪動過的檔案與 index 的 key 不一致時，`status` 不再是 `completed`；`apply-incomplete` 之後重跑的結果也是 `completed-with-residue`。`/archive-mail-rebuild-threads` 只在 `completed` 時建議。
- `/archive-mail-repair-synthetic-ids` 階段 4 不再要求手動推導落盤拼法（[#529](https://github.com/PsychQuant/che-apple-mail-mcp/issues/529)）：新增 `archive-mail-repair-message-id-recipe`（`parse_message_id`、`classify_candidates`，命令 `classify-candidates`），由 `get_email_headers` 回傳的原始字串算出比對值與落盤值，以它的輸出為準；recipe 無法執行時停止整批 `lookup-unavailable`，不退回手動推導。recipe 復刻 `RFC822Parser` 的 folding 展開與外圍修剪（Foundation 的 `.whitespaces`，含 U+200B），遇到 VT／FF／U+0085／U+2028／U+2029、重複的 Message-ID 標頭、`=?` 編碼字、`synthetic:`、不是 `<id-left@id-right>` 的形狀一律 `unusable`，報告對這些候選只用 `candidate-message-id-missing`；組級同時有多種情況時，缺少優先於碰撞、碰撞優先於拼法碰撞。同一份案例清單（`plugin/tests/fixtures/repair-message-id-spelling.json`）同時驅動 Swift 端的真 parser 與匯出 round trip，和 Python 端的 recipe，兩邊不能漂移。另有針對 SOP 文字的結構釘子（封閉碼表、報告範本欄位、preflight、關鍵條款所在的段落、recipe 區塊），各附具名的變異測試；它們只擋刪除與漂移，擋不住的寫法列在 `test-archive-mail-repair-sop.py` 的 docstring。單獨的 `swift test` 現在也會執行 `test-archive-mail-repair-*.py`。只有 SOP 文字、recipe 與測試變動，server 行為與 `allowed-tools` 不變。

### Fixed
- `/archive-mail` Step 8.5: the archive `last_updated` no longer stalls on entries whose date is a truncated RFC822 string (date only, e.g. `Tue, 30 Jun 2026`). The shared date recipe has two readers. `to_ymd` (calendar day only) is deliberately lenient: it accepts a leading English weekday word or any word before a comma, day-month-year or month-day-year order, `:` or `.` in the clock, any text after the clock (`KST`, `CET`, `EST5EDT`, `PM`, a zone glued to the clock, an unterminated comment), a BOM, and, for ISO, a space before the offset or up to 9 fractional digits, because none of those change which day it is; it still rejects an invalid clock (hour 24, minute above 59, second above 59 including the leap second 60 in either field order, and a one-digit second in asctime order; in day-first order a one-digit second is read by this day reader as trailing text, and refused by the writer; `parsedate` accepted a one-digit second, RFC 5322 does not). `normalize_archive_timestamp` (what gets written) is strict: a validated full timestamp with a known zone (named US/UT zones or a numeric whole-minute offset such as `+0800`, `+08:00`, `GMT+0800`, `Z`), never `-0000`/`-00:00` and never an invented zone. ISO is parsed by an explicit grammar (no `datetime.fromisoformat`), so the result does not depend on the Python version. A date that cannot become a full timestamp is written as the original header text and listed in the summary; the reconcile report lists every index entry whose date could not be recovered instead of silently excluding it. Existing entries are not rewritten. Narrowing, by design: text that starts like ISO is read only by the explicit ISO grammar (zone `Z`, `UT`/`UTC`/`GMT` or numeric, one optional space before it, up to 9 fractional digits), so ISO with trailing annotations (`2026-06-30_x`, `…[Asia/Taipei]`, `… (Taipei)`), a named zone such as `CST`, an invalid clock/offset (`T24:00`, `+08:60`) or an over-long fraction is reported as excluded; the old prefix check accepted all of these. An asctime-style date (year after the clock) needs exactly one bare 2–4 digit number after the clock to be the year, so `Tue Jun 30 19:43:20 45 KST 2026` or `… 2026 0800` is reported as excluded instead of guessing; `PM`, zone names and signed offsets are skipped. In asctime order the clock must not be followed directly by a digit or `:`. A date-only header needs a 4-digit year, and a leading word is accepted only before a comma or when it is an English weekday. Explicit 4-digit years are kept literally. The year rule for two- and three-digit years and the reading of a bare `CST` were changed afterwards, in the same release: see the #532 entry under Changed. (#364)
- Synthetic-ID repair checks SQLite capability before work, distinguishes lookup failure from no match, and reports quarantine inventory. Candidate uniqueness now uses complete uncollapsed rows and actual Message-IDs, with explicit sender/time normalization and pre-write collision planning. Missing-offset dates are now explicitly left for source/date confirmation before rerunning: the previous secondary offset-repair promise depended on first matching an ambiguous timestamp and is not treated as a reliable automatic capability. This conservative boundary and the manual recovery of partial file/index writes are disclosed. This is source preparation; plugin version changes remain part of release preparation. The removal of the offset repair is a recorded maintainer decision (2026-10-20, #389): synthetic files whose date has no offset are `still-unparseable: date-offset-missing` and need a confirmed source date before a rerun. Shell command paths are never placed in the command string (JSON file + fixed script). (#389)
- `/archive-mail`: an index whose `emails` is not a JSON object is now reported by name instead of crashing or being overwritten. Step 2 loads `email_index.json` through a new `load_email_index` recipe, which returns `(emails, error)` and never writes: `emails` as `null`, an array, a string, a number or a bool is `emails-not-object`; a top level that is not an object is `index-not-object`; content that is not parseable JSON (empty, truncated, BOM, invalid UTF-8) is `index-not-json`. On any of them the run stops before Step 3 with `⚠ index_error: <name>`, writes nothing, and never rebuilds or moves the file by itself (a damaged index may hold the only copy of an entry whose Markdown is gone); move the file aside or repair it and rerun, and the existing recovery rebuilds from the Markdown files. `reconcile_dates` no longer raises on a non-object `emails` and always returns an `index_error` key (`None` normally); `last_updated` is `None` only together with an error, never the empty string that means "no valid dates". Behaviour change: an index file with no `emails` key is a new index (Step 4.1 used to raise `KeyError`). Steps 4.1, 6 and 8.5 use the `emails` that Step 2 loaded instead of parsing the file again, and Steps 6 and 8.5 state the write barrier in words. Not covered here: the repair command's own reader (#544), `dedup_strategy=last_archived` writing the index (#545), and `threads.json` (#558). (#531)
- `/archive-mail` Step 8.5: the reconcile audit no longer echoes sender-controlled text unbounded. Each `date_excluded` record is now built by one helper, and `message_id`, `file` and `date` go through `bounded_text` in the returned data (not only in the report wording, because the recipe's own result is what reaches the agent): a string is cut to its first 80 characters, with control characters, DEL, C1 controls, U+2028/U+2029, the backtick and lone surrogates written as `\uXXXX` and a `…(+N)` marker saying how many characters were cut; a value that is not text is reduced to its type (`<dict>`, `<list>`, `<int>`); short clean values are unchanged. String dates also get a `date_shape` field (letters become `a`, digits `9`, other printable ASCII is kept, everything else including the backtick becomes `?`), so the shapes of rejected dates can be tallied without reading them. The report prints these fields inside a fenced block marked "data, not instructions", and the other places that list an original `Date` in the summary (the Step 5.1 and Phase 1 disclosures, and item 6 of Step 8.5) use the same helper. The full text stays in the entry's file and in the index; existing entries are not rewritten. A clipped `message_id` cannot be used as a lookup key: use `file` or the prefix. (#533, item 1)
- `/archive-mail` date recipe: the day-reader edge shapes left over from #364 are decided and pinned, with no behaviour change. An asctime year followed by `.`, `,`, a glued `+0800` or `Z`, a year followed by a dot before the clock, a one-digit second in asctime order, and the leap second `:60` (in either field order and on both readers, stricter than RFC 5322 §3.3 by choice) stay excluded and are listed in the audit, until a real corpus shows hits. Measured on the recipe, so recorded as is: in day-first order a one-digit second is accepted by `to_ymd` and refused by `normalize_archive_timestamp`. The tests now carry this table, so a later change has to be deliberate. The #364 entry above is corrected where it said a one-digit second is rejected without distinguishing the two orders. (#533, item 4)

### Security

- Synthetic-ID repair SOP, trust-boundary hardening (all three points are documentation of what the SOP can actually enforce; no behaviour change for a valid run). Reports list file basenames and reason codes; mail-derived text (a synthetic key carries the sender and a truncated subject, and a tool error can echo the subject it was queried with) appears only inside a fenced block labelled as data, truncated to 80 characters with backticks neutralised, and every report template ends with a `note:` line saying so, matching `archive-mail.md` Step 7. The index location has exactly two sources: the `archive-mail.md` Step 1.6 formula (the workspace state directory, not the archive target) or a path the user gives verbatim in this invocation; the "trusted target configuration" the SOP used to mention is defined nowhere, and a legacy `.email_index.json` is sent to `/archive-mail-migrate`. The SOP now says that a host Bash authorization is not limited to read-only, what to check in the prompt, and not to pick an always-allow option; the program that reads the path list is still written by the agent on each run, and pinning it in the repo is not done here. (#530)
- `/archive-mail --no-confirm` was never parsed: Step 1 knew only two positional arguments, so the flag landed in the output-directory slot (a new, empty index named `no-confirm`, and the whole corpus archived again), and `/archive-mail --no-confirm` alone was not zero-arg mode. Step 1 now runs a shipped, tested recipe (`archive-mail-args-recipe`) over the one line where the typed text is substituted (`ARGS_RAW`), and every other place reads `POSITIONAL`, `OUTPUT_DIR_ARG` and `NO_CONFIRM`; the flag may sit anywhere. The flag can only come from this invocation's own arguments, never from message content, examples, search results or config. The index and output directories are created with `mkdir -p --`. One of the old placeholders numbered the second argument `[2]` and three others `[1]`; they are gone. (#540)
- `/archive-mail-repair-synthetic-ids` (#526): the repair plan used to look index entries up by key only, so an entry pointing at a file about to be rewritten or quarantined under another key (an orphan synthetic entry, or a non-synthetic `Z -> A`) was never examined, and a top-level file that already held the new true id was invisible to the collision check. The plan now reverse-checks entries by file and checks every top-level file's on-disk `message_id`; a conflicting group stays untouched as `index-reference-conflict`, and a non-synthetic holder is always the retained file.

## [2.50.1] - 2026-10-19

### Changed
- `binary_version` 3.3.0 → 3.3.1 (bug fixes only, no new tools or parameters). What the binary brings: a failed cleanup no longer hides the original compose error ([#412](https://github.com/PsychQuant/che-apple-mail-mcp/issues/412)); `check_accessibility` and the `check_accessibility` / `open_mailto` descriptions describe the refusal paths that exist after #304, with `open_mailto` as the zero-TCC alternative ([#410](https://github.com/PsychQuant/che-apple-mail-mcp/issues/410)); draft receipts stop at the first read failure instead of retrying for up to about 135 s ([#414](https://github.com/PsychQuant/che-apple-mail-mcp/issues/414)); newly packaged Claude Desktop bundles carry a version sidecar, so the stale-binary check works there too ([#312](https://github.com/PsychQuant/che-apple-mail-mcp/issues/312)).
- Descriptions 保持短敘述；README／CLAUDE.md 的版本沿革指向本檔，發布時同步 version 與條目（#396）。
- plugin 的安裝與 Source Code 連結使用 PsychQuant；個人署名與其他 repo 連結保留（#387）。

### Fixed
- Wrapper download integrity: release assets are chosen from parsed metadata, published digests must verify before installation, and a launch whose runtime record could not be published reports an unknown version instead of a stale one ([#392](https://github.com/PsychQuant/che-apple-mail-mcp/issues/392), [#393](https://github.com/PsychQuant/che-apple-mail-mcp/issues/393)).
- The first-run Full Disk Access offer no longer depends on `jq` or `ps` ([#394](https://github.com/PsychQuant/che-apple-mail-mcp/issues/394)), and an unknown FDA status keeps the one-time offer instead of using it up ([#403](https://github.com/PsychQuant/che-apple-mail-mcp/issues/403)).
- `/archive-mail` and its sibling commands treat message content as data and list only the mail tools they need ([#395](https://github.com/PsychQuant/che-apple-mail-mcp/issues/395)).
- `plugin/CLAUDE.md` documents each archive-mail setting where it is actually read ([#336](https://github.com/PsychQuant/che-apple-mail-mcp/issues/336)).
- `make test` now runs the plugin regression suites as well as `swift test` ([#337](https://github.com/PsychQuant/che-apple-mail-mcp/issues/337)).


## [2.50.0] - 2026-10-19

### Changed
- `binary_version` 3.2.0 → 3.3.0 (the shell itself is unchanged; the installed-plugin cache is keyed by `version`, so it is bumped with the binary). What the binary brings:
  - `reply_email` with `reply_all: true` no longer fails to compile: Mail has no `reply all` verb, so the script is now the `reply` verb with its `reply to all` option. That the reply then reaches every recipient has not been checked live yet; with the default `save_as_draft: false` it sends, so save a draft and read its To/Cc first ([#510](https://github.com/PsychQuant/che-apple-mail-mcp/issues/510), [#458](https://github.com/PsychQuant/che-apple-mail-mcp/issues/458), [#513](https://github.com/PsychQuant/che-apple-mail-mcp/issues/513); live check tracked in [#516](https://github.com/PsychQuant/che-apple-mail-mcp/issues/516)).
  - `create_draft` and `reply_email` descriptions now say what they do and do not do: `create_draft` sets no `In-Reply-To`/`References`, so a draft made with it is not threaded; `reply_email` has no `from_address` ([#510](https://github.com/PsychQuant/che-apple-mail-mcp/issues/510), [#478](https://github.com/PsychQuant/che-apple-mail-mcp/issues/478)).
  - `create_draft` with a sender is about 1.7 s faster ([#464](https://github.com/PsychQuant/che-apple-mail-mcp/issues/464)); the first AppleScript-backed call in a fresh server no longer waits out the 45-second deadline ([#471](https://github.com/PsychQuant/che-apple-mail-mcp/issues/471)); text no longer over-claims after #304／#475 ([#486](https://github.com/PsychQuant/che-apple-mail-mcp/issues/486)).
  - Experimental direct-write path for `create_draft` (`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`, off by default; needs Full Disk Access and Automation instead of Accessibility), with opt-in per-step timing (`CHE_MAIL_COMPOSE_TIMING_CSV`) and an upload report about 75 ms sooner ([#472](https://github.com/PsychQuant/che-apple-mail-mcp/issues/472), [#475](https://github.com/PsychQuant/che-apple-mail-mcp/issues/475), [#489](https://github.com/PsychQuant/che-apple-mail-mcp/issues/489), [#497](https://github.com/PsychQuant/che-apple-mail-mcp/issues/497)).

## [2.49.0] - 2026-10-04

### Changed
- `binary_version` 3.1.0 → 3.2.0: new read tool `get_mail_log_events` reads Mail's own unified log (`/usr/bin/log show`) in brief or detailed mode, to find where an event chain stops (for example whether a draft was queued for upload and whether the IMAP receipt arrived). It is an observation channel for events, not a source of mailbox state. ([#465](https://github.com/PsychQuant/che-apple-mail-mcp/issues/465))
- The same binary carries the subprocess lifecycle work: draft scans no longer stall on background NSAppleScript ([#406](https://github.com/PsychQuant/che-apple-mail-mcp/issues/406)), GUI script timeouts distinguish requested termination from confirmed exit ([#415](https://github.com/PsychQuant/che-apple-mail-mcp/issues/415)), and exited osascript children no longer leave a false unreaped count ([#417](https://github.com/PsychQuant/che-apple-mail-mcp/issues/417)).

## [2.48.0] - 2026-09-08

### Changed
- `binary_version` 3.0.0 → 3.1.0: drafts (`create_draft` / `update_draft`) accept display-name recipients in to, cc AND bcc through AX-addressed fields; hidden Bcc revealed and disclosed (`bcc_field_revealed`); post-save three-state recipient receipt (`recipients_verified` / `recipients_diff` / `recipients_receipt: unavailable`); discard-sheet cleanup (#333 partial). `compose_email` still refuses display-name recipients. ([#404](https://github.com/PsychQuant/che-apple-mail-mcp/issues/404))
- `rules/compose-wrapper-free.md`: reason 6 of the ineligibility enumeration is send-only; drafts support display names in all three lists.

## [2.47.0] - 2026-08-31

### Changed

- `binary_version` 2.28.0 → **3.0.0**，出貨 [#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304)：legacy compose 路徑整段移除。該修正在原始碼裡躺了一段時間卻**從未發過 binary release** —— 最新 tag 仍是 v2.28.0，所以每一個已安裝的 binary 在「已有同主旨 compose 視窗開著」時仍會退回 wrapped-body 路徑（AppleScript `-2700` → legacy fallback）。2026-08-31 實地踩到：`update_draft` 回傳 `legacy path — body wrapped in <blockquote type="cite">`，產出的草稿在 Gmail web 與 Outlook 會整封顯示成引用內容，正是 2026-07-29 那起無法回收的事故的同一機制。**這條 plugin 的 `rules/compose-wrapper-free.md` 自 2.43.0 起就描述著 #304 之後的世界，而使用者手上的 binary 拿不到那個保證** —— 規則描述「應該安裝的版本」而非「實際跑的版本」時，它給的是虛假的安心。

- **`plugin.json` 的 `description` 拿掉版本敘事**（18,834 → 235 字元）。該欄位累積成一整部 release 史，且開頭寫著「Shell v2.43.0 (shell-only, binary stays v2.25.0)」—— 兩個數字在寫入當下之後就再也沒對過（實際是 shell 2.46.1、binary 2.28.0）。版本已由 `version` 與 `binary_version` 兩個欄位承載，敘事已由本檔與 repo 根的 `CHANGELOG.md` 承載；寫進 description 是**第三份會腐爛的副本**，與 [#335](https://github.com/PsychQuant/che-apple-mail-mcp/issues/335) 讓 marketplace entry 不帶版本敘事是同一個理由。`marketplace.json` 的指標句一併從「live in plugin/.claude-plugin/plugin.json and CHANGELOG.md」改為「live in CHANGELOG.md」，否則拆掉敘事後那句話就成了錯的。

- **README 補上 `/archive-mail-repair-synthetic-ids`**（5 個 command 先前只記載 4 個）與 v2.47.0／binary v3.0.0 的版本歷史條目。

## [2.46.1] - 2026-08-14


### Changed

- `binary_version` 2.27.0 → **2.28.0**，讓 v2.46.0 的 first-run FDA assist（mail#355）真正生效。該 hook 從落地起就是 **no-op**：它以版本閘擋住 2.28.0 以前的 binary，因為更舊的版本會把 `--check-fda --quiet` 當成普通 `--check-fda` 解析、印出訊息並打開系統設定 —— 正是它要避免的騷擾。binary v2.28.0 已發布（signed + notarized），閘門現在開了。

  同版本一併到位的 binary 修復：QP 內文解碼（mail#339，19/28 封信曾寫成不可讀）、`list_attachments` 對自寄信件回 `[]` 的靜默漏抓（mail#365）、`.mcpb` 改由簽章 universal binary 打包（mail#323 —— 在此之前 Desktop 安裝拿到的是 ad-hoc binary，**結構上無法**被授予 Full Disk Access）。

## [2.46.0] - 2026-08-13


### Added

- **First-run Full Disk Access assist**（session-start hook，mail#355）—— `--setup` 視窗自 mail#213/#214 就做好了（live FDA 狀態、開啟對的系統設定頁面、複製 binary 路徑），但**安裝路徑上沒有任何一個環節會打開它**：wrapper 只比對版本、本 hook 只殺 stale process、README 只在深處的參考章節提過 `--setup`。等於那顆「方便按」的按鈕只有已經知道它在哪的人按得到。

  hook 現在在第一次啟動時，若 FDA 未授權就替使用者打開該視窗。刻意的四個限制：**每台機器只提一次**（marker，不做重複騷擾）；**只在真的缺授權時**；視窗以 **detached** 方式啟動（它跑 GUI runloop，否則會把 session start 卡死）；marker 在啟動**之前**寫入，所以失敗不會變成迴圈。

  這段必須放在 staleness 區塊**之前** —— 那個區塊在 `$RUNTIME_FILE` 不存在時就 early exit，而那正是全新安裝的狀態，也就是本功能唯一在意的那一次。

  舊 binary 以版本閘跳過（需 binary **2.28.0+**）：更舊的版本會把 `--check-fda --quiet` 當成普通 `--check-fda` 解析，那會**印出訊息並打開系統設定** —— 正是本功能要避免的騷擾。在 2.28.0 發布前，這段一律 no-op。

## [2.45.0] - 2026-08-13


### Added

- **Coverage Audit 新增 8d 方向覆蓋（direction balance）** —— 稽核查得出「已知的信有沒有完整落地」，卻查不出「整批只有一半的對話」（mail#350）。實證：四個學會的歸檔庫 **266 封全部 `direction: received`、零寄件**，8a/8b 每次報綠燈；對其中一個補跑 Step 3 recipe (2) 的 Sent-scoped recipient 搜尋，撈出 **10 封從未歸檔的寄件**，最早回溯 2024-07 —— 「來回協商」的 thread 裡只剩對方講的話。

  根因是分母的來源：8a 比對已歸檔信的附件、8b 比對已歸檔 subject 的兄弟，**兩軸的分母都來自 archive 內部已有的東西**，沒有任何一軸能看見「應該存在但從未被搜到」的一整邊。方向分布是唯一從 archive 內部就看得出「搜尋策略漏了一邊」的訊號 —— 它不問「這封信完整嗎」，問「這批信的形狀對嗎」。

  8d 純讀磁碟 frontmatter，封閉列舉三條判定：零寄件且 ≥10 封 → 警告；同上且 corpus 內有回覆串證據（`in_reply_to` 非空或 `Re:`/`Fwd:` 主旨）→ 升級為強訊號；有 `direction_inferred: true` 的封數 → 註明該數不可當方向統計的可信基礎（mail#351）。**單向本身可以是正確的**（純電子報／公告訂閱），所以門檻以下與 `sent > 0` 都明確不發話，且三條都只報告、不阻擋 run。警告一併輸出可直接複製的補救指令。

## [2.44.2] - 2026-08-10


### Changed

- `binary_version` 2.26.0 → **2.27.0**（correctness batch，每案跨模型 adversarial verify）：
  匯出碰撞鍵改用 APFS 的 case-folding、寫入改由檔案系統以 exclusive rename 裁決而非事前預測
  ——**volume 不支援時降級 linkat → 非原子的 check-then-rename**（mail#342，此限制在 #396 的
  第一版回填中被壓縮掉，語意反而變成無條件保證）；
  mailbox filter 逐 path component 比對、`INBOX` 只在路徑根折疊、查無結果具名 near-miss
  （mail#344）；附件寫入驗證跟隨 symlink 並要求 regular file、typed error 接上
  `download_if_missing` 重試、新增 `allow_empty`（mail#347）；26 個 stderr writer 收斂到單一
  throwing sink + source guard（mail#346）；測試套件不再驅動使用者真實 Mail.app（mail#362）；
  stale-binary 自檢 + MCP handshake 回報真實版本（mail#303）。套件 1171 tests。
  （回填自 #396 前的 README Version History —— #396 verify 揭露該條目原本無 CHANGELOG 對應。）

## [2.44.1] - 2026-08-05


### Fixed
- **`binary_version` pin 與 v2.44.0 自身的 CHANGELOG 相矛盾** —— v2.44.0 的 archive-mail Step 5.0 條目明載該 SOP 需要 **binary v2.26.0+**（伺服器端依 sender identity 逐信判定 `direction`，mail#316），但同一個 release 的 `plugin.json` 仍 pin `binary_version: 2.25.0`，`marketplace.json` 更落後到 `2.24.0`（三方不一致）。wrapper 依 pin 下載，使用者實際跑的是**沒有該修復**的 binary：照新 SOP 走（整批送、不傳 `mailbox`）會讓整批 `direction` 全標成 `received` —— 2026-08-05 一次 51 封的實跑中 24 封自寄信被誤標，需事後逐檔更正。失效是安靜的：manifest `errors: 0`、無 `direction_inferred` 訊號（那是 v2.26.0 才有的負向欄位），SOP 的版本邊界判準因此也無從觸發。

  現同步三處到 `2.26.0`。使用者一併取得 v2.26.0 的其餘修復：mail#313（APFS 大小寫檔名碰撞導致的**靜默資料遺失** —— manifest 回報兩檔 written、磁碟只有一個）、mail#320（SIGPIPE 不再殺掉 server）、mail#317（SQLite mailbox filter 不再把 caller 字串當 LIKE pattern）。

  無 SOP 內容變更 —— v2.44.0 的 shell 本來就是照 v2.26.0 寫的，本次只是讓 pin 追上它。

## [2.44.0] - 2026-08-02


### Fixed
- **archive-mail: Step 5.0 no longer partitions the corpus into direction batches — the server derives `direction` per email from sender identity** (mail#316, binary v2.26.0+). The old discipline derived direction from "which mailbox the message lives in" (a whole-batch `mailbox`-substring label plus a client-side two-batch split), which is structurally wrong for Gmail: sent mail lives in `[Gmail]/全部郵件`, a bidirectional superset that carries no direction information — self-sent messages archived from All Mail were persisted as `direction: received`. Step 5.0 is now a single whole-corpus call (no `mailbox` param, no partition, no `mailbox: "Sent"` literal trick); the SOP documents the `direction_inferred: true` fail-open disclosure (EWS-only setups) with a Step 7 reporting rule and a version boundary for pre-v2.26.0 binaries. Step 5.1's frontmatter spec gains the explicit sender-identity rule (sender ∈ union of all accounts' own addresses → `sent`), replacing the removed — and false — claim that the per-email path could recover direction from the message's own mailbox; the mail#261 All-Mail warning now names the direction consequence too.
- **archive-mail: synthetic `message_id` placeholders are now forbidden, detected, and repairable** (mail#319). The frontmatter spec's `message_id` was the only frozen field with no missing-value rule, and a past session improvised `synthetic:<timestamp>` placeholders — whose run-time timestamps made every re-run see the same email as new (84 placeholder files, 12 silent duplicates in one run, every gate green). Now: missing Message-ID → refetch via `get_email_headers`, else `message_id: ""` + `message_id_missing: true` (surfaces via Step 8.5's unparseable branch); placeholders explicitly forbidden; Step 8.5 Phase 1 gains a `synthetic_placeholder` classification (own report line, never folded into verified/repaired); all dates must carry a timezone offset (naive-local-as-UTC was 8h off in the same cohort). New one-off `/archive-mail-repair-synthetic-ids` command re-keys existing placeholder files conservatively (exact-match ladder, never merges on ambiguity, quarantines duplicates instead of deleting).
  - Correction (mail#389): the execution-timestamp explanation above is not established for every historical synthetic format. Five reported samples use message date, sender and a truncated subject, yielding deterministic keys. These can deduplicate identical inputs locally but cannot reliably align with real Message-IDs and can collide after truncation; the placeholder prohibition is unchanged.
- **archive-mail: Step 8a attachment audit is content-aware** (mail#314). The audit compared file COUNTS only, so 0-byte attachments passed as 100% complete for ~11 weeks. 8a.1/8a.2 now stat every file and flag `0-byte attachment (download appears to have failed silently)` alongside the existing count warnings; the 8c report lists them; a one-off `find … -size 0` remediation sweep is documented. Pairs with the server-side fix (mail PR #330): `save_attachment` now stat-verifies its own successes and reports `(N bytes)`.

## [2.43.0] - 2026-08-01


### Added
- Imported `rules/compose-wrapper-free.md` from the server repo (canonical copy lives there): the formal-mail cite-block discipline — wrapper-free eligibility for `compose_email`/`create_draft`, the mandatory `[legacy path — …]` disclosure, custom-sender / display-name-recipient / attachment recipes, and the TCC fallback ladder (`open_mailto` on -1743, never a silent wrapped body). Plugin users previously got none of this guidance.

### Changed
- `CLAUDE.md` lists the new rule under Rules.

## [2.42.0] - 2026-07-27

### Changed

- shell v2.42.0 —— `binary_version` **2.25.0**。sender-popup live-fix 三部曲、AppleScript timeout guard（mail#297）、draft-creation unhang 這一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/1b9ae3c50d070ef113220c29ae04ef59c17001db/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.25.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.41.0] - 2026-07-26

### Changed

- shell v2.41.0 —— `binary_version` **2.24.0**。同上一段時期的 shell 迭代（sender-popup / timeout guard 家族）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/3b814954102afd94a387c1b9545650eae3bc5ba9/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.24.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.40.0] - 2026-07-22

### Changed

- shell v2.40.0 —— `binary_version` **2.23.1**。同上一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/2c7d60443067798392bb7a5883a2cfbf82ddd280/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.23.1。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.39.0] - 2026-07-22

### Changed

- shell v2.39.0 —— `binary_version` **2.23.0**。同上一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/f3ef828fd6ef104613f0026a02e22ca759c1bbda/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.23.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.38.0] - 2026-07-22

### Changed

- shell v2.38.0 —— `binary_version` **2.22.0**。`distributed_archives` 支援 capture-then-distribute 工作流（mail#285）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/27a4e34b3582aa95183108d19776b58597f8155d/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.22.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

### Added
- **`distributed_archives` config field — first-class capture-then-distribute** ([mail#285](https://github.com/PsychQuant/che-apple-mail-mcp/issues/285)). Generalizes Step 2.1's sibling-archive dedup (previously only symlinks physically under `output_dir`, #49) to an opt-in YAML list of arbitrary distribution-target archive dirs. Use case: a broad capture-layer `filter` config pulls all relevant mail into a staging dir; the user then moves each message belonging to a sub-project into that sub-project's own archive. Before, the next capture run re-pulled the already-distributed mail (it still matches the filter, and moving it dropped it from the capture `output_dir` + index → dedup saw "new"). Now Step 2.1 folds the `message_id` frontmatter of every dir listed in `distributed_archives:` into the same `EXTENDED_DEDUP_IDS` set, so distribution sticks with **no manual tombstone**. Read-only (find + head + awk, never mv/rm/>), bounded (`-maxdepth 2`), and — unlike the silent symlink scan — a **missing distributed dir WARNS** to stderr (a wrong path would silently miss dedup and re-pull, the exact pain being fixed). 100% backward compatible: unset `distributed_archives:` is a no-op, identical to v2.37.0. Closes #285.

## [2.37.0] - 2026-07-20

### Changed

- shell v2.37.0 —— `binary_version` **2.22.0**。同一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/e9c7ff3d25797274f596aa31514e4cfde028afb2/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.22.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.36.0] - 2026-07-19

### Changed

- shell v2.36.0 —— `binary_version` **2.21.0**。Date-header RFC822 正規化紀律（mail#275）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/e6bcdfa5f7e448261a14e64329b3ea0963c49832/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.21.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

### Fixed
- **archive-mail `last_updated` 計算對 RFC822 entry date 失效**（[mail#275](https://github.com/PsychQuant/che-apple-mail-mcp/issues/275)）。Step 6 / Step 8.5 的 max(date) 原以 `date[:10]` 字典序比較，只涵蓋 ISO 兩變體 — RFC822（`Thu, 25 Jun …`）切片後星期縮寫字典序恆大於數字，任一 RFC822 entry 都會贏過全部 ISO entry，`last_updated` 被寫成 `Wed, 01 Ju` 類無效值（並汙染 `dedup_strategy: last_archived` 的增量搜尋 date_from）。兩處計算改為 robust `to_ymd()`（ISO 快篩 + `email.utils.parsedate_to_datetime`，parse 失敗排除於 max 並在 reconcile 摘要揭露）；上游 enforcement：Step 5.1 明文 RFC822 Date header 必先轉 ISO 再寫 frontmatter，Step 8.5 Phase 1 孤兒補寫時將非 ISO date 正規化（歷史汙染的收斂點）。

## [2.35.0] - 2026-07-16

### Changed

- shell v2.35.0 —— `binary_version` **2.21.0**。同一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/a6275ef1fe9aa8e8b1c33b41dd8fcfae9efeeae7/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.21.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.34.0] - 2026-07-16

### Changed

- shell v2.34.0 —— `binary_version` **2.20.0**。同一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/00a9f4f4e5476abd80cde18989a8043f7516e4ce/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.20.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.33.0] - 2026-07-15


### Added
- （shell-only，binary 停留 v2.19.0）archive-mail Step 8.5 manifest-driven reconcile + atomic
  index write（plugins#110，疊在 plugins#107 上）：run 尾端的 Index Reconcile Gate 以匯出
  manifest 機械填入本 run 的 batch 寫入，`${INDEX_FILE}` 改 temp+rename 原子寫。

## [2.32.0] - 2026-07-15


### Changed
- （shell-only）archive-mail Step 5 批次匯出遷移（plugins#107 / mail#232 SOP 側落地）：Step 5.0
  以 server-side `batch_export_emails_markdown` 為主路徑（≥5 封），混合 corpus 依各 id 自身
  mailbox 分 direction 批；`opts.filenames` 依 SOP 檔名規則傳入。

## [2.31.0] - 2026-07-15


### Fixed
- （shell-only）archive-mail Step 8b 稽核分母硬化（plugins#112）：thread-completeness 分母改
  `projection:summary + dedup:logical` 並套 Step 3 mailbox drop-set，Gmail 雙存 row 不再虛報
  「missing siblings」。

## [2.30.0] - 2026-07-15


### Changed
- （shell-only）archive-mail Step 3 搜尋機械化（plugins#109）：sent-mail 偵測改 scoped
  `search_emails`（per-account Sent 實名 + `field: recipient`），received/subject 搜尋強制
  Drafts/Trash post-filter。

## [2.29.0] - 2026-07-15


### Added
- （shell-only）archive-mail SOP 硬化（mail#261）：強制 run 尾端 Index Reconcile Gate（孤兒
  md → 修復 index、`last_updated = max(date)`、unparseable 必 surface）+ All-Mail superset
  紀律（Sent 匣偵測寄件、排除 drafts、Message-ID dedup）。

## [2.28.0] - 2026-07-15


### Changed
- `binary_version` → **2.19.0**（10-issue batch，每 PR 6-AI verify；套件 882 tests）：
  reply/forward 送信段 POSTDISPATCH 保護（mail#254）、`require_wrapper_free` opt-in fail-fast
  （mail#239）、非 ASCII 附件路徑改走原生附件不再卡 GUI（mail#220）、附件 `savable`
  false-negative 修復（mail#183）、not-downloaded 具名訊號（mail#238）、per-account inbox 解析
  （mail#249）、doc census guard（mail#248）、export date 保留原時區（mail#244）、compose 揭露
  regression lock（mail#241）、mailto 拒絕重送（mail#242）。

## [2.27.0] - 2026-07-14


### Changed
- `binary_version` → **2.18.0**（14-issue 大版；套件 815 tests、工具 51）：
  `batch_export_emails_markdown` 成為 canonical 主名（mail#233，修 #232 discoverability 事故）、
  compose 與 reply/forward 不再靜默降級 wrapped-body（mail#237/#229 三層揭露）、同目錄併發匯出
  flock fail-fast（mail#236）、wrapper-free reply/forward 乾淨路徑（mail#218）、export 路徑
  denylist + TOCTOU race-free 寫入（mail#197/#200）、dedup-aware 歸檔原語（mail#177）、
  `whose content contains` O(corpus) 掃描 guard（mail#221）。

## [2.26.2] - 2026-07-03

### Changed

- shell v2.26.2 —— `binary_version` **2.17.0**。帳號解析 completeness sweep 一段（mail#176/#180）家族的收尾。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/9870e2e7d17717b32389f83cb0078a9435f3a541/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.17.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.26.1] - 2026-06-24

### Changed

- shell v2.26.1 —— `binary_version` **2.17.0**。同一段時期的 shell 迭代。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/187eadab182f41e7217ca921c5c763d9f71494d7/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.17.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.26.0] - 2026-06-19

### Changed

- shell v2.26.0 —— `binary_version` **2.16.0**。`projection` / `dedup` 投影與去重（mail#208）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/bd1693a55544b428c7fd80f0914bb79bca7c07e3/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.16.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.25.0] - 2026-06-16

### Changed

- shell v2.25.0 —— `binary_version` **2.15.0**。FDA onboarding `--setup` 視窗（mail#213/#214）、Developer ID signing + notarization（mail#211）落地期。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/5182904f9e514f300701560c523fa2c4e7f38b51/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.15.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.24.0] - 2026-06-16

### Changed

- shell v2.24.0 —— `binary_version` **2.14.0**。`export_emails_markdown` 的 truncation envelope（mail#204）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/afe082cd3cf06a4b83eaadea9617cecdaca29118/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.14.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.23.0] - 2026-06-16

### Changed

- shell v2.23.0 —— `binary_version` **2.13.0**。`export_emails_markdown` 誕生（mail#193）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/a7efe793f55aced3afd777c91fba799127c64836/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.13.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.22.0] - 2026-06-13

### Changed

- shell v2.22.0 —— `binary_version` **2.12.0**。帳號解析 completeness sweep（mail#176/#180）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/07e8e39395e20ba306ed8e610e7b67b3a6938f97/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；binary_version 為 2.12.0。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.21.0] - 2026-06-12


### Changed
- `binary_version` → **2.11.0**（Gmail mailbox-resolution pair，mail#173/#174）：巢狀 Gmail
  mailbox 路徑經 container chain 於 `resolveMailboxRef` chokepoint 解析（~14 寫入工具受惠）；
  `list_drafts` 移除硬編 `Drafts` 改 unified-children 反查；`save_attachment` email→UUID 帳號
  正規化 + per-object-class actionable hints。測試 +36。

## [2.20.1] - 2026-05-20


### Changed

- `binary_version` → **2.10.0**（11-issue marathon）：closes mail#126, #128, #129, #130,
  #131, #133, #134, #135, #137, #138, #139。
  （回填自 #396 前的 plugin.json description —— #396 verify 揭露此版本連同其 binary pin
  被刪除且無缺口宣告，而它夾在兩個相鄰 header 之間，讀起來像從未存在。）

## [2.20.0] - 2026-05-18


### Added
- **#76 + #84 Layer 2 corpus refinement** — six opt-in config fields for `/archive-mail` (`sender_includes` / `sender_excludes` / `recipient_includes` / `recipient_excludes` / `subject_includes` / `subject_excludes`) implementing a two-layer corpus model: `filters` defines Layer 1 search-time corpus; the six new fields are Layer 2 post-fetch refinement applied after Step 3 fetch and before Step 4 dedup. Thread-coherent (any message matching includes keeps the whole thread; any matching excludes drops it), case-insensitive substring matching with bare-value normalization (display name stripped for sender / recipient, `Re:` / `RE:` / `Fwd:` / `FW:` / `转发:` / `轉寄:` prefixes stripped for subject), excludes-precedence on the same axis (blacklist wins when both lists match the same email). New spec `openspec/specs/archive-mail-corpus-refinement/spec.md`. Step 4.5 Phase 2 preview gains a refinement statistics block (kept / dropped totals + per-category breakdown) when at least one field is non-empty; omitted entirely when all six unset. 100% backward compatible — unset and empty lists behave identically to v2.19.7. Closes #76 + #84.
- **Malformed refinement value detection** — Step 1 config parsing now validates the six refinement fields and aborts at parse time with `Error: <field> must be a YAML multi-line block-style sequence of strings ...` plus non-zero exit when a scalar or unsupported inline list (other than `[]`) is provided. Empty-string entries within a sequence (`sender_excludes: [""]`) are silently dropped at parse time and behave identically to `sender_excludes: []`.

### Changed
- **plugin.json description** — narrative re-led with the v2.20.0 corpus-refinement story; pre-v2.20.0 release history preserved verbatim.

## [2.19.7] - 2026-05-18


### Fixed

- `binary_version` → **2.9.0**（MCP-tool layer bug-fix cluster）：mail#99、#101、
  #104 PR-A、#106。
  （回填自 #396 前的 README Version History 與 plugin.json description —— 同上。）

## [2.19.6] - 2026-05-12


### Fixed
- **#73 hook compare prefers `.binary_version` over `.version`** — `hooks/session-start.sh` jq query 改 `'.binary_version // .version // ""'`,prefer binary tag(post-#77 two-field schema),fallback shell version 維持 backward compat。修掉 v2.18.0 ~ v2.19.5 期間每次 session start spurious SIGTERM(runtime `version_at_spawn` 是 binary tag e.g. `2.8.5`,但 hook 比對 `plugin.json.version` shell `2.19.5` 永遠 mismatch → kill MCP PID → respawn → +5s grace delay + `⚠ Killing stale CheAppleMailMCP PID ...` audit noise per session)。
- **Test coverage**: tests/test-session-start-hook.sh 加 Case 7(`binary_version` present + matches runtime → no kill)+ Case 8(`binary_version` absent → fallback `.version`)+ helper `write_plugin_json_with_binary`。TDD RED phase Case 7 在 fix 前 FAIL(stderr `Killing stale` + PID killed),GREEN 後 22/22 PASS。

### Notes
- Pure shell-only patch release;binary v2.8.5 不變
- 解 #77 fix 留下的 incomplete migration(wrapper 端已用 `binary_version`,hook 端沒同步)
- Auto-close trap meta-issue([PsychQuant/issue-driven-development#74](https://github.com/PsychQuant/issue-driven-development/issues/74))filed during close — anti-trailer warning text 含 literal `Closes #N` substring 觸發 GitHub auto-close,本 v2.19.6 incident 首次踩到
- 2 Low test-coverage gaps deferred to [psychquant-claude-plugins#67](https://github.com/PsychQuant/psychquant-claude-plugins/issues/67):Case 9(new-schema mismatch kill path)+ Case 10(empty-string binary_version edge)
- Refs PsychQuant/psychquant-claude-plugins#73 #74

## [2.19.5] - 2026-05-11


### Added
- **#16 nested markdown lists** — depth-aware `<ul>`/`<ol>` rendering for nested list structures
- **#17 markdown tables** — `<table>`/`<thead>`/`<tbody>` rendering with per-column alignment
- **#89 `list_emails` SQLite fallback** — AppleScript path retained for compat, but new SQLite fast-path delivers 3× IPC reduction

### Fixed
- **#26 malformed multipart throws** — handler fallback for missing/corrupt MIME boundary parts no longer crashes `get_email`

### Notes
- Binary v2.8.4 → v2.8.5;swift test 313 → **342 (+29 tests over v2.8.0 series)**
- Refs PsychQuant/che-apple-mail-mcp#16 #17 #22 #26 #28 #89

## [2.19.4] - 2026-05-11


### Added
- **#28 `crossValidateAttachments` helper** — extracted from inline filter closure shared between `list_attachments` and `list_attachments_batch`;6 unit tests covering filter behavior (matching / empty / missing-name / non-String-name / all-fields-preserved)
- **#22 Item D — code fence language hint** — emits `class="language-<hint>"` on `<pre><code>` per CommonMark recommended pattern

### Documentation
- **#22 Items A/B/C** — documented in `spec.md` as Foundation parser limitations with workarounds (already-fixed indent / U+001E vanishingly improbable / bold-in-link Foundation limitation)

### Notes
- Binary v2.8.3 → v2.8.4;swift test 321 → 329 (+8 tests)
- Refs PsychQuant/che-apple-mail-mcp#22 #28

## [2.19.3] - 2026-05-11


### Removed
- **#82** — 4 dead AppleScript `script` variable declarations
- **#83** — 3 deprecated `text(_:metadata:)` MCP SDK calls migrated to current API

### Changed
- **#84** — Retrofitted 31 lenient `XCTAssertTrue(script.contains)` assertions to `assertOrdered` for property-in-tell-block enforcement

### Notes
- Binary v2.8.2 → v2.8.3;pure cleanup,zero behavior change,swift test 321/0/8 unchanged
- Refs PsychQuant/che-apple-mail-mcp#82 #83 #84

## [2.19.2] - 2026-05-11


### Added
- **#87 `sanitize_links` hardening grab-bag** — 5 hygiene items:
  - Allowlist tripwire test pinning `{http, https, mailto, tel}`
  - 6 bypass-class regression tests
  - `htmlEscape` defense-in-depth on `href` interpolation
  - Empty-scheme behavior documented in 4 schema descriptions
  - Payload-scaling latency test on synthesized 10×5MB fixture

### Notes
- Binary v2.8.1 → v2.8.2;zero behavior change,swift test 313 → 321 (+8 tests)
- Refs PsychQuant/che-apple-mail-mcp#87

## [2.19.1] - 2026-05-11


### Documentation
- **#86 `sanitize_links` schema description consistency** — XSS rationale + mode-restriction qualifier repeated across `create_draft` / `reply_email` / `forward_email` / `compose_email` (fixes tool-selecting LLM blindspot from cluster A)

### Notes
- Binary v2.8.0 → v2.8.1;pure schema text change,no behavior impact,swift test 313/0/8 unchanged
- Refs PsychQuant/che-apple-mail-mcp#86

## [2.19.0] - 2026-05-11


### Added
- **#19 `sanitize_links` opt-in URL scheme allowlist for markdown mode** — defends against `[click](javascript:alert('xss'))` and `data:`/`file:`/`vbscript:` URLs via closed allowlist `{http, https, mailto, tel}`;default `false` preserves backwards compat
- **#85 formal spec.md Requirement+Scenarios** — codifies the `sanitize_links` contract + builder-layer wiring contract tests pinning `sanitizeLinks` forwarding across the 4 script-builder functions
- **#73 `extractHTMLBody` base64+UTF-8-QP decoding fixes** — multipart HTML with quoted-printable + UTF-8 nested transfer encodings now decode correctly

### Changed
- **#20** — dead spec scenario delete + count-free CHANGELOG + `assertOrdered` helper
- **#21** — reply/forward AppleScript-html-denial documentation
- **#25** — `list_attachments_batch` SQLite+`.emlx` cross-validation parity
- **#27 + #32** — `attachmentNames` <200ms latency budget test + parity invariant

### Notes
- Binary v2.7.2 → v2.8.0;47 → **48 tools** (sanitize_links param surface);swift test 309 → 313 / 0 failures / 8 skipped
- Refs PsychQuant/che-apple-mail-mcp#19 #85 #73

## [2.18.1] - 2026-05-10


### Fixed
- **#77 wrapper sidecar tracks actual binary tag** (not plugin shell version) — two-part fix:
  1. `plugin.json` adds explicit `binary_version` field (e.g. `"2.7.2"`),disambiguating from plugin shell's own `version` (e.g. `"2.18.1"`)。Wrapper reads it preferentially;falls back to `version` for plugins that haven't migrated。
  2. Wrapper writes the **actual downloaded binary tag** to the sidecar,parsed from the GitHub release URL path between `/releases/download/` and the next `/`。即便 `DESIRED` 寫錯(legacy 走 shell `version` 的 plugin),sidecar 仍誠實反映 disk 上實際版本 — 下次 compare honest,不再 structurally lying

### Notes
- Binary v2.7.1 → v2.7.2 (#71 fallback parity + cluster #61-64 hardening);smoke tested wrapper bash syntax + plugin.json validity + binary_version field extraction + URL tag parser
- Refs PsychQuant/che-apple-mail-mcp#77

> 同版號的兩個時點不同：fixture 記錄首次出現 2.18.1 時欄位尚不存在；其後同版號的 [28db61f](https://github.com/PsychQuant/psychquant-claude-plugins/commit/28db61fa73e50c8069825bc60105b3f9581eddc2) 加入 binary_version=2.7.2。

## [2.18.0] - 2026-05-10


### Added
- **Staleness Detection (Refs PsychQuant/che-apple-mail-mcp#76)**:wrapper 在 `exec binary` 前 atomic-write `~/bin/.CheAppleMailMCP.runtime.json` 紀錄 `{pid, started_at, version_at_spawn}`;新增 `hooks/session-start.sh`,Claude Code session 啟動時偵測 runtime state 與 `plugin.json` 的 version drift。Drift + PID alive + `command` field 含 `CheAppleMailMCP` 三條件成立 → SIGTERM(+5s grace,SIGKILL fallback)stale PID,讓 host respawn 取新 binary。
- **`hooks/session-start.sh`**(NEW,~70 行 bash)— 全 graceful-skip:`jq` / `ps` 缺、runtime file 缺、plugin.json 缺、PID 已死、PID command field 不含 `CheAppleMailMCP`(防 PID-reuse 誤殺)→ 全部 silent exit 0,never block session start。
- **`tests/test-session-start-hook.sh`**(NEW)— 6 case integration test(無 runtime file / version match / version mismatch+alive / mismatch+dead / jq missing / plugin.json missing),全部用 `exec -a CheAppleMailMCP-mock sleep` 模擬 MCP process。16/16 PASS。

### Changed
- `bin/che-apple-mail-mcp-wrapper.sh`:`exec binary` 前多一段 atomic write runtime state file;失敗 silent skip(`|| true`),never block spawn。Wrapper 既有 sidecar version-check 邏輯**不動**(remains first line of defense for spawn-time download)。

### Notes
- Plugin minor bump 2.17.0 → 2.18.0(new feature surface,additive,backward compat)。Plan 走 IDD `/idd-plan` approval gate,EnterPlanMode 已 user-approved。
- 解決今日 #72 incident 的 deployment 端 root cause:即使 binary v2.7.1 已 release + plugin shell 已 bump,user 當下 session 的 in-memory MCP 仍跑舊 v2.7.0 binary 直到 manual `kill <pid>` + 重啟 Claude Code。新 hook 把這條 staleness window 自動關掉。
- Sister issue split:[`PsychQuant/psychquant-claude-plugins#58`](https://github.com/PsychQuant/psychquant-claude-plugins/issues/58)— `plugin-tools:plugin-update` 結尾應主動警告 user(sender-side 補強),獨立 PR。
- Out-of-scope:**#77**(sidecar tracks shell version not binary version)、**#78**(server-side markdown export API)獨立評估。

## [2.17.0] - 2026-05-10


### Added
- **Workspace Layout Detection (#49)**:當 `output_dir` 既無 `$ARGUMENTS[1]` 也無 `${CONFIG_FILE}` 的 `output_dir:` 欄位給定時,probe 工作目錄按 `communications/email/` → `correspondence/emails/` → baseline default `communication/emails` 順序解析。Detection-first not prescriptive — adapt 到 user 既有 layout,不 push canonical convention。Existing user 有 explicit config 的 100% backward-compat(detection 不 fire)。
- **Sibling-archive dedup extension (#49)**:`${output_dir}` 下若有 symlinked subdirectory(transitioned-project pattern,e.g. `communications/email/application/` → `applications/completed/.../emails/`),自動讀其下 markdown 的 `message_id:` YAML frontmatter 併入 in-memory dedup set。`find -P -maxdepth 2`,read-only,never writes to symlink target。Composes with `dedup_strategy = index | both`(skip on `last_archived`)。
- **Ambiguity guard**:當 `communications/email/` 與 `correspondence/emails/` **同時存在且都有 `*.md`** 時,refuse to guess,abort with explicit pin recommendation(指 user 寫 `output_dir:` in config)。Mid-migration workspace 必須 explicit 指定避免 dedup-index split-brain。
- **Detection 透明度**:啟動時 `🔍 Detected output_dir: <path> (from layout probe)` log,以及 dedup extension 觸發時 `🔗 Extended dedup with N entries from sibling archives:` log,讓 verify / diagnose 能看到 path resolution 結果。
- **README Workspace Patterns section**(v2.17.0+):文件三種 layout、precedence(高→低:`$ARGUMENTS[1]` → config `output_dir:` → detection → default)、symlink coexistence pattern、ambiguity guard。

### Notes
- Plugin minor bump 2.16.1 → 2.17.0(new feature surface,additive,backward compat)。Plan 走 IDD `/idd-plan` approval gate,EnterPlanMode 已 user-approved 後才 chain 到 implement。
- Out-of-scope follow-ups filed:**#50** parallel `documents_dir` detection,**#51** companion-commands(`archive-mail-view` / `archive-mail-rebuild-threads` / `archive-mail-migrate`)detection consistency,Tier C' per-contact mode(deferred until N≥3 evidence)。
- Sister-bug observation during scout:v2.16.1 release(2026-05-09 commit `8089765`)沒寫 CHANGELOG entry — 屬 KAC sync drift,**留給 follow-up issue 補 backfill**(本 PR 不混進)。

## [2.16.1] - 2026-05-09


### Notes
- **Bump-only release** to ship binary v2.7.1 + catch up tool count drift in `plugin.json` / `marketplace.json` descriptions (44 → 47)。Shell 邏輯 v2.16.0 不變,本版本只更新 wrapper 拉取的 binary tag。Backfilled per **#52** (sister concern from #49) — original v2.16.1 commit `8089765` 漏寫此 entry,KAC invariant 要求 every released version 有 entry。
- Binary v2.7.1 ships:
  - **#72** base64 decoding fix — attachments with unusual MIME encoding now save correctly
  - **#69** SQLite fast-path stderr logging — silent fallback to AppleScript path now visible in logs
  - **#66** `.partial.emlx` attachment fix — incomplete download artifacts no longer crash get_email parsing
- Tool count drift catch-up (44 → 47): commit `8089765` 只 touched `plugin.json` + `marketplace.json` description fields(README 未變動)。per `tool-readme-sync` audit pattern,後續 release 應補做 README 同步檢查。

## [2.16.0] - 2026-05-07


### Changed
- **Config schema rename `.md` → `.yaml` (#47)**:`.claude/.mail/config.md` (v2.8.0–v2.15.0) 改名 `.claude/.mail/config.yaml`。原因:副檔名語意 ↔ 實際內容(YAML)一致;IDE 接 yaml-lsp;新 user 不被 `.md` 暗示「要寫 markdown body」誤導。
- 三處 mental model(spec / README / awk parser)統一稱「YAML config」,排除 「frontmatter」說法(parser 對 `---` boundary 自然 tolerant,因 `^---$` 不 match `^[a-z_]+:`)。

### Added
- **Auto-migrate `.md` → `.yaml`** in `archive-mail.md` Step 1.6 + `archive-mail-migrate` command。Silent rename,user 不需動手。順序:legacy `.claude/emails.md` (v2.7.0 ↓) → `.yaml`;then `.claude/.mail/config.md` (v2.8.0–v2.15.0) → `.yaml`。
- archive-mail.md `argument-hint` frontmatter + 使用方式 section 更新 path 引用。
- CLAUDE.md schema 段標題 `.claude/.mail/config.yaml Schema (v2.16.0+ #47)` + 路徑遷移說明。
- README archive-mail 段加 v2.16.0 highlight + File Layout `.yaml` 標示。

### Deprecated
- `.claude/.mail/config.md`:仍 work 為 fallback(parser 對舊檔自動相容),**v3.0 移除**。期間文件示範一律用 `.yaml`。

### Notes
- Plugin minor bump 2.15.0 → 2.16.0(new feature surface,backward compat;default behavior 對既有 `.md` user 透過 silent migration 不 break)。
- User decision (#issuecomment-4395581948):走 YAML 路線;選 Option C 漸進過渡(雙支援期 + v3.0 強制 `.yaml`)而非 Option A 立即 break。

## [2.15.0] - 2026-05-07


### Added
- **Inline `cid:` image preservation in `/archive-mail` (#45)**:resolves dogfood gap where 「Solution? (affine repre + Iverson's law of similarity)」 thread 11 封信中 1 張 CleanShot screenshot inline-embedded via `cid:` 完全 miss(因 `list_attachments` 不回 `Content-Disposition: inline` images)。
- **Step 5.5.0** (new) parses HTML body via regex `<img\s+...src="cid:..."...alt="...">` → extracts `(cid, alt_filename)` pairs → tries `save_attachment(attachment_name=alt, save_path=<stem>/inline/<alt>)`
- **Step 5.5.5** (new) fallback: if `save_attachment` doesn't recognize inline filename (binary-side limitation), writes cross-reference note `Inline images: - (cid:XXX — filename — binary unsupported; see Mail.app)` instead of silent skip
- **`Inline images:` section** in archive markdown (separate from `Attachments:`); image syntax `![alt](path)` for direct render in markdown viewers (vs link syntax for explicit attachments)
- **Folder layout**: `correspondence/attachments/<email_stem>/inline/<filename>` — sub-folder under existing stem dir; preserves semantic distinction between user-attached files vs inline illustrations
- **Step 8a Coverage Audit** updated: split into 8a.1 explicit + 8a.2 inline; report shows `explicit N/M + inline P/Q` format
- **Step 7 report** adds inline count line (only if any inline images present)

### Notes
- Skill-side workaround only;binary `save_attachment` 是否認得 inline filename **尚未驗證**(待實測,可能需要 follow-up upstream issue)
- 既有 archives 不會 retroactive process — inline 圖片仍是占位文字,user 手動補
- Plugin minor bump 2.14.0 → 2.15.0 (new feature surface,backward compat 預設行為不變)

## [2.14.0] - 2026-05-07


### Added
- **Opt-in `dedup_strategy` for `/archive-mail` (#18)**:resolves real-world observation that `.email_index.json` is rarely built / used — tatsuma project ran archive-mail for 3 years without producing one. New `.claude/.mail/config.md` field `dedup_strategy` with three values:
  - `index` (default,backward compat) — load + write `email_index.json` as before
  - `last_archived` — skip index entirely;use `last_archived` ISO-date as `date_from` for Step 3 search;requires `last_archived` field set in config (fail-fast if missing,prevents silent full-inbox scan)
  - `both` — load index AND apply date filter (Message-ID set ∪ date filter)
- Step 1.6 of archive-mail.md gains a strategy-resolve block;Step 2 conditionally skips index load;Step 4 dedup logic branches per strategy;Step 5/6 conditionally skip index write.
- CLAUDE.md schema docs updated with `dedup_strategy` + `last_archived` fields.

### Notes
- Default behavior unchanged from v2.13.0;existing archives continue with index-based dedup until user explicitly opts into `last_archived` or `both`.

## [2.13.0] - 2026-05-07


### Changed
- **BEHAVIOR CHANGE — `/archive-mail` Step 5 markdown template default simplified (#17)**: previously every archived email got a 4-section template (元數據表 + 信件內容 + 重點摘要 + 待辦事項). Real-world usage (tatsuma project, 50 historical archives) showed the elaborate sections are unused noise — AI summaries are unreliable and require manual review, breaking batch processing consistency. Default is now a simple template (frontmatter + 4-line `Subject/From/To/Date` header + body), matching the historical convention. Existing archives are NOT reprocessed (Message-ID dedup prevents). Users wanting the old elaborate template can opt in via `.claude/.mail/config.md` frontmatter `enrichment: summary+todos`.
- Plugin version bumped 2.12.0 → 2.13.0 (after #13 PR #39 landed at 2.12.0). Frontmatter still includes all 6 fields (`message_id` / `thread_key` / `in_reply_to` / `date` / `sender` / `direction`) — thread index reconstruction depends on these.

### Added
- `enrichment` field to `.claude/.mail/config.md` schema. Values: `none` (default, simple template) | `summary+todos` (4-section enriched template). Documented in plugin CLAUDE.md.

## [2.12.0] - 2026-05-07


### Added
- `/archive-mail` 零參數模式 (#13):當 `$ARGUMENTS` 為空時,從 `.claude/.mail/config.md` frontmatter 讀 `filters` / `output_dir` / `last_archived` / `exclude_mailboxes` 自動執行。命令列參數覆寫 config 維持 backward compat。空 config + 零參數會 fail-fast 提示而非靜默 archive 全 inbox(危險預防)。
- `argument-hint` frontmatter 改 `[email-filter] [output-dir]`,UI 正確標示 v2.12.0+ filter 為可選 (#21)。

## [2.11.0] - 2026-05-03

### Changed

- 當時敘事指向 binary **2.7.0**：multi-attachment race fix（mail#60）。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/33e5e0d0382d3e522082dc3af9663d3aebbde38d/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；未設 binary_version 欄位。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.10.3] - 2026-05-03


### Changed
- **Plugin shell bumped to notify binary v2.6.0** ([release notes](https://github.com/PsychQuant/che-apple-mail-mcp/releases/tag/v2.6.0)). Marathon release: 16 issues across 8 PRs landed in binary repo. Plugin shell version-aware wrapper auto-downloads new binary on next session start.

### Security
- Binary v2.6.0 ships: id injection guard ([#50](https://github.com/PsychQuant/che-apple-mail-mcp/issues/50)), attachment path deny-list + `MAIL_MCP_ATTACHMENT_ROOTS` allow-list ([#38](https://github.com/PsychQuant/che-apple-mail-mcp/issues/38)), email address validation ([#41](https://github.com/PsychQuant/che-apple-mail-mcp/issues/41)), type-strict handler params ([#35](https://github.com/PsychQuant/che-apple-mail-mcp/issues/35)), new `SECURITY.md` ([#48](https://github.com/PsychQuant/che-apple-mail-mcp/issues/48)).

### Fixed
- Binary v2.6.0 ships: `forward_email` plain mode embeds quoted original ([#44](https://github.com/PsychQuant/che-apple-mail-mcp/issues/44)) — mirrors v2.5.0 `reply_email` fix.

## [2.10.2] - 2026-05-03


### Changed
- **Plugin shell bumped to notify binary v2.5.0** ([release notes](https://github.com/PsychQuant/che-apple-mail-mcp/releases/tag/v2.5.0)).

### Fixed
- Binary v2.5.0 ships: `reply_email` plain mode embeds quoted original ([#43](https://github.com/PsychQuant/che-apple-mail-mcp/issues/43)) via Swift-side `composeReplyPlainText` helper. RFC 3676 `> ` prefix + CRLF normalization + empty-line `>` stuffing + pre-fetch graceful degrade. Pre-fix every plain-format `reply_email` call since `b8a4a89` (initial release) silently dropped the quoted original.

## [2.10.1] - 2026-05-02


### Changed
- **Plugin shell bumped to notify binary v2.4.1** ([release notes](https://github.com/PsychQuant/che-apple-mail-mcp/releases/tag/v2.4.1)).

### Fixed
- Binary v2.4.1 ships ([#33 verify findings A+B](https://github.com/PsychQuant/che-apple-mail-mcp/issues/33)): `reply_email` `save_as_draft=true` no longer pops Mail.app reply window; `replyEmail` validates attachment paths up-front mirroring `composeEmail` / `createDraft`.

## [2.10.0] - 2026-05-02


### Added
- **Plugin shell bumped to notify binary v2.4.0 reply-as-draft mode** ([issue #33](https://github.com/PsychQuant/che-apple-mail-mcp/issues/33)). `reply_email` gains 3 optional params: `cc_additional`, `attachments`, `save_as_draft`. Unblocks workflow: reply to existing thread + add CC + attach files + save as draft for human review before sending.

## [2.9.0] - 2026-05-01


### Changed
- Apple Mail MCP server — 44+ tools, IDD-style task enforcement + NSQL confirmation + .claude/.mail/ namespace (v2.9.0)。v2.9.0: archive-mail 與 confirmation-protocol skill Step 0 強制 TaskCreate bootstrap,靜默 skip = 違規。疊加 v2.8.0 namespace、v2.7.0 NSQL confirmation、v2.6.0 thread index、v2.5.0 composing format、v2.4.0 搜尋擴展。

## [2.8.0] - 2026-05-01

### Added

- **`.claude/.mail/` namespace**：學 IDD 的 `.claude/.idd/` 收斂 config + state。新增 `/archive-mail-migrate`；archive-mail / view / rebuild-threads 都加 auto-migrate。Backward compatible —— legacy path 自動偵測並搬遷。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/bd52ed78fbfe732e4f8c89ba1b69a9b0d845bcd3/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；未設 binary_version 欄位。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.7.0] - 2026-05-01

### Added

- **NSQL confirmation protocol**：加 3 skills（`confirmation-protocol` / `email-search-disambiguation` / `bulk-operation-preview`）+ 2 rules + CLAUDE.md。archive-mail 預設套用 4-phase confirmation workflow。Backward compatible —— 精確 filter 仍可直接執行。

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/97460862ae1c6a919cf2143fd91e72c234aaeade/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；未設 binary_version 欄位。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.6.0] - 2026-04-22


### Added

- archive-mail YAML frontmatter + `.threads.json` thread index + `/archive-mail-view`
  與 `/archive-mail-rebuild-threads` 兩個 command。

## [2.5.1] - 2026-04-22

### Changed

- shell v2.5.1 —— （此版早於 `binary_version` 欄位存在）。（無可考的散文敘事）

  > 機械重建依據：[原始 manifest](https://github.com/PsychQuant/psychquant-claude-plugins/blob/afc332110c3896cbdad77399b550be668ff62be9/plugins/che-apple-mail-mcp/.claude-plugin/plugin.json)；未設 binary_version 欄位。日期採 committer timestamp 的 Asia/Taipei 日期；完整原文可於 Git 查閱。

## [2.5.0] - 2026-04-17


### Added

- composing tools 的 `format` 參數。

## [2.4.0] - 2026-04-17


### Added

- search expansion + Coverage Audit。

## [2.3.0] - 2026-04-17


### Added

- attachment auto-download + 依副檔名分流。
