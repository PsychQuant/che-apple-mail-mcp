## ADDED Requirements

### Requirement: An address is not made to look like another one

When the system reduces an address field to a bare address, it SHALL remove only spaces, tabs, CR and LF around the address, and SHALL keep any other character there (a control character, U+00A0, U+3000) as part of the address, as it does in the middle of one. (The header parser has removed Unicode spaces at the two ends of the whole field value before.) It SHALL write the address in lower case so that no character that is not an ASCII letter becomes one: KELVIN SIGN (U+212A) and U+0130 stay as they are, every other character takes its usual lower case form. The markdown export SHALL decide `direction` by comparing such bare addresses of the sender and of the user.

Two places show or compare less than the bare address holds:

- The `sender` field of an exported file is flattened after this step, as the frontmatter contract in `batch-operations` requires: each control character, U+2028 and U+2029 becomes a space, and spaces at the two ends, Unicode ones included, are removed. A control character or a Unicode space at the edge of the address is therefore not visible in that field, which then shows the plain address, while `direction` still treats it as another address.
- The strict reader of a single address, which reads the configured addresses, the account list and the sender that a classification policy compares, follows the rule on lower case but removes Unicode white space at the edge. The policy itself compares without regard to case in the usual way of Unicode, where KELVIN SIGN equals `k`.

#### Scenario: A look-alike stays another address

- **WHEN** the address in an address field holds KELVIN SIGN, or a control character or a Unicode space at its edge
- **THEN** the bare address keeps that character, and it does not equal the plain ASCII address

##### Example: addresses that look like a plain one

| Address field | Bare address |
|---|---|
| `KIM@x.example`, with U+212A in place of `K` | `im@x.example` with U+212A before it |
| `<ann@x.example>`, with U+00A0 before `ann` | `ann@x.example` with U+00A0 before it |
| `<ann@x.example>`, with U+0085 before `>` | `ann@x.example` with U+0085 after it |
| `< Ann@X.example >` | `ann@x.example` |
| `ÄNN@x.example` | `änn@x.example` |

## MODIFIED Requirements

### Requirement: RFC 822 header parsing

The system SHALL parse RFC 822 headers from the message data, including: From, To, CC, Subject, Date, Content-Type, Content-Transfer-Encoding, MIME-Version, and Message-Id. The system SHALL handle RFC 2047 encoded-word syntax (e.g., `=?utf-8?B?...?=` for Base64, `=?utf-8?Q?...?=` for Quoted-Printable) in header values. The system SHALL handle header line folding (continuation lines starting with whitespace). The name of a field is what stands before the first colon of its line; the system SHALL remove spaces and tabs around it and compare it without regard to ASCII case. Any other character there, such as U+00A0, is part of the name, so the line is another field and SHALL NOT stand for, or replace, the field it looks like.

#### Scenario: Decode Base64-encoded UTF-8 subject

- **WHEN** the system parses a Subject header containing `=?utf-8?B?5pel5pys6Kqe?=`
- **THEN** the decoded subject is "日本語"

#### Scenario: Decode Quoted-Printable header

- **WHEN** the system parses a From header containing `=?utf-8?Q?=E6=B8=AC=E8=A9=A6?= <alice@example.com>`
- **THEN** the decoded display name is "測試" with email address "alice@example.com"

#### Scenario: Multi-line folded header

- **WHEN** a Subject header spans multiple lines with continuation whitespace
- **THEN** the system concatenates the lines (removing the CRLF and leading whitespace) before decoding

#### Scenario: A malformed line does not replace a field

- **WHEN** the characters next to the name of a field are not only spaces and tabs
- **THEN** the line is a field of another name, and the value of the real field is kept whichever comes first

##### Example: a field name with other white space next to it

| Header lines | `From` as read |
|---|---|
| `From: a@x.example`, then U+00A0 and `From: b@x.example` | `a@x.example` |
| U+3000 and `From: b@x.example`, then `From: a@x.example` | `a@x.example` |
| U+200B and `From: b@x.example` alone | none |
| `From`, a space or a tab, then `: a@x.example` | `a@x.example` |
