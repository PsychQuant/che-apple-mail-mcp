## Problem

Verification round 9 of #478: the check under the write lock compared the index rows of the original but not its files, and made one query per row while it held the lock. The sender in the tool result was cut as one text, so that a long display name pushed the address out, and nothing marked it as received text.

## Root Cause

The check was written against rows that arrive, not against files that change. The `From` header was treated as one string.

## Proposed Solution

Requirement: Direct-write reply drafts. Look at the files once more, read the rows in one query, and compare the date as well. Give the sender's address first and whole, then the display name, marked as received text.

## Non-Goals

- Keeping Mail from changing a file: the lock of the store does not do that.
- Telling whether a sender is who the header says: anybody can write a `From` header.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/MailSQLite/EnvelopeIndexReader.swift`, `Sources/MailSQLite/EmlxParser.swift`, `Sources/MailSQLite/RFC822Parser.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
