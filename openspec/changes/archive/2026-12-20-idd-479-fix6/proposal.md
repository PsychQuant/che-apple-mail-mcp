## Problem

Verification round 6 of #479: the order in which refusals are reported held for single paths and not for every mix in a list, and a cancellation during the last step before the write was missed.

## Root Cause

The order came from several passes over errors of different kinds. The message file was put together after the last look at the cancellation.

## Proposed Solution

Requirement: Direct-write attachments. Give each finding its kind and report the first kind for the whole list; put the message file together before the last look.

## Non-Goals

- Cancelling a write that has begun.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
