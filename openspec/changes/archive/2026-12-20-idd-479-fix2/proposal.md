## Problem

Verification round 2 of #479: a file that changed was noticed only while it was read, so a call that left the direct write earlier or later still reached the GUI path; the volume was checked by path; and a refusal could describe a file in a folder only the direct write refuses.

## Root Cause

The change of a file was looked for at one point. The shared check reports existence before it looks at the direct write's own folders.

## Proposed Solution

Requirement: Direct-write draft path and Requirement: Direct-write attachments. Look for a change once more before the GUI path, and say what the GUI path does not promise; decide every directory first; check the volume on the descriptor; name the file or its number in each reason.

## Non-Goals

- Binding the file Mail opens in its own picker to the one the direct write checked. The GUI path has only the path, as before #479.

## Success Criteria

Every Example of both requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`
