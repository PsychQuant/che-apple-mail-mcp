## Problem

Verification round 3 of #478: a file that could not be looked at counted as removed, the timing called a write that was not undone `not_attempted:insert`, and the HTML scan had gaps in tag names, omitted end tags and nesting cost.

## Root Cause

Absence was read from a check that also answers no when it cannot look. The scan compared shortened names, took every optional end tag as closed, and searched its stack for each tag.

## Proposed Solution

Requirement: Direct-write draft path, Requirement: Direct-write reply drafts and Requirement: Direct-write path marks. Count a file as gone only when its removal succeeded or the system says that it does not exist; give a write that was not undone its own outcome; say that nothing was written when the store refuses the transaction; compare whole tag names, treat omitted end tags as open unless their parent closed, and keep counts instead of searching; recognize balanced comments after an unfinished one; count every id of the original's header.

## Non-Goals

- Triggers that Mail's schema does not have (decided in #476), and the follow-up #846.

## Success Criteria

Every Example of the three requirements passes.

## Impact

- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`
