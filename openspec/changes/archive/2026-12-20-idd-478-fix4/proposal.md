## Problem

Verification rounds 2 to 4 of #478 each found new HTML that the scan for the place of the quote read differently from a browser.

## Root Cause

The scan listed what it refused, and HTML's repair rules are open-ended.

## Proposed Solution

Requirement: Direct-write reply drafts. Read only a closed, strict form of HTML, listed in the requirement, and refuse every other body when it would be quoted into. Count the ids of `In-Reply-To` before the length limit. Say in the tool description that quoting is the default.

## Non-Goals

- Repairing or sanitizing the caller's HTML. A reply with `include_original: false`, and an HTML draft that is no reply, take any body as before.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectDraft/StrictHTMLBody.swift` (new), `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftBody.swift` (scan removed), `Sources/CheAppleMailMCP/Server.swift`
