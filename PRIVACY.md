# Data access and privacy for che-apple-mail-mcp

This MCP server runs on your Mac. Your MCP client sends tool requests and receives results over standard input and output. Results may include message bodies, headers, addresses, filenames, attachments and account details. Check how your client handles those results, including any history or model service it uses.

## Local mail and files

- The server reads Mail’s local SQLite index, message files, cached attachments and supported settings. It can also read smart mailbox definitions, rules, signatures and account information. These files reflect the most recent local sync.
- The log tool reads Mail events from the macOS unified log. Detailed output can contain private message fragments, addresses and account or mailbox names. Review it before sharing.
- Saving attachments and exporting messages creates files in the selected destination. A folder shared or synced by another application may make those files available elsewhere.
- The optional experimental local draft writer can change Mail’s local store. It requires Mail access and is unavailable under `never`.

## Mail and network access

The bundle’s **Mail application access** setting maps to `CHE_MAIL_APP_ACCESS`. The server does not ask Mail to check for new messages at startup.

- `auto` prefers local reads. Where supported it may ask Mail for missing data. Mail operations can create or change messages, folders and rules, download data, sync with providers and send mail. Some compose operations use windows, the system clipboard or a `mailto:` handoff. Other clipboard software or synced devices may see clipboard data.
- `never` blocks the server from controlling Mail through AppleScript, driving its windows or opening mail links. Mail may still sync on its own. **Explicit IMAP and SMTP operations remain available** for configured accounts.
- `append_draft` and `create_draft` with `transport: "imap"` upload drafts to the selected account’s mail server. A draft may include recipients, body text and, where supported, file attachments. Creating it does not send it to the recipients.
- `mark_read`, `flag_email`, `copy_email`, `move_email` and `delete_email` with `transport: "imap"` exchange mailbox and message identifiers, headers and state with that server. They can change flags, copy or move a message, or move it to Trash.
- `send_draft` retrieves a server draft using IMAP and can submit its contents and recipient addresses through SMTP, save a sent copy and remove the draft. The direct connections use TLS. A failed local read does not automatically start a direct connection.

## Local settings and records

The server uses `~/.claude/.mail/` for local configuration and action records. Depending on the tools used, these include mailbox roles, classification policy and audit records, server settings in `direct-transport.json`, and submission history in `direct-transport-sent.json`. That history can contain Message-IDs, account and server identifiers, timestamps, mailbox names, a draft digest, submission status and server replies. It helps prevent duplicate submissions. Removing it can defeat that protection.

Direct transport uses separate credentials stored in macOS Keychain through the command-line setup. No MCP tool returns the password. Removing the executable does not erase exported files, configuration, action records, Keychain items or provider copies.

## Controls

Use System Settings → Privacy & Security to manage Full Disk Access for local mail, Automation for Mail control and Accessibility for interface automation. Limit save and export destinations in the bundle settings. Remove the relevant direct transport account configuration to disable direct access for that account. To prevent Mail control, set **Mail application access** to `never` and restart the server.

[Project and contact](https://github.com/PsychQuant/che-apple-mail-mcp) · Updated 2026-12-14
