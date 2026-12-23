## Problem

Verification round 1 of #479: a file that changed after the check could still be attached by the GUI path, the refused directories were checked by path and not on the way to the descriptor, and the reasons and the caveat did not name every case.

## Root Cause

The change of a file was treated like any other ineligible call. The check and the read used the path separately.

## Proposed Solution

Requirement: Direct-write attachments, Requirement: Direct-write draft path and Requirement: Ineligible composing calls fail without side effects. A changed file ends the call; the descriptor is opened directory by directory against the refused directories; each refusal names its case, sizes last; the description names every open check and the strict form of HTML.

## Non-Goals

- A time limit for reading files, and transport-specific wording of shared errors: follow-ups.

## Success Criteria

Every Example of the requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/AppleScript/MailController.swift` (the shared list gets a name), `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/Server.swift`
