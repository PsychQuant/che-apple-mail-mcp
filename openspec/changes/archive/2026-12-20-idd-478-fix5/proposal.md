## Problem

Verification round 5 of #478 had no blocking finding, and two that should be fixed before merging: inherited ids were dropped although they fit on a folded line, and dropping a long one could hide the id after it.

## Root Cause

The length of an id was checked as part of its syntax, against the first line of the header.

## Proposed Solution

Requirement: Direct-write reply drafts. Read the syntax first and the length after it, against a continuation line; read the rest of a header after an unclosed comment by one rule; split `Re: ` by its bytes; name the recorded exceptions where the requirement promised more.

## Non-Goals

- What reversing a write leaves behind (#628).

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/MailSQLite/DraftStoreWriter.swift`
