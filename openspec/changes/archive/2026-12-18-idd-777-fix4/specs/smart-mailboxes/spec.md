## MODIFIED Requirements

### Requirement: Use configured mailbox roles and the Mail access policy for the exclusions

For each account whose mailboxes the Envelope Index holds, `list_smart_mailbox_messages` SHALL take a needed role (junk always; trash and sent as the definition asks) from `mailbox-roles.json` when that file gives the account a path for the role. A configured path SHALL match exactly one Envelope Index mailbox of the account on the same reading of the index the other roles are established on, its components compared as written, code unit by code unit, so that another Unicode spelling of a name is another path; a mailbox of the On My Mac store that carries the account's id does not count. Zero or several matches, and a `mailbox-roles.json` that cannot be used, SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`.

Mail SHALL be asked only for the roles the configuration leaves open, in the way the listing requirement describes. When every needed role of every such account is configured, Mail SHALL NOT be asked anything, its account list included. When Mail's account list is read, because some account has an open role, it SHALL be applied to every such account, also one whose roles are all configured: the mailboxes of an account that list does not hold SHALL be excluded. One Envelope Index mailbox SHALL NOT be established for two roles, whichever source gave each; when that happens the call SHALL fail with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`. Under `CHE_MAIL_APP_ACCESS=never` Mail SHALL NOT be asked at all: a role the configuration leaves open SHALL fail the call with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED`, naming the accounts and roles to configure. A role that is not established SHALL never be left out of the query.

The result SHALL carry `exclusion_source`: `local` when the index holds On My Mac mailboxes only, `configured` when every role came from `mailbox-roles.json`, `mail` when every role came from Mail, and `mixed` otherwise. Mailboxes excluded because Mail's account list does not hold their account count as coming from Mail.

`create_smart_mailbox` and `update_smart_mailbox` have no path other than Mail's own editor. Under `CHE_MAIL_APP_ACCESS=never` they SHALL fail with `MAIL_APP_DISABLED` before anything is read or opened.

#### Scenario: Roles configured for every account

- **WHEN** `mailbox-roles.json` gives junk, trash and sent for the only indexed account and the access policy is `never`
- **THEN** the messages are listed with `exclusion_source: "configured"` and no script is sent to Mail

#### Scenario: A role left open under never

- **WHEN** `mailbox-roles.json` gives only the junk mailbox of an account, the definition excludes trash and sent, and the access policy is `never`
- **THEN** the call fails with `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` and no script is sent to Mail

##### Example: configured roles and access policy

| mailbox-roles.json | access policy | Mail | Result |
| ------------------ | ------------- | ---- | ------ |
| junk, trash and sent for the one indexed account | `never` or `auto` | not asked | listed, `exclusion_source: "configured"` |
| roles for one of two indexed accounts | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk only | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| none | `auto` | confirms junk, trash and sent | listed, `exclusion_source: "mail"` |
| junk only | `auto` | confirms trash and sent | listed, `exclusion_source: "mixed"` |
| none | `auto` | confirms nothing, or a mailbox row goes away while it confirms | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk as `Café` in one Unicode spelling; the index holds only the other spelling | `never` | not asked | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` |
| junk given as the mailbox Mail then confirms as trash | `auto` | confirms trash and sent | `SMART_MAILBOX_EXCLUSIONS_UNRESOLVED` naming two roles |
| an unsupported Body criterion | `never` or `auto` | not asked | `SMART_MAILBOX_NOT_EVALUABLE` |

##### Example: writing tools under never

| tool | access policy | Result |
| ---- | ------------- | ------ |
| `create_smart_mailbox` | `never` | `MAIL_APP_DISABLED`; nothing read or opened, no script sent |
| `update_smart_mailbox` | `never` | `MAIL_APP_DISABLED`; nothing read or opened, no script sent |

##### Example: configured roles and Mail's account list

| mailbox-roles.json | Mail's account list | Result |
| ------------------ | ------------------- | ------ |
| every role of account A; none for account B | holds B only | A's mailboxes are left out, B's roles come from Mail; `exclusion_source: "mixed"` |
| none | holds neither indexed account | their mailboxes are left out; On My Mac messages are listed; `exclusion_source: "mail"` |
