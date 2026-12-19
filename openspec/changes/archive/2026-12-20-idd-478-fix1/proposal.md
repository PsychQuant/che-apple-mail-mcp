## Problem

Verification round 1 of #478 found that a reply write could lose or misreport rows on an admitted store, and that a quote could be placed where it does not show.

## Root Cause

The reference insert had no explicit conflict rule, the read-back and the reversal did not cover every reply row, and ids and the body end tag were found by text search instead of by the syntax of the header and of HTML.

## Proposed Solution

Requirement: Direct-write reply drafts. Reference rows never replace another row; every reply row is read back before `COMMIT`; a reversal fails when a reference row remains; Message-IDs are read by the header syntax; the quote goes before the real end tag of the body or the call fails; the reply parameters are checked before `format`; the wording of the chain limit and of the GUI fallback is corrected.

## Non-Goals

- Choosing between local copies that carry the same Message-ID, and budgets for reading received mail: tracked as a follow-up.
- Live checks (#480).

## Success Criteria

Every Example of the requirement passes, and a draft that is not a reply is written as before.

## Impact

- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`, `Sources/CheAppleMailMCP/Server.swift`
