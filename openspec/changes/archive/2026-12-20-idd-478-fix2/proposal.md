## Problem

Verification round 2 of #478: a malformed token could bring an id out of a comment, a quote could stand inside an element the caller left open, and a failed write was called rolled back without checking.

## Root Cause

The header scan did not go back after a `<` that begins no id; the place of the quote was checked only for comments and raw text; the writer discarded the errors of its own cleanup.

## Proposed Solution

Requirement: Direct-write reply drafts and Requirement: Direct-write draft path. Reread the header after a `<` that begins no id; require the caller's elements to be closed where the quote goes; report a write that could not be fully reversed as its own stage, without the GUI path; read the account from the URL's authority; keep the whitespace of the quoted text; name a file with another Message-ID.

## Non-Goals

- Triggers that Mail's schema does not have (decided in #476).
- Choosing between local copies and budgets for reading received mail: a follow-up issue.

## Success Criteria

Every Example of both requirements passes.

## Impact

- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`
