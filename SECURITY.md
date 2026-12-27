# Security Policy

## Reporting Security Issues

If you discover a security issue in `che-apple-mail-mcp`, please:

- **Do NOT** open a public GitHub issue with exploit details
- Email the maintainer privately, OR
- Open a GitHub Security Advisory at <https://github.com/PsychQuant/che-apple-mail-mcp/security/advisories/new>

We aim to respond within 7 days.

## Supported Versions

Only the latest minor release receives security fixes. Older versions will not
be patched — pin to the latest tag in your `che-apple-mail-mcp-wrapper.sh`.

## Threat Model

`che-apple-mail-mcp` runs as a local macOS process (single-user, AppleScript-
backed). The trust boundary is the **MCP transport** — anything that reaches the
tool handler should be treated as untrusted (LLM-generated, possibly prompt-
injected from inbound email content). The Mail.app side runs with the user's
local privileges.

We defend against:
- AppleScript injection via crafted tool parameters (#50: `id` Int validation
  at handler boundary)
- Path traversal / sensitive file exfil via attachments (#38: deny-list +
  optional allow-list for attachment paths)
- Email header injection via crafted addresses (#41: RFC 5322 addr-spec +
  control-char rejection at recipient validation)
- Type-coercion silent failures (#35: typed helpers `requireBool` /
  `optionalStringArray` reject non-matching types instead of silent default)

We do NOT defend against:
- Local user with shell access (out of trust boundary; Mail.app is already
  fully accessible)
- Mail.app itself being compromised (out of scope; we wrap its scripting)
- Side-channel timing or memory attacks (out of scope for an interactive tool)

## Attachment Path Policy (since #38)

`compose_email`, `create_draft` and `update_draft` accept an `attachments` parameter — a list
of POSIX file paths to attach to the outgoing message. Without input
validation, a malicious / hallucinated MCP caller could pass
`attachments=["~/.ssh/id_ed25519"]` and have it silently attached to a draft
(combined with `save_as_draft=true`, the user never sees the popup).

`reply_email` also has an `attachments` parameter, but since #534 any non-empty
list is refused before a file is read, so no reply attaches a file and the
checks below do not run on that path. When #608 restores reply attachments, it
must run the reply's paths through the same checks (`validateAttachmentPaths`).

The server defends against this with the layers below, applied in order.

### 0. No `.` or `..` components

