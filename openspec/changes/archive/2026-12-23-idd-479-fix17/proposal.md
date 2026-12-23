## Problem

The attachments of a draft were checked against a list of eight folders in `Library`. Everything else there, and every hidden folder of the home directory with keys and tokens, could be attached. A `plain` call with a file in one of the eight folders went on to the GUI path, whose list is shorter, and was attached there.

## Root Cause

The rule named what is closed instead of what is open, and a refusal by the direct write was not a refusal of the call.

## Proposed Solution

Decision of 2026-12-20 on #479: `Library` and the hidden entries of the home directory are closed, `Library/CloudStorage` and iCloud Drive are open. The rule is judged by the place a path leads to, applies to both paths that read files in this process (the direct write and `transport: "imap"`), and ends the call.

## Non-Goals

- The list of refused directories of the tools that only use the GUI path, and of `create_draft` without the direct write.

## Success Criteria

Every Example of the scenario passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/AttachmentHomeRule.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftAttachment.swift`
