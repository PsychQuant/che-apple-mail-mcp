## Problem

Verification round 4 of #479: a missing file outside the configured allowed directories was told apart from an existing one, a path that could not be used hid a refused directory, and a cancelled read was called a changed file.

## Root Cause

The allowed directories were looked at by the shared check, after the facts about the files were reported.

## Proposed Solution

Requirement: Direct-write attachments and Requirement: Ineligible composing calls fail without side effects. One order of reporting: refused directories, paths that cannot be used, paths outside the allowed directories, then the files. Mail's container joins the refused directories of the direct write.

## Non-Goals

- The `Content-Id` form for recipients: Mail's own form is kept, and #480 holds the check.

## Success Criteria

Every Example of the requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/AppleScript/MailController.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
