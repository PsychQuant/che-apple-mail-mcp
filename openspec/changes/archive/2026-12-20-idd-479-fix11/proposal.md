## Problem

Verification round 11 of #479: when the GUI path refused a call after the direct write had asked for an upload, the error did not say that the upload may have begun, and the spec said that no draft is created. The reading of a file opened it before looking at it again.

## Root Cause

The scenario was written before a call could reach the GUI path after a direct write. The second look at a file went by its path, before the walk.

## Proposed Solution

Requirement: Ineligible composing calls fail without side effects and Requirement: Direct-write attachments. Say in the error what is not ruled out, and say in the scenario what the GUI path does. Look at the file in the directory that was reached, and at the volume of that directory, before opening it.

## Non-Goals

- Other errors of the GUI path, which say themselves what they left behind.

## Success Criteria

Every Example of the second requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`
