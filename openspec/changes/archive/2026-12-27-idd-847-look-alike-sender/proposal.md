## Problem

Verification rounds 11 and 13 of #478 left rows on how the sender of a message is read (#847, comments):

- An address with KELVIN SIGN (U+212A) is shown as plain ASCII, because its lower case form is `k`.
- A control character or a Unicode space at the edge of an address disappears, while in the middle it stays.
- A malformed line such as U+00A0 followed by `From: b@x.example` counts as `From` and replaces the real one.

## Root Cause

`EmailAddress` used `String.lowercased()` and trimmed with `.whitespacesAndNewlines`; `RFC822Parser.parseHeaderBlock` trimmed the field name with `.whitespaces`. All three follow Unicode, not RFC 5322.

## Proposed Solution

Trim only the white space of RFC 5322. Use one lower case function for addresses, in which no other character becomes an ASCII letter.

The Message-ID recipe of `/archive-mail-repair-synthetic-ids` follows the parser, and the two share a list of cases. A `Message-ID` line whose name has another character next to it makes the recipe refuse the candidate, because a binary from before this change still reads it.

## Non-Goals

- Lower case for ASCII letters only, as the issue words it. The configured addresses and callers in the executable target compare with the usual lower case form, so an address with an upper case letter of another script would stop matching itself.
- A message with two `From` fields. The last one still counts, and nothing says that there was another: which one counts is for the maintainer to decide.
- The strict reader of one address still trims Unicode white space. The classification policy uses it for the sender, and compares without regard to case in the usual way of Unicode, so a rule for a plain address still matches some look-alikes.
- The `sender` field of an exported file. It is flattened after the address is read, so a control character or a Unicode space at the edge is not visible there; `direction` is right.

## Success Criteria

Both Examples pass. Every other character keeps the lower case form it had.

## Impact

- Affected specs: `emlx-parser`
- Affected code: `Sources/MailSQLite/EmailAddress.swift`, `Sources/MailSQLite/RFC822Parser.swift`, `Sources/MailSQLite/EnvelopeIndexReader.swift`, `plugin/commands/archive-mail-repair-synthetic-ids.md`
