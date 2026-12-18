## MODIFIED Requirements

### Requirement: Enforce the complete operation before touching Mail

The server SHALL classify every registered tool name exactly once as independent of application control, locally available with conditional Mail use, direct transport, a choice of Mail or explicit IMAP transport, or dependent on application control. A registered tool with no classification SHALL NOT execute in `never`. Unknown tool names SHALL still be reported as unknown. Explicit non-prompting permission probes, log inspection, compose-length calculation and local classification policy management SHALL remain available.

In `never` the server SHALL refuse operations that require AppleScript, an Apple Event to perform a Mail action, GUI automation, or opening a mail URL with `MAIL_APP_DISABLED` and the tool name before performing any side effect of the operation. The refusal SHALL precede draft insertion, classification planning or dispatch, clipboard capture, URL opening, script execution and network fallback. This restriction SHALL hold when Mail is already running. In `auto` the current safeguards on Mail-dependent writes SHALL remain effective.

The MCPB manifest SHALL expose a string setting named `mail_app_access`, default it to `auto`, and pass the selected value to `CHE_MAIL_APP_ACCESS` independently of export destination settings. The package SHALL describe local reads, application control, explicit network actions and their storage effects.

#### Scenario: A tool requires Mail

- **WHEN** a Mail-dependent operation such as `mark_read` or `create_draft` with no direct transport selected, `apply_email_classification` or `open_mailto` is requested in `never`
- **THEN** the caller receives a policy refusal without a script, clipboard change, window, draft, plan, audit entry or remote write

##### Example: Direct draft still needs Mail

- **GIVEN** `CHE_MAIL_EXPERIMENTAL_DIRECT_DRAFT=1` and `CHE_MAIL_APP_ACCESS=never`
- **WHEN** `create_draft` has eligible plain text and a known sender without an explicit IMAP request
- **THEN** it fails with `MAIL_APP_DISABLED` before entering the direct writer or its GUI fallback

#### Scenario: Bundle selection

- **WHEN** the bundle host fills in `never` and a custom export root
- **THEN** both values are forwarded independently, with the same Mail policy enforcement as a direct invocation
- **AND** the package explains that direct IMAP and SMTP remain available on explicit request

#### Scenario: Concurrent policies

- **WHEN** two server instances under different policies receive the same Mail-dependent request
- **THEN** only the `auto` instance can reach its injected native runner

### Requirement: Direct transport remains explicit and independent

In both policies only explicit `append_draft` and `send_draft` calls and the `transport: "imap"` variants of `create_draft`, `mark_read`, `flag_email`, `move_email`, `copy_email` and `delete_email` SHALL use the existing direct transport for configured accounts. Selecting `draft_id` SHALL retain the local Message-ID lookup. A server-side `message_id` SHALL NOT require local message lookup. Invalid configuration or unavailable credentials SHALL NOT cause an application fallback. A failed or uncertain write SHALL NOT be repeated through another route. Existing duplicate submission prevention, refusal of Mail-marked drafts, and separate post-submission outcomes SHALL remain in force.

#### Scenario: Configured account without an index

- **WHEN** the caller explicitly appends a draft and then separately selects it by `message_id` with an injected direct session in `never`
- **THEN** the tools can complete using the server-side ID without opening Mail or requiring a local index

#### Scenario: Unavailable or uncertain transport

- **WHEN** an account is not configured or an append or submission returns `unknown`
- **THEN** the existing refusal or unknown outcome reaches the caller without any other write, script or GUI attempt

#### Scenario: Only a deliberate request selects IMAP

- **WHEN** a dual-route operation omits `transport` or passes `mail`
- **THEN** `auto` retains the original operation and `never` refuses before dispatch
- **AND** an invalid or non-string transport is refused before using either route
