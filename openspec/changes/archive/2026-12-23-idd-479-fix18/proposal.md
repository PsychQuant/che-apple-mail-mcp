## Problem

Verification round 17 of #479 found two ways past the closed part of the home directory. A file given by its number (`/.vol/<device>/<inode>`) counted as missing, and a file that only the second look found there was refused by the direct write; in both cases a `plain` call went on to the GUI path, whose check accepts the file.

## Root Cause

`realpath` does not resolve a path by number, and its "no such file" was believed. The refusal of the second look had the type of an ordinary reason.

## Proposed Solution

Requirement: Direct-write attachments. Ask the kernel for the place of a path (`getattrlist`, nothing is opened), follow links whose target is missing, give the refusal a type of its own, and look once more before any call goes on to the GUI path.

## Non-Goals

- The GUI path of the other tools (#857), and what Mail opens after the last look.

## Success Criteria

Every Example of the scenario passes.

## Impact

- Affected code: `Sources/CheAppleMailMCP/DirectTransport/AttachmentHomeRule.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftAttachment.swift`, `Sources/CheAppleMailMCP/DirectTransport/IMAPMIMEDraftTool.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftPath.swift`
