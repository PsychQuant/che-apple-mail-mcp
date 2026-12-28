<!-- Generated from docs/live-checks.csv by swift run LiveChecksTool page. Do not edit by hand. -->

# Live checks

The live (runtime) checks of this server: runs of its tools against the real thing, a real Mail, a real mail
server or a real account, or the built server on its own for a tool that needs none of them.
Each row of `docs/live-checks.csv` is one run, or a `not run` row for a subject (a tool and a variant)
that has no run in this record yet. The format is the shared `live-checks` format; the latest row of a subject
is the one with the latest `when`.

## Latest result of each subject

| Result | Subjects |
| --- | --- |
| passed | 3 |
| failed | 0 |
| unknown | 0 |
| not run | 69 |

<table>
<tr><th>Tool</th><th>Variant</th><th>Result</th><th>When</th><th>Account type</th><th>Paths</th><th>Issue</th><th>Evidence</th></tr>
<tr><td>append_draft</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>apply_email_classification</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>batch_export_emails_markdown</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>check_accessibility</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>check_automation</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>check_compose_length</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>check_fda</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>check_for_new_mail</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>classify_emails</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>compose_email</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>configure_email_classification</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>copy_email</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#790</td><td></td></tr>
<tr><td>copy_email</td><td>mail</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>create_draft</td><td>direct-write</td><td>passed</td><td>2026-12-25T12:48:01+08:00</td><td>Gmail</td><td>path1; path0; path1</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/887#issuecomment-8057929432</td></tr>
<tr><td>create_draft</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#790</td><td></td></tr>
<tr><td>create_draft</td><td>mail</td><td>passed</td><td>2026-12-25T14:03:52+08:00</td><td>Gmail</td><td>path1; path3; path2b</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/887#issuecomment-8057929432</td></tr>
<tr><td>create_mailbox</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>create_rule</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>create_smart_mailbox</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>delete_email</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#790</td><td></td></tr>
<tr><td>delete_email</td><td>mail</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>delete_mailbox</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>delete_rule</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>enable_rule</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>export_emails_markdown</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>extract_address</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>extract_name_from_address</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>flag_email</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>flag_email</td><td>mail</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>forward_email</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_account_info</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_email</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_email_classification_policy</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_email_headers</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_email_metadata</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_email_source</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_emails_batch</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_mail_app_info</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_mail_log_events</td><td>default</td><td>passed</td><td>2026-12-27T10:14:22+08:00</td><td>none</td><td>no-path</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/834#issuecomment-8109815893</td></tr>
<tr><td>get_rule_details</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_signature</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_special_mailboxes</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>get_unread_count</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>import_mailbox</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_accounts</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_attachments</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_attachments_batch</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_drafts</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_emails</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_mailboxes</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_rules</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_signatures</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_smart_mailbox_messages</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_smart_mailboxes</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_smtp_servers</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>list_vip_senders</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>mark_as_junk</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>mark_read</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>mark_read</td><td>mail</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>move_email</td><td>imap</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#790</td><td></td></tr>
<tr><td>move_email</td><td>mail</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>open_mailto</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>redirect_email</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>reply_email</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>save_attachment</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>search_emails</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>send_draft</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>set_background_color</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>set_flag_color</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>synchronize_account</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>update_draft</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
<tr><td>update_smart_mailbox</td><td>default</td><td>not run</td><td>2026-12-19T03:09:35+08:00</td><td></td><td></td><td>#834</td><td></td></tr>
</table>

## Runs

<table>
<tr><th>Tool</th><th>Variant</th><th>Account type</th><th>When</th><th>Duration (s)</th><th>Result</th><th>Environment</th><th>Input scale</th><th>Difficulty</th><th>Paths</th><th>Steps</th><th>Issue</th><th>Evidence</th></tr>
<tr><td>create_draft</td><td>direct-write</td><td>Gmail</td><td>2026-12-25T12:48:01+08:00</td><td>18.2</td><td>passed</td><td>macOS 27.4; Mail 16.0; che-apple-mail-mcp 6.2.0 (e3292bd)</td><td>1 recipient</td><td>several</td><td>path1; path0; path1</td><td>4</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/887#issuecomment-8057929432</td></tr>
<tr><td>create_draft</td><td>mail</td><td>Gmail</td><td>2026-12-25T14:03:52+08:00</td><td>28.2</td><td>passed</td><td>macOS 27.4; Mail 16.0; che-apple-mail-mcp 6.2.0 (dd00ab9)</td><td>1 recipient</td><td>several</td><td>path1; path3; path2b</td><td>5</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/887#issuecomment-8057929432</td></tr>
<tr><td>get_mail_log_events</td><td>default</td><td>none</td><td>2026-12-27T10:14:22+08:00</td><td>663.2</td><td>passed</td><td>macOS 27.4; Mail 16.0; che-apple-mail-mcp 6.3.0 (4beb1c3)</td><td>519 events; 10 receipts</td><td>several</td><td>no-path</td><td>9</td><td></td><td>https://github.com/PsychQuant/che-apple-mail-mcp/issues/834#issuecomment-8109815893</td></tr>
</table>
