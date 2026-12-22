## Problem

Verification round 8 of #478: the rows with the Message-ID were read before Mail was asked for Junk and Trash, so a message that arrived meanwhile was not compared. Messages that differ only in subject counted as copies.

## Root Cause

The lookup was one read, some time before the write.

## Proposed Solution

Requirement: Direct-write reply drafts. Ask Mail first, read the rows after it, and compare them once more under the write lock before anything is written. Compare the subject; say in the documents what is compared.

## Non-Goals

- Telling apart messages that differ in nothing that is compared.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/MailSQLite/DraftStoreWriter.swift`, `Sources/MailSQLite/EnvelopeIndexReader.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
