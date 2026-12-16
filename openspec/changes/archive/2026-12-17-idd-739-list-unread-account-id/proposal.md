## Problem

`list_emails` 與 `get_unread_count` 的 SQLite 路徑只用顯示名找帳號。兩個帳號顯示名相同時，呼叫端給了 `account_id` 也指定不了，讀到的可能是另一個帳號的資料。

## Root Cause

兩個讀取函式沒有 `accountId` 參數；handler 只在走 AppleScript 之前才讀 `account_id`。

## Proposed Solution

兩個讀取函式加上選填的 `accountId`，非空時優先於顯示名，並照字面比對。handler 把 `account_id` 傳進去。`list_emails` 原本因為 SQLite 不認得 `account_id` 而改走 AppleScript 的繞道拿掉。

## Non-Goals

- `search_emails` 的同一個問題（#694）。
- `listMailboxes` 的 `LIKE` 樣式沒有跳脫。

## Success Criteria

- 兩個同顯示名帳號的合成資料庫裡，給 `account_id` 時兩個工具只回那個帳號的資料。

## Capabilities

### New Capabilities

(none)

### Modified Capabilities

- `sqlite-query-engine`: 新增 `account_id` 在 `list_emails` 與 `get_unread_count` 的本機路徑上的 requirement

## Impact

- Affected specs: `sqlite-query-engine`
- Affected code: `Sources/MailSQLite/EnvelopeIndexReader.swift`、`Sources/CheAppleMailMCP/Server.swift`、`Tests/MailSQLiteTests/AccountIdScopeTests.swift`、`CHANGELOG.md`
