## Problem

Verification round 14 of #479: the requirement on refused calls promised that the tool creates no draft, also after a direct write whose upload may already have begun.

## Root Cause

The sentence was written before a call could reach the GUI path after a direct write.

## Proposed Solution

Requirement: Ineligible composing calls fail without side effects. The promise is about the path that refuses; the uncertainty of an earlier upload request is named.

## Non-Goals

- Any change in behaviour.

## Success Criteria

The requirement and the README say the same as the errors.

## Impact

- Affected code: `README.md`
