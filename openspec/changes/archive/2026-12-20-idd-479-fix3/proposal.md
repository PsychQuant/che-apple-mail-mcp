## Problem

Verification round 3 of #479: the directories, the facts about a file and its octets were looked up separately by path, so they could describe different states; and a call that stopped because a file changed lost the statement of how far it had got.

## Root Cause

Three lookups by path stood in for one walk. The stage and the changed file shared one value.

## Proposed Solution

Requirement: Direct-write attachments, Requirement: Direct-write draft path and Requirement: Direct-write path marks. Follow each path once from the root, compare every directory on the way, and take every fact about the file from the directory reached that way; compare again after the last octet. Keep the stage and add the changed file to it. Say that the timing value is how the direct attempt ended.

## Non-Goals

- Binding what Mail opens in its own picker (recorded default 5).

## Success Criteria

Every Example of the requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
