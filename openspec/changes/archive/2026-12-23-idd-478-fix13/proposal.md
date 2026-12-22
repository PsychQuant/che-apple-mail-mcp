## Problem

Verification round 12 of #478: a combining scalar after the `[` of a domain literal, or at the start of a folded line of `From`, made the tool result name the second of two senders as the only one, or say nothing of the second.

## Root Cause

The scans compared by Swift `Character`. A delimiter and a combining scalar after it make one `Character`, which equals no delimiter. The unfolding of headers compared the same way.

## Proposed Solution

Requirement: Direct-write reply drafts. Read address fields, folds and the colon after a header name by Unicode scalar. The guard that listed delimiters which may be hidden goes away.

## Non-Goals

- The export reads `From` after its encoded words are decoded (#856).

## Success Criteria

Every Example of the requirement passes. On random valid sender lists with known answers, with joining scalars at any place, the result names the first sender and the number of senders.

## Impact

- Affected code: `Sources/MailSQLite/EmailAddress.swift`, `Sources/MailSQLite/RFC822Parser.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`