A path with a `.` or `..` component is rejected first, as
`contains a '.' or '..' path component`
([#543](https://github.com/PsychQuant/che-apple-mail-mcp/issues/543)). Mail
does not receive the path this validator resolves: the GUI step pastes the
caller's text into the open panel's Go-to-folder field, and how that field reads
`..` after a symbolic link has not been observed. Without such a component, the
textual and the physical reading of the path name the same file, so the
verdict below is about the file Mail opens either way.

### 1. Existence

Each path, as the caller gave it, must point to an existing file (the kernel's
lookup: a trailing slash after a file is not found). `MailError.invalidParameter` thrown
on miss with a list of all missing paths (so the LLM can self-correct on retry
without one-at-a-time iteration).

### 2. Symlink resolution

Every path is made absolute (a relative path counts from the server's working
directory) and resolved with `URL(fileURLWithPath:).resolvingSymlinksInPath()`
**before** the deny-list check. This defeats the
`~/Documents/decoy_pdf → ~/.ssh/id_ed25519` symlink-bypass. Layers 3–5 judge
this one resolved path. (Before #543 the path was `.standardized` first, which
removed `..` from the text before links were followed; layer 0 now keeps `..`
out of the question entirely.)

### 3. Hardcoded deny-list (default-on)

After resolution, paths under any of the following directories are rejected:

- `~/.ssh/`
- `~/Library/Keychains/`
- `~/Library/Application Support/com.apple.TCC/`
- `~/Library/Cookies/`
- `~/Library/Application Support/Google/Chrome/`
- `~/Library/Application Support/Safari/`
- `/etc/`, `/var/`, and `/private/` (which matches less than it seems to; see below)

Two tests apply to the resolved path (#671). The first compares it with each
root as text. The second compares by file identity: the device and inode of
every prefix of the resolved path are compared with those of each deny-listed
directory that exists, so a spelling the text comparison does not match (a
root-level prefix that resolution keeps, or a name that differs from the
directory's only in letter case) is still refused. A prefix, or a deny-listed
directory, that cannot be examined rejects the path; a deny-listed directory
that does not exist is skipped. A deny-listed directory that exists but cannot
be examined (for example, a permission error on one of its parents) therefore
makes every attachment fail, with a message that names the directory and the
system's reason; this is deliberate (an error never means allowed).

The `/private/` entry does not match the ordinary paths in that directory
([#710](https://github.com/PsychQuant/che-apple-mail-mcp/issues/710)). On macOS
`/etc`, `/var` and `/tmp` are links into `/private`, and resolution (layer 2)
strips the leading `/private` from a path there, so the path is judged by its
shorter name: `/private/etc/hosts` is refused as a file under `/etc/`, a file in
`/private/var/` as one under `/var/`, and `/private/tmp/report.pdf` is accepted,
as `/tmp/report.pdf` is. The entry does refuse a path that still leads through
the directory after resolution, such as `/.nofollow/private/tmp/report.pdf`.

`create_draft` with `transport: "imap"`, and its opt-in direct write to Mail's
local store, are stricter. They also compare the path as the caller wrote it, so they refuse every path under `/private/`, and they
follow no links, so they refuse a path in `/tmp/` too. A plain-text draft that the
direct write refuses this way goes on through Mail's editor, under the rules
above; a Markdown, HTML or reply draft fails instead.

This list is conservative — it catches the obvious sensitive directories
without breaking common attachment workflows from `~/Documents/`,
`~/Downloads/`, `~/Desktop/`.

### 4. Optional allow-list (opt-in via env var)

`create_draft` with `transport: "imap"`, and with the opt-in direct write
(`CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1`), refuses more (#479): everything in
`~/Library` and every hidden file and folder of the home directory, except
`~/Library/CloudStorage` and the iCloud Drive folder. Each path is judged by
where it leads, as the kernel names that place, and a refusal ends the call. The
variable below can open a folder there by naming it, but not the folders of Mail,
Messages, Safari, Contacts and Calendar. The other tools, and `create_draft`
without the direct write, keep the list above (#857).

If `MAIL_MCP_ATTACHMENT_ROOTS` is set in the server's environment (colon-
separated list of paths; leading `~` expanded), attachments must additionally
resolve under one of these roots. Example for a security-conscious deployment:

```bash
MAIL_MCP_ATTACHMENT_ROOTS=~/Documents/letters:~/Downloads/safe-attach
```

When unset (default), only the deny-list applies, and for the two ways of
`create_draft` named above the closed part of the home directory.

### 5. Regular files only

The resolved path must be a regular file ([#543](https://github.com/PsychQuant/che-apple-mail-mcp/issues/543)),
for `compose_email`, `create_draft` and `update_draft` (which checks before it
scans for the draft to replace).
Directories (including package directories such as `.rtfd` or `.app`), FIFOs,
sockets, character and block devices, and a path that is still a symbolic link
after resolution are rejected as `not a regular file (<kind>)`. The type is read
without opening the path, so a FIFO with no writer cannot block validation. A
reader that later opens the file must still check the opened descriptor: the
check at validation time does not cover a path swapped afterwards.

### Known limitations

- **TOCTOU**: validation runs in this server, but Mail opens the attachment in
  its own process after the compose window is up, seconds later: each
  attachment adds about 3 s of GUI steps, and the whole flow runs under a 90 s
  deadline, so the window is bounded near 90 s (see #672 for the count cap).
  Anything able to replace the path in that window defeats every layer, the
  regular-file check included. Not mitigated; an in-process reader (#479) must
  re-check the opened descriptor.
- **The deny-list matches by location, not by file.** A path is refused when
  the resolved string, or the identity of one of its directories, is a
  deny-listed directory (#671). Hard links to a deny-listed file are not
  recognised as the deny-listed file. `/dev/fd/N` names whatever the server's own
  descriptor N is (#669). The `MAIL_MCP_ATTACHMENT_ROOTS` allow-list fails
  closed for these.
- **macOS sandboxing interaction**: if the MCP server runs with restricted
  entitlements, some deny-list paths may already be unreadable. Defense in
  depth — our check fires before FileManager attempts the read.
- **The deny-list is hardcoded**. Future enhancement: env var
  `MAIL_MCP_ATTACHMENT_DENY_EXTRA` for runtime extension. Not currently
  implemented.
- **`save_attachment` write-side**: writes attachments to user-supplied paths.
  Not yet protected by an analogous deny-list. Tracked separately.

## Known Limitations

### RFC 3676 nested quote forgery in `reply_email` (#48)

`reply_email` (plain mode, default since v2.5.0) prepends RFC 3676 `> ` line-prefixes to the original message body when composing a reply. If an attacker sends a message whose plain body already contains `> `-prefixed lines (forged quoted conversation), `reply_email` will faithfully emit `>> `-prefixed nested quotes. Most mail clients (Outlook, Gmail, Apple Mail) render this as a multi-level quote chain visually identical to a genuine prior conversation.

This is consistent with [RFC 3676 §4.5](https://datatracker.ietf.org/doc/html/rfc3676#section-4.5) and is the same behavior every mainstream mail client exhibits. We provide no detection or filtering of forged quote content because no signal distinguishes it from legitimate quotes.

**Mitigation for end users**: Treat suspicious quoted blocks in received mail with the same skepticism as the rest of the body content. Verify quoted "prior conversations" out-of-band before acting on them.

Discovered during 6-AI verify of [#43](https://github.com/PsychQuant/che-apple-mail-mcp/issues/43). Tracked in [#48](https://github.com/PsychQuant/che-apple-mail-mcp/issues/48).

### `id` parameter is validated as Int (since v2.6.0 / #50)

All 17 message-id-taking MCP tools now hard-fail at the handler boundary if
the `id` parameter is missing, empty, non-string, or non-numeric. Prior to
v2.6.0, a crafted `id` like `"123 whose subject is \"x\" or true ..."` could
cause Mail.app to return the wrong message via AppleScript predicate
short-circuit.

This is now handled at the Server.swift handler layer via `requireMessageId`,
with a `MailController.msgRef` debug-only assertion as defense in depth.

The `id` JSON Schema remains `string` (callers don't need to change encoding);
runtime validation is strictly stronger than the schema.

## Audit Trail

| Date | Issue | Fix |
|------|-------|-----|
| 2026-05-03 | [#48](https://github.com/PsychQuant/che-apple-mail-mcp/issues/48) | SECURITY.md created — RFC 3676 nested quote forgery limitation documented |
| 2026-05-03 | [#38](https://github.com/PsychQuant/che-apple-mail-mcp/issues/38) | Attachment path validation: deny-list + symlink resolution + opt-in allow-list |
| 2026-05-03 | [#50](https://github.com/PsychQuant/che-apple-mail-mcp/issues/50) | `id` injection at msgRef AppleScript interpolation — Int validation at handler boundary |
| 2026-11-11 | [#543](https://github.com/PsychQuant/che-apple-mail-mcp/issues/543) | Attachment path validation: reject anything that is not a regular file after symlink resolution; resolve `..` after a symlink from the link's target (no `.standardized`); `update_draft` validates before scanning drafts |
