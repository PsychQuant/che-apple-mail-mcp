## Problem

Verification round 5 of #479: a call cancelled at the last octet, or with an empty file, went on to write the draft.

## Root Cause

The cancellation was looked for only before each read.

## Proposed Solution

Requirement: Direct-write attachments. Look for a cancellation before and after the reading and before the write; compare the directories of a path whatever its file name; report a foreign volume before the file.

## Non-Goals

- Cancelling a write that has begun.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
