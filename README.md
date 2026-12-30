# che-apple-mail-mcp

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![macOS](https://img.shields.io/badge/macOS-26.0%2B-blue)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-5.9-orange.svg)](https://swift.org/)
[![MCP](https://img.shields.io/badge/MCP-Compatible-green.svg)](https://modelcontextprotocol.io/)

**The most comprehensive Apple Mail MCP server** - 65 tools with SQLite-powered millisecond search across 250K+ emails.

An MCP server for your Apple Mail: the accounts set up in Mail, the messages Mail keeps on this Mac, and the mailboxes on your mail servers. It does not always go through the Mail app:

| Path | Used by | Needs |
|---|---|---|
| Mail's local store (SQLite and `.emlx`), read directly | reading, searching, exporting | Full Disk Access; data is as fresh as Mail's last sync |
| The Mail app (AppleScript, its compose window) | most writes: compose, reply, forward, move, flag, delete | Mail running (`create_draft` opens it when it is not, [#887](https://github.com/PsychQuant/che-apple-mail-mcp/issues/887)); Automation and, for compose, Accessibility |
| Direct to the mail server over IMAP or SMTP | `append_draft`, `send_draft`, plus explicit IMAP changes and draft creation | A configured direct account and separate credential. Mail sees changes after its next sync. |

[English](README.md) | [繁體中文](README_zh-TW.md)

---

## Local mail access

The server starts without checking for new mail. Searches, message reads, attachments and exports prefer the Mac's local data, which reflects Mail's last sync. In `auto`, call `check_for_new_mail` or `synchronize_account` to ask Mail for an update.

To prevent the MCP server from controlling Mail, merge this setting into your MCP client's server entry and restart the server.

```json
{ "env": { "CHE_MAIL_APP_ACCESS": "never" } }
```

In the MCPB bundle, set **Mail application access** to `never` or keep the default `auto`. Restart the server after changing it. The bundle must pass the literal setting to the executable. An empty value or an unexpanded placeholder stops startup. This mapping has been tested locally with a simulated host. See [data access and transmission](mcpb/PRIVACY.md).

| Setting | Behavior |
| --- | --- |
| Unset or `auto` | Prefer local data. Tools with a Mail fallback can request missing data from Mail. App-dependent tools remain available. |
| `never` | Even when Mail is running, the server runs no AppleScript, drives no windows and opens no `mailto:` URLs. A tool that requires Mail returns `MAIL_APP_DISABLED`. |
| Empty or any other value | Startup fails. Use the exact lowercase values above or remove the setting. |

These operations remain available in `never`, subject to local data, permissions and transport configuration.

- **Accounts and mailboxes** — `list_accounts`, `get_account_info`, `list_mailboxes`, `get_unread_count`, `list_vip_senders`
- **Messages and attachments** — `list_emails`, `search_emails`, `get_email`, `get_emails_batch`, `get_email_headers`, `get_email_source`, `get_email_metadata`, `list_attachments`, `list_attachments_batch`, `save_attachment`
- **Export** — `batch_export_emails_markdown` and its alias `export_emails_markdown`
- **Local metadata and addresses** — `extract_address`, `extract_name_from_address`, `list_rules`, `get_rule_details`, `list_signatures`, `get_signature`, `list_smtp_servers`, `get_mail_app_info`
- **Roles and smart mailboxes** — `list_drafts`, `get_special_mailboxes`, `list_smart_mailboxes`, `list_smart_mailbox_messages`
- **Direct transport** — `append_draft`, `send_draft` (IMAP and SMTP, without Mail)
- **With explicit IMAP transport** — `mark_read`, `flag_email`, `copy_email`, `move_email`, `delete_email`, `create_draft`
- **Diagnostics and local settings** — `check_fda`, `check_automation`, `check_accessibility`, `get_mail_log_events`, `check_compose_length`, `get_email_classification_policy`, `configure_email_classification`

A blocked read fallback returns `LOCAL_DATA_UNAVAILABLE`. A batch preserves its successful rows and original order. For a partial message with headers but no downloaded body, `get_email` reports `body_downloaded: false` and `nudge_delivered: false`. Even `download_if_missing: true` cannot ask Mail to retrieve an attachment. Classification, Mail-specific colors, training junk filters, replacing existing drafts and interactive compose operations still need Mail. An archive workflow must also have verified mailbox roles.

`list_accounts` reads local directories and `AccountsMap.plist` independently of SQLite. Local rows report `account_source: "local"`, `identity_complete: false` and `enabled: null`. Unknown primary addresses use the UUID as the name. When a directory scan fails or an address is missing, `auto` tries Mail. To require configured addresses and enabled states, use `include_configured: true` in `auto`. This returns rows with `account_source: "mail"` or an error. A local `get_account_info` result has the same limits as a local listing.

For direct delivery, configure the account separately, call `append_draft` and review the draft before explicitly calling `send_draft` with the returned `message_id`. Local misses never trigger a direct connection. After an `unknown` result check the server's Drafts or Sent mailbox before taking further action. A stale local index cannot establish that a write failed.

---

## Why che-apple-mail-mcp?

| Feature | Other MCPs | che-apple-mail-mcp |
|---------|------------|-------------------|
| Total Tools | ~20 | **65** |
| Language | Python | **Swift (Native)** |
| Search Speed | Seconds (AppleScript) | **Milliseconds (SQLite)** |
| Search Fields | Subject/Sender | **Subject/Sender/Recipient/Date** |
| Batch Operations | No | **Up to 50 emails per call** |
| Mailbox Management | Basic | Full CRUD |
| Email Colors | No | 7 flag colors + background |
| VIP Management | No | Yes |
| Rule Management | Partial | Full CRUD |
| Signatures | No | Yes |
| Raw Headers/Source | No | Yes |

---

## Quick Start

Install the **plugin**. It brings the signed binary, the `/archive-mail` command
family, the safety rules, and the staleness hook as one unit:

```bash
claude plugin marketplace add PsychQuant/che-apple-mail-mcp
claude plugin install che-apple-mail-mcp@che-apple-mail-mcp
```

Maintainers can run `make check-install` to verify that these documented public GitHub
marketplaces still list the requested plugins. The **Install instructions** CI
runs on pull requests, pushes to main, and daily. PR checks use the checkout
manifest only for this repository (`--checkout-repo`), while external sources
are always fetched remotely; main/scheduled/manual checks inspect published
remote manifests. Thus a coordinated local rename can pass PR review, and changes in an external
marketplace can also be detected. A missing entry or invalid source fails with
`INSTALL_RESOLUTION_INVALID` (exit 1); bounded network failures report
`INSTALL_RESOLUTION_UNCERTAIN` (exit 2), also a failing check. Neither is silently
skipped. Unrelated entry metadata is ignored; an unreadable entry name prevents
a definite absence claim when the requested target was not otherwise found.
This checks remote marketplace membership; it does not execute or verify
the Claude loader, download the plugin, or install anything. Offline regression
fixtures run with `swift test --package-path Tools`. The resolver accepts fenced shell commands
using `owner/repo` or GitHub HTTPS repository sources and `plugin@marketplace`
install targets; recognized installation-looking commands in unsupported forms
(including wrappers or global options) fail explicitly, as do such commands in
unsupported fence languages or outside a supported fence. Shell continuations
are rejected rather than silently skipped. Installation-looking ANSI-C or locale-translated dollar quoting
is unsupported; variables and fully encoded shell programs are not interpreted.
Console/shellsession fences are supported. The remote check requires curl 8.4.0+ so unknown-length responses are also
bounded; an older or unavailable curl returns exit 2 before downloading. Each source has
at most three attempts, a 10-second request limit and 1 MiB response limit;
README and checkout inputs must be regular files (no final-component symlinks);
reads are bounded before parsing. README input is capped at 1 MiB and each physical or continued logical line at 64 KiB for inspection; all
sources share a 90-second network budget (plus subprocess termination grace).
LF/CRLF lines and tabs are accepted; other control and line-separator characters
are rejected. A published remote manifest may briefly lag a recent update due to
caching or propagation; confirm the remote state and rerun a failed check.
Scheduled monitoring depends on GitHub Actions remaining enabled; it is not a
guarantee that inactive repositories will continue to receive scheduled runs.

Then grant permissions — the setup window shows live status and links straight
to the right System Settings pane:

```bash
~/bin/CheAppleMailMCP --setup
```

> **💡 Full Disk Access** is what makes the fast SQLite read path and
> `batch_export_emails_markdown` work. Without it the tools still run but read
> little or nothing, which is easy to mistake for a bug rather than a
> permission. macOS does not let an app request FDA programmatically — it has to
> be ticked by hand — which is exactly what the setup window is there to make
> quick.

### Plugin vs MCP-only

Registering the MCP server by itself is a supported advanced path, but it is a
**strictly smaller** install. Choose it knowingly — nothing at runtime will tell
you these are missing (#353):

| Shipped by the plugin | Present with MCP-only |
|---|---|
| All 65 MCP tools | ✅ yes |
| `/archive-mail` + `-migrate` / `-rebuild-threads` / `-repair-synthetic-ids` / `-view` | ❌ the archiving SOP does not exist |
| `rules/compose-wrapper-free.md` — what the cite-block was, and what a refused compose call means | ⚠️ background: since [#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304) the known body-injection trigger has been removed; this rule explains the reported upstream regression FB11734014 and current refusal recipes |
| `rules/confirmation-triggers.md`, `rules/false-positive-detection.md` | ❌ no confirmation discipline on destructive operations |
| `hooks/session-start.sh` — staleness kill | ❌ a session can keep running a stale binary after an upgrade |
| Developer ID **signed + notarized** binary | ❌ a self-built binary is ad-hoc signed; on macOS 26 TCC cannot reliably hold FDA/Automation for it, so permissions appear to be granted and then stop working ([#211](https://github.com/PsychQuant/che-apple-mail-mcp/issues/211)) |
| Version sidecar → `--self-update` + the #303 staleness self-check | ❌ no sidecar next to a hand-built binary, so that check is permanently silent |

<details>
<summary><strong>Advanced: register the MCP server only</strong> (development, or you want no plugin)</summary>

```bash
git clone https://github.com/PsychQuant/che-apple-mail-mcp.git
cd che-apple-mail-mcp
swift build -c release

# --scope user     : available across all projects (stored in ~/.claude.json)
# --transport stdio: local binary execution via stdin/stdout
# --               : separator between claude options and the command
mkdir -p ~/bin
cp .build/release/CheAppleMailMCP ~/bin/
claude mcp add --scope user --transport stdio che-apple-mail-mcp -- ~/bin/CheAppleMailMCP
```

Install the binary to a local directory like `~/bin/`. Avoid cloud-synced
folders (Dropbox, iCloud, OneDrive) — sync activity causes MCP connection
timeouts.

For a self-built binary to hold TCC permissions across rebuilds, sign it with a
Developer ID; see [Signing & Notarization](#signing--notarization). Otherwise
expect to re-grant permissions after every build.

</details>

---

## Recent Releases

For full details see [CHANGELOG.md](CHANGELOG.md).

### v2.7.2 (2026-05-10) — `attachmentFragment` cluster + fallback parity
- Hardened `attachmentFragment` indent across all 3 callers + removed dead `MailController.attachmentScript` helper that bypassed v2.7.0's race-mitigation delays ([#61](https://github.com/PsychQuant/che-apple-mail-mcp/issues/61), [#62](https://github.com/PsychQuant/che-apple-mail-mcp/issues/62))
- Attachment count cap (50) + env-configurable delays via `CHE_MAIL_ATTACHMENT_DELAY_BETWEEN` / `_TRAILING` ([#63](https://github.com/PsychQuant/che-apple-mail-mcp/issues/63), [#64](https://github.com/PsychQuant/che-apple-mail-mcp/issues/64))
- `get_email_metadata` SQLite path now falls back to AppleScript on error — last read-tool gap closed; all 8 SQLite-first read tools now have parity fallback ([#71](https://github.com/PsychQuant/che-apple-mail-mcp/issues/71))

### v2.7.1 (2026-05-09) — base64 fix + `.partial.emlx` + observability
- **Critical**: RFC822 header/body split was returning a relative array index instead of an absolute `Data` index, causing `html_body` to begin with `"sion: 1.0\n\n<base64>"` for some Android Gmail messages — raw base64 leaked into LLM context and triggered AUP false-positives downstream ([#72](https://github.com/PsychQuant/che-apple-mail-mcp/issues/72))
- `save_attachment` now reads from `Attachments/<rowId>/<part_id>/<filename>` cache when `.partial.emlx` body is empty — no more silent 0-byte writes for IMAP messages with stripped binaries ([#66](https://github.com/PsychQuant/che-apple-mail-mcp/issues/66))
- SQLite fast-path failures now log to stderr (`SQLite ... fast path failed for rowId=...; falling through to AppleScript`) ([#69](https://github.com/PsychQuant/che-apple-mail-mcp/issues/69))

### v2.7.0 (2026-05-04) — Mail.app race mitigation
- Multi-attachment AppleScript paced with 0.3s between + 0.5s trailing delays to mitigate Mail.app silently dropping attachments under fast IPC ([#60](https://github.com/PsychQuant/che-apple-mail-mcp/issues/60))

### v2.6.0 (2026-05-03) — Security & validation hardening (8 PRs, 16 issues)
- `forward_email` plain mode now embeds RFC 3676 `> ` quoted original (parity with `reply_email`'s #43 fix) ([#44](https://github.com/PsychQuant/che-apple-mail-mcp/issues/44))
- Hard-fail on tool param type mismatch — `bool` / `[String]` no longer silently coerced ([#35](https://github.com/PsychQuant/che-apple-mail-mcp/issues/35))
- Recipient email validation rejects header injection (control chars, missing/multiple `@`) ([#41](https://github.com/PsychQuant/che-apple-mail-mcp/issues/41))
- `cc_additional` deduplicates case-insensitively ([#34](https://github.com/PsychQuant/che-apple-mail-mcp/issues/34))
- Attachment path deny-list (`~/.ssh`, Keychains, TCC db, browser cookies) + symlink-resolved + new `MAIL_MCP_ATTACHMENT_ROOTS` env allow-list ([#38](https://github.com/PsychQuant/che-apple-mail-mcp/issues/38))
- All 17 id-taking tools hard-validate `id` as Int at handler boundary — defeats AppleScript predicate injection ([#50](https://github.com/PsychQuant/che-apple-mail-mcp/issues/50))
- Gated integration tests for `reply_email` runtime ([#37](https://github.com/PsychQuant/che-apple-mail-mcp/issues/37), [#45](https://github.com/PsychQuant/che-apple-mail-mcp/issues/45)) + smoke matrix templates ([#46](https://github.com/PsychQuant/che-apple-mail-mcp/issues/46), [#47](https://github.com/PsychQuant/che-apple-mail-mcp/issues/47))

### v2.5.0 (2026-04-17) — Composing `format` parameter
- All 4 composing tools (`compose_email` / `create_draft` / `reply_email` / `forward_email`) gain `format: "plain" | "markdown" | "html"` param (closes [#14](https://github.com/PsychQuant/che-apple-mail-mcp/issues/14), [#15](https://github.com/PsychQuant/che-apple-mail-mcp/issues/15))
- New `message-composition` capability spec

---

## All 65 Tools

### Compose signatures

`compose_email`, `create_draft`, and `update_draft` accept `signature: {"mode":"mail_default"}`, `{"mode":"none"}`, or `{"mode":"named","name":"Professional"}`. The server selects Mail's native signature after From selection; it never appends a handwritten signature to body. A selection receipt is **not proof of body insertion**. Verify a draft on first use of this Mail setup before a formal send, or use `none` with caller-supplied signature text. Do not append the same signature manually when choosing Mail-managed insertion. Explicit selection refuses unsupported UI rather than guessing; no legacy body-assignment fallback exists.

<details>
<summary><b>Compose Preflight (1)</b></summary>

| Tool | Description |
|------|-------------|
| `check_compose_length` | Exact encoded URL/body length without Mail access; fits is not full eligibility |

</details>

<details>
<summary><b>Email Classification (4)</b></summary>

| Tool | Description |
|------|-------------|
| `get_email_classification_policy` | Read local policy and approvals |
| `configure_email_classification` | Configure criteria and explicitly approve/revoke rules |
| `classify_emails` | Read-only classification and expiring explicit-id plan |
| `apply_email_classification` | Guarded move to native Trash with audit; no permanent deletion |

</details>

<details>
<summary><b>Accounts (2)</b></summary>

| Tool | Description |
|------|-------------|
| `list_accounts` | List local accounts first. Set `include_configured: true` in `auto` for Mail's configured aliases and enabled state. |
| `get_account_info` | Look up one account by name or UUID. Local results have `enabled: null`. |

</details>

<details>
<summary><b>Mailboxes (4)</b></summary>

| Tool | Description |
|------|-------------|
| `list_mailboxes` | List all mailboxes (folders) |
| `create_mailbox` | Create a new mailbox |
| `delete_mailbox` | Delete a mailbox |
| `get_special_mailboxes` | Verify configured roles for an account or use Mail's native names in auto mode. |

</details>

<details>
<summary><b>Emails (7)</b></summary>

| Tool | Description |
|------|-------------|
| `list_emails` | List emails in a mailbox |
| `get_email` | Get full email content |
| `search_emails` | Search by subject/content |
| `get_unread_count` | Get unread count |
| `get_email_headers` | Get all email headers |
| `get_email_source` | Get raw email source |
| `get_email_metadata` | Get metadata (forwarded, replied, size) |

</details>

<details>
<summary><b>Actions (8)</b></summary>

| Tool | Description |
|------|-------------|
| `mark_read` | Mark as read/unread |
| `flag_email` | Flag/unflag email |
| `set_flag_color` | Set flag color (7 colors) |
| `set_background_color` | Set email background color |
| `mark_as_junk` | Mark as junk/not junk |
| `move_email` | Move to another mailbox |
| `copy_email` | Copy to another mailbox |
| `delete_email` | Delete email (to trash) |

</details>

<details>
<summary><b>Compose (7)</b></summary>

| Tool | Description |
|------|-------------|
| `compose_email` | Send new email (supports cc/bcc/attachments — bare addresses only: a display-name recipient in any list is refused on a send, use `create_draft` ([#404](https://github.com/PsychQuant/che-apple-mail-mcp/issues/404)); `format`: `plain` only since [#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304); optional `from_address` for multi-account sender selection — see [#131](https://github.com/PsychQuant/che-apple-mail-mcp/issues/131), clean path supported via the verified From popup, [#219](https://github.com/PsychQuant/che-apple-mail-mcp/issues/219)). Bodies always come from Mail's own editor — see [#175](https://github.com/PsychQuant/che-apple-mail-mcp/issues/175) / `check_accessibility`; a call that cannot run cleanly FAILS with a named reason and creates nothing ([#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304)) |
| `reply_email` | Reply to email. Optional: `cc_additional`, `save_as_draft`, `format` (since v2.4.0). `attachments` is currently refused whenever non-empty: the attach step erased the pasted body and Mail's quote while reporting success ([#534](https://github.com/PsychQuant/che-apple-mail-mcp/issues/534)); save the reply as a draft without it and drag the files in from Mail until [#608](https://github.com/PsychQuant/che-apple-mail-mcp/issues/608). Plain mode embeds RFC 3676 `> ` quoted original (since v2.5.0 / #43). The new body is pasted into Mail's native reply ([#218](https://github.com/PsychQuant/che-apple-mail-mcp/issues/218)); a non-`plain` `format` or a missing Accessibility grant FAILS instead of falling back ([#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304)) |
| `forward_email` | Forward email. Optional `body` + `format`. Plain mode embeds RFC 3676 `> ` quoted original (since v2.5.0+ / #44). A bodyless forward assigns nothing and needs no Accessibility grant; with a body, same rules as `reply_email` ([#218](https://github.com/PsychQuant/che-apple-mail-mcp/issues/218) / [#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304)). **Sends** unless `save_as_draft: true`, which saves the forward as a draft through the same paste path (body required for now: a bare forward with `save_as_draft` is refused, [#673](https://github.com/PsychQuant/che-apple-mail-mcp/issues/673)); read the saved draft's To recipients and body back before sending it ([#599](https://github.com/PsychQuant/che-apple-mail-mcp/issues/599)) |
| `redirect_email` | Redirect email (keeps original sender) |
| `send_draft` | Send one draft already in the server's drafts mailbox over SMTP, without Mail ([#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742)). Not yet run against a real server. Only for accounts in `direct-transport.json`; see "Direct transport (send_draft)" below |
| `append_draft` | Create a new plain-text draft in the server's drafts mailbox over IMAP, without Mail ([#744](https://github.com/PsychQuant/che-apple-mail-mcp/issues/744)). The underlying IMAP flow was tested on one iCloud account. The full MCP call still needs live verification. Only for accounts in `direct-transport.json`; bare addresses only; returns the `message_id` that `send_draft` accepts. See "Direct transport" below |
| `open_mailto` | Open mailto URL |

#### Reply-as-draft example (v2.4.0+)

Reply to a thread, add extra CC, and save as a draft for human review before sending. To attach files, open the saved reply from Drafts in Mail and drag them in: `attachments` on `reply_email` is refused until [#608](https://github.com/PsychQuant/che-apple-mail-mcp/issues/608) ([#534](https://github.com/PsychQuant/che-apple-mail-mcp/issues/534)).

```
reply_email(
    id="<message id from search_emails>",
    mailbox="INBOX",
    account_name="iCloud",
    body="Reply text",
    cc_additional=["x@y.com"],
    save_as_draft=true
)
```

</details>

<details>
<summary><b>Drafts (3)</b></summary>

| Tool | Description |
|------|-------------|
| `list_drafts` | List draft emails — each entry carries `subject` + numeric `id` ([#276](https://github.com/PsychQuant/che-apple-mail-mcp/issues/276), additive; feeds `update_draft.draft_id` / `delete_email.id`) |
| `create_draft` | Create a server-side MIME draft with explicit IMAP transport, or use the original Mail path (supports attachments; optional `from_address` for multi-account sender selection — see [#131](https://github.com/PsychQuant/che-apple-mail-mcp/issues/131), clean path supported via the verified From popup, [#219](https://github.com/PsychQuant/che-apple-mail-mcp/issues/219)). Bodies come from Mail's own editor — see [#175](https://github.com/PsychQuant/che-apple-mail-mcp/issues/175) / `check_accessibility` — except the opt-in direct write (`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`, [#472](https://github.com/PsychQuant/che-apple-mail-mcp/issues/472)), described under Accessibility below; a call that the GUI path refuses before it starts FAILS with a named reason and creates nothing on that path (when the direct write had already asked for an upload, the error says so: check Drafts before retrying) ([#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304)). Display-name recipients (`Name <addr>`) in `to` / `cc` / `bcc` are filled through the compose window's AX-addressed fields with a token read-back before the save; a hidden Bcc field is revealed and left visible (`bcc_field_revealed: true`); cc/bcc addresses are re-read after the save (`recipients_verified: true|false` + `recipients_diff`, draft always kept) — [#277](https://github.com/PsychQuant/che-apple-mail-mcp/issues/277) / [#404](https://github.com/PsychQuant/che-apple-mail-mcp/issues/404) |
| `update_draft` | Replace an existing draft (upsert, [#276](https://github.com/PsychQuant/che-apple-mail-mcp/issues/276)): locate by `draft_id` or exact `subject_match` → create replacement (inherits the GUI path's eligibility + disclosure of `create_draft`, not its direct write) → delete old. Deliberately create-THEN-delete with a post-create receipt (failure always leans toward keeping drafts — worst case both MAY exist, never neither); 0 or >1 matches always refuse (candidates listed). Replacement gets a NEW id. Display-name `to` / `cc` / `bcc` supported as on `create_draft` ([#404](https://github.com/PsychQuant/che-apple-mail-mcp/issues/404)) |

</details>

<details>
<summary><b>Attachments (2)</b></summary>

| Tool | Description |
|------|-------------|
| `list_attachments` | List email attachments |
| `save_attachment` | Save attachment to disk |

</details>

<details>
<summary><b>VIP (1)</b></summary>

| Tool | Description |
|------|-------------|
| `list_vip_senders` | List VIP senders |

</details>

<details>
<summary><b>Smart Mailboxes (4)</b></summary>

| Tool | Description |
|------|-------------|
| `list_smart_mailboxes` | List smart mailboxes (including those in smart mailbox folders) from Mail's `SyncedSmartMailboxes.plist`; needs Full Disk Access. Criteria outside the supported mapping are listed raw with `editable: false` |
| `list_smart_mailbox_messages` | List the messages in a smart mailbox by evaluating its definition against the Envelope Index (needs Full Disk Access; Automation is used only to ask Mail which mailboxes are junk, trash and sent). It never opens or selects anything in Mail. It can list more messages than Mail shows: drafts, and Gmail messages that are sent mail only by label (#802). A smart mailbox it cannot evaluate fails with a named error and returns no messages: `SMART_MAILBOX_NOT_EVALUABLE` (a criterion other than from, any_recipient, subject, date_received, date_last_viewed, flagged, read_status, has_attachment; every such criterion is named), `ENVELOPE_INDEX_UNAVAILABLE`, or `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` (Mail did not establish the junk / trash / sent mailboxes, or a matching message is in a mailbox whose role could not be established) |
| `create_smart_mailbox` | Create a smart mailbox by filling Mail's own editor through Accessibility. Mail stays in the background when another app is in front; its editor opens and closes by itself, about 4 to 17 s for one to eight criteria. Mail does not quit, and its plist is never written directly. Needs Accessibility and Full Disk Access; Mail must be running. Nine criterion fields (closed list): `from`, `any_recipient`, `subject`, `entire_message` (contains, does_not_contain, begins_with, ends_with, is_equal_to); `date_received`, `date_last_viewed` (in_last N days or weeks); `flagged`; `read_status`; `has_attachment`. Every control is read back before the editor is confirmed, and any difference cancels it. The result's `verified` is `true` (the stored definition equals the request), `false` with a `diff` (kept, never deleted), or `"pending"` (Mail's store did not show it within 5 seconds: check `list_smart_mailboxes` before calling again). Writes run one at a time, and an explicit null counts as a value. After a create that ended without the smart mailbox showing in Mail's store, another create of that name fails with `SMART_MAILBOX_WRITE_UNCONFIRMED` until the store shows it. The new smart mailbox syncs through iCloud to your other devices. Verified on macOS 27 / Mail V10 only. There is no delete tool |
| `update_smart_mailbox` | Replace the whole definition of an existing smart mailbox (`id` from `list_smart_mailboxes`) through the same editor: name, match, both include options and every criterion. A single criterion cannot be added or removed in place. Mail also selects the smart mailbox in its sidebar (opening a viewer window and expanding the Smart Mailboxes section when needed) and puts the window back afterwards. Refused before Mail is touched: `SMART_MAILBOX_NOT_FOUND`, `SMART_MAILBOX_NAME_AMBIGUOUS` (another smart mailbox, inside a folder or not, shares the target's name), `SMART_MAILBOX_NOT_EDITABLE` (the target holds a criterion listed with `editable: false`, which replacing would drop, or it sits inside a smart mailbox folder, `in_folder: true`). Same permissions, criteria, `verified` result, iCloud sync and verified versions as `create_smart_mailbox` |

</details>

<details>
<summary><b>Rules (5)</b></summary>

| Tool | Description |
|------|-------------|
| `list_rules` | List mail rules |
| `get_rule_details` | Get rule details |
| `create_rule` | Create a new rule |
| `delete_rule` | Delete a rule |
| `enable_rule` | Enable/disable a rule |

</details>

<details>
<summary><b>Signatures (2)</b></summary>

| Tool | Description |
|------|-------------|
| `list_signatures` | List email signatures |
| `get_signature` | Get signature content |

</details>

<details>
<summary><b>SMTP (1)</b></summary>

| Tool | Description |
|------|-------------|
| `list_smtp_servers` | List SMTP servers |

</details>

<details>
<summary><b>Sync (2)</b></summary>

| Tool | Description |
|------|-------------|
| `check_for_new_mail` | Ask Mail to fetch new mail explicitly in `auto`. Startup does not fetch. |
| `synchronize_account` | Sync IMAP account |

</details>

<details>
<summary><b>Batch (4)</b></summary>

| Tool | Description |
|------|-------------|
| `get_emails_batch` | Get up to 50 emails in one call (per-item errors) |
| `list_attachments_batch` | List attachments for up to 50 emails |
| `batch_export_emails_markdown` | Server-side bulk export to verbatim markdown + attachments (frozen frontmatter manifest; concurrency-serialized per output_dir — [#193](https://github.com/PsychQuant/che-apple-mail-mcp/issues/193) / [#236](https://github.com/PsychQuant/che-apple-mail-mcp/issues/236)) |
| `export_emails_markdown` | **DEPRECATED** — renamed to `batch_export_emails_markdown` ([#233](https://github.com/PsychQuant/che-apple-mail-mcp/issues/233)); alias removed no earlier than v3.0 |

</details>

<details>
<summary><b>Utilities (4)</b></summary>

| Tool | Description |
|------|-------------|
| `extract_name_from_address` | Extract name from email address |
| `extract_address` | Extract email from full address |
| `get_mail_app_info` | Get Mail.app info |
| `import_mailbox` | Import mailbox from file |

</details>

<details>
<summary><b>Diagnostics (4)</b></summary>

| Tool | Description |
|------|-------------|
| `check_fda` | Check Full Disk Access status and retry opening this server's index reader now; reports the server's actual SQLite fast-path state (open / just recovered / still unavailable) |
| `check_accessibility` | Check Accessibility permission (the compose/reply GUI paths; without it those tools refuse — except the opt-in direct-write `create_draft` path, which needs Full Disk Access instead) |
| `check_automation` | Check Automation permission (Apple Events to Mail) — non-prompting probe, four states with remediation ([#293](https://github.com/PsychQuant/che-apple-mail-mcp/issues/293)); macOS checks the process responsible for the server, so osascript working ≠ binary authorized ([#288](https://github.com/PsychQuant/che-apple-mail-mcp/issues/288)) |
| `get_mail_log_events` | Read Mail's own unified log to find where an event chain stops (e.g. draft saved → queued → engine notified → IMAP `APPENDUID` receipt) — read-only ([#465](https://github.com/PsychQuant/che-apple-mail-mcp/issues/465)). `detail=brief` (default) returns only the static event template, integer arguments and an account letter for `[account - mailbox]` lines — no account names, subjects or Message-IDs, as long as the template is a compile-time string (Mail's own are); `detail=detailed` adds the raw message, which **contains account identifiers and received-mail content: do not paste it into public issues**. Window ≤ 60 min, times must carry a UTC offset; page with `since=next_start`, `offset=next_offset` and the same `until` and `events`. `events` keeps only events whose `event` equals one of the given names exactly — a template, `imap.append_uid_received`, or `<template withheld>` (never the text of a withheld template, never a substring), in either detail; the values are not echoed, the response reports `event_filter_count` ([#466](https://github.com/PsychQuant/che-apple-mail-mcp/issues/466)). An empty result never means the action did not happen. At most two reads run at once; a third returns `status: unavailable`, `reason: busy` and starts nothing ([#467](https://github.com/PsychQuant/che-apple-mail-mcp/issues/467)). Verified on macOS 27.2 / Mail 16.0 only; needs an admin-group user |

</details>

### Response shape: `search_emails` / `list_emails`

Both tools return an **envelope object** `{ results, returned, limit, truncated }` — **not** a bare array (changed in [v2.14.0](CHANGELOG.md), [#204](https://github.com/PsychQuant/che-apple-mail-mcp/issues/204)). Read the matches from `.results`:

| Field | Meaning |
|-------|---------|
| `results` | Array of result objects (per-object fields unchanged from the pre-envelope shape). `search_emails` objects carry `id`, `subject`, `sender`, `date_received`, `account_name`, `mailbox`, `to`, plus `account_id` when the account UUID is resolvable. `list_emails` objects carry `id`, `subject`, `sender`. |
| `returned` | Number of objects in `results` |
| `limit` | Effective `limit` applied to the query |
| `truncated` | `true` when more results are available than were returned — **raise `limit` or narrow the query** to retrieve the rest (definitive on the SQLite fast path; a best-effort heuristic on the AppleScript fallback — see below) |

`truncated` is **definitive** on the SQLite fast path (it fetches `limit + 1` internally); on the AppleScript fallback it is a best-effort `returned == limit` heuristic. Any "enumerate → batch process" consumer should check `truncated` before assuming it has the full set.

#### `include_message_id` (`search_emails`, `full` and `summary`)

By default a row carries no Message-ID. Set `include_message_id: true` (default `false`) and each `full` or `summary` row gets a `message_id` key, read from the message's `.emlx` header block with the parser `get_email` uses.

| `message_id` on the row | Meaning |
|---|---|
| a non-empty string | the Message-ID, angle brackets kept; it equals what `get_email`, `get_emails_batch` and the batch export report for the same message |
| `""` | the header block was read and has no `Message-ID` header (or an empty one), as `get_email` reports |
| key missing | unknown, in these cases only: (1) no readable `.emlx` for the row (body not downloaded and no partial file, a mailbox that keeps none, a missing file); (2) the file could not be read or its length line could not be parsed, which includes a length line longer than 4096 bytes; (3) the header block does not end within the first 256 KiB of the message (this includes a message larger than that whose lines end in lone CR); (4) the Message-ID value is longer than 4096 bytes (UTF-8); (5) the row came from the AppleScript fallback, which never fills it |

In cases 2 to 4 `get_email` may still report a value, because it reads the whole file. A missing key means unknown, not "no Message-ID" and not "new message": hold such a row back instead of treating it as one you have not seen. A row is never dropped because its value could not be read; one line per call on stderr counts the rows left without one, and names a fixed reason, never header text. The flag is rejected with projection `ids` or `count` (they return no row objects), and a value that is not a boolean is an error. With `dedup: "logical"` and `summary`, the value is the kept row's. Cost: one `.emlx` read per returned row. The reader stops at the end of the header block (the first blank line, `\r\n\r\n` or `\n\n`) and never looks at more than the first 256 KiB of a message; the first 4096 bytes of the file are also read to find the length line, whatever they hold. The mailbox's store folder is looked up once per mailbox, so keep `limit` modest; without the flag no file is read. Which line endings real `.emlx` files use was not measured. **Not yet run against a real mail store**: the field is covered by synthetic `.emlx` fixtures only ([#682](https://github.com/PsychQuant/che-apple-mail-mcp/issues/682)).

---

## Installation

> **Start with [Quick Start](#quick-start)** — installing the plugin is the
> supported path and gives you the commands, safety rules, staleness hook and a
> signed binary. Everything below is the **advanced / development** route: it
> registers the MCP server alone, which is a strictly smaller install (see
> [Plugin vs MCP-only](#plugin-vs-mcp-only) for what is missing, since nothing
> at runtime will tell you).

### Claude Desktop bundle version metadata

New `.mcpb` bundles built by `scripts/package-mcpb.sh` include
`server/.CheAppleMailMCP.version` beside the executable (#312). The packager
queries the copied binary's `--version`, requires it to match the manifest,
and writes the sidecar before zipping. A failed, malformed or timed-out query
refuses the package; the running server does not create this file on first use.
Both the development and signed-release paths use this shared packager.

This enables the existing staleness diagnostic when a newer bundle replaces
files at the running executable's location while an older image remains alive.
The warning goes to the MCP server's stderr log and asks you to restart the
host. It does not check GitHub for new releases, update an untouched old install,
or detect a new bundle installed in a different directory. Desktop's update/
restart lifecycle has not been verified here; matching versions remain silent.
Older bundles without the sidecar require an update to obtain it.

Use `make release-signed VERSION=vX.Y.Z` for distribution.
`scripts/build-mcpb.sh` remains an explicitly unsigned development build.

### Requirements

- macOS 26.0+ (v4.x is the last line for macOS 13–15)
- Xcode Command Line Tools (for the build-it-yourself route below)
- Apple Mail with at least one account configured

### Step 1: Build

```bash
git clone https://github.com/PsychQuant/che-apple-mail-mcp.git
cd che-apple-mail-mcp
swift build -c release
```

The package has two executables: the server, `CheAppleMailMCP`, and `LiveChecksTool`, which keeps the live-check record (`docs/live-checks.csv`). SwiftPM has no default executable, so a bare `swift run` asks which one; run the server from source with `swift run CheAppleMailMCP`.

### Step 2: Configure

#### For Claude Desktop

Edit `~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "che-apple-mail-mcp": {
      "command": "/full/path/to/che-apple-mail-mcp/.build/release/CheAppleMailMCP"
    }
  }
}
```

#### For Claude Code (CLI)

```bash
# Copy to ~/bin and register (user scope = available in all projects)
mkdir -p ~/bin
cp .build/release/CheAppleMailMCP ~/bin/
claude mcp add --scope user --transport stdio che-apple-mail-mcp -- ~/bin/CheAppleMailMCP
```

### Step 3: Grant Permissions

The fastest route is the setup window, which shows live Full Disk Access /
Automation / Accessibility status, re-checks as you grant, and opens the right
System Settings pane for you:

```bash
~/bin/CheAppleMailMCP --setup
```

To do it by hand instead:

**Automation** (control Mail.app):

```bash
open "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
```

1. Find **CheAppleMailMCP** and enable permission for **Mail.app**
2. If it is not listed, run `~/bin/CheAppleMailMCP --setup` and click **Check** next to Automation: macOS adds the entry when the binary itself asks

**Full Disk Access** (the SQLite fast path + `export_emails_markdown` read `~/Library/Mail`):

```bash
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
```

Add **`~/bin/CheAppleMailMCP`** and enable it. For Claude Desktop, add the copy inside its extension; `check_fda` prints the path.

macOS checks this permission, Accessibility and Automation for the **responsible process**, which depends on how the session was started: the server itself, Claude Code, or the terminal's host app. At start-up the server therefore compares the grants of that process with its own, and uses its own when that adds a permission and loses none ([#772](https://github.com/PsychQuant/che-apple-mail-mcp/issues/772)). So one entry for this binary covers every way of starting it. Two things follow:

- Give the binary **all three** permissions. If your terminal has Full Disk Access and the binary has only Accessibility, the server keeps the terminal's grants, because switching would stop it from reading mail. `check_fda`, `check_accessibility` and `check_automation` then say which one is missing.
- The choice is made when the server starts, so reconnect it (`/mcp` in Claude Code) after granting, with Mail open: Automation cannot be read while Mail is closed, and the server does not switch without knowing. Automation for System Events, which the GUI compose paths also need, is not compared.
- A permission given to this binary can be used by any program you run, because any program can start it. The same is true of a permission given to a terminal.

`CHE_MAIL_OWN_GRANTS` in the server's environment changes this: `auto` (default), `always` (use the binary's own grants without comparing) or `never` (always use those of the app that started it). Granting your terminal app instead still works for servers that terminal starts. Without Full Disk Access, read tools fall back to the slower AppleScript path and SQLite-only features (`projection`, `export_emails_markdown`) fail. A Developer ID-signed build makes the grant survive version bumps — see [Signing & Notarization](#signing--notarization).

**Guided setup** (#213) — instead of the manual steps above, the binary ships setup helpers:

- **`CheAppleMailMCP --setup`** opens a small window with **live** Full Disk Access status (re-checked on a timer, flips to "Ready ✅" the moment you grant) plus an **on-demand** Automation check, and "Open Full Disk Access settings" / "Copy binary path" buttons.
- **`CheAppleMailMCP --check-fda`** prints the status headlessly (and opens the pane when access is **denied**) — handy from a terminal or script.
- **`CheAppleMailMCP --print-tcc-path`** prints the path of the binary, the process macOS checks, the Full Disk Access, Automation (Mail) and Accessibility states this run sees, and which compose paths they allow (direct-write draft, GUI compose, `open_mailto`) ([#817](https://github.com/PsychQuant/che-apple-mail-mcp/issues/817)). It shows no prompt, opens no settings pane and does not launch Mail. The states are the ones macOS gives to the run that printed them: Full Disk Access and Accessibility go to the process macOS holds responsible for that run, so a server started by Claude Code or Claude Desktop can see different ones; call `check_fda`, `check_automation` and `check_accessibility` through the running server to read its own. The plugin command **`/che-apple-mail-mcp:check-tcc`** runs `~/bin/CheAppleMailMCP --version --check-installs` with stdin closed, only when the bytes of that executable contain the `--check-installs` capability marker, and presents its JSON as one table with the next step per state. `--check-installs` finds both installs (the `~/bin/CheAppleMailMCP` of Claude Code and the Claude Desktop extension), does not run a symlinked `~/bin` binary, an extension that resolves outside the extensions folder, or an installed binary that lacks the capability marker (older releases would start the server instead; a declared version is only shown), re-checks the file identity of each installed binary right before running it, and runs it as `--version --print-tcc-path` in its own process group with a time limit, killing the group when it exits, times out or is interrupted. The command does not preapprove Bash. Each grant line carries the result code of the probe (for example `[mail-not-running]`, `[no-mail-data]`, `[undetermined]`), so the command can give each its own next step; it suggests changing System Settings only after the failing server itself returns the same result from `check_*`. The case with Mail closed has not been run on a real machine yet ([#819](https://github.com/PsychQuant/che-apple-mail-mcp/issues/819)).
- The **`check_fda` MCP tool** reports the same status to Claude on demand (call it when a SQLite-only feature errors). It also makes the running server retry opening its own index reader and reports the result ([#537](https://github.com/PsychQuant/che-apple-mail-mcp/issues/537)): a granted probe is no longer taken to mean the server can use the index. If the reader was unavailable and the retry opens it, the answer says it recovered; if the probe can read the file but the server's open still fails, it shows that error and says to reconnect the server (`/mcp` in Claude Code).

None of these can remove the single manual toggle (Apple puts FDA in the manual-only bucket alongside Accessibility / Screen Recording), but they make "what do I do?" obvious and give live feedback the instant you flip it on.

**Upstream evidence (#310).** [Apple Developer Forums 738842](https://developer.apple.com/forums/thread/738842) includes an October 2023 script and received MIME example; its author said FB11734014 was Open then. A March 2024 reply could not reproduce on macOS 13.3.1, while a January 2025 reply reported similar symptoms on macOS 15.2. Checked September 14, 2026: this public thread does not establish the private report's current status or universal behavior across Ventura and later versions. Apple may fix the regression; reassess architecture choices against received MIME on the target version. The project continues to avoid body injection. Normal quotations of the original message in replies/forwards are separate.

**Accessibility (compose, #175/#304)** — a separate grant from Full Disk Access, needed by the GUI compose paths. The reported upstream regression **FB11734014** can wrap an AppleScript-injected outgoing-message body in `<blockquote type="cite">`, which some mobile clients render as a quotation of your own text — and which the sender cannot see locally, because the wrapper's inline style has no border. Since [#304](https://github.com/PsychQuant/che-apple-mail-mcp/issues/304) **this project has removed the known body-injection trigger**: every composing tool takes its body from Mail's own editor, except the two `create_draft` paths that compose the message themselves (`transport: "imap"` and the opt-in direct write below) — a `mailto:` hand-off for `compose_email` / `create_draft`, the native reply/forward verb plus paste for `reply_email` / `forward_email` — and drives save/send/attach with keyboard shortcuts, which needs **Accessibility** (System Settings → Privacy & Security → Accessibility), granted to this server as described above. The **`check_accessibility` MCP tool** and the `--setup` window's **Accessibility** row report the status. **Without it a call that uses Mail's editor now FAILS rather than falling back** — `create_draft` with `transport: "imap"`, a draft that the opt-in direct write creates, and `forward_email` without a body, which writes nothing, need no grant. The legacy path such calls used to fall back to is gone, so a call that is refused before any GUI work returns a named error and creates nothing on that path (when the direct write had already asked for an upload, the error says so: check Drafts before retrying). The error points at `open_mailto`, which needs no TCC grant at all (it cannot carry attachments; you save or send the window yourself). See the [canonical refusal table](.claude/rules/compose-wrapper-free.md#呼叫失敗時怎麼辦封閉九類不得依性質相似類推第十類) for the current nine input/eligibility reasons and remedies (the ninth is temporary and applies to `reply_email` only: any `attachments` is refused until [#608](https://github.com/PsychQuant/che-apple-mail-mcp/issues/608), [#534](https://github.com/PsychQuant/che-apple-mail-mcp/issues/534)). One more refusal is not a row of that table: `forward_email` with `save_as_draft: true` and no body is refused at the tool's entry, before any Mail call, as a parameter refusal ([#599](https://github.com/PsychQuant/che-apple-mail-mcp/issues/599); a bodyless draft mode is [#673](https://github.com/PsychQuant/che-apple-mail-mcp/issues/673)). For a clean body from a **non-default account**, pass `from_address`: the GUI selects it in Mail's From popup and reads the selection back, aborting rather than risk the wrong sender ([#219](https://github.com/PsychQuant/che-apple-mail-mcp/issues/219)). **Removed with the legacy path**: `format: "markdown"` / `"html"` on Mail's editor. `create_draft` alone still writes them, by composing the message itself: with explicit `transport: "imap"`, or with the opt-in direct write ([#477](https://github.com/PsychQuant/che-apple-mail-mcp/issues/477)), which fails instead of falling back to the editor. This is a product integration limit, not proof of impossibility ([#310](https://github.com/PsychQuant/che-apple-mail-mcp/issues/310)): [#306's July 29 experiment](https://github.com/PsychQuant/che-apple-mail-mcp/issues/306#issuecomment-5112852813) reports four rich-paste draft variants passing and the HTML combination passing in Sent and received MIME. Those ASCII probes do not establish CJK, all OS versions, or sending with every flavor; Mail's editor still gets only plain; [#308](https://github.com/PsychQuant/che-apple-mail-mcp/issues/308) / [#309](https://github.com/PsychQuant/che-apple-mail-mcp/issues/309) are alternatives, the `require_wrapper_free` and `sanitize_links` parameters, and the `CHE_MAIL_DISABLE_MAILTO_COMPOSE` / `CHE_MAIL_DISABLE_PASTE_REPLY` escape hatches. Two capabilities go with them, stated plainly: composing **without a visible window** (the hatches' original purpose) is no longer possible through Mail's editor (`transport: "imap"` and the opt-in direct write below open no window), and `compose_email` can no longer **send** to `Name <addr>` — use `create_draft` and send the draft yourself.

**One exception, opt-in and experimental**: with `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`, a `create_draft` call that meets every condition of the direct-write path (the two closed lists in the `message-composition` spec, *Requirement: Direct-write draft path*) writes the draft straight into Mail's store ([#472](https://github.com/PsychQuant/che-apple-mail-mcp/issues/472) / [#475](https://github.com/PsychQuant/che-apple-mail-mcp/issues/475)). That path opens no window and needs no Accessibility; it needs Full Disk Access and Automation. A plain call that is not a reply and fails a condition takes the GUI path above (unless an attachment stands in a closed folder, see below, or changed or could not be read in full after it was checked, which ends the call), with everything said there; a `markdown` or `html` call ([#477](https://github.com/PsychQuant/che-apple-mail-mcp/issues/477)) or a reply ([#478](https://github.com/PsychQuant/che-apple-mail-mcp/issues/478)) that fails one returns an error naming the reason and never opens Mail's editor. With `reply_to_message_id` (the original's Message-ID) the draft carries `In-Reply-To` and `References` and, unless `include_original` is `false`, quotes the original's plain text after your body; the original is read from the local index and its message file, in the account of `from_address` only and not from Junk or Trash, and recipients and subject stay yours to give. The sender of a message chooses its Message-ID, so every copy there is read, and the call fails when two differ in sender, date, subject, `In-Reply-To`, `References` or body (a partial copy is compared without its body). Messages that differ only in something else, such as their attachments, count as copies. The result names the sender's address first, then the display name, marked as received text and cut to 200 characters, and, when known, the date of the message that was used. Attachments are written into the draft whatever the script of their names ([#479](https://github.com/PsychQuant/che-apple-mail-mcp/issues/479)), with the limits of `transport: "imap"`: 50 files, 10 MiB each and 15 MiB together, downloaded regular files without symbolic or hard links. `~/Library` and the hidden files and folders of the home directory are refused, except `~/Library/CloudStorage`, the iCloud Drive folder itself (not the folders of single apps) and folders that `MAIL_MCP_ATTACHMENT_ROOTS` names there (that variable closes every folder it does not name, and never opens those of Mail, Messages, Safari, Contacts and Calendar); such a call ends with an error and never opens Mail's editor. Display names, Cc recipients, Markdown and HTML bodies, replies and attachments have not run against a real Mail store yet ([#480](https://github.com/PsychQuant/che-apple-mail-mcp/issues/480)). It also has no `mailto:` length limit (#388): a plain body over the GUI path's 8000 encoded characters is written as is, and a `markdown` or `html` body may hold up to 5,000,000 octets.

### Automation TCC (-1743) and the zero-TCC escape hatch

If AppleScript-backed tools fail with `AppleScript error (-1743): Not authorized to send
Apple events to Mail`, the Automation permission is missing **for this server as it runs now**.
macOS checks the process it holds responsible for the server, which need not be your
terminal: `osascript` controlling Mail from your shell does NOT mean the server is
authorized. `check_automation` names the process. Grant it under **System Settings → Privacy & Security →
Automation** — find the entry for the binary / its host (Claude Desktop extension:
under **Claude.app**) and enable Mail. If no entry exists, a previous denial is being
remembered and macOS will not re-prompt: run `tccutil reset AppleEvents`, then retry a
Mail tool to retrigger the prompt. Grants are per-install, and a binary update can
invalidate the entry (#211).

Until the grant is in place, `open_mailto` still works: it goes through LaunchServices
(zero TCC, #287) and opens a cite-block-free compose window in the system default mail
client. mailto cannot carry attachments (RFC 6068) — drag files in manually.

### Step 4: Restart Claude

```bash
# For Claude Desktop
osascript -e 'quit app "Claude"' && sleep 2 && open -a "Claude"

# For Claude Code - start a new session
claude
```

---

## Usage Examples

### Natural Language (Claude Desktop)

```
"List all my mail accounts"
"Show unread emails in Gmail inbox"
"Search for emails about 'quarterly report'"
"Send an email to john@example.com about the meeting"
"Flag important emails in red"
"Create a rule to move newsletters to a folder"
```

### Direct Tool Calls (Claude Code)

```
"Use list_accounts to show my accounts"
"Use search_emails to find emails containing 'invoice'"
"Use set_flag_color to mark email ID 12345 as blue"
"Use check_for_new_mail to refresh"
```

---

## Flag & Background Colors

### Flag Colors (`set_flag_color`)

| Index | Color |
|-------|-------|
| 0 | Red |
| 1 | Orange |
| 2 | Yellow |
| 3 | Green |
| 4 | Blue |
| 5 | Purple |
| 6 | Gray |
| -1 | Clear |

### Background Colors (`set_background_color`)

`blue`, `gray`, `green`, `none`, `orange`, `purple`, `red`, `yellow`

---

## Performance & Storage

### SQLite + .emlx fast path

Reads use Apple Mail's local Envelope Index (SQLite) and on-disk `.emlx` files first. This table describes Mail fallbacks in `auto`. In `never` the server returns the available local result or reports the missing data.

| Tool | SQLite/.emlx path | AppleScript fallback |
|------|------------------|----------------------|
| `list_accounts` | ✓ (account directories and `AccountsMap.plist`, not the index) | When the directories cannot be read or an account's address is unknown. `include_configured: true` asks Mail only |
| `get_account_info` | ✓ (the same files) | When the directories cannot be read or no local account matches the request |
| `list_mailboxes`, `get_unread_count` | ✓ | When the index is unavailable or its query fails |
| `list_emails` | ✓ | ✓ on any error, except a mailbox name that the index cannot resolve |
| `get_email` | ✓ | ✓ on any error |
| `get_emails_batch` | ✓ (per item) | ✓ (per item) |
| `get_email_headers` | ✓ | ✓ on any error |
| `get_email_source` | ✓ | ✓ on any error |
| `search_emails` | ✓ (with `include_message_id`: one bounded `.emlx` header read per row) | Full projection only, without `message_id` |
| `list_attachments`, `list_attachments_batch` | ✓ (the batch per item) | On index failure. If `.emlx` validation fails, returns unvalidated index metadata. |
| `save_attachment` | ✓ | ✓ on extraction errors; destination errors are terminal ([#402](https://github.com/PsychQuant/che-apple-mail-mcp/issues/402)) |
| `get_email_metadata` | ✓ | ✓ on any error (since [#71](https://github.com/PsychQuant/che-apple-mail-mcp/issues/71)) |
| `batch_export_emails_markdown` (deprecated alias `export_emails_markdown`) | ✓ (requires the index) | none for messages. `opts.refresh_identity: true` asks Mail for the configured addresses |
| `list_vip_senders` | ✓ (Mail's VIP plist, not the index) | When the index is unavailable |
| `list_drafts`, `get_special_mailboxes` | Only for an account whose roles are set in `mailbox-roles.json` (`list_drafts` needs its `drafts` role), and only when the call names it by `account_id`, or by an `account_name` that is an address `AccountsMap.plist` lists for exactly one account | Used otherwise, because the index does not record which mailbox has which role: for every other account, for a configured account named only by its display name, and when `get_special_mailboxes` is given no account. An address listed for several accounts is refused |
| `list_rules`, `get_rule_details`, `list_signatures`, `get_signature`, `list_smtp_servers` | ✓ (Mail's settings files, not the index) | When the files are missing, unreadable, ambiguous or unsupported |
| `get_mail_app_info` | Version only | Asked first, because only Mail knows the current values. The local version is returned when Mail does not answer |
| `list_smart_mailboxes` | ✓ (Mail's `SyncedSmartMailboxes.plist`, not the index) | none: Mail's AppleScript has no smart mailboxes; an unreadable store is `SMART_MAILBOX_STORE_UNREADABLE` |
| `list_smart_mailbox_messages` | ✓ (the definition as an Envelope Index query) | none: a smart mailbox that cannot be evaluated fails with a named error. Short AppleScript questions only establish which mailboxes are junk, trash and sent, and only for roles that `mailbox-roles.json` leaves open |

`create_smart_mailbox` and `update_smart_mailbox` are writes, so they go through Mail: they fill Mail's own smart mailbox editor through Accessibility (Mail stays in the background when another app is in front; the editor is visible while it is filled) and never write the plist. In live runs an update took about 4 to 17 s for one to eight criteria on macOS 27 / Mail V10, the only versions these two tools were verified on; the change syncs through iCloud. They refuse with `MAIL_BUSY` while Mail has an open window that is not a plain viewer window (a message being written, a message window, settings, or a sheet), and they send no keyboard events. Afterwards they read the plist back directly to report `verified`.

`classify_emails` uses the Envelope Index to locate each message but reads its source through AppleScript on purpose: the preview, the refresh before a move and the final native comparison must use the same representation as Mail's own `source` (a sanctioned exception in `.claude/rules/r-must-direct-db.md`, #356). A batch of up to 200 such reads has not been measured; use smaller batches for slow sources.

`get_mail_log_events` is outside this table on purpose: it reads Mail's **unified log** (events: what happened and when) through `/usr/bin/log`, not the Envelope Index (state). It needs no Full Disk Access but does need a user in the admin group, and it is never a source of truth for whether a message exists — see `.claude/rules/r-must-direct-db.md`.

For `save_attachment`'s read path the fast path is **10–100× faster** than AppleScript (per [#12](https://github.com/PsychQuant/che-apple-mail-mcp/issues/12) measurements). Other tools' speedup ratios depend on request shape; in general, large bulk reads see the biggest gain.

The fast path requires:

- Full Disk Access granted to this server, or to the app that starts it (System Settings → Privacy & Security → Full Disk Access)
- Apple Mail's local store at `~/Library/Mail/V10/...`
- Message has been synced to local `.emlx` storage

### Exchange accounts and incomplete local mail

Exchange (EWS) accounts can lack a usable local address or `.emlx` file ([#9](https://github.com/PsychQuant/che-apple-mail-mcp/issues/9)). In `auto` a supported Mail fallback can retrieve missing information. This can slow down batch reads. In `never` a local lookup cannot materialize a missing body. Use a configured-address listing in `auto` if the primary address is unknown.

### Diagnosing fast-path bypass

When the fast path fails for a non-EWS account, the failure is logged to stderr (since [#69](https://github.com/PsychQuant/che-apple-mail-mcp/issues/69)). Run the binary in a terminal and watch stderr to distinguish:

- `EnvelopeIndexReader init failed: ...` — DB unreachable when the server started (commonly: Full Disk Access missing). It is not final ([#537](https://github.com/PsychQuant/che-apple-mail-mcp/issues/537)): an index-dependent read retries at least 30 seconds after the last attempt. `check_fda` retries immediately.
- `EnvelopeIndexReader retry failed: ...` — a retry did not open it. A retry that fails exactly as before is not logged again, so a setup without Mail (for example Exchange only) logs this once, not every 30 s. `... (requested by check_fda)` marks a retry you asked for; those are always logged.
- `EnvelopeIndexReader retry recovered ...` — the index opened after an earlier failure; read tools use the SQLite fast path again from the next call.
- `SQLite get_email fast path failed for rowId=N: ...` — per-message failure (e.g., `.partial.emlx` only, malformed MIME, file not yet synced)

The first three lines end with `FDA probe: <result> (errno N)`. It is the plain `fopen` check `check_fda` uses, recorded at the moment of the SQLite failure, so the two can be compared: `denied` or `no-mail-data` means the file itself was refused or missing; `granted` next to a failed open means the probe and the SQLite open disagree (please report it with the log line). Note that retrying cannot fix an open that keeps failing for a reason outside the server, such as a grant that is still missing.

A diagnostic that says `falling through to AppleScript` indicates that the `auto` fallback was selected. `never` suppresses the fallback and reports a local limitation to the caller.

---

## Troubleshooting

| Problem | Solution |
|---------|----------|
| Server disconnected | Rebuild with `swift build -c release` |
| Not allowed to send Apple events | Add permissions in System Settings > Automation |
| Mail.app not responding | Ensure Mail.app is running with configured accounts |
| Commands timing out | Large mailboxes take longer; try specific searches. If a call that sends, saves a draft or changes a message timed out, its outcome in Mail is unknown: see [After a timeout](#after-a-timeout-what-can-and-cannot-be-known) before retrying |
| Bulk fetch slower than expected | Watch stderr for `... falling through to AppleScript` lines. EWS/Exchange accounts always fall back (see [Performance & Storage](#performance--storage)); other accounts logging fallback indicate a fixable .emlx issue |
| `save_attachment` fails with `-1728 "Can't get account"` or `-1719 "Invalid mailbox index"` | Since [#173](https://github.com/PsychQuant/che-apple-mail-mcp/issues/173) both errors come back with an actionable hint naming the failing reference (account / mailbox / message). Common causes: two Mail.app accounts share the same `display_name`, or an email-form `account_name` maps to several accounts — see [Account Disambiguation](#account-disambiguation) below. |

### After a timeout: what can and cannot be known

When a call times out, the tool does not know whether Mail went on to finish the operation. Ending the `osascript` child (or abandoning an in-process call) does not undo Apple Events Mail has already accepted, so saving or sending may already have happened. The error says so. This section lists what you can look at afterwards and what each check does not prove. Nothing here lets a tool report "sent" or "not sent": only a positive observation counts as evidence, and a missing row is never read as "nothing happened".

| Operation | What the tool reports | What you can look at | What that does not tell you |
|-----------|-----------------------|----------------------|-----------------------------|
| Sends: `compose_email`, `reply_email`, `forward_email` | `send state is UNKNOWN`, `NOT retrying` (the tool never re-sends on its own) | `search_emails` with `field="subject"` and the subject you used; read each row's `mailbox` and `date_received`. A matching row is evidence that a message with that subject exists in that mailbox | A missing row does not show that no message went out: the index is written asynchronously, some accounts keep no Sent copy, and `search_emails` can come back empty without cause ([#549](https://github.com/PsychQuant/che-apple-mail-mcp/issues/549), [#536](https://github.com/PsychQuant/che-apple-mail-mcp/issues/536)). A matching row may also be an earlier message with the same subject. Do not resend automatically; let the user decide |
| Saving a draft: `create_draft`, `reply_email` with `save_as_draft` | A timeout error saying that saving or sending may already have occurred | `search_emails` as above, or `list_drafts` (asks Mail, so it can time out again) | A missing row does not prove the draft was not saved. Saving again may leave two drafts; delete the extra one |
| Deleting the old draft inside `update_draft` | `deleted_old: false` and a `note` saying the deletion outcome is unknown | `list_drafts`, or `search_emails` with the draft's subject | A row for the old id that is still listed means the index still lists it; a missing row is the index's view, not a confirmation from Mail. Do not retry the update or the deletion until you have looked |
| Setting a value: `mark_read`, `flag_email`, `set_flag_color`, `set_background_color`, `mark_as_junk` | A timeout error | Repeating the same call sets the same value (each one sets an absolute value, not a toggle). `get_email_metadata` reports `read` and `flagged` | The timed-out call may still complete later; if you meant a different value, check the state afterwards |

`search_emails` reads the Envelope Index and needs Full Disk Access; without it, it asks Mail through AppleScript and can time out again. The other write tools (`move_email`, `copy_email`, `delete_email`, mailbox and rule management, and so on) are not classified here: check the state before retrying them.

---

## Account Disambiguation

Mail.app's AppleScript `account "<display_name>"` selector is **not unique** when two accounts share the same `display_name` — a common pattern when an iCloud catch-all alias forwards a Gmail address back to itself, or when Google Workspace + personal Gmail overlap. Any AppleScript-routed tool (`save_attachment` fallback, `get_email`, `mark_read`, etc.) will then non-deterministically pick the wrong account → `-1728 / -1719` errors.

**The fix**: pass `account_id` (Mail.app's globally-unique UUID) alongside `account_name`. When provided, `save_attachment` uses Mail.app's `account id "<UUID>"` selector instead, bypassing the ambiguity:

```jsonc
// Tool call: save_attachment with account_id
{
    "id": "273214",
    "mailbox": "[Gmail]/全部郵件",
    "account_name": "alice@example.com",
    "account_id": "C38E0583-47F8-4468-BE70-43155C15549D",  // ← disambiguates
    "attachment_name": "report.pdf",
    "save_path": "/Users/me/MailArchive/report.pdf"
}
```

**Discovering `account_id`**:

- **From `search_emails` results** — each object in the `results` array (a `SearchResult`) carries an `account_id` field alongside `account_name` (populated by decoding the account UUID from the SQLite `mailboxes.url` authority via `MailboxURL.decode` — Mail.app's storage convention encodes the account UUID in the mailbox URL authority; there is no direct `SELECT mailboxes.account_id`). Recommended: pass it through directly.
- **Manually** — read `~/Library/Mail/V10/MailData/Signatures/AccountsMap.plist`. The top-level keys are the UUIDs; the `AccountURL` value contains the matching email address percent-encoded in the authority.
- **In AppleScript** — `tell application "Mail" to get id of every account` returns the UUID list.

**Backward compatibility**: `account_id` is **optional**. When omitted (or empty), tools fall back to the legacy `account "<display_name>"` path — behavior identical to pre-#101 — **with one `save_attachment` exception** ([#173](https://github.com/PsychQuant/che-apple-mail-mcp/issues/173)): when `account_name` contains `@` (email-shaped, the form SQLite-path tools like `search_emails` emit), `save_attachment` first reverse-looks-it-up in AccountsMap and silently upgrades to the `account id "<UUID>"` selector (the upgrade is logged to stderr). Exactly one match → that UUID; several accounts behind one address (iCloud catch-all + Gmail) → an actionable error listing every candidate instead of a raw `-1728`; no match → the legacy display-name path, unchanged. Edge: a Mail account whose *description* legitimately contains `@` and happens to equal another account's email now resolves in the email namespace first — pass `account_id` explicitly to pin the selector. Other tools keep the strict pre-#101 fallback (the cross-tool sweep is [#176](https://github.com/PsychQuant/che-apple-mail-mcp/issues/176)).

**Scope**: `account_id` is accepted across the AppleScript-routed tools that reference mail by account. It began with `save_attachment` ([#101](https://github.com/PsychQuant/che-apple-mail-mcp/issues/101)); the [#104](https://github.com/PsychQuant/che-apple-mail-mcp/issues/104) sweep then added the 13 single-message / movement / relay / mailbox tools below:

- `save_attachment` ([#101](https://github.com/PsychQuant/che-apple-mail-mcp/issues/101)) — the precursor
- **PR-A** — 5 single-message mutation tools: `mark_read`, `flag_email`, `set_flag_color`, `set_background_color`, `mark_as_junk`
- **PR-B** — 3 movement/destruction tools: `move_email`, `copy_email`, `delete_email`
- **PR-C** — 3 message-relay tools: `reply_email`, `forward_email`, `redirect_email`
- **PR-D** — 2 mailbox CRUD tools: `create_mailbox`, `delete_mailbox`

The surface has since expanded beyond the #104 set:

- **[#176](https://github.com/PsychQuant/che-apple-mail-mcp/issues/176)** — generalized the email→UUID `resolveAccountIdForTool` chokepoint across all 14 AppleScript-routed write handlers (so an email-form `account_name` resolves to the UUID selector, not just an accepted `account_id`).
- **[#180](https://github.com/PsychQuant/che-apple-mail-mcp/issues/180)** — threaded `account_id` through the read-tool AppleScript fallbacks (`list_emails` / `search_emails` / `get_email` / headers / source / metadata / attachments / `get_unread_count`) via `resolveMailboxRef` / `resolveMsgRef` (the PR-E that was previously deferred is now done).
- **[#179](https://github.com/PsychQuant/che-apple-mail-mcp/issues/179)** — `get_special_mailboxes` accepts `account_id` / `account_name` for per-account special-mailbox real names.
- **[#191](https://github.com/PsychQuant/che-apple-mail-mcp/issues/191)** — the account-level action tools `check_for_new_mail` and `synchronize_account` gained the `account_id` escape hatch (`synchronize_account` accepts `account_id` alone).

`get_account_info` and `list_mailboxes` also accept `account_id` ([#202](https://github.com/PsychQuant/che-apple-mail-mcp/issues/202)). An explicit UUID takes precedence over the name.

`compose_email` / `create_draft` do **not** exhibit the display_name-collision defect — they `make new outgoing message` rather than referencing existing mail by account, so they never emit an `account "<display_name>"` selector. Multi-account sender selection is now available via the optional `from_address` parameter ([#131](https://github.com/PsychQuant/che-apple-mail-mcp/issues/131)) — pass any one of your configured Mail.app email addresses (`"alice@example.com"` or RFC 5322 form `"Alice <alice@example.com>"`) to set the `sender` of the outgoing message; omit to use Mail.app's default account. Use `list_accounts` to discover the addresses configured on the running Mac.

**Cross-account move/copy is not supported via `account_id`** ([#129](https://github.com/PsychQuant/che-apple-mail-mcp/issues/129) — from #127 verify). `move_email` and `copy_email` accept a single `account_id`, which is threaded through **both** the source `msgRef` and the destination `mailboxRef`. The architectural choice is correct (movement stays within one account, because Mail.app's AppleScript verb `move msg to <mailboxRef>` requires the destination mailbox to be expressed relative to a single account context). Mail.app's UI permits cross-account move via drag-and-drop, but the AppleScript-routed `move_email` / `copy_email` tools cannot replicate that — calling `move_email` with `account_id` of one account while expecting the destination `to_mailbox` to be resolved against a different account silently picks the wrong account's mailbox of that name (if both accounts happen to have one) or raises `-1719 "Invalid mailbox index"`. If you need a copy of the message's contents under a different account, you can manually rebuild it via `save_attachment` + `compose_email` — note this is **not** a true move/copy: original metadata (Message-ID, received-date, flags, labels) and message identity are not preserved.

---

### Attachment destination policy

`save_attachment.save_path` uses the same destination policy as Markdown export.
Set `CHE_MAIL_EXPORT_ALLOWED_ROOTS` to colon-separated absolute directories to
restrict both tools to those roots. A nonempty list **replaces** the default
home-directory allowance; the existing system and sensitive-home denylist always
applies. For example, configure `/Volumes/Archive/Mail` for a dedicated archive.
Without this setting, ordinary paths within the user's home are accepted; the
home denylist is not an exhaustive list of sensitive files. Configure narrow roots
when unrelated home files must be protected.

Where to set it depends on how the server was installed
([#574](https://github.com/PsychQuant/che-apple-mail-mcp/issues/574)). In every
case the value is read when the server starts, so restart the host after changing it.

| Install | Where | Example |
|---|---|---|
| Claude Code plugin | The `env` block of a Claude Code settings file (for example `~/.claude/settings.json`); Claude Code passes it to the MCP servers it starts. Exporting the variable in the shell that launches `claude` also works. | `"env": { "CHE_MAIL_EXPORT_ALLOWED_ROOTS": "/Volumes/Archive/Mail" }` |
| Claude Desktop `.mcpb` | The extension's settings in Claude Desktop: **Allowed save and export folders**. Leave it empty to keep the home default. | `/Volumes/Archive/Mail:/Users/you/Mail Exports` |
| Manual / binary | The `env` of the server entry in your MCP client's configuration, or the environment of the process that launches the binary. | `CHE_MAIL_EXPORT_ALLOWED_ROOTS=/Volumes/Archive/Mail` |

The value is one string of absolute paths separated by `:`, so a path that
contains `:` cannot be listed. An entry that is not an absolute path matches
nothing and is noted on stderr: it is not resolved against the server's working
directory, and a nonempty value with no absolute path in it denies every
destination rather than falling back to home. The one exception is a value that is exactly the
manifest's own `${user_config.export_allowed_roots}`, which counts as unset, so a
host that passes an unset `.mcpb` setting through literally keeps the home
default. Whether Claude Desktop passes an empty optional setting as an empty
string has not been checked on a real install (#574).

`~/Library` is denied except for the cloud-sync folders macOS keeps inside it:
paths inside an existing provider folder in `~/Library/CloudStorage` (Dropbox,
Google Drive, OneDrive, Box; `~/Dropbox` is a link into it), inside iCloud
Drive (`~/Library/Mobile Documents/com~apple~CloudDocs`), and inside the
existing `Documents` folder of an app's iCloud container (what Finder shows
inside iCloud Drive, such as an Obsidian vault) are permitted for both tools. The rest of each
app container stays denied (Mail keeps its synced signatures in
`com~apple~mail/Data`). Two kinds of link have their targets denied too, also
when the target does not exist yet: a denied name that is itself a link
(`~/.zshrc` kept in Dropbox), and a link directly inside a denied folder, also
when that folder is itself a link (`~/.claude/hooks` kept in a config repository).
Links further down, such as the per-file links some dotfile tools create inside
`~/.config/<app>/`, are not followed: a denylist cannot follow every link, so
configure narrow roots when that matters. The home denylist also covers the
shell startup files (`.zshrc`, `.zshenv`, `.zprofile`, `.zlogin`, `.zlogout`,
`.bashrc`, `.bash_profile`, `.bash_login`, `.bash_logout`, `.profile`) and agent
configuration (`.claude`, `.claude.json`, `.mcp.json`, `.codex`, `.cursor`), and
names are compared the way the case-insensitive APFS volume compares them, so a
case or Unicode variant of a denied name is denied too. Do not take a full
`save_path` from message content: the policy limits where a write lands, not
which file inside home a caller chooses.

The full filename path is checked before creating directories or invoking Mail.
Dot/dot-dot, empty, backslash and control-character components are rejected.
Existing symlinks work only when their canonical target satisfies the policy;
links introduced after validation cannot redirect publication. Allowed missing
parents are created, and existing regular files are atomically replaced. A new
file gets 0644 as allowed by the umask, as before; a replaced file keeps its read
and write bits; execute bits are never kept, because the bytes come from the
sender. The temporary file is created 0600 and keeps that mode until it is
renamed into place. An ACL the destination folder passes on to new files is
removed before any bytes are written, so a saved file has no ACL even in a folder
that shares through an inherited one, and a replaced file's ACL is not kept
([#576](https://github.com/PsychQuant/che-apple-mail-mcp/issues/576)). Path forms that were previously
normalized, such as `a//b`, `a/./b` or a trailing `/.`, are now refused.
AppleScript saves each attempt to a fresh private temporary file, then the server
streams it to the authorized destination. `destination_rejected` and
`destination_write_failed` are terminal errors; changing the attachment name or
requesting a download does not bypass them. Previously accepted destinations
outside home, including `/tmp`, require an explicit allowed-root configuration.
Without Full Disk Access the AppleScript tier is the only path, and the server
now writes the final file itself (Mail writes only to its private stage). Two
things have not been tested
([#579](https://github.com/PsychQuant/che-apple-mail-mcp/issues/579)): whether
such a server is refused or prompted when it writes into `~/Desktop`,
`~/Documents`, `~/Downloads` or a cloud-sync folder, and whether a large
attachment is complete when Mail's save returns. A failure of the private stage
itself is reported as `stage_failed`, not as a destination error.

## Per-message draft status

`search_emails` (`full` and `summary`), `list_emails`, `get_email_metadata`,
export manifest items, and `list_drafts` when it reads a configured drafts mailbox
(see [Roles and smart mailboxes](#roles-and-smart-mailboxes)) include `is_draft`:

- `true` when the message, or any copy of it (the same message in another
  mailbox, such as Gmail's All Mail), has Mail's draft type (`messages.type` 5) or
  Mail's draft flag.
- `false` only when the type is 0 and every piece of evidence is present and
  negative: neither the message nor any copy has type 5, the draft flag, a NULL
  type or flag, or a folder named as drafts (`Drafts`, `草稿` and the other common
  localizations) or of unknown name.
- `null` otherwise, including the AppleScript fallback, message types other
  than 0 and 5, and an index without the flag or copy columns.

A folder name is never evidence of a draft; it only keeps a message from being
reported as a known non-draft. The type alone is not enough: drafts synced from
a server or another device are stored with type 0, often in the account's Drafts
folder. Folder names are read on every query, so a Drafts folder created or
renamed while the server runs counts at once. A drafts folder whose name is not in
the list (another language) can still let such a draft be reported `false`. Unknown is **not** false. Summary has six
fields; `ids` and `count` keep their shapes. With `dedup: "logical"` the flag
describes the row kept for each group.

For correspondence exports, set `opts.skip_drafts: true`. Known drafts get status
`draft_skipped` (counted in `drafts_skipped`, apart from the Message-ID dedup's
`skipped`); a message whose status is unknown is a per-item `draft_status_unknown`
error that names the cause when the lookup failed. Neither fetches the body or
attachments, so these items can omit `message_id`. To decide an unknown item,
read its `X-Uniform-Type-Identifier` header with `get_email_headers`:
`com.apple.mail-draft` marks a draft written by Apple Mail, but a draft written
elsewhere may not carry it, so a missing header does not make the item a
non-draft. Otherwise leave it out. The default remains false for compatibility and can
still export drafts, with the observed flag in the manifest. `skip_drafts` given
outside `opts`, or an `opts` that is neither an object nor null, is rejected. The field is a
read-time observation, not a durable message identity. Consumer adoption
(including the archive-mail default exclusion tracked by plugins#127) remains
explicit.

## Local readers and verified server operations

Both address helpers parse a single mailbox in Swift. Signature, rule and SMTP queries read recognized local Mail files first. Missing files, conflicting stores or an unsupported layout allow a Mail fallback in `auto` and produce a named error in `never`. The local app version is available independently of Mail. Dynamic activity and fetch settings are null when unavailable.

### Roles and smart mailboxes

To read special mailboxes and drafts while Mail is closed, put the account UUID and exact path components in `~/.claude/.mail/mailbox-roles.json`. Replace the sample identifiers with the values returned by `list_accounts` and `list_mailboxes`.

```json
{
  "version": 1,
  "accounts": {
    "11111111-1111-4111-8111-111111111111": {
      "inbox": ["INBOX"], "drafts": ["Drafts"],
      "sent": ["Parent", "Sent"], "trash": ["Trash"], "junk": ["Junk"]
    }
  }
}
```

Each role must resolve to a unique indexed path in that account. Configured results carry `source: "configured"`. For `list_drafts` they are every undeleted message of the configured mailbox, not a list of verified drafts: each row also carries `is_draft` (`true`, `false`, or `null` when unknown, the same value `list_emails` gives). No row is left out for it, because a draft synced from a server or another device can show `null`, or `false` in a folder whose name the server does not know as a drafts folder. This file never authorizes a write. For smart mailboxes, use the ID from `list_smart_mailboxes` with `list_smart_mailbox_messages`. The default limit is 50, with a range of 1–500. The query excludes Junk and, depending on the definition, Sent and Trash. It returns no partial results for unsupported criteria (`SMART_MAILBOX_NOT_EVALUABLE`) or unverifiable exclusions (`SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`).

### Explicit IMAP changes

Check that the running server lists `transport` for the tool in `tools/list`. Older versions may ignore the field. Omitting it or passing `"mail"` keeps the original Mail operation. Configure direct transport below before selecting `"imap"`. Example arguments for `mark_read` follow.

```json
{
  "transport": "imap", "account_name": "owner@example.invalid",
  "account_id": "11111111-1111-4111-8111-111111111111",
  "mailbox": "INBOX", "id": "42", "read": true,
  "expected_message_id": "<one@example.invalid>"
}
```

- Use the configured account address for `account_name`. The server resolves the local row `id` and checks the account, exact mailbox, UID, UIDVALIDITY and Message-ID. Optionally pin the expected Message-ID with `expected_message_id`. If the identity is stale, synchronize and search again.
- For `flag_email` supply the boolean `flagged`. For either flag tool, a new server draft can be selected by passing the complete `appended` response with `uid`, `uid_validity`, `message_id` and `mailbox` as `draft_receipt`. Supply the matching `account_id`, `account_name` and `mailbox`. Omit both `id` and `expected_message_id`. The tool verifies the drafts mailbox and the stored Draft flag.
- For `move_email` and `copy_email`, use `from_mailbox` and `to_mailbox` within one account. Before it writes, the tool refuses a destination that already contains the same Message-ID. That check lowers the chance of a duplicate but does not rule one out: another client can change this message's place in the destination between the check and the write. The write may then already have happened; when the check after it does not agree, the outcome is `unknown`, so look at the mailboxes on the server. `delete_email` makes the same check, with the same limit, on the Trash mailbox. It only moves the message to a uniquely server-marked Trash mailbox. Copy requires UIDPLUS. Moves also require native MOVE. No mailbox-wide expunge is used.
- `confirmed` means the server state was read back. `unchanged` means the requested flag was already set as requested. `IMAP_REFUSED` means an identity or capability check stopped the write. An `unknown` outcome after dispatch requires independent reconciliation before any retry. Local data catches up when Mail syncs.

Seen and Flagged transitions were verified on a self-addressed iCloud draft. Transfers and trash have only been tested with stand-ins. See the [local write experiment](docs/path0-write-evidence.md).

### MIME drafts

Use `create_draft` with `transport: "imap"`, either a configured `account_id` or a unique `from_address`, an array `to`, `subject` and `body`. Optional fields include `cc`, `bcc`, `from_name`, `attachments` and `reply_to_message_id`. The reply headers never add recipients. Omit `signature` or use `{"mode":"none"}`.

The default is plain text. HTML and inline Markdown produce a plain alternative as well. Limits are 100 recipients, 50 attachments, 10 MiB per file and 15 MiB of raw attachments in total. Use absolute paths to downloaded regular files that pass the outgoing attachment policy. `~/Library` and the hidden files and folders of the home directory are refused, except `~/Library/CloudStorage`, the iCloud Drive folder itself (not the folders of single apps) and folders that `MAIL_MCP_ATTACHMENT_ROOTS` names there (that variable closes every folder it does not name, and never opens those of Mail, Messages, Safari, Contacts and Calendar). Symbolic and hard links are refused. Creating a draft uses IMAP only. After reviewing it, call `send_draft` separately with the returned `message_id`.

## Direct transport (send_draft, append_draft)

> **`send_draft` has no live SMTP verification.** Until the result is recorded on
> [#742](https://github.com/PsychQuant/che-apple-mail-mcp/issues/742), treat every outcome as unverified.

`send_draft` sends one draft that already exists in the server's drafts mailbox over SMTP, without Mail
([#729](https://github.com/PsychQuant/che-apple-mail-mcp/issues/729)). It writes no content: the message submitted
is the draft as the server stores it, with its `Bcc` fields removed, and recipients come from its To, Cc and Bcc.
A new submission of a draft carrying `X-Uniform-Type-Identifier: com.apple.mail-draft`, the mark Mail writes on the
drafts it saves, is refused ([#745](https://github.com/PsychQuant/che-apple-mail-mcp/issues/745)). Mail stores such drafts in a layout it
rebuilds when it sends them (in the drafts compared: an empty plain-text part, the body in HTML, draft-only headers),
and this tool sends a draft as stored. Only that mark is checked, not the MIME structure. Make the draft with
`append_draft`, or send it from Mail.
It works only for accounts listed in `~/.claude/.mail/direct-transport.json`; any other account is refused, and
no Mail path is used instead.

`append_draft` ([#744](https://github.com/PsychQuant/che-apple-mail-mcp/issues/744)) creates a new plain-text
draft in the same accounts' drafts mailbox over IMAP, also without Mail. A [live iCloud pilot](docs/path0-write-evidence.md)
exercised the underlying `AppendDraftFlow` on three self-addressed drafts. The full MCP call still needs live verification.
It takes `to`, `cc`, `bcc` (bare addresses such as `name@example.com`, at least one in all), `subject`, `body`
and an optional `from_name`, and builds the whole message itself: one `text/plain` part in UTF-8 with a new
Message-ID. That is not the layout Mail gives its own drafts, so `send_draft` can submit it as stored
([#745](https://github.com/PsychQuant/che-apple-mail-mcp/issues/745) describes what goes wrong with a draft
Mail saved). The result is `appended`, `not_appended` (the server refused, or the connection, login or
drafts-mailbox lookup failed before the APPEND was sent) or `unknown`; after `unknown` the tool does not retry.
Calls are not de-duplicated: if two calls both store their drafts, there are two drafts. It returns `message_id`, which `send_draft` accepts as a third
way to choose the draft, so writing a draft and sending it can both happen with Mail closed.

### Setup

1. Write `~/.claude/.mail/direct-transport.json`. Every key below is required; unknown keys are refused.

   ```json
   {"accounts": [{
     "account_id": "<the Mail account UUID from list_accounts>",
     "address": "you@icloud.com",
     "smtp": {"host": "smtp.mail.me.com", "port": 587},
     "imap": {"host": "imap.mail.me.com", "port": 993},
     "sent_copy": "append",
     "allowed_from": []
   }]}
   ```

   `sent_copy` is `append` when the tool should store the sent copy in the server's sent mailbox, or `provider`
   when the provider stores it itself. `allowed_from` lists other addresses this account may send as.

   Two optional keys, `drafts_mailbox` and `sent_mailbox`, give the exact names of those mailboxes for a server
   that does not mark them ([#748](https://github.com/PsychQuant/che-apple-mail-mcp/issues/748)). The tools use
   the mailbox the server marks `\Drafts` or `\Sent` in its mailbox list; when it marks none and advertises
   `SPECIAL-USE`, they ask it once more; only when it still marks none do they use the name written here, and
   only if the server lists a mailbox with exactly that name (letter case included). A mailbox is never chosen by
   guessing from its name. Each result's notes say which way each mailbox was found.
2. Store the password (for iCloud, an app-specific password) in the server's own keychain item, by running the
   binary in a terminal. The password is read from standard input, without echo, and never printed:

   ```bash
   ~/bin/CheAppleMailMCP --direct-transport-set-credential you@icloud.com
   ```

   The item's service is `che-apple-mail-mcp.direct-transport`. No MCP tool can create, change or read it, and the
   server never reads Mail's passwords. Login uses the full `address` as the user name.

Both connections use TLS before the password is sent: implicit TLS on ports 465 and 993, required STARTTLS on any
other port, with the certificate verified and TLS 1.2 or later.

### Outcomes

| `outcome` | Meaning | What to do |
|---|---|---|
| `submitted` | The server accepted the message. `sent_copy` and `draft_removal` then report `done`, `pending` or `skipped` | A `pending` stage is finished by calling `send_draft` again with the same draft; it is not submitted again |
| `not_sent` | Refused before the server accepted it | Fix the cause in the reply and call again |
| `unknown` | Whether the server took the message could not be established (for example the connection ended after it was handed over); the tool is not retrying | Look in the recipients' mail or the sent mailbox. Only if it was not sent, run `--direct-transport-forget '<message-id>'` (quoted: zsh reads the angle brackets as redirections) and call again |

Each submission is recorded by Message-ID in `~/.claude/.mail/direct-transport-sent.json`, so the same draft is never
submitted twice: an entry whose state is unknown is cleared only by the command-line mode, which refuses while a
`send_draft` call is running, and a submitted entry cannot be cleared at all. One `send_draft` call runs at a time. A
pending stage is completed only from the account that submitted the draft and only while the draft on the server is
byte for byte the one submitted. The SMTP server is contacted only to submit. Mail's local index is not changed; it catches up when Mail next syncs.

## Development tests

Run `make test` on macOS with Xcode Command Line Tools, Python 3 and `jq` on
PATH. It runs the Swift suite, then the plugin suites; any failure makes the
command fail. `make test-plugin` runs only the plugin suites for faster iteration.

The plugin runner discovers `plugin/tests/test-*.sh` and `test-*.py`, checks
that the required hook suite exists, and fails clearly if a dependency is
missing. Each matching file must be a standalone Bash or Python suite; keep
shared helpers under a different name or in a subdirectory. Plugin tests use
isolated fixtures and mock processes/downloads.
This Makefile wiring does not itself add a GitHub Actions workflow.

### Export identity cache

Both export names use an existing identity snapshot only while it is younger than 300 seconds. A cold or expired cache uses the local primary addresses immediately, even during another caller's refresh. With local evidence alone the manifest reports `identity_complete: false` and each written item reports `direction_inferred: true`.

To include configured aliases and Exchange addresses in `auto`, set `opts.refresh_identity: true` on a batch. This requires running Mail and an existing Automation grant. Concurrent refreshes share one request with a five-second wait budget. A late result can populate the in-memory cache. Explicit refresh bypasses the cache and failure backoff. No address list is written to disk. `never` refuses the option before creating output files.

The manifest reports `identity_source` (`mail_account_cache` or
`sqlite_primary_fallback`), `identity_complete`, and `identity_cache_age_seconds`
when a cached snapshot is available. The address list itself is not returned in
this manifest. These are configured addresses observed at refresh time, not a
claim about unconfigured SMTP From permissions or permanent address ownership.


### Verified special-mailbox paths

Per-account `get_special_mailboxes` keeps its leaf names and optional `_path`
fields. Index paths are candidates only: a path is returned after the exact
account-scoped Mail object matches the account's native special-mailbox child.
Two ordinary sibling names, root position and old tuple path slots cannot supply
that proof. Missing index/proof, ambiguity or a literal slash within a component
leaves the path absent; consumers must keep the leaf fallback.

The read-only native regression gate is
`SpecialMailboxNativeProofLiveTests.testRecordedNativeCandidatesMatchExpectedRoles`.
It requires `MAIL_APP_INTEGRATION_TESTS=1` and a private
`MAIL_SPECIAL_MAILBOX_FIXTURE` JSON file with account, role, leaf, components,
expectedMatch and expectedAvailable per record. Include a known positive; no
folders or messages are created. Do not commit private account/path fixtures.


## Technical Details

- **Framework**: [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) 1.x, through [che-mcp-kit-swift](https://github.com/PsychQuant/che-mcp-kit-swift)
- **Read path**: SQLite (Envelope Index) + `.emlx` file parser, with AppleScript fallback for EWS / unparseable `.emlx`
- **Write/state path**: AppleScript via `NSAppleScript`
- **Transport**: stdio
- **Platform**: macOS 26.0+ (Tahoe and later); macOS 13–15 stay on v4.x

---

## Signing & Notarization

The distributed binary is **Developer ID-signed and notarized**, and that is not cosmetic. The fast read path needs **Full Disk Access (FDA)**, and macOS TCC keys an FDA grant to the binary's *designated requirement*. For an ad-hoc binary that requirement is the **cdhash**, so every version bump invalidated the grant and you had to re-add the binary to the Full Disk Access list after each release. A stable Developer ID signature keys the grant to the **signing identity** instead, so it survives version bumps (#211) — that signature, not notarization, is what delivers the persistence.

Notarization matters for **quarantined-launch** paths: a browser download or the `.mcpb` (Claude Desktop) install, where Gatekeeper assesses the binary on first launch. The plugin wrapper's `curl` + `exec` path sets no quarantine attribute, so Gatekeeper never fires there. We notarize anyway so the published release asset is safe to run by any means.

> **The first grant is still manual.** FDA (`kTCCServiceSystemPolicyAllFiles`) has no programmatic request API — an app can only deep-link you to the settings pane. Signing makes that first grant *permanent*, not automatic.

### One-time setup (maintainers)

```bash
# 1. Developer ID Application cert in your login keychain (needs an Apple Developer account)
security find-identity -p codesigning -v        # find your identity

# 2. notarytool keychain profile (prompts for an app-specific password — never pass it on the CLI)
xcrun notarytool store-credentials <profile-name> \
  --apple-id <your-apple-id> --team-id <your-team-id>

# 3. Export both for the signed targets
export DEVELOPER_ID='Developer ID Application: Your Name (TEAMID)'
export NOTARY_PROFILE='<profile-name>'
```

### Dev install on your own machine (fast — no notarization)

```bash
make install-signed     # build + Developer ID sign + copy to ~/bin
```

Use this to get a **stable FDA grant on your own Mac without waiting for Apple notarization**: your own cert launches fine locally, and the grant survives future rebuilds. Grant Full Disk Access once to `~/bin/CheAppleMailMCP` and you are done.

### Distribution release (signed + notarized + published)

```bash
make release-signed VERSION=vX.Y.Z      # wraps scripts/release.sh with REQUIRE_CODESIGN=1
```

This builds a **universal** (arm64 + x86_64) binary, signs it, notarizes it (1–15 min Apple round-trip), and uploads it to the GitHub release. Forks without certs can still cut an unsigned dev release with `SKIP_CODESIGN=1 ./scripts/release.sh vX.Y.Z`.

---

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

---

## License

MIT License - see [LICENSE](LICENSE) for details.

---

## Author

Created by **Che Cheng** ([@kiki830621](https://github.com/kiki830621))

If you find this useful, please consider giving it a star!
