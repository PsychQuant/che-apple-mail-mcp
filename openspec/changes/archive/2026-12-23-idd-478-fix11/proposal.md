## Problem

Verification round 10 of #478: for `From: evil@x.example ("), (") <real@bank.example>`, a valid header with two senders, the tool result named the second sender as the only one.

## Root Cause

Four scans in `EmailAddress` each decided for themselves whether a character stands in a quoted string or in a comment, and two of them read a quotation mark in a comment as the start of a quoted string.

## Proposed Solution

Requirement: Direct-write reply drafts. One lexer for all scans; count the entries of the header instead of the addresses that can be read.

## Non-Goals

- A complete RFC 5322 parser.
- Telling whether a sender is who the header says: anybody can write a `From` header.

## Success Criteria

Every Example of the requirement passes.

## Impact

- Affected code: `Sources/MailSQLite/EmailAddress.swift`, `Sources/CheAppleMailMCP/DirectDraft/DirectDraftReply.swift`
- The `direction` of an exported message reads `From` through the same code.
