## Problem

Verification round 12 of #479: the error of a failing script on the GUI path, after the direct write had asked for an upload, did not say that the upload may have begun; only a refusal did.

## Root Cause

The statement was added where a refusal is caught, not where any error of the GUI path is.

## Proposed Solution

Requirement: Direct-write draft path, Requirement: Direct-write attachments and Requirement: Ineligible composing calls fail without side effects. Add the statement to every error of the GUI path after an upload request. The scenario on Accessibility speaks of calls that go on to the GUI path.

## Non-Goals

- A guarantee that a file which takes the place of a checked one is never opened: only its bytes are never written.

## Success Criteria

Every Example of the first two requirements passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
