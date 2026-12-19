## Problem

Verification round 6 of #478 had no blocking finding and one to fix before merging: a NUL in the subject of a reply was cut off in the store, and the read-back could not see it.

## Root Cause

SQLite's text binding stops at a NUL, for the write and for the comparison alike.

## Proposed Solution

Requirement: Direct-write reply drafts. Refuse a NUL in the subject of a reply as an invalid parameter; fold `In-Reply-To` for a long id; choose Traditional Chinese by script; correct the changelog.

## Non-Goals

- The subject of a draft that is no reply.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
