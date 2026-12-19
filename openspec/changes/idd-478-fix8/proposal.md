## Problem

A reply took the first local message with the requested Message-ID, first in the account of `from_address`, then in any other. The sender chooses that id, so a later message with the same id could be quoted under an attribution the caller does not expect. The escaping of text worked on characters, which leaves a `<` with a combining scalar after it as it is.

## Root Cause

The lookup treated a Message-ID as if it named one message. `replacingOccurrences` compares grapheme clusters.

## Proposed Solution

Requirement: Direct-write reply drafts. Read every copy, and refuse when they are not one message; leave out Junk, Trash and other accounts; name sender and date in the result. Escape by scalar.

## Non-Goals

- A parameter that names the local row to reply to.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraft.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift`
