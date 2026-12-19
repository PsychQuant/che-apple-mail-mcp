## Problem

Verification round 7 of #479: the walk did not compare the root itself, dropped the last directory of a path that ends in a slash, and reported a missing directory on a foreign volume as a missing file.

## Root Cause

The walk took its directories from the whole path without its last component, and looked at the volume only at the end.

## Proposed Solution

Requirement: Direct-write attachments and Requirement: Direct-write draft path. Take the directories from the part before the last slash, compare the root as well, and look at the volume where the walk ends. One rule for allowed directories written with a slash at the end. No advice to call again after an upload was asked for.

## Non-Goals

- One wording for every path outside the allowed directories, whatever its directories allow: a follow-up.

## Success Criteria

Every Example of both requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/AppleScript/MailController.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
