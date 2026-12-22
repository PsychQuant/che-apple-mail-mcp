## Problem

Verification round 11 of #478: for `From: evil@["], "\"" <real@bank.example>`, a valid header with two senders, the tool result named the second sender as the only one.

## Root Cause

The lexer of an address field knew quoted strings and comments, but not the third construct whose content is text, the domain literal.

## Proposed Solution

Requirement: Direct-write reply drafts. The lexer reads `[...]` after an `@` as text. The check of the shape of an address uses the same lexer.

## Non-Goals

- A complete RFC 5322 parser: group syntax stays unreadable.

## Success Criteria

Every Example of the requirement passes. On random valid sender lists with known answers, the first sender, all senders and their number are right.

## Impact

- Affected code: `Sources/MailSQLite/EmailAddress.swift`
